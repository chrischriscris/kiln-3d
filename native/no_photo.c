// Only macOS comes with something that lifts things out of photos.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

int32_t kiln_photo_cut(const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, uint8_t *mask, size_t len, uint8_t *err, size_t cap) {
    static const char why[] = "only a Mac can cut something out of any photo";
    (void)path, (void)path_len, (void)w, (void)h, (void)mask, (void)len;
    if (cap) memset(err, 0, cap), memcpy(err, why, sizeof why < cap ? sizeof why : cap);
    return -1;
}
