//! Acoustic echo cancellation at 48 kHz. Playback callbacks only publish PCM.
//! Each capture worker owns its adaptive filters, including their delay estimates.
use rustfft::{num_complex::Complex32, Fft, FftPlanner};
use std::{
    sync::{Arc, Mutex, Weak},
    time::{Duration, Instant},
};

const FRAME: usize = 480;
const WINDOW: usize = 4 * FRAME;
const FFT: usize = 16384;
const MAX_DELAY: usize = 28 * FRAME;
const TAPS: usize = 768;
const LEAD: usize = 96;
const HISTORY: usize = FRAME * 42;
type Pcm = [f32; FRAME];
static SOURCES: Mutex<Vec<Weak<Mutex<History>>>> = Mutex::new(Vec::new());

struct History {
    system: bool,
    samples: Vec<f32>,
    end: usize,
    last: Instant,
}

pub(crate) struct RenderTap {
    history: Arc<Mutex<History>>,
    rate: u32,
    phase: u32,
    previous: f32,
    block: Pcm,
    used: usize,
}

impl RenderTap {
    pub(crate) fn new(rate: u32, system: bool) -> Option<Self> {
        if rate == 0 || !super::enabled() {
            return None;
        }
        let history = Arc::new(Mutex::new(History {
            system,
            samples: vec![0.; HISTORY],
            end: 0,
            last: Instant::now(),
        }));
        let mut sources = SOURCES.lock().unwrap();
        sources.retain(|source| source.strong_count() > 0);
        sources.push(Arc::downgrade(&history));
        Some(Self {
            history,
            rate,
            phase: 0,
            previous: 0.,
            block: [0.; FRAME],
            used: 0,
        })
    }

    pub(crate) fn push(&mut self, frame: &[f32]) {
        let mono = frame.iter().sum::<f32>() / frame.len().max(1) as f32;
        self.phase += 48000;
        while self.phase >= self.rate {
            self.phase -= self.rate;
            self.block[self.used] = mono + (self.previous - mono) * (self.phase as f32 / 48000.);
            self.used += 1;
            if self.used == FRAME {
                self.used = 0;
                if let Ok(mut history) = self.history.try_lock() {
                    let start = history.end % HISTORY;
                    history.samples[start..start + FRAME].copy_from_slice(&self.block);
                    history.end += FRAME;
                    history.last = Instant::now();
                }
            }
        }
        self.previous = mono;
    }
}

struct Reader {
    history: Weak<Mutex<History>>,
    cursor: usize,
    filter: Option<Filter>,
}

#[derive(Default)]
pub(crate) struct Canceller {
    readers: Vec<Reader>,
    refresh: usize,
}

impl Canceller {
    // A separate reader for each output preserves independent hardware latencies.
    pub(crate) fn process(&mut self, mic: &mut Pcm, loopback: bool) {
        if self.refresh == 0 {
            self.readers.retain(|r| r.history.strong_count() != 0);
            let sources = SOURCES.lock().unwrap();
            for source in sources.iter() {
                if !self.readers.iter().any(|r| r.history.ptr_eq(source)) {
                    self.readers.push(Reader {
                        history: source.clone(),
                        cursor: 0,
                        filter: None,
                    });
                }
            }
        }
        self.refresh = (self.refresh + 1) % 10;
        for reader in &mut self.readers {
            let Some(source) = reader.history.upgrade() else {
                continue;
            };
            let history = source.lock().unwrap();
            if (loopback && history.system) || history.end == 0 {
                continue;
            }
            if history.last.elapsed() > Duration::from_millis(100) {
                drop(history);
                reader.cursor = 0;
                reader.filter = None;
                continue;
            }
            if reader.cursor == 0 || history.end > reader.cursor + FRAME * 6 {
                reader.cursor =
                    history
                        .end
                        .saturating_sub(if loopback { FRAME } else { FRAME * 2 });
            }
            if reader.cursor >= history.end {
                continue;
            }
            let start = reader.cursor % HISTORY;
            let mut reference = [0.; FRAME];
            reference.copy_from_slice(&history.samples[start..start + FRAME]);
            reader.cursor += FRAME;
            drop(history);
            if reader.filter.is_none() && energy(&reference) < 1e-6 {
                continue;
            }
            reader
                .filter
                .get_or_insert_with(Filter::new)
                .process(&reference, mic);
        }
    }
}

fn energy(x: &[f32]) -> f32 {
    x.iter().map(|v| v * v).sum()
}

struct Filter {
    render: Vec<f32>,
    capture: [f32; WINDOW],
    forward: Arc<dyn Fft<f32>>,
    inverse: Arc<dyn Fft<f32>>,
    a: Vec<Complex32>,
    b: Vec<Complex32>,
    scratch: Vec<Complex32>,
    weights: [f32; TAPS],
    delay: Option<usize>,
    candidate: Option<usize>,
    trained: bool,
    ticks: usize,
    silence: usize,
}

impl Filter {
    fn new() -> Self {
        let mut planner = FftPlanner::new();
        let forward = planner.plan_fft_forward(FFT);
        let inverse = planner.plan_fft_inverse(FFT);
        let size = forward
            .get_inplace_scratch_len()
            .max(inverse.get_inplace_scratch_len());
        Self {
            render: vec![0.; FFT],
            capture: [0.; WINDOW],
            forward,
            inverse,
            a: vec![Complex32::default(); FFT],
            b: vec![Complex32::default(); FFT],
            scratch: vec![Complex32::default(); size],
            weights: [0.; TAPS],
            delay: None,
            candidate: None,
            trained: false,
            ticks: 0,
            silence: 0,
        }
    }

    // Normalized cross-correlation over the latest 40 ms, using a first
    // difference to keep sustained tones from dominating the delay estimate.
    fn estimate(&mut self) -> Option<usize> {
        self.a.fill(Complex32::default());
        self.b.fill(Complex32::default());
        let mut near = 0.;
        let mut far = 0.;
        for i in 1..WINDOW {
            let v = self.capture[i] - self.capture[i - 1];
            self.a[FFT - WINDOW + i].re = v;
            near += v * v;
            let k = FFT - WINDOW + i;
            far += (self.render[k] - self.render[k - 1]).powi(2);
        }
        if near < 1e-6 {
            return None;
        }
        for i in 1..FFT {
            self.b[i].re = self.render[i] - self.render[i - 1];
        }
        self.forward
            .process_with_scratch(&mut self.a, &mut self.scratch);
        self.forward
            .process_with_scratch(&mut self.b, &mut self.scratch);
        for (a, b) in self.a.iter_mut().zip(&self.b) {
            *a *= b.conj();
        }
        self.inverse
            .process_with_scratch(&mut self.a, &mut self.scratch);
        let mut best = 0.27;
        let mut delay = None;
        for lag in 0..=MAX_DELAY {
            let score = self.a[lag].re.abs() / (FFT as f32 * (near * far.max(1e-5)).sqrt());
            if score > best && score <= 1.01 {
                best = score;
                delay = Some(lag);
            }
            let end = FFT - 1 - lag;
            let start = FFT - WINDOW - lag;
            far += (self.render[start] - self.render[start - 1]).powi(2)
                - (self.render[end] - self.render[end - 1]).powi(2);
        }
        delay
    }

    fn process(&mut self, reference: &Pcm, mic: &mut Pcm) {
        self.render.copy_within(FRAME.., 0);
        self.render[FFT - FRAME..].copy_from_slice(reference);
        self.capture.copy_within(FRAME.., 0);
        self.capture[WINDOW - FRAME..].copy_from_slice(mic);
        self.ticks += 1;
        if energy(reference) < 1e-7 {
            self.silence += 1;
        } else {
            self.silence = 0;
        }
        if self.silence > 31 {
            return;
        }
        if self.ticks % 8 == 4 {
            let next = self.estimate();
            if let Some(delay) = next {
                // A single correlation peak can be a vowel from the near speaker.
                let confirmed = self.candidate.is_some_and(|d| d.abs_diff(delay) <= 3);
                if confirmed && self.delay.map_or(true, |old| old.abs_diff(delay) > 3) {
                    self.weights.fill(0.);
                    self.delay = Some(delay);
                    self.trained = false;
                }
            }
            self.candidate = next;
        }
        let Some(delay) = self.delay else {
            return;
        };
        let origin = FFT - FRAME - delay.saturating_sub(LEAD) + 1 - TAPS;
        let mut error = [0.; FRAME];
        let mut power = energy(&self.render[origin..origin + TAPS]);
        let before = energy(mic);
        let far = energy(&self.render[FFT - FRAME - delay..FFT - delay]);
        if far < 1e-6 || before < 1e-8 {
            return;
        }
        // Compare the adaptive result with the room response before this
        // block. During double-talk keep the old filter and its prediction.
        let old = self.weights;
        let mut frozen = [0.; FRAME];
        // A loud near-end speaker must not train the room response.
        let rate = if before > far * 2. { 0. } else { 0.42 };
        for i in 0..FRAME {
            let x = &self.render[origin + i..origin + i + TAPS];
            let mut fixed = [0.; 8];
            let mut lanes = [0.; 8];
            for ((samples, gains), prev) in x
                .chunks_exact(8)
                .zip(self.weights.chunks_exact(8))
                .zip(old.chunks_exact(8))
            {
                for j in 0..8 {
                    lanes[j] += samples[j] * gains[j];
                    fixed[j] += samples[j] * prev[j];
                }
            }
            error[i] = mic[i] - lanes.iter().sum::<f32>();
            frozen[i] = mic[i] - fixed.iter().sum::<f32>();
            let step = rate * error[i] / (power.max(0.) + 0.0001);
            for (w, r) in self.weights.iter_mut().zip(x) {
                *w += step * r;
            }
            if i + 1 < FRAME {
                power += self.render[origin + i + TAPS].powi(2) - x[0] * x[0];
            }
        }
        let mut after = energy(&error);
        let stable = energy(&frozen);
        let double_talk = stable > before * 0.35 && stable < before * 0.95;
        let threshold = if double_talk { 0.90 } else { 1. };
        let direct = &self.render[FFT - FRAME - delay..FFT - delay];
        let coherent = direct
            .iter()
            .zip(mic.iter())
            .map(|(x, y)| x * y)
            .sum::<f32>();
        let preserve =
            self.trained && (stable > before * 0.10 || coherent * coherent < before * far * 0.5);
        if preserve || !after.is_finite() || after > stable * threshold || after > before {
            self.weights = old;
            after = stable;
            error = frozen;
        }
        if after < before * 0.01 && self.ticks > 60 {
            self.trained = true;
        }
        if after < before * 0.99 {
            for (y, e) in mic.iter_mut().zip(error) {
                *y = e.clamp(-1., 1.);
            }
        }
    }
}

// The macOS capture backend already excludes this process. WASAPI loopback
// includes the voice player, so remove its coherent center signal before Opus.
// The left/right difference and unrelated application audio stay intact.
pub(crate) struct SystemAudio {
    tap: Option<RenderTap>,
    channels: usize,
    #[cfg(windows)]
    digital: Canceller,
}

impl SystemAudio {
    pub(crate) fn new(rate: u32, channels: usize) -> Self {
        Self {
            tap: RenderTap::new(rate, true),
            channels,
            #[cfg(windows)]
            digital: Canceller::default(),
        }
    }

    pub(crate) fn process(&mut self, packet: &mut [f32]) {
        let Some(tap) = &mut self.tap else {
            return;
        };
        #[cfg(windows)]
        Self::remove_playback(packet, self.channels, &mut self.digital);
        for frame in packet.chunks_exact(self.channels) {
            tap.push(frame);
        }
    }

    #[cfg(any(windows, test))]
    fn remove_playback(packet: &mut [f32], channels: usize, filter: &mut Canceller) {
        let frames = packet.len() / channels;
        if frames == 0 || FRAME % frames != 0 {
            return;
        }
        let ratio = FRAME / frames;
        let mut mono = [0.; FRAME];
        for (frame, chunk) in packet
            .chunks_exact(channels)
            .zip(mono.chunks_exact_mut(ratio))
        {
            chunk.fill(frame.iter().sum::<f32>() / channels as f32);
        }
        let mut clean = mono;
        filter.process(&mut clean, true);
        for (i, frame) in packet.chunks_exact_mut(channels).enumerate() {
            let echo = mono[i * ratio] - clean[i * ratio];
            if echo != 0. {
                for s in frame {
                    *s = (*s - echo).clamp(-1., 1.);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn signal(count: usize, mut seed: u32) -> Vec<f32> {
        (0..count)
            .map(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                seed as i32 as f32 / i32::MAX as f32 * 0.25
            })
            .collect()
    }

    #[test]
    fn live_echo_tracks_delay_changes_and_preserves_near_speech() {
        let far = signal(FRAME * 520, 42);
        let local = signal(far.len(), 105);
        let mut aec = Filter::new();
        let mut residual = [0.; 2];
        let mut original = [0.; 2];
        let mut near_error = 0.;
        let mut near_energy = 0.;
        for tick in 0..500 {
            let i = tick * FRAME;
            let phase = usize::from(tick >= 250);
            let lag = [3139, 9387][phase];
            let reference: &Pcm = far[i..i + FRAME].try_into().unwrap();
            let double_talk = (170..210).contains(&tick);
            let mut captured = std::array::from_fn(|j| {
                let echo = if i + j >= lag + 317 {
                    far[i + j - lag] * 0.54 + far[i + j - lag - 317] * 0.14
                } else {
                    0.
                };
                echo + if double_talk { local[i + j] } else { 0. }
            });
            let before = energy(&captured);
            aec.process(reference, &mut captured);
            if double_talk {
                near_error += captured
                    .iter()
                    .enumerate()
                    .map(|(j, s)| (s - local[i + j]).powi(2))
                    .sum::<f32>();
                near_energy += energy(&local[i..i + FRAME]);
            } else if (110..170).contains(&tick) || tick > 390 {
                residual[phase] += energy(&captured);
                original[phase] += before;
            }
        }
        eprintln!(
            "Echo ratios {:?}, double talk error {}",
            [residual[0] / original[0], residual[1] / original[1]],
            near_error / near_energy
        );
        for i in 0..2 {
            assert!(residual[i] < original[i] * 0.05);
        }
        assert!(near_error < near_energy * 0.1);
    }

    #[test]
    fn live_echo_does_not_modify_unrelated_input() {
        let mut aec = Filter::new();
        let far = signal(FRAME * 100, 7);
        let local = signal(far.len(), 99);
        for (r, m) in far.chunks_exact(FRAME).zip(local.chunks_exact(FRAME)) {
            let mut mic: Pcm = m.try_into().unwrap();
            aec.process(r.try_into().unwrap(), &mut mic);
            assert_eq!(mic.as_slice(), m);
        }
    }

    #[test]
    fn live_echo_windows_loopback_removes_center_voice_and_preserves_side() {
        let history = Arc::new(Mutex::new(History {
            system: false,
            samples: vec![0.; HISTORY],
            end: 0,
            last: Instant::now(),
        }));
        let mut tap = RenderTap {
            history: history.clone(),
            rate: 48000,
            phase: 0,
            previous: 0.,
            block: [0.; FRAME],
            used: 0,
        };
        let mut canceller = Canceller {
            readers: vec![Reader {
                history: Arc::downgrade(&history),
                cursor: 0,
                filter: None,
            }],
            refresh: 1,
        };
        let far = signal(150 * FRAME, 123);
        let music = signal(150 * FRAME, 456);
        let mut stereo = [0.; FRAME * 2];
        for i in (0..far.len()).step_by(FRAME) {
            for j in 0..FRAME {
                tap.push(&[far[i + j], far[i + j]]);
                let voice = if i + j >= 1567 { far[i + j - 1567] } else { 0. };
                stereo[j * 2] = voice + music[i + j];
                stereo[j * 2 + 1] = voice - music[i + j];
            }
            canceller.refresh = 1;
            SystemAudio::remove_playback(&mut stereo, 2, &mut canceller);
            for j in 0..FRAME {
                let side = (stereo[j * 2] - stereo[j * 2 + 1]) * 0.5;
                assert!((side - music[i + j]).abs() < 1e-6);
                if i > FRAME * 115 {
                    assert!((stereo[j * 2] + stereo[j * 2 + 1]).abs() < 0.005);
                }
            }
        }
    }

    #[test]
    fn live_echo_system_track_preserves_stereo_without_reference() {
        let mut stereo = signal(FRAME * 2, 19);
        let original = stereo.clone();
        let mut filter = Canceller {
            refresh: 1,
            ..Default::default()
        };
        SystemAudio::remove_playback(&mut stereo, 2, &mut filter);
        assert_eq!(stereo, original);
    }
}
