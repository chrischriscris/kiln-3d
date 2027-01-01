// Writes H.264 .mp4 files with Apple's hardware encoder. It needs no window or screen.
#import <AVFoundation/AVFoundation.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static AVAssetWriter *writer;
static AVAssetWriterInput *input;
static AVAssetWriterInputPixelBufferAdaptor *adaptor;
// What frames are handed over in. It is ours and stays from one file to the next: the one that each file would bring once went away while a frame was
// being taken from it.
static CVPixelBufferPoolRef pool;
static uint32_t pool_wide, pool_tall;
static NSURL *target, *part;
static double rate;
static double more = 1;        // than the usual number of bits: the encoder is sparing at the start of a file, and films in short pieces would be worse for it
static const double PIECES = 1.75;
static int64_t count;
// Frames go to the encoder on a thread of their own, a few at a time, while the next one is made.
static dispatch_queue_t feeder;
static dispatch_semaphore_t room, lent;
enum { LENT = 6 };             // a new file takes the feeder as long as several frames, and those that are the GPU's own cost nothing to keep
static uint8_t *waiting[2];    // new memory for each would cost more than the copy
static size_t waiting_len;
static uint64_t copied;
static bool going;             // whether a film is open, as those who ask for it see it
static _Atomic bool stopped;
static NSString *broken;    // only the feeder touches it, or others once that is done

static int32_t fail(uint8_t *err, size_t cap, NSString *what) {
    const char *s = what.UTF8String ?: "the video encoder stopped";
    size_t n = strlen(s) < cap ? strlen(s) : cap;
    memcpy(err, s, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

// Gives what went wrong, if anything did.
static NSString *start(NSURL *to, uint32_t w, uint32_t h, double fps) {
    @autoreleasepool {
        [NSFileManager.defaultManager removeItemAtURL:to error:nil];
        NSError *e = nil;
        writer = [AVAssetWriter assetWriterWithURL:to fileType:AVFileTypeMPEG4 error:&e];
        if (!writer) return e.localizedDescription ?: @"couldn't start the video";
        writer.shouldOptimizeForNetworkUse = YES;
        NSDictionary *colour = @{AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                 AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                                 AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2};
        input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
            AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h), AVVideoColorPropertiesKey: colour,
            AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(MAX(w * (double)h * fps * 0.25, 1e6) * more),
                                               AVVideoExpectedSourceFrameRateKey: @(fps), AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel}}];
        input.expectsMediaDataInRealTime = NO;
        adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:nil];
        if (!pool || pool_wide != w || pool_tall != h) {
            CVPixelBufferPoolRelease(pool);
            pool = NULL;
            NSDictionary *kind = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
                                   (id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
            if (CVPixelBufferPoolCreate(NULL, NULL, (__bridge CFDictionaryRef)kind, &pool) != kCVReturnSuccess) return @"out of memory for video frames";
            pool_wide = w; pool_tall = h;
        }
        if (![writer canAddInput:input]) return @"this Mac can't encode video of this size";
        [writer addInput:input];
        if (![writer startWriting]) return writer.error.localizedDescription ?: @"couldn't start the video";
        [writer startSessionAtSourceTime:kCMTimeZero];
        return nil;
    }
}

// Starting takes as long as several frames, so that happens beside the first of them. What goes wrong with it shows at one of those.
static int32_t open_with(double bits, const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, double fps, uint8_t *err, size_t cap) {
    @autoreleasepool {
        NSString *p = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        if (!p) return fail(err, cap, @"that isn't a name for a file");
        // Written under another name first, so a render that fails leaves the old video alone.
        target = [NSURL fileURLWithPath:p];
        part = [NSURL fileURLWithPath:[p stringByAppendingString:@".part"]];
        rate = fps;
        more = bits;
        count = 0;
        broken = nil;
        stopped = false;
        if (!feeder) feeder = dispatch_queue_create("kiln.movie", DISPATCH_QUEUE_SERIAL);
        room = dispatch_semaphore_create(2);
        lent = dispatch_semaphore_create(LENT);
        copied = 0;
        going = true;
        for (int i = 0; i < 2; i++) { free(waiting[i]); waiting[i] = NULL; }
        waiting_len = (size_t)w * h * 4;
        NSURL *to = part;
        dispatch_async(feeder, ^{
            broken = start(to, w, h, fps);
            if (broken) stopped = true;
        });
        return 0;
    }
}

int32_t kiln_movie_open(const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, double fps, uint8_t *err, size_t cap) { return open_with(1, path, path_len, w, h, fps, err, cap); }

// Gives what went wrong, if anything did.
static NSString *feed(const uint8_t *rgba, size_t len, int64_t at) {
    @autoreleasepool {
        while (!input.readyForMoreMediaData) {
            if (writer.status != AVAssetWriterStatusWriting) return writer.error.localizedDescription ?: @"the video encoder stopped";
            [NSThread sleepForTimeInterval:0.001];
        }
        CVPixelBufferRef b = NULL;
        if (CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &b) != kCVReturnSuccess) return @"out of memory for video frames";
        CVPixelBufferLockBaseAddress(b, 0);
        uint8_t *out = CVPixelBufferGetBaseAddress(b);
        size_t w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), stride = CVPixelBufferGetBytesPerRow(b);
        for (size_t y = 0; y < h && (y + 1) * w * 4 <= len; y++) {
            const uint8_t *in = rgba + y * w * 4;
            for (size_t x = 0; x < w; x++) {
                uint8_t *p = out + y * stride + x * 4;
                p[0] = in[x * 4 + 2]; p[1] = in[x * 4 + 1]; p[2] = in[x * 4]; p[3] = 255;
            }
        }
        CVPixelBufferUnlockBaseAddress(b, 0);
        BOOL ok = [adaptor appendPixelBuffer:b withPresentationTime:CMTimeMake(llround(at * 90000.0 / rate), 90000)];
        CVPixelBufferRelease(b);
        return ok ? nil : writer.error.localizedDescription ?: @"the video encoder stopped";
    }
}

// `rgba` is width * height * 4 bytes, top row first. What goes wrong with it may only show at the next one, or at the end.
int32_t kiln_movie_frame(const uint8_t *rgba, size_t len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        dispatch_semaphore_wait(room, DISPATCH_TIME_FOREVER);
        __block NSString *bad = nil;
        if (len > waiting_len) len = waiting_len;
        uint8_t **slot = &waiting[copied++ % 2], *own = *slot ?: (*slot = malloc(waiting_len));
        if (!own) { dispatch_semaphore_signal(room); return fail(err, cap, @"out of memory for video frames"); }
        memcpy(own, rgba, len);
        int64_t at = count++;
        dispatch_semaphore_t r = room;
        dispatch_async(feeder, ^{
            if (!broken) broken = feed(own, len, at);
            if (broken) stopped = true;
            dispatch_semaphore_signal(r);
        });
        if (stopped) {
            dispatch_sync(feeder, ^{ bad = broken; });
            return fail(err, cap, bad);
        }
        return 0;
    }
}

// The same for a picture that is still in the GPU's memory, see `kiln_gpu_meet`. Nobody copies it on the way.
extern const uint8_t *kiln_gpu_lend(uint32_t k, size_t len);
extern void kiln_gpu_give_back(uint32_t k);
int32_t kiln_movie_frame_from(uint32_t k, uint8_t *err, size_t cap) {
    @autoreleasepool {
        size_t len = waiting_len;
        const uint8_t *own = kiln_gpu_lend(k, len);
        if (!own) return fail(err, cap, @"no such picture");
        dispatch_semaphore_wait(lent, DISPATCH_TIME_FOREVER);
        int64_t at = count++;
        dispatch_semaphore_t r = lent;
        dispatch_async(feeder, ^{
            if (!broken) broken = feed(own, len, at);
            if (broken) stopped = true;
            kiln_gpu_give_back(k);
            dispatch_semaphore_signal(r);
        });
        if (!stopped) return 0;
        __block NSString *bad = nil;
        dispatch_sync(feeder, ^{ bad = broken; });
        return fail(err, cap, bad);
    }
}

// Gives what went wrong, if anything did.
static NSString *finish(int64_t frames, NSURL *from, NSURL *to) {
    @autoreleasepool {
        NSString *bad = broken;
        if (bad) {
            // It may not even have started, and then neither finishing nor cancelling is allowed.
            if (writer.status == AVAssetWriterStatusWriting) [writer cancelWriting];
        } else {
            [input markAsFinished];
            [writer endSessionAtSourceTime:CMTimeMake(llround(frames * 90000.0 / rate), 90000)];
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
            dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
            if (writer.status != AVAssetWriterStatusCompleted) bad = writer.error.localizedDescription ?: @"the video encoder stopped";
            else if (rename(from.fileSystemRepresentation, to.fileSystemRepresentation) != 0) bad = @"couldn't save the video";
        }
        writer = nil; input = nil; adaptor = nil;
        return bad;
    }
}

// Goes on in another file without waiting until the last one is there, or in none if that has no name. What goes wrong shows at the next frame or in the end.
int32_t kiln_movie_turn(const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, double fps, uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (!room) return path_len ? open_with(PIECES, path, path_len, w, h, fps, err, cap) : 0;
        NSURL *from = part, *to = target;
        int64_t frames = count;
        if (going) dispatch_async(feeder, ^{
            NSString *bad = finish(frames, from, to);
            if (bad) { broken = bad; stopped = true; }
        });
        going = path_len > 0;
        if (!going) return 0;
        NSString *p = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        if (!p) return fail(err, cap, @"that isn't a name for a file");
        target = [NSURL fileURLWithPath:p];
        part = [NSURL fileURLWithPath:[p stringByAppendingString:@".part"]];
        count = 0;
        NSURL *next = part;
        dispatch_async(feeder, ^{
            if (!broken) broken = start(next, w, h, fps);
            if (broken) stopped = true;
        });
        return 0;
    }
}

int32_t kiln_movie_close(uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (!room) return 0;
        dispatch_sync(feeder, ^{});
        for (int i = 0; i < 2; i++) { free(waiting[i]); waiting[i] = NULL; }
        NSString *bad = going ? finish(count, part, target) : broken;
        going = false;
        room = nil;
        return bad ? fail(err, cap, bad) : 0;
    }
}

static AVAssetTrack *first_track(AVURLAsset *a, AVMediaType kind);

// By how much the first picture of a film is decoded before it shows. Pictures that go by later ones make that necessary, and films of up to three
// pictures have fewer of those.
static CMTime head_start(NSString *path) {
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    AVAssetTrack *track = first_track(a, AVMediaTypeVideo);
    AVAssetReader *r = track ? [AVAssetReader assetReaderWithAsset:a error:nil] : nil;
    if (!r) return kCMTimeZero;
    AVAssetReaderTrackOutput *from = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
    from.alwaysCopiesSampleData = NO;
    if (![r canAddOutput:from]) return kCMTimeZero;
    [r addOutput:from];
    if (![r startReading]) return kCMTimeZero;
    CMTime by = kCMTimeZero;
    for (CMSampleBufferRef b; (b = [from copyNextSampleBuffer]);) {
        bool there = CMSampleBufferGetNumSamples(b) > 0;
        CMTime shown = CMSampleBufferGetPresentationTimeStamp(b), decoded = CMSampleBufferGetDecodeTimeStamp(b);
        CFRelease(b);
        if (!there) continue;
        if (CMTIME_IS_VALID(decoded)) by = CMTimeSubtract(shown, decoded);
        break;
    }
    [r cancelReading];
    return by;
}

// Puts several films one after the other, as they are. `names` has one to a line.
int32_t kiln_movie_join(const uint8_t *names, size_t names_len, const uint8_t *path, size_t path_len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        NSArray<NSString *> *parts = [[[NSString alloc] initWithBytes:names length:names_len encoding:NSUTF8StringEncoding] componentsSeparatedByString:@"\n"];
        NSString *out = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        if (parts.count == 1) {
            NSError *e = nil;
            [NSFileManager.defaultManager removeItemAtPath:out error:nil];
            return [NSFileManager.defaultManager copyItemAtPath:parts[0] toPath:out error:&e] ? 0 : fail(err, cap, e.localizedDescription);
        }
        [NSFileManager.defaultManager removeItemAtPath:out error:nil];
        NSError *e = nil;
        AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:out] fileType:AVFileTypeMPEG4 error:&e];
        if (!w) return fail(err, cap, e.localizedDescription);
        w.shouldOptimizeForNetworkUse = YES;
        AVAssetWriterInput *in = nil;
        CMTime at = kCMTimeZero;
        // All get the longest head start. With each its own, what follows a very short one would be decoded at the same moment as the end of that.
        CMTime ahead = kCMTimeZero;
        for (NSString *p in parts) @autoreleasepool { ahead = CMTimeMaximum(ahead, head_start(p)); }
        for (NSString *p in parts) @autoreleasepool {
            AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p] options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
            __block AVAssetTrack *track = nil;
            __block CMTime length = kCMTimeZero;
            __block CMFormatDescriptionRef format = NULL;
            dispatch_semaphore_t read = dispatch_semaphore_create(0);
            [a loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *t, NSError *_) {
                track = t.firstObject;
                if (!track) { dispatch_semaphore_signal(read); return; }
                [track loadValuesAsynchronouslyForKeys:@[@"timeRange", @"formatDescriptions"] completionHandler:^{
                    length = track.timeRange.duration;
                    format = (CMFormatDescriptionRef)CFRetain((__bridge CFTypeRef)track.formatDescriptions.firstObject);
                    dispatch_semaphore_signal(read);
                }];
            }];
            dispatch_semaphore_wait(read, DISPATCH_TIME_FOREVER);
            if (!track || !format) return fail(err, cap, @"a part of the film can't be read");
            if (!in) {
                in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:nil sourceFormatHint:format];
                in.expectsMediaDataInRealTime = NO;
                in.mediaTimeScale = 90000;
                [w addInput:in];
                if (![w startWriting]) { CFRelease(format); return fail(err, cap, w.error.localizedDescription); }
                [w startSessionAtSourceTime:kCMTimeZero];
            }
            CFRelease(format);
            AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:&e];
            AVAssetReaderTrackOutput *from = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:nil];
            from.alwaysCopiesSampleData = NO;
            if (!r || ![r canAddOutput:from]) return fail(err, cap, e.localizedDescription);
            [r addOutput:from];
            if (![r startReading]) return fail(err, cap, r.error.localizedDescription);
            // The first picture is a whole one, and nothing is shown before it. Its time isn't zero in every file.
            CMTime by = kCMTimeInvalid, sooner = kCMTimeZero;
            for (CMSampleBufferRef b; (b = [from copyNextSampleBuffer]);) {
                CMItemCount n = 0;
                CMSampleBufferGetSampleTimingInfoArray(b, 0, NULL, &n);
                if (!CMSampleBufferGetNumSamples(b) || !n) { CFRelease(b); continue; }
                CMSampleTimingInfo *t = calloc((size_t)n, sizeof *t);
                CMSampleBufferGetSampleTimingInfoArray(b, n, t, &n);
                if (CMTIME_IS_INVALID(by)) {
                    by = CMTimeSubtract(at, t[0].presentationTimeStamp);
                    CMTime own = CMTIME_IS_VALID(t[0].decodeTimeStamp) ? CMTimeSubtract(t[0].presentationTimeStamp, t[0].decodeTimeStamp) : kCMTimeZero;
                    sooner = CMTimeSubtract(by, CMTimeSubtract(ahead, own));
                }
                for (CMItemCount i = 0; i < n; i++) {
                    // One that is decoded when it shows may not say so.
                    CMTime decoded = CMTIME_IS_VALID(t[i].decodeTimeStamp) ? t[i].decodeTimeStamp : t[i].presentationTimeStamp;
                    t[i].presentationTimeStamp = CMTimeAdd(t[i].presentationTimeStamp, by);
                    t[i].decodeTimeStamp = CMTimeAdd(decoded, sooner);
                }
                CMSampleBufferRef moved = NULL;
                CMSampleBufferCreateCopyWithNewTiming(NULL, b, n, t, &moved);
                free(t);
                CFRelease(b);
                while (!in.readyForMoreMediaData && w.status == AVAssetWriterStatusWriting) [NSThread sleepForTimeInterval:0.001];
                BOOL ok = moved && [in appendSampleBuffer:moved];
                if (moved) CFRelease(moved);
                if (!ok) return fail(err, cap, w.error.localizedDescription);
            }
            if (r.status == AVAssetReaderStatusFailed) return fail(err, cap, r.error.localizedDescription);
            at = CMTimeAdd(at, length);
        }
        [in markAsFinished];
        [w endSessionAtSourceTime:at];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        return w.status == AVAssetWriterStatusCompleted ? 0 : fail(err, cap, w.error.localizedDescription);
    }
}

static AVAssetTrack *first_track(AVURLAsset *a, AVMediaType kind) {
    __block AVAssetTrack *track = nil;
    dispatch_semaphore_t read = dispatch_semaphore_create(0);
    [a loadTracksWithMediaType:kind completionHandler:^(NSArray<AVAssetTrack *> *t, NSError *_) {
        track = t.firstObject;
        if (!track) { dispatch_semaphore_signal(read); return; }
        [track loadValuesAsynchronouslyForKeys:@[@"timeRange", @"formatDescriptions"] completionHandler:^{ dispatch_semaphore_signal(read); }];
    }];
    dispatch_semaphore_wait(read, DISPATCH_TIME_FOREVER);
    return track;
}

// Gives a film its sound, a .wav that is just as long. The pictures stay as they are.
int32_t kiln_movie_sound(const uint8_t *video, size_t video_len, const uint8_t *sound, size_t sound_len, const uint8_t *path, size_t path_len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        NSString *v = [[NSString alloc] initWithBytes:video length:video_len encoding:NSUTF8StringEncoding];
        NSString *s = [[NSString alloc] initWithBytes:sound length:sound_len encoding:NSUTF8StringEncoding];
        NSString *out = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        NSDictionary *exactly = @{AVURLAssetPreferPreciseDurationAndTimingKey: @YES};
        AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:v] options:exactly], *b = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:s] options:exactly];
        AVAssetTrack *seen = first_track(a, AVMediaTypeVideo), *heard = first_track(b, AVMediaTypeAudio);
        if (!seen || !heard) return fail(err, cap, @"the film or its sound can't be read again");
        NSError *e = nil;
        [NSFileManager.defaultManager removeItemAtPath:out error:nil];
        AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:[NSURL fileURLWithPath:out] fileType:AVFileTypeMPEG4 error:&e];
        AVAssetReader *ra = [AVAssetReader assetReaderWithAsset:a error:&e], *rb = [AVAssetReader assetReaderWithAsset:b error:&e];
        if (!w || !ra || !rb) return fail(err, cap, e.localizedDescription);
        w.shouldOptimizeForNetworkUse = YES;
        AVAssetReaderTrackOutput *fa = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:seen outputSettings:nil];
        AVAssetReaderTrackOutput *fb = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:heard outputSettings:@{
            AVFormatIDKey: @(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsBigEndianKey: @NO, AVLinearPCMIsNonInterleaved: @NO}];
        AVAssetWriterInput *ia = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:nil sourceFormatHint:(__bridge CMFormatDescriptionRef)seen.formatDescriptions.firstObject];
        AVAssetWriterInput *ib = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{
            AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @192000}];
        ia.expectsMediaDataInRealTime = ib.expectsMediaDataInRealTime = NO;
        ia.mediaTimeScale = 90000;
        [ra addOutput:fa], [rb addOutput:fb];
        [w addInput:ia], [w addInput:ib];
        if (![ra startReading] || ![rb startReading] || ![w startWriting]) return fail(err, cap, (w.error ?: ra.error ?: rb.error).localizedDescription);
        [w startSessionAtSourceTime:kCMTimeZero];
        dispatch_group_t both = dispatch_group_create();
        // Each goes on whenever there is room for more of it, or one would wait for the other.
        dispatch_group_enter(both);
        __block CMTime by = kCMTimeInvalid;
        [ia requestMediaDataWhenReadyOnQueue:dispatch_queue_create("seen", NULL) usingBlock:^{
            while (ia.readyForMoreMediaData) @autoreleasepool {
                CMSampleBufferRef x = [fa copyNextSampleBuffer];
                BOOL ok = x != NULL;
                CMItemCount n = 0;
                if (x) CMSampleBufferGetSampleTimingInfoArray(x, 0, NULL, &n);
                if (x && n && CMSampleBufferGetNumSamples(x)) {
                    CMSampleTimingInfo *t = calloc((size_t)n, sizeof *t);
                    CMSampleBufferGetSampleTimingInfoArray(x, n, t, &n);
                    if (CMTIME_IS_INVALID(by)) by = t[0].presentationTimeStamp;
                    for (CMItemCount i = 0; i < n; i++) {
                        t[i].presentationTimeStamp = CMTimeSubtract(t[i].presentationTimeStamp, by);
                        if (CMTIME_IS_VALID(t[i].decodeTimeStamp)) t[i].decodeTimeStamp = CMTimeSubtract(t[i].decodeTimeStamp, by);
                    }
                    CMSampleBufferRef moved = NULL;
                    CMSampleBufferCreateCopyWithNewTiming(NULL, x, n, t, &moved);
                    free(t);
                    ok = moved && [ia appendSampleBuffer:moved];
                    if (moved) CFRelease(moved);
                }
                if (x) CFRelease(x);
                if (!ok) { [ia markAsFinished]; dispatch_group_leave(both); return; }
            }
        }];
        dispatch_group_enter(both);
        [ib requestMediaDataWhenReadyOnQueue:dispatch_queue_create("heard", NULL) usingBlock:^{
            while (ib.readyForMoreMediaData) @autoreleasepool {
                CMSampleBufferRef x = [fb copyNextSampleBuffer];
                BOOL ok = x && [ib appendSampleBuffer:x];
                if (x) CFRelease(x);
                if (!ok) { [ib markAsFinished]; dispatch_group_leave(both); return; }
            }
        }];
        dispatch_group_wait(both, DISPATCH_TIME_FOREVER);
        if (ra.status == AVAssetReaderStatusFailed || rb.status == AVAssetReaderStatusFailed) return fail(err, cap, (ra.error ?: rb.error).localizedDescription);
        [w endSessionAtSourceTime:seen.timeRange.duration];
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        return w.status == AVAssetWriterStatusCompleted ? 0 : fail(err, cap, w.error.localizedDescription);
    }
}

// The picture of a film at some moment, `w` by `h`.
int32_t kiln_movie_glimpse(const uint8_t *path, size_t path_len, double moment, uint32_t w, uint32_t h, uint8_t *rgba, size_t len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (len < (size_t)w * h * 4) return fail(err, cap, @"there is no room for that picture");
        NSString *p = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
        AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p] options:nil]];
        g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = CMTimeMake(1, 10);
        __block CGImageRef got = NULL;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        [g generateCGImageAsynchronouslyForTime:CMTimeMakeWithSeconds(moment, 90000) completionHandler:^(CGImageRef x, CMTime _, NSError *e) {
            got = x ? CGImageRetain(x) : NULL;
            dispatch_semaphore_signal(done);
        }];
        dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
        if (!got) return fail(err, cap, @"that picture can't be read");
        CGColorSpaceRef s = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(rgba, w, h, 8, (size_t)w * 4, s, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        if (c) CGContextDrawImage(c, CGRectMake(0, 0, w, h), got);
        CGContextRelease(c);
        CGColorSpaceRelease(s);
        CGImageRelease(got);
        return c ? 0 : -1;
    }
}
