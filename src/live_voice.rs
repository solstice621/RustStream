//! Per-connection voice. The shared desktop audio service never sees these samples.
use crate::client::{start_audio_thread, MediaData, MediaSender};
use base::{
    config::keys,
    message_proto::{AudioFormat, AudioFrame, Message},
};
use hbb_common::{log, tokio::sync::mpsc};
use std::{
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc,
    },
    time::{Duration, Instant},
};

#[cfg(all(feature = "flutter", any(windows, target_os = "macos")))]
mod capture;
#[cfg(all(feature = "flutter", any(windows, target_os = "macos")))]
pub(crate) mod echo;

pub(crate) const CAPABILITY: &str = "ruststream_voice_v1";
// Opus code 3 with a frame count of zero cannot start a valid system audio packet.
// Only send this extension after the host has advertised support in PeerInfo.
const TAG: &[u8] = b"\x03\x00RSV1";
pub(crate) const HELLO: u8 = 1;
const READY: u8 = 2;
const BLOCKED: u8 = 3;
const VOICE: u8 = 4;
const RATE: u32 = 48_000;

pub(crate) fn enabled() -> bool {
    crate::live_mode::enabled()
        && crate::get_builtin_option(keys::OPTION_HIDE_TOOLBAR_VOICE_CALL) != "Y"
}

pub(crate) fn packet(kind: u8, payload: &[u8]) -> Message {
    let mut msg = Message::new();
    msg.set_audio_frame(AudioFrame {
        data: [TAG, &[kind], payload].concat().into(),
        ..Default::default()
    });
    msg
}

pub(crate) fn parse(frame: &AudioFrame) -> Option<(u8, &[u8])> {
    let (&kind, data) = frame.data.strip_prefix(TAG)?.split_first()?;
    Some((kind, data))
}

#[derive(Default)]
pub(crate) struct LiveVoice {
    linked: bool,
    available: bool,
    input: Option<mpsc::Receiver<(Instant, Vec<u8>)>>,
    noise: Arc<AtomicBool>,
    echo: Arc<AtomicBool>,
    player: Option<MediaSender>,
    status: &'static str,
}

impl LiveVoice {
    pub fn linked(&self) -> bool {
        self.linked
    }
    pub fn status(&self) -> &'static str {
        self.status
    }

    pub fn offer(&mut self, additions: &str) -> Option<Message> {
        if !self.linked
            && enabled()
            && serde_json::from_str::<serde_json::Value>(additions)
                .is_ok_and(|obj| obj[CAPABILITY] == true)
        {
            self.linked = true;
            self.status = "connecting";
            return Some(packet(HELLO, &[]));
        }
        None
    }

    pub fn accept(&mut self, allowed: bool) -> Message {
        self.linked = true;
        self.set_available(allowed);
        packet(if allowed { READY } else { BLOCKED }, &[])
    }

    pub fn permission_changed(&self, allowed: bool) -> bool {
        self.linked && self.available != allowed
    }

    fn set_available(&mut self, allowed: bool) {
        if self.available != allowed || self.status.is_empty() || self.status == "connecting" {
            self.available = allowed;
            self.input = None;
            self.player = None;
            self.status = if allowed { "muted" } else { "blocked" };
        }
    }

    pub fn receive(&mut self, kind: u8, data: &[u8], viewer: bool) {
        if !self.linked {
            return;
        }
        match kind {
            READY | BLOCKED if viewer && data.is_empty() => self.set_available(kind == READY),
            VOICE if self.available && (1..=1275).contains(&data.len()) => {
                let player = self.player.get_or_insert_with(|| {
                    let tx = start_audio_thread();
                    if tx
                        .send(MediaData::AudioFormat(AudioFormat {
                            sample_rate: RATE,
                            channels: 1,
                            ..Default::default()
                        }))
                        .is_err()
                    {
                        log::trace!("Voice output closed before format");
                    }
                    tx
                });
                if player
                    .send(MediaData::AudioFrame(Box::new(AudioFrame {
                        data: data.to_vec().into(),
                        ..Default::default()
                    })))
                    .is_err()
                {
                    log::trace!("Voice output closed");
                    self.player = None;
                }
            }
            _ => {}
        }
    }

    // Commands only arrive from the local UI. Dropping the receiver discards
    // queued packets and makes a late startup or callback harmless on re-open.
    pub fn command(&mut self, action: &str) {
        if !self.available {
            return;
        }
        match action {
            "mute" => {
                self.input = None;
                self.status = "muted";
            }
            "echo-on" | "echo-off" => self.echo.store(action == "echo-on", Ordering::Relaxed),
            "noise-on" | "noise-off" => self.noise.store(action == "noise-on", Ordering::Relaxed),
            #[cfg(all(feature = "flutter", any(windows, target_os = "macos")))]
            "open" | "open-raw" | "open-no-aec" | "open-raw-no-aec" if self.input.is_none() => {
                self.noise = Arc::new(AtomicBool::new(!action.starts_with("open-raw")));
                self.echo = Arc::new(AtomicBool::new(!action.ends_with("-no-aec")));
                let echo = self.echo.clone();
                let (tx, rx) = mpsc::channel(6);
                self.input = Some(rx);
                self.status = "starting";
                let noise = self.noise.clone();
                if let Err(e) =
                    std::thread::Builder::new()
                        .name("live-mic".into())
                        .spawn(move || {
                            if let Err(e) = capture::run(tx, noise, echo) {
                                log::warn!("Microphone stopped: {e}");
                            }
                        })
                {
                    log::warn!("Cannot start microphone: {e}");
                    self.input = None;
                    self.status = "error";
                }
            }
            _ => {}
        }
    }

    pub async fn next(&mut self) -> Option<Message> {
        let Some(rx) = &mut self.input else {
            return std::future::pending().await;
        };
        while let Some((when, data)) = rx.recv().await {
            if when.elapsed() <= Duration::from_millis(150) {
                self.status = "open";
                return Some(packet(VOICE, &data));
            }
        }
        self.input = None;
        self.status = "error";
        None
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_voice_is_local_only_and_revocation_discards_audio() {
        let mut mic = LiveVoice::default();
        mic.command("open");
        mic.receive(READY, &[], true);
        assert!(mic.input.is_none());
        assert_eq!(mic.status(), "");
        mic.accept(false);
        mic.receive(READY, &[], false);
        mic.command("open");
        assert_eq!(mic.status(), "blocked");
        mic.accept(true);
        assert_eq!(mic.status(), "muted");
        for _ in 0..10 {
            let (tx, rx) = mpsc::channel(2);
            mic.input = Some(rx);
            tx.try_send((Instant::now(), vec![1])).unwrap();
            mic.command("echo-on");
            mic.command("noise-off");
            assert!(mic.echo.load(Ordering::Relaxed));
            mic.command("echo-off");
            assert!(!mic.echo.load(Ordering::Relaxed));
            assert!(!mic.noise.load(Ordering::Relaxed));
            mic.command("noise-on");
            assert!(mic.noise.load(Ordering::Relaxed));
            mic.command("mute");
            assert!(mic.linked() && tx.is_closed());
        }
        let (tx, rx) = mpsc::channel(2);
        mic.input = Some(rx);
        mic.accept(false);
        mic.accept(true);
        assert!(tx.is_closed());
        assert_eq!(mic.status(), "muted");
    }

    #[test]
    fn live_voice_negotiates_separately_from_system_opus() {
        let mut viewer = LiveVoice {
            linked: true,
            ..Default::default()
        };
        let mut host = LiveVoice::default();
        for allowed in [true, false, true] {
            let reply = host.accept(allowed);
            let (kind, data) = parse(reply.audio_frame()).unwrap();
            viewer.receive(kind, data, true);
            assert_eq!(viewer.status(), host.status());
            assert!(viewer.input.is_none());
        }
        let mut frame = AudioFrame::new();
        frame.data = vec![0x03, 0x01, 1, 2].into();
        assert!(parse(&frame).is_none());
        let voice = packet(VOICE, &[42, 12]);
        assert_eq!(parse(voice.audio_frame()), Some((VOICE, &[42, 12][..])));
    }
}
