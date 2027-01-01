// Intel's Open Image Denoise, for both bridges: a network that has seen many pictures with grain and without. It is a library
// by itself that not everyone has, see `denoiser.blood`, so it is opened when the first picture needs it.
#include <dlfcn.h>

typedef void *Oidn;    // a device, a buffer or a filter
// Its functions, as in its own oidn.h.
#define OIDN_CALLS(X) \
    X(Oidn, NewDevice, (int type)) X(Oidn, NewMetalDevice, (const void *queues, int n)) X(void, CommitDevice, (Oidn)) X(void, ReleaseDevice, (Oidn)) \
    X(int, GetDeviceError, (Oidn, const char **what)) X(Oidn, NewBuffer, (Oidn, size_t)) X(Oidn, NewSharedBufferFromMetal, (Oidn, const void *buffer)) \
    X(Oidn, NewSharedBuffer, (Oidn, void *at, size_t)) \
    X(void, ReleaseBuffer, (Oidn)) X(void, ReadBuffer, (Oidn, size_t at, size_t len, void *to)) X(void, WriteBuffer, (Oidn, size_t at, size_t len, const void *from)) \
    X(Oidn, NewFilter, (Oidn, const char *type)) X(void, ReleaseFilter, (Oidn)) X(void, CommitFilter, (Oidn)) X(void, ExecuteFilter, (Oidn)) X(void, ExecuteFilterAsync, (Oidn)) \
    X(void, SetFilterImage, (Oidn, const char *name, Oidn buffer, int format, size_t w, size_t h, size_t at, size_t pixel, size_t row)) \
    X(void, SetFilterBool, (Oidn, const char *name, bool)) X(void, SetFilterInt, (Oidn, const char *name, int))
#define X(gives, name, takes) gives (*name) takes;
static struct { OIDN_CALLS(X) } oidn;
#undef X
enum { OIDN_PROCESSOR = 1, OIDN_FLOAT3 = 3, OIDN_BALANCED = 5, OIDN_HIGH = 6 };

// How well to smooth, as in `gpu.blood`. The first is Kiln's own way.
enum { OWN_WAY, QUICK_LOOK, FILM_FRAME, BEST };
static char oidn_path[1024], oidn_trouble[256];
static Oidn oidn_device;
// What is ready to run: buffers with light, colours and normals, and a filter for each. The two last ones stay out of a quick look.
static struct { Oidn buffers[3], filters[3]; uint32_t w, h, how; } sieve;

void kiln_gpu_denoiser(const uint8_t *path, size_t n) {
    n = n < sizeof oidn_path ? n : 0;
    memcpy(oidn_path, path, n);
    oidn_path[n] = 0;
    *oidn_trouble = 0;
}

// Why it isn't at work although it is there, or nothing.
void kiln_gpu_trouble(uint8_t *out, size_t cap) { fail(out, cap, oidn_trouble); }

// Gives up on it for as long as this process runs.
static bool oidn_fails(const char *why) {
    snprintf(oidn_trouble, sizeof oidn_trouble, "%s", why && *why ? why : "it doesn't run on this computer");
    return false;
}
static bool oidn_well(void) {
    const char *what = NULL;
    return !oidn.GetDeviceError(oidn_device, &what) || oidn_fails(what);
}

// Each bridge has its own.
static Oidn oidn_new_device(void);
static bool oidn_load(void) {
    static bool here;
    if (*oidn_trouble) return false;
    if (here) return true;
    void *lib = dlopen(oidn_path, RTLD_NOW | RTLD_LOCAL);
    if (!lib) return oidn_fails(dlerror());
#define X(gives, name, takes) if (!(oidn.name = (gives (*) takes)dlsym(lib, "oidn" #name))) return oidn_fails("it is too old");
    OIDN_CALLS(X)
#undef X
    return here = true;
}
static bool oidn_open(void) {
    if (!oidn_load()) return false;
    if (oidn_device) return true;
    if (!(oidn_device = oidn_new_device())) { oidn.GetDeviceError(NULL, NULL); return oidn_fails(NULL); }
    oidn.CommitDevice(oidn_device);
    if (oidn_well()) return true;
    oidn.ReleaseDevice(oidn_device);
    oidn_device = NULL;
    return false;
}

static void oidn_forget(void) {
    for (int i = 0; i < 3; i++) {
        if (sieve.filters[i]) oidn.ReleaseFilter(sieve.filters[i]);
        if (sieve.buffers[i]) oidn.ReleaseBuffer(sieve.buffers[i]);
    }
    memset(&sieve, 0, sizeof sieve);
}

// The filter for light, colours or normals.
static Oidn oidn_filter(Oidn on, int i, const Oidn buffers[3], uint32_t w, uint32_t h, uint32_t how) {
    static const char *const names[3] = {"color", "albedo", "normal"};
    bool first = how != QUICK_LOOK;
    Oidn f = oidn.NewFilter(on, "RT");
    for (int k = i; k < (i ? i + 1 : 3); k++) oidn.SetFilterImage(f, names[k], buffers[k], OIDN_FLOAT3, w, h, 0, 16, (size_t)w * 16);
    oidn.SetFilterImage(f, "output", buffers[i], OIDN_FLOAT3, w, h, 0, 16, (size_t)w * 16);
    if (!i) {
        oidn.SetFilterBool(f, "hdr", true);
        oidn.SetFilterBool(f, "cleanAux", first);
    }
    // It takes gigabytes if it may. With this it goes over the picture in tiles, which takes a little longer.
    oidn.SetFilterInt(f, "maxMemoryMB", 300);
    oidn.SetFilterInt(f, "quality", !i && first ? OIDN_HIGH : OIDN_BALANCED);
    return f;
}

// Gets ready for pictures of this size. `buffers` have four floats for each pixel, and now belong to the sieve.
static bool oidn_ready(const Oidn buffers[3], uint32_t w, uint32_t h, uint32_t how) {
    memcpy(sieve.buffers, buffers, sizeof sieve.buffers);
    sieve.w = w; sieve.h = h; sieve.how = how;
    for (int i = 0; i < (how != QUICK_LOOK ? 3 : 1); i++) {
        sieve.filters[i] = oidn_filter(oidn_device, i, buffers, w, h, how);
        if (how != BEST) oidn.CommitFilter(sieve.filters[i]);
    }
    return oidn_well();
}

// Smooths colours and normals first, which lens blur and motion leave grain in too, and then the light with their help.
static bool oidn_run(void) {
    for (int i = 2; i >= 0; i--) if (sieve.filters[i]) {
        if (sieve.how == BEST) oidn.CommitFilter(sieve.filters[i]);
        // The last one waits for all three, in order.
        if (i && sieve.how == FILM_FRAME) oidn.ExecuteFilterAsync(sieve.filters[i]);
        else oidn.ExecuteFilter(sieve.filters[i]);
        // For a single picture they take turns, which needs half the memory. For a film that would double the time, as getting ready
        // takes as long as the work.
        if (sieve.how == BEST) { oidn.ReleaseFilter(sieve.filters[i]); sieve.filters[i] = NULL; }
    }
    if (sieve.how == BEST) sieve.w = 0;
    return oidn_well();
}
