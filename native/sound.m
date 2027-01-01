// Sound on a Mac: reads any file the system can, and plays what was mixed. Mixing itself is done in Blood.
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <QuartzCore/QuartzCore.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { RATE = 48000 };
// What was read last, for the thread that did.
static _Thread_local float *heard;
static _Thread_local size_t many;

static int64_t fail(uint8_t *err, size_t cap, const char *s) {
    size_t n = strlen(s) < cap ? strlen(s) : cap;
    memcpy(err, s, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

// How much of each of its channels goes to the left and to the right, as `ffmpeg` has it on Linux. Speech is mostly in the middle one.
static float (*shares(ExtAudioFileRef f, UInt32 c))[2] {
    float (*to)[2] = calloc(c, sizeof *to);
    UInt32 size = 0;
    AudioChannelLayout *l = NULL, *all = NULL;
    if (!ExtAudioFileGetPropertyInfo(f, kExtAudioFileProperty_FileChannelLayout, &size, NULL) && size && (l = calloc(1, size)) && !ExtAudioFileGetProperty(f, kExtAudioFileProperty_FileChannelLayout, &size, l)) {
        all = l;
        bool bits = l->mChannelLayoutTag == kAudioChannelLayoutTag_UseChannelBitmap;
        AudioFormatPropertyID kind = bits ? kAudioFormatProperty_ChannelLayoutForBitmap : kAudioFormatProperty_ChannelLayoutForTag;
        const void *what = bits ? (void *)&l->mChannelBitmap : (void *)&l->mChannelLayoutTag;
        if (l->mChannelLayoutTag != kAudioChannelLayoutTag_UseChannelDescriptions && (AudioFormatGetPropertyInfo(kind, 4, what, &size) || !(all = calloc(1, size)) || AudioFormatGetProperty(kind, 4, what, &size, all))) {
            if (all != l) free(all);
            all = NULL;
        }
    }
    for (UInt32 i = 0; i < c; i++) {
        AudioChannelLabel is = all && i < all->mNumberChannelDescriptions ? all->mChannelDescriptions[i].mChannelLabel : i < 2 ? i + 1 : kAudioChannelLabel_Unknown;
        const float half = 0.70710678f;
        if (is == kAudioChannelLabel_Left) to[i][0] = 1;
        else if (is == kAudioChannelLabel_Right) to[i][1] = 1;
        else if (is == kAudioChannelLabel_Center) to[i][0] = to[i][1] = half;
        else if (is == kAudioChannelLabel_LeftSurround || is == kAudioChannelLabel_LeftSurroundDirect || is == kAudioChannelLabel_RearSurroundLeft || is == kAudioChannelLabel_LeftCenter) to[i][0] = half;
        else if (is == kAudioChannelLabel_RightSurround || is == kAudioChannelLabel_RightSurroundDirect || is == kAudioChannelLabel_RearSurroundRight || is == kAudioChannelLabel_RightCenter) to[i][1] = half;
        else if (is == kAudioChannelLabel_CenterSurround) to[i][0] = to[i][1] = 0.5f;
    }
    if (all != l) free(all);
    free(l);
    return to;
}

// Reads `most` seconds at most, from `from` on, as 48 kHz with two channels. Gives how many moments there are; `kiln_sound_take` has them.
int64_t kiln_sound_open(const uint8_t *path, size_t path_len, double from, double most, uint8_t *err, size_t cap) {
    @autoreleasepool {
        free(heard);
        heard = NULL, many = 0;
        NSString *p = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        ExtAudioFileRef f = NULL;
        if (!p || ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:p], &f)) return fail(err, cap, "isn't a sound that can be read");
        AudioStreamBasicDescription in;
        UInt32 size = sizeof in;
        if (ExtAudioFileGetProperty(f, kExtAudioFileProperty_FileDataFormat, &size, &in) || !in.mChannelsPerFrame || in.mSampleRate <= 0) {
            ExtAudioFileDispose(f);
            return fail(err, cap, "isn't a sound that can be read");
        }
        UInt32 c = in.mChannelsPerFrame;
        AudioStreamBasicDescription out = {.mSampleRate = RATE, .mFormatID = kAudioFormatLinearPCM, .mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            .mBytesPerPacket = 4 * c, .mFramesPerPacket = 1, .mBytesPerFrame = 4 * c, .mChannelsPerFrame = c, .mBitsPerChannel = 32};
        if (ExtAudioFileSetProperty(f, kExtAudioFileProperty_ClientDataFormat, sizeof out, &out) || (from > 0 && ExtAudioFileSeek(f, (SInt64)llround(from * in.mSampleRate)))) {
            ExtAudioFileDispose(f);
            return fail(err, cap, "can't be read from there on");
        }
        float (*to)[2] = c > 2 ? shares(f, c) : NULL;
        size_t want = (size_t)llround(fmax(most, 0) * RATE), room = 0;
        float *block = malloc(65536 * 4 * c);
        while (many < want) {
            AudioBufferList l = {.mNumberBuffers = 1, .mBuffers = {{.mNumberChannels = c, .mDataByteSize = 65536 * 4 * c, .mData = block}}};
            UInt32 n = 65536;
            OSStatus s = ExtAudioFileRead(f, &n, &l);
            if (s || !n) break;
            if (n > want - many) n = (UInt32)(want - many);
            if (many + n > room) {
                room = (many + n) * 2;
                float *more = realloc(heard, room * 8);
                if (!more) { free(block), free(to), ExtAudioFileDispose(f); return fail(err, cap, "is too long for the memory there is"); }
                heard = more;
            }
            if (!to) for (UInt32 i = 0; i < n; i++) heard[(many + i) * 2] = block[i * c], heard[(many + i) * 2 + 1] = block[i * c + c - 1];
            else for (UInt32 i = 0; i < n; i++) for (int side = 0; side < 2; side++) {
                float v = 0;
                for (UInt32 k = 0; k < c; k++) v += block[i * c + k] * to[k][side];
                heard[(many + i) * 2 + side] = v;
            }
            many += n;
        }
        free(block), free(to);
        ExtAudioFileDispose(f);
        return (int64_t)many;
    }
}

void kiln_sound_take(float *out, size_t n) {
    if (heard) memcpy(out, heard, (n < many * 2 ? n : many * 2) * sizeof *out);
    free(heard);
    heard = NULL, many = 0;
}

// ---- Playing.

static AVAudioPlayer *player;

// Plays what is there over and over, from moment `first` on. Nothing at all makes it quiet.
void kiln_window_sound(const float *pcm, size_t n, uint64_t first) {
    @autoreleasepool {
        double asked = CACurrentMediaTime();
        [player stop];
        player = nil;
        if (n < 2) return;
        uint32_t bytes = (uint32_t)(n * 4);
        struct __attribute__((packed)) { char a[4]; uint32_t all; char b[8]; uint32_t sixteen; uint16_t kind, channels; uint32_t rate, second; uint16_t block, bits; char d[4]; uint32_t size; } h =
            {"RIFF", bytes + 36, "WAVEfmt ", 16, 3, 2, RATE, RATE * 8, 8, 32, "data", bytes};
        memcpy(h.a, "RIFF", 4), memcpy(h.b, "WAVEfmt ", 8), memcpy(h.d, "data", 4);
        NSMutableData *d = [NSMutableData dataWithCapacity:sizeof h + bytes];
        [d appendBytes:&h length:sizeof h];
        [d appendBytes:pcm length:bytes];
        player = [[AVAudioPlayer alloc] initWithData:d fileTypeHint:AVFileTypeWAVE error:NULL];
        player.numberOfLoops = -1;
        // Tests look at pictures, and nobody wants to hear them.
        if (getenv("KILN_QUIET")) player.volume = 0;
        [player prepareToPlay];
        // Getting ready takes a while the first time, so where to begin is only known now, a moment before it does.
        const double SOON = 0.03;
        player.currentTime = fmod((double)first / RATE + CACurrentMediaTime() - asked + SOON, n / 2 / (double)RATE);
        [player playAtTime:player.deviceCurrentTime + SOON];
    }
}
