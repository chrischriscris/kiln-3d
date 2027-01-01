// Pictures that are videos: finds the frame of a moment and puts it with the scene's textures. Going on from one to the next is fast;
// going back starts again from there.
#import <Accelerate/Accelerate.h>
#import <AVFoundation/AVFoundation.h>
#include <stdint.h>
#include <string.h>

int32_t kiln_gpu_upload_texels(uint64_t first, const void *d, size_t n);

// Two frames of a film may ask for the same frame of a clip, give or take what is lost by rounding.
#define SLACK 0.002

@interface Clip : NSObject
@end
@implementation Clip {
@public
    NSString *path;
    AVAssetReader *reader;
    AVAssetReaderTrackOutput *out;
    CMSampleBufferRef next;
    double next_at, shown;
    int turns;
    bool see_through;
    uint8_t *spare, *pixels;
}
- (void)stop {
    if (next) CFRelease(next);
    next = NULL;
    [reader cancelReading];
    reader = nil;
    out = nil;
}
- (void)dealloc { [self stop]; free(spare); free(pixels); }
- (void)advance {
    if (next) CFRelease(next);
    // Some samples only say something about the others.
    do next = [out copyNextSampleBuffer]; while (next && !CMSampleBufferGetImageBuffer(next) && (CFRelease(next), true));
    next_at = next ? CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(next)) : INFINITY;
}
- (NSString *)startAt:(double)moment {
    [self stop];
    shown = -1;
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    __block AVAssetTrack *track = nil;
    dispatch_semaphore_t read = dispatch_semaphore_create(0);
    [a loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *t, NSError *_) {
        track = t.firstObject;
        dispatch_semaphore_signal(read);
    }];
    dispatch_semaphore_wait(read, DISPATCH_TIME_FOREVER);
    NSError *e = nil;
    reader = track ? [AVAssetReader assetReaderWithAsset:a error:&e] : nil;
    if (!reader) return e.localizedDescription ?: @"has no video that this Mac can read";
    CGAffineTransform m = track.preferredTransform;
    turns = fabs(m.b) < 0.5 ? (m.a < 0 ? 2 : 0) : m.b > 0 ? 3 : 1;    // to the left, as vImage counts
    see_through = false;
    for (id f in track.formatDescriptions) if ([(__bridge id)CMFormatDescriptionGetExtension((__bridge CMFormatDescriptionRef)f, kCMFormatDescriptionExtension_ContainsAlphaChannel) boolValue]) see_through = true;
    out = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)}];
    out.alwaysCopiesSampleData = NO;
    if (![reader canAddOutput:out]) return @"is in a format that this Mac can't read";
    [reader addOutput:out];
    // The frame of a moment starts before it.
    if (moment > 0.5) reader.timeRange = CMTimeRangeMake(CMTimeMakeWithSeconds(moment - 0.5, 90000), kCMTimePositiveInfinity);
    if (![reader startReading]) return reader.error.localizedDescription ?: @"can't be read";
    [self advance];
    return nil;
}
@end

static NSMutableDictionary<NSNumber *, Clip *> *clips;

static int32_t fail(uint8_t *err, size_t cap, NSString *path, NSString *what) {
    const char *s = [NSString stringWithFormat:@"%@: %@", path.lastPathComponent, what].UTF8String;
    size_t n = strlen(s) < cap ? strlen(s) : cap;
    memcpy(err, s, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

int32_t kiln_gpu_play(const uint8_t *name, size_t name_len, double moment, uint64_t first, uint32_t w, uint32_t h, uint32_t anew, uint8_t *err, size_t cap) {
    @autoreleasepool {
        NSString *path = [[NSString alloc] initWithBytes:name length:name_len encoding:NSUTF8StringEncoding];
        if (!clips) clips = [NSMutableDictionary new];
        Clip *c = clips[@(first)];
        if (!c || anew || ![c->path isEqualToString:path]) {
            clips[@(first)] = c = [Clip new];
            c->path = path;
            c->shown = -1;
        }
        if (moment < 0) moment = 0;
        // Reading on is faster than starting again, up to some point.
        if (!c->reader || moment + SLACK < c->shown || (c->next && moment > c->next_at + 2)) {
            NSString *bad = [c startAt:moment];
            if (bad) return fail(err, cap, path, bad);
            // It may already be over by then, and stays at its last picture.
            for (double back = 1; !c->next && moment - back > -60; back *= 4) if ((bad = [c startAt:moment - back])) return fail(err, cap, path, bad);
        }
        CVImageBufferRef now = NULL;
        while (c->next && (c->next_at <= moment + SLACK || (c->shown < 0 && !now))) {
            if (now) CFRelease(now);
            now = (CVImageBufferRef)CFRetain(CMSampleBufferGetImageBuffer(c->next));
            c->shown = c->next_at < 0 ? 0 : c->next_at;
            [c advance];
        }
        if (!now) return c->shown < 0 ? fail(err, cap, path, c->reader.error.localizedDescription ?: @"has no pictures in it") : 0;
        size_t len = (size_t)w * h * 4;
        bool aside = c->turns & 1;
        if (!c->pixels) c->pixels = malloc(len);
        if (!c->spare) c->spare = malloc(len);
        if (!c->pixels || !c->spare) { CFRelease(now); return fail(err, cap, path, @"doesn't fit in memory"); }
        CVPixelBufferLockBaseAddress(now, kCVPixelBufferLock_ReadOnly);
        vImage_Buffer in = {CVPixelBufferGetBaseAddress(now), CVPixelBufferGetHeight(now), CVPixelBufferGetWidth(now), CVPixelBufferGetBytesPerRow(now)};
        vImage_Buffer level = {c->spare, aside ? w : h, aside ? h : w, (size_t)(aside ? h : w) * 4}, to = {c->pixels, h, w, (size_t)w * 4};
        const uint8_t order[4] = {2, 1, 0, 3};
        const Pixel_8888 none = {0, 0, 0, 0};
        if (in.width != level.width || in.height != level.height) { vImageScale_ARGB8888(&in, &level, NULL, kvImageNoFlags); in = level; }
        if (c->turns) { vImageRotate90_ARGB8888(&in, &to, (uint8_t)c->turns, none, kvImageNoFlags); in = to; }
        vImagePermuteChannels_ARGB8888(&in, &to, order, kvImageNoFlags);
        if (c->see_through) vImageUnpremultiplyData_RGBA8888(&to, &to, kvImageNoFlags);
        else vImageOverwriteChannelsWithScalar_ARGB8888(255, &to, &to, 1, kvImageNoFlags);
        CVPixelBufferUnlockBaseAddress(now, kCVPixelBufferLock_ReadOnly);
        CFRelease(now);
        return kiln_gpu_upload_texels(first, c->pixels, len) ? fail(err, cap, path, @"doesn't fit in GPU memory") : 0;
    }
}
