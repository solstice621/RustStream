#import "live_audio.m"
#include <assert.h>
static int count;
static void check(void *p, const float *l, const float *r, size_t n) {
  assert(p == &count && n == 480);
  for (int i=0; i<480; ++i) {
    assert(l[r ? i : i*2] == .25f);
    assert((r ? r[i] : l[i*2+1]) == -.5f);
  }
  count++;
}
static void checkStereo(BOOL split) {
  RustStreamAudio *audio = [RustStreamAudio new];
  audio.context = &count;
  audio.sink = check;
  AudioStreamBasicDescription d = {0};
  d.mSampleRate = 48000;
  d.mFormatID = kAudioFormatLinearPCM;
  d.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | (split ? kAudioFormatFlagIsNonInterleaved : 0);
  d.mFramesPerPacket = 1;
  d.mChannelsPerFrame = 2;
  d.mBitsPerChannel = 32;
  d.mBytesPerPacket = d.mBytesPerFrame = split ? 4 : 8;
  CMAudioFormatDescriptionRef fmt = NULL;
  assert(CMAudioFormatDescriptionCreate(NULL, &d, 0, NULL, 0, NULL, NULL, &fmt) == 0);
  CMSampleBufferRef sample = NULL;
  CMSampleTimingInfo timing = { CMTimeMake(1,48000), kCMTimeZero, kCMTimeInvalid };
  float data[960];
  for (int i=0;i<480;i++) {
    data[split ? i : 2*i] = .25f;
    data[split ? i+480 : 2*i+1] = -.5f;
  }
  CMBlockBufferRef source = NULL;
  assert(CMBlockBufferCreateWithMemoryBlock(NULL,data,sizeof(data),kCFAllocatorNull,NULL,0,sizeof(data),0,&source)==0);
  assert(CMSampleBufferCreate(NULL, source, true, NULL, NULL, fmt, 480, 1, &timing, split ? 0 : 1, split ? NULL : &(size_t){8}, &sample) == 0);
  CFRelease(source);
  int before = count;
  [audio stream:(SCStream *)audio didOutputSampleBuffer:sample ofType:SCStreamOutputTypeAudio];
  assert(count == before+1);
  invalidateAudio(audio);
  [audio stream:(SCStream *)audio didOutputSampleBuffer:sample ofType:SCStreamOutputTypeAudio];
  assert(count == before+1);
  CFRelease(sample);
  CFRelease(fmt);
}
int main(void) {
  @autoreleasepool {
    checkStereo(NO);
    checkStereo(YES);
    puts("Stereo interleaved, planar and callbacks after invalidation verified.");
  }
}
