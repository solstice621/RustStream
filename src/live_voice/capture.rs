use super::{mpsc, Arc, AtomicBool, Duration, Instant, Ordering, RATE};
use crate::audio_resampler::{AudioResamplerConfig, FixedFrameAudioResampler};
use cpal::{
    traits::{DeviceTrait, HostTrait, StreamTrait},
    Device, SampleFormat, Stream, StreamConfig,
};
use hbb_common::{
    anyhow::{anyhow, bail},
    ResultType,
};
use magnum_opus::{Application, Channels, Encoder};
use nnnoiseless::DenoiseState;
use std::sync::mpsc::{sync_channel, RecvTimeoutError, SyncSender};

const N: usize = DenoiseState::FRAME_SIZE;
type Pcm = [f32; N];

struct MicNoiseSuppressor {
    model: Box<DenoiseState<'static>>,
    active: bool,
    floor: f32,
    gain: f32,
}

impl MicNoiseSuppressor {
    fn new() -> Self {
        Self {
            model: DenoiseState::new(),
            active: false,
            floor: 1e-6,
            gain: 1.,
        }
    }

    fn process(&mut self, input: &Pcm, enabled: bool) -> Pcm {
        if !enabled && !self.active {
            return *input;
        }
        let scaled = input.map(|x| (x * 32768.).clamp(-32768., 32767.));
        let mut out = [0.; N];
        let voice = self.model.process_frame(&mut out, &scaled);
        // RNNoise can classify steady broadband noise as speech. Track quiet
        // background power, opening quickly for louder syllables and fading
        // down slowly between them. Never hard-gate the end of a word.
        let power = input.iter().map(|x| x * x).sum::<f32>() / N as f32;
        let speed = if power < self.floor { 0.2 } else { 0.03 };
        self.floor = (self.floor + speed * (power - self.floor)).clamp(1e-7, 0.001);
        let contrast = ((power / self.floor - 1.25) / 1.75).clamp(0., 1.);
        let speech = ((voice - 0.85) / 0.15).clamp(0., 1.);
        let target = 0.2 + 0.8 * contrast.max(speech);
        let previous = self.gain;
        self.gain += (target - self.gain) * if target > self.gain { 0.8 } else { 0.06 };
        for (i, sample) in out.iter_mut().enumerate() {
            let ramp = i as f32 / (N - 1) as f32;
            let gain = previous + (self.gain - previous) * ramp;
            let wet = (*sample / 32768.).clamp(-1., 1.) * gain;
            let mix = match (self.active, enabled) {
                (true, true) => 1.,
                (true, false) => 1. - ramp,
                _ => ramp,
            };
            *sample = input[i] * (1. - mix) + wet * mix;
        }
        if !enabled {
            *self = Self::new();
        }
        self.active = enabled;
        out
    }
}

fn stream<T: cpal::SizedSample>(
    device: &Device,
    cfg: &StreamConfig,
    tx: SyncSender<Pcm>,
) -> ResultType<Stream>
where
    f32: cpal::FromSample<T>,
{
    let channels = usize::from(cfg.channels);
    if channels == 0 {
        bail!("No microphone channels");
    }
    let mut resampler = FixedFrameAudioResampler::new(
        AudioResamplerConfig {
            input_rate: cfg.sample_rate.0,
            output_rate: RATE,
            channels: 1,
        },
        N,
    )?;
    let mut mono = Vec::with_capacity(2048);
    let mut sink = Some(tx);
    Ok(device.build_input_stream(
        cfg,
        move |samples: &[T], _| {
            let Some(tx) = &sink else {
                return;
            };
            mono.clear();
            mono.extend(samples.chunks_exact(channels).map(|frame| {
                let sum: f32 = frame
                    .iter()
                    .map(|&x| <f32 as cpal::FromSample<T>>::from_sample_(x))
                    .sum();
                if sum.is_finite() {
                    (sum / channels as f32).clamp(-1., 1.)
                } else {
                    0.
                }
            }));
            if resampler
                .process_with(&mono, |frame| {
                    let mut pcm = [0.; N];
                    pcm.copy_from_slice(frame);
                    // A stalled encoder must never block CoreAudio/WASAPI.
                    if tx.try_send(pcm).is_err() {
                        hbb_common::log::trace!("Dropped microphone frame");
                    }
                })
                .is_err()
            {
                sink = None;
            }
        },
        |e| hbb_common::log::trace!("Microphone stream error: {e}"),
        None,
    )?)
}

pub(super) fn run(
    sender: mpsc::Sender<(Instant, Vec<u8>)>,
    noise: Arc<AtomicBool>,
    echo: Arc<AtomicBool>,
) -> ResultType<()> {
    if sender.is_closed() {
        return Ok(());
    }
    let device = cpal::default_host()
        .default_input_device()
        .ok_or_else(|| anyhow!("No microphone"))?;
    let format = device.default_input_config()?;
    let cfg = format.config();
    let (tx, rx) = sync_channel(8);
    let mut encoder = Encoder::new(RATE, Channels::Mono, Application::Voip)?;
    let mut ns = MicNoiseSuppressor::new();
    let mut aec = super::echo::Canceller::default();
    // Allow delayed loopback callbacks to catch up with the input device.
    let mut delayed = std::collections::VecDeque::with_capacity(4);
    if sender.is_closed() {
        return Ok(());
    }
    let mic = match format.sample_format() {
        SampleFormat::F32 => stream::<f32>(&device, &cfg, tx)?,
        SampleFormat::F64 => stream::<f64>(&device, &cfg, tx)?,
        SampleFormat::I16 => stream::<i16>(&device, &cfg, tx)?,
        SampleFormat::I32 => stream::<i32>(&device, &cfg, tx)?,
        SampleFormat::U16 => stream::<u16>(&device, &cfg, tx)?,
        other => bail!("Unsupported microphone format: {other:?}"),
    };
    if sender.is_closed() {
        return Ok(());
    }
    mic.play()?;
    let mut last = Instant::now();
    while !sender.is_closed() {
        let mut pcm = match rx.recv_timeout(Duration::from_millis(40)) {
            Ok(pcm) => pcm,
            Err(RecvTimeoutError::Timeout) if last.elapsed() < Duration::from_secs(3) => continue,
            Err(e) => bail!("No microphone data: {e}"),
        };
        last = Instant::now();
        if echo.load(Ordering::Relaxed) {
            delayed.push_back(pcm);
            if delayed.len() <= 3 {
                continue;
            }
            if let Some(earlier) = delayed.pop_front() {
                pcm = earlier;
            }
            aec.process(&mut pcm, false);
        } else if !delayed.is_empty() {
            delayed.clear();
            aec = Default::default();
        }
        let output = ns.process(&pcm, noise.load(Ordering::Relaxed));
        let data = encoder.encode_vec_float(&output, 1275)?;
        if sender.try_send((last, data)).is_err() {
            hbb_common::log::trace!("Dropped stale voice packet");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_voice_noise_reduction_and_bypass() {
        let mut ns = MicNoiseSuppressor::new();
        let mut seed = 31u32;
        let (mut before, mut after) = (0., 0.);
        let mut encoder = Encoder::new(RATE, Channels::Mono, Application::Voip).unwrap();
        let mut decoder = magnum_opus::Decoder::new(RATE, Channels::Mono).unwrap();
        let mut decoded = [0.; N];
        let mut peak = 0f32;
        for frame in 0..200 {
            let input = std::array::from_fn(|_| {
                seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
                (seed as i32 as f32 / i32::MAX as f32) * 0.04
            });
            let out = ns.process(&input, true);
            assert!(out.iter().all(|x| x.abs() <= 1.));
            peak = out.iter().fold(peak, |a, x| a.max(x.abs()));
            if frame > 100 {
                before += input.iter().map(|x| x * x).sum::<f32>();
                after += out.iter().map(|x| x * x).sum::<f32>();
            }
            let packet = encoder.encode_vec_float(&out, 1275).unwrap();
            assert_eq!(
                decoder.decode_float(&packet, &mut decoded, false).unwrap(),
                N
            );
        }
        eprintln!("Noise power ratio: {}", after / before);
        assert!(peak > 0.001 && after > 0. && after < before * 0.5);
        // A louder voiced onset must reopen the soft gate immediately.
        let tone = std::array::from_fn(|i| (i as f32 * 0.05236).sin() * 0.25);
        ns.process(&tone, true);
        assert!(ns.gain > 0.8);
        let raw = [0.125; N];
        assert_eq!(ns.process(&raw, false)[N - 1], raw[N - 1]);
        assert_eq!(ns.process(&raw, false), raw);
    }
}
