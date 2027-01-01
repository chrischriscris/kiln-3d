// Finds what a photo is of, with what macOS has for lifting things out of pictures.
#import <CoreImage/CoreImage.h>
#import <Foundation/Foundation.h>
#import <Vision/Vision.h>
#include <stdint.h>
#include <string.h>

static int32_t fail(uint8_t *err, size_t cap, NSString *what) {
    const char *s = what.UTF8String;
    size_t n = strlen(s) < cap ? strlen(s) : cap;
    memcpy(err, s, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

int32_t kiln_photo_cut(const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, uint8_t *mask, size_t len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (len < (size_t)w * h) return fail(err, cap, @"there is no room for its outline");
        if (@available(macOS 14.0, *)) {
            NSString *p = [[NSString alloc] initWithBytes:path length:path_len encoding:NSUTF8StringEncoding];
            // As the pixels are in the file: whoever asks turns them.
            CIImage *photo = [CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:p] options:@{kCIImageApplyOrientationProperty: @NO}];
            if (!photo) return fail(err, cap, @"it can't be read");
            VNGenerateForegroundInstanceMaskRequest *ask = [VNGenerateForegroundInstanceMaskRequest new];
            VNImageRequestHandler *with = [[VNImageRequestHandler alloc] initWithCIImage:photo options:@{}];
            NSError *e = nil;
            if (![with performRequests:@[ask] error:&e]) return fail(err, cap, e.localizedDescription ?: @"macOS couldn't look at it");
            VNInstanceMaskObservation *seen = ask.results.firstObject;
            if (!seen) return fail(err, cap, @"nothing in it stands out from what is behind");
            CVPixelBufferRef got = [seen generateScaledMaskForImageForInstances:seen.allInstances fromRequestHandler:with error:&e];
            if (!got) return fail(err, cap, e.localizedDescription ?: @"macOS couldn't cut it out");
            CVPixelBufferLockBaseAddress(got, kCVPixelBufferLock_ReadOnly);
            const uint8_t *px = CVPixelBufferGetBaseAddress(got);
            size_t row = CVPixelBufferGetBytesPerRow(got), wide = CVPixelBufferGetWidth(got), tall = CVPixelBufferGetHeight(got);
            bool real = CVPixelBufferGetPixelFormatType(got) == kCVPixelFormatType_OneComponent32Float;
            for (uint32_t y = 0; y < h; y++) for (uint32_t x = 0; x < w; x++) {
                const uint8_t *line = px + (size_t)y * tall / h * row;
                size_t i = (size_t)x * wide / w;
                mask[(size_t)y * w + x] = (real ? ((const float *)line)[i] >= 0.5f : line[i] >= 128) ? 255 : 0;
            }
            CVPixelBufferUnlockBaseAddress(got, kCVPixelBufferLock_ReadOnly);
            CVPixelBufferRelease(got);
            return 0;
        }
        return fail(err, cap, @"cutting things out of photos needs macOS 14");
    }
}
