// Writes H.264 .mp4 files by handing frames to the `ffmpeg` program. Has the same functions as `movie.m`.
#define _GNU_SOURCE
#include <stdbool.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
static char *target, *part;
static pid_t child;
static int feed = -1;
static FILE *words;   // what ffmpeg complains about

static int32_t fail(uint8_t *err, size_t cap, const char *what) {
    size_t n = strlen(what) < cap ? strlen(what) : cap;
    memcpy(err, what, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

// Starts ffmpeg. `in` becomes its input, and -1 gives it none.
static int begin(char *const *args, int in, pid_t *pid) {
    posix_spawn_file_actions_t a;
    posix_spawn_file_actions_init(&a);
    if (in >= 0) posix_spawn_file_actions_adddup2(&a, in, 0);
    else posix_spawn_file_actions_addopen(&a, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addopen(&a, 1, "/dev/null", O_WRONLY, 0);
    if (words) posix_spawn_file_actions_adddup2(&a, fileno(words), 2);
    int r = posix_spawnp(pid, "ffmpeg", &a, NULL, args, environ);
    posix_spawn_file_actions_destroy(&a);
    return r;
}

static bool ended_well(pid_t pid) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) return false;
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

// Stops, and passes on what ffmpeg said.
static int32_t stopped(uint8_t *err, size_t cap) {
    char s[256] = "ffmpeg stopped: ";
    size_t n = strlen(s);
    if (words) {
        rewind(words);
        size_t got = fread(s + n, 1, sizeof s - n - 1, words);
        s[n + got] = 0;
        s[n + strcspn(s + n, "\n")] = 0;
    }
    if (part) unlink(part);
    return fail(err, cap, s);
}

static void tidy(void) {
    free(target); free(part);
    target = part = NULL;
    if (words) fclose(words);
    words = NULL;
}

int32_t kiln_movie_open(const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, double fps, uint8_t *err, size_t cap) {
    tidy();
    // Written under another name first, so a render that fails leaves the old video alone.
    target = strndup((const char *)path, path_len);
    if (!target || asprintf(&part, "%s.part", target) < 0) return fail(err, cap, "out of memory");
    // Without this, an ffmpeg that quits would take Kiln along before it can say why.
    signal(SIGPIPE, SIG_IGN);

    static char *const encoders[] = {"libx264", "h264_nvenc", "libopenh264"};
    char *encoder = NULL;
    for (int i = 0; i < 3 && !encoder; i++) {
        pid_t pid;
        char *const probe[] = {"ffmpeg", "-v", "quiet", "-f", "lavfi", "-i", "color=s=256x256:d=0.04", "-pix_fmt", "yuv420p", "-c:v", encoders[i], "-f", "null", "-", NULL};
        if (begin(probe, -1, &pid)) return fail(err, cap, "films need ffmpeg, and it isn't installed (apt install ffmpeg). Pictures don't: try --strip 9");
        if (ended_well(pid)) encoder = encoders[i];
    }
    if (!encoder) return fail(err, cap, "this ffmpeg can't write H.264: install one with libx264");

    char size[32], rate[32], bits[32], *file = NULL;
    snprintf(size, sizeof size, "%ux%u", w, h);
    snprintf(rate, sizeof rate, "%.6f", fps);
    double b = w * (double)h * fps * 0.25;
    snprintf(bits, sizeof bits, "%.0f", b > 1e6 ? b : 1e6);
    if (asprintf(&file, "file:%s", part) < 0) return fail(err, cap, "out of memory");
    char *args[48];
    int n = 0;
    char *const head[] = {"ffmpeg", "-hide_banner", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "rgba", "-s", size, "-r", rate, "-i", "pipe:0", "-an",
        "-vf", "scale=out_color_matrix=bt709:out_range=tv", "-pix_fmt", "yuv420p", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "iec61966-2-1", "-c:v", encoder};
    for (size_t i = 0; i < sizeof head / sizeof *head; i++) args[n++] = head[i];
    // x264 knows how many bits a picture needs. The others are told.
    if (!strcmp(encoder, "libx264")) { args[n++] = "-crf"; args[n++] = "17"; } else { args[n++] = "-b:v"; args[n++] = bits; }
    char *const tail[] = {"-movflags", "+faststart", "-f", "mp4", file, NULL};
    for (size_t i = 0; i < sizeof tail / sizeof *tail; i++) args[n++] = tail[i];

    int ends[2];
    words = tmpfile();
    if (pipe(ends)) { free(file); return fail(err, cap, strerror(errno)); }
    fcntl(ends[0], F_SETFD, FD_CLOEXEC);
    fcntl(ends[1], F_SETFD, FD_CLOEXEC);
    if (words) fcntl(fileno(words), F_SETFD, FD_CLOEXEC);
    int r = begin(args, ends[0], &child);
    close(ends[0]);
    free(file);
    if (r) { close(ends[1]); return fail(err, cap, strerror(r)); }
    feed = ends[1];
    return 0;
}

// `rgba` is width * height * 4 bytes, top row first.
int32_t kiln_movie_frame(const uint8_t *rgba, size_t len, uint8_t *err, size_t cap) {
    while (len) {
        ssize_t n = write(feed, rgba, len);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) {
            close(feed);
            feed = -1;
            ended_well(child);
            return stopped(err, cap);
        }
        rgba += n;
        len -= (size_t)n;
    }
    return 0;
}

// Only a Mac leaves pictures in the GPU's memory, see `kiln_gpu_meet`.
int32_t kiln_movie_frame_from(uint32_t k, uint8_t *err, size_t cap) { return fail(err, cap, "no such picture"); }

// Puts several films one after the other, as they are. `names` has one to a line.
int32_t kiln_movie_join(const uint8_t *names, size_t names_len, const uint8_t *path, size_t path_len, uint8_t *err, size_t cap) {
    char *out = NULL, *list = NULL, *file = NULL, *from = NULL;
    if (asprintf(&out, "%.*s", (int)path_len, (const char *)path) < 0 || asprintf(&list, "%s.txt", out) < 0 || asprintf(&file, "file:%s", out) < 0 || asprintf(&from, "file:%s", list) < 0) return fail(err, cap, "out of memory");
    FILE *f = fopen(list, "w");
    if (!f) return fail(err, cap, strerror(errno));
    for (size_t i = 0; i < names_len;) {
        fputs("file 'file:", f);
        for (; i < names_len && names[i] != '\n'; i++) if (names[i] == '\'') fputs("'\\''", f); else fputc(names[i], f);
        fputs("'\n", f);
        i++;
    }
    fclose(f);
    if (words) fclose(words);
    words = tmpfile();
    if (words) fcntl(fileno(words), F_SETFD, FD_CLOEXEC);
    char *const args[] = {"ffmpeg", "-hide_banner", "-v", "error", "-y", "-f", "concat", "-safe", "0", "-i", from, "-c", "copy", "-movflags", "+faststart", "-f", "mp4", file, NULL};
    pid_t pid;
    int32_t r = begin(args, -1, &pid) ? fail(err, cap, "ffmpeg can't be started") : ended_well(pid) ? 0 : stopped(err, cap);
    unlink(list);
    free(out), free(list), free(file), free(from);
    return r;
}

int32_t kiln_movie_close(uint8_t *err, size_t cap) {
    close(feed);
    feed = -1;
    int32_t r = 0;
    if (!ended_well(child)) r = stopped(err, cap);
    else if (rename(part, target)) r = fail(err, cap, "couldn't save the video");
    tidy();
    return r;
}

// Only films that are kept in stretches need this, and those are only on a Mac.
int32_t kiln_movie_glimpse(const uint8_t *path, size_t path_len, double moment, uint32_t w, uint32_t h, uint8_t *rgba, size_t len, uint8_t *err, size_t cap) {
    (void)path, (void)path_len, (void)moment, (void)w, (void)h, (void)rgba, (void)len, (void)err, (void)cap;
    return -1;
}

// Goes on in another file, or in none if that has no name.
int32_t kiln_movie_turn(const uint8_t *path, size_t path_len, uint32_t w, uint32_t h, double fps, uint8_t *err, size_t cap) {
    if (feed >= 0) { int32_t r = kiln_movie_close(err, cap); if (r) return r; }
    return path_len ? kiln_movie_open(path, path_len, w, h, fps, err, cap) : 0;
}

// Gives a film its sound, a .wav that is just as long. The pictures stay as they are.
int32_t kiln_movie_sound(const uint8_t *video, size_t video_len, const uint8_t *sound, size_t sound_len, const uint8_t *path, size_t path_len, uint8_t *err, size_t cap) {
    char *v = NULL, *s = NULL, *out = NULL;
    if (asprintf(&v, "file:%.*s", (int)video_len, (const char *)video) < 0 || asprintf(&s, "file:%.*s", (int)sound_len, (const char *)sound) < 0 || asprintf(&out, "file:%.*s", (int)path_len, (const char *)path) < 0) return fail(err, cap, "out of memory");
    if (words) fclose(words);
    words = tmpfile();
    if (words) fcntl(fileno(words), F_SETFD, FD_CLOEXEC);
    char *const args[] = {"ffmpeg", "-hide_banner", "-nostdin", "-v", "error", "-y", "-i", v, "-i", s, "-map", "0:v:0", "-map", "1:a:0", "-c:v", "copy", "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart", "-f", "mp4", out, NULL};
    pid_t pid;
    int32_t r = begin(args, -1, &pid) ? fail(err, cap, "ffmpeg can't be started") : ended_well(pid) ? 0 : stopped(err, cap);
    free(v), free(s), free(out);
    return r;
}
