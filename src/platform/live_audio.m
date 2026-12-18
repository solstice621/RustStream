#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreMedia/CoreMedia.h>

// The CPAL ScreenCaptureKit backend includes the caller's playback. A viewer
// would hear their own voice in the host's system track, even with headphones.
typedef void (*AudioSink)(void *, const float *, const float *, size_t);

API_AVAILABLE(macos(13.0))
@interface RustStreamAudio : NSObject <SCStreamOutput, SCStreamDelegate>
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic) void *context;
@property(nonatomic) AudioSink sink;
@end

@implementation RustStreamAudio
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    // Match the existing recovery policy. A user stop must not resume capture.
    if (error.code == -3821) {
        @synchronized (self) {
            if (_context) _sink(_context, NULL, NULL, 0);
        }
    }
}

- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (type != SCStreamOutputTypeAudio || !CMSampleBufferDataIsReady(sample)) return;
    CMAudioFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    if (!format) return;
    const AudioStreamBasicDescription *desc = CMAudioFormatDescriptionGetStreamBasicDescription(format);
    if (!desc || desc->mFormatID != kAudioFormatLinearPCM || !(desc->mFormatFlags & kAudioFormatFlagIsFloat)
        || desc->mBitsPerChannel != 32 || desc->mChannelsPerFrame != 2 || desc->mSampleRate != 48000) return;

    struct { AudioBufferList list; AudioBuffer second; } storage;
    // CoreMedia can reject oversized lists for interleaved stereo.
    size_t bytes = (desc->mFormatFlags & kAudioFormatFlagIsNonInterleaved)
        ? sizeof(storage) : sizeof(AudioBufferList);
    CMBlockBufferRef block = NULL;
    OSStatus status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
        sample, NULL, &storage.list, bytes, NULL, NULL,
        kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, &block);
    if (status != noErr) return;
    if (storage.list.mNumberBuffers == 0) {
        if (block) CFRelease(block);
        return;
    }
    const AudioBuffer left = storage.list.mBuffers[0];
    const size_t frames = CMSampleBufferGetNumSamples(sample);
    @synchronized (self) {
        if (_context && frames && frames <= UINT32_MAX / 8 && left.mData) {
            if (storage.list.mNumberBuffers == 2 && left.mDataByteSize >= frames * 4 &&
                storage.second.mData && storage.second.mDataByteSize >= frames * 4) {
                _sink(_context, left.mData, storage.second.mData, frames);
            } else if (storage.list.mNumberBuffers == 1 && left.mDataByteSize >= frames * 8) {
                _sink(_context, left.mData, NULL, frames);
            }
        }
    }
    if (block) CFRelease(block);
}
@end

static void invalidateAudio(RustStreamAudio *audio) API_AVAILABLE(macos(13.0));
static void invalidateAudio(RustStreamAudio *audio) {
    SCStream *stream;
    @synchronized (audio) {
        audio.context = NULL;
        stream = audio.stream;
        audio.stream = nil;
    }
    [stream stopCaptureWithCompletionHandler:nil];
}

void *ruststream_audio_start(void *context, AudioSink sink) {
    if (@available(macOS 13.0, *)) {
        @autoreleasepool {
            RustStreamAudio *audio = [RustStreamAudio new];
            audio.context = context;
            audio.sink = sink;
            dispatch_semaphore_t ready = dispatch_semaphore_create(0);
            __block BOOL started = NO;
            [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
                SCDisplay *display = content.displays.firstObject;
                if (error || !display) {
                    dispatch_semaphore_signal(ready);
                    return;
                }
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
                SCStreamConfiguration *cfg = [SCStreamConfiguration new];
                cfg.capturesAudio = YES;
                cfg.excludesCurrentProcessAudio = YES;
                cfg.sampleRate = 48000;
                cfg.channelCount = 2;
                SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:cfg delegate:audio];
                dispatch_queue_t queue = dispatch_queue_create("ruststream.system-audio", DISPATCH_QUEUE_SERIAL);
                @synchronized (audio) {
                    if (!audio.context) return;
                    if (![stream addStreamOutput:audio type:SCStreamOutputTypeAudio sampleHandlerQueue:queue error:nil]) {
                        dispatch_semaphore_signal(ready);
                        return;
                    }
                    audio.stream = stream;
                    [stream startCaptureWithCompletionHandler:^(NSError *err) {
                        started = err == nil;
                        dispatch_semaphore_signal(ready);
                    }];
                }
            }];
            if (dispatch_semaphore_wait(ready, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)) || !started) {
                invalidateAudio(audio);
                return NULL;
            }
            return (__bridge_retained void *)audio;
        }
    }
    return NULL;
}

void ruststream_audio_stop(void *handle) {
    if (@available(macOS 13.0, *)) {
        @autoreleasepool {
            invalidateAudio((__bridge_transfer RustStreamAudio *)handle);
        }
    }
}
