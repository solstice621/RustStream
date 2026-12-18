use super::{
    audio_capture::CaptureFrameBuffer, audio_capture_error::CaptureErrorHandler,
    audio_capture_queue::CapturePcmSender,
};
use hbb_common::{anyhow::bail, ResultType};
use std::{ffi::c_void, ptr::NonNull, slice};

struct Sink {
    frame: CaptureFrameBuffer,
    sender: CapturePcmSender,
    errors: CaptureErrorHandler,
}

pub(super) struct Stream {
    handle: NonNull<c_void>,
    _sink: Box<Sink>,
}

extern "C" {
    fn ruststream_audio_start(
        context: *mut c_void,
        callback: unsafe extern "C" fn(*mut c_void, *const f32, *const f32, usize),
    ) -> *mut c_void;
    fn ruststream_audio_stop(handle: *mut c_void);
}

impl Stream {
    pub(super) fn start(sender: CapturePcmSender, errors: CaptureErrorHandler) -> ResultType<Self> {
        let mut sink = Box::new(Sink {
            frame: CaptureFrameBuffer::new(960)?,
            sender,
            errors,
        });
        // live_audio.m serializes all callbacks and invalidates the pointer under
        // the same lock before stop (or failed start) returns.
        let handle = unsafe { ruststream_audio_start((&mut *sink as *mut Sink).cast(), receive) };
        let Some(handle) = NonNull::new(handle) else {
            bail!("Unable to start isolated ScreenCaptureKit system audio");
        };
        Ok(Self {
            handle,
            _sink: sink,
        })
    }
}

impl Drop for Stream {
    fn drop(&mut self) {
        unsafe {
            ruststream_audio_stop(self.handle.as_ptr());
        }
    }
}

unsafe extern "C" fn receive(
    context: *mut c_void,
    left: *const f32,
    right: *const f32,
    frames: usize,
) {
    // The native side checks the buffer sizes and retains the PCM block
    // for this callback. A null right pointer denotes interleaved stereo.
    let sink = &mut *context.cast::<Sink>();
    if left.is_null() {
        sink.errors.handle(cpal::StreamError::DeviceNotAvailable);
    } else if right.is_null() {
        let data = slice::from_raw_parts(left, frames * 2);
        sink.frame
            .process(data.iter().copied(), |packet| sink.sender.submit(packet));
    } else {
        let l = slice::from_raw_parts(left, frames);
        let r = slice::from_raw_parts(right, frames);
        let samples = l.iter().zip(r).flat_map(|(&a, &b)| [a, b]);
        sink.frame
            .process(samples, |packet| sink.sender.submit(packet));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn live_system_audio_accepts_split_and_interleaved_stereo_callbacks() {
        let (sender, receiver) =
            super::super::audio_capture_queue::new_pcm_handoff(2, 960).unwrap();
        let mut sink = Sink {
            frame: CaptureFrameBuffer::new(960).unwrap(),
            sender,
            errors: Default::default(),
        };
        let context = (&mut sink as *mut Sink).cast();
        let left = [0.75; 240];
        let right = [-0.25; 240];
        let pair = [0.25; 480];
        unsafe {
            receive(context, left.as_ptr(), right.as_ptr(), 240);
        }
        assert!(receiver.is_empty());
        unsafe {
            receive(context, pair.as_ptr(), std::ptr::null(), 240);
        }
        assert!(!receiver.is_empty());
        assert!(receiver.take_loss().is_empty());
        assert!(!sink.errors.needs_restart());
    }
}
