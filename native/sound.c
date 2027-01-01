// Sound on Linux: `ffmpeg` reads the files, and PulseAudio plays, which PipeWire also speaks. Has the same functions as `sound.m`.
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <spawn.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

enum { RATE = 48000 };
extern char **environ;
// What was read last, for the thread that did.
static _Thread_local float *heard;
static _Thread_local size_t many;

static int64_t fail(uint8_t *err, size_t cap, const char *s) {
    size_t n = strlen(s) < cap ? strlen(s) : cap;
    memcpy(err, s, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

// Reads `most` seconds at most, from `from` on, as 48 kHz with two channels. Gives how many moments there are; `kiln_sound_take` has them.
int64_t kiln_sound_open(const uint8_t *path, size_t path_len, double from, double most, uint8_t *err, size_t cap) {
    free(heard);
    heard = NULL, many = 0;
    char *file = NULL, start[40], length[40];
    if (asprintf(&file, "file:%.*s", (int)path_len, (const char *)path) < 0) return fail(err, cap, "out of memory");
    snprintf(start, sizeof start, "%.6f", from), snprintf(length, sizeof length, "%.6f", most);
    char *const args[] = {"ffmpeg", "-nostdin", "-v", "quiet", "-ss", start, "-i", file, "-t", length, "-vn", "-af", "aformat=channel_layouts=mono|stereo",
        "-ar", "48000", "-c:a", "pcm_f32le", "-map_metadata", "-1", "-fflags", "+bitexact", "-f", "wav", "pipe:1", NULL};
    int ends[2];
    if (pipe2(ends, O_CLOEXEC)) { free(file); return fail(err, cap, strerror(errno)); }
    posix_spawn_file_actions_t a;
    posix_spawn_file_actions_init(&a);
    posix_spawn_file_actions_addopen(&a, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&a, ends[1], 1);
    pid_t pid;
    int r = posix_spawnp(&pid, "ffmpeg", &a, NULL, args, environ);
    posix_spawn_file_actions_destroy(&a);
    free(file);
    close(ends[1]);
    if (r) { close(ends[0]); return fail(err, cap, "needs ffmpeg to be read, and that isn't installed (apt install ffmpeg)"); }
    size_t bytes = 0, room = 0;
    for (;;) {
        if (bytes + 65536 > room) {
            float *more = realloc(heard, room = (bytes + 65536) * 2);
            if (!more) break;
            heard = more;
        }
        ssize_t n = read(ends[0], (char *)heard + bytes, room - bytes);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        bytes += (size_t)n;
    }
    close(ends[0]);
    int status = 0;
    while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
    if (!WIFEXITED(status) || WEXITSTATUS(status)) return fail(err, cap, "isn't a sound that can be read");
    // A `.wav`, because that says how many channels there are. One is as loud on both sides as it is by itself; made into two by
    // `ffmpeg` it would be 3 dB down, unlike on a Mac.
    uint8_t *w = (uint8_t *)heard;
    size_t at = 12;
    uint16_t channels = 0;
    while (at + 8 <= bytes && memcmp(w + at, "data", 4)) {
        uint32_t size;
        memcpy(&size, w + at + 4, 4);
        if (!memcmp(w + at, "fmt ", 4) && at + 12 <= bytes) memcpy(&channels, w + at + 10, 2);
        at += 8 + (size_t)size + (size & 1);
    }
    if (at + 8 > bytes || channels < 1 || channels > 2) return fail(err, cap, "isn't a sound that can be read");
    many = (bytes - at - 8) / 4 / channels;
    memmove(w, w + at + 8, many * 4 * channels);
    if (channels == 1) {
        float *both = realloc(heard, many * 8 + 8);
        if (!both) return many = 0, fail(err, cap, "is too long for the memory there is");
        heard = both;
        for (size_t i = many; i-- > 0;) heard[i * 2] = heard[i * 2 + 1] = heard[i];
    }
    return (int64_t)many;
}

void kiln_sound_take(float *out, size_t n) {
    if (heard) memcpy(out, heard, (n < many * 2 ? n : many * 2) * sizeof *out);
    free(heard);
    heard = NULL, many = 0;
}

// ---- Playing. The library is looked for when it is needed, so nothing else needs it to be there.

typedef struct { int format; uint32_t rate; uint8_t channels; } Spec;
typedef struct { uint32_t most, target, before, least, piece; } Room;
static void *(*pulse_new)(const char *, const char *, int, const char *, const char *, const Spec *, const void *, const Room *, int *);
static int (*pulse_write)(void *, const void *, size_t, int *);
static int (*pulse_flush)(void *, int *);
static void (*pulse_free)(void *);
static uint64_t (*pulse_latency)(void *, int *);

typedef struct { float *pcm; size_t frames; uint64_t first; int64_t since; atomic_bool stop; } Song;
static Song *song;
static pthread_t singer;

static int64_t now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void *sing(void *x) {
    Song *s = x;
    enum { PIECE = RATE / 50, AHEAD = RATE / 15 };
    const Spec spec = {5 /* 32-bit floats, low byte first */, RATE, 2};
    const Room room = {(uint32_t)-1, AHEAD * 8, (uint32_t)-1, (uint32_t)-1, (uint32_t)-1};
    void *out = pulse_new(NULL, "Kiln", 1, NULL, "Scene", &spec, NULL, &room, NULL);
    if (!out) return NULL;
    // Nothing is heard until so much is written, so quiet goes first. What comes after it is heard when it says.
    static const float none[AHEAD * 2];
    uint64_t late = 0;
    if (pulse_write(out, none, sizeof none, NULL) >= 0) late = pulse_latency(out, NULL);
    if (late == (uint64_t)-1) late = 0;
    uint64_t at = s->first + (uint64_t)((now() - s->since) / 1e9 * RATE) + late * RATE / 1000000;
    while (!s->stop) {
        at %= s->frames;
        size_t n = s->frames - at < PIECE ? s->frames - at : PIECE;
        if (pulse_write(out, s->pcm + at * 2, n * 8, NULL) < 0) break;
        at += n;
    }
    pulse_flush(out, NULL);
    pulse_free(out);
    return NULL;
}

// Plays what is there over and over, from moment `first` on. Nothing at all makes it quiet.
void kiln_window_sound(const float *pcm, size_t n, uint64_t first) {
    if (song) {
        song->stop = true;
        pthread_join(singer, NULL);
        free(song->pcm), free(song);
        song = NULL;
    }
    if (n < 2 || getenv("KILN_QUIET")) return;
    if (!pulse_new) {
        void *l = dlopen("libpulse-simple.so.0", RTLD_NOW);
        if (!l) return;
        *(void **)&pulse_write = dlsym(l, "pa_simple_write"), *(void **)&pulse_flush = dlsym(l, "pa_simple_flush"), *(void **)&pulse_free = dlsym(l, "pa_simple_free");
        *(void **)&pulse_latency = dlsym(l, "pa_simple_get_latency"), *(void **)&pulse_new = dlsym(l, "pa_simple_new");
        if (!pulse_new || !pulse_latency || !pulse_write || !pulse_flush || !pulse_free) { pulse_new = NULL; return; }
    }
    song = calloc(1, sizeof *song);
    if (!song || !(song->pcm = malloc(n * 4))) { free(song), song = NULL; return; }
    memcpy(song->pcm, pcm, n * 4);
    song->frames = n / 2, song->first = first, song->since = now();
    if (pthread_create(&singer, NULL, sing, song)) free(song->pcm), free(song), song = NULL;
}
