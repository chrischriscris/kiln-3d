// What the bridges to a GPU share. Included once, by `metal.m` or by `vulkan.c`.
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "shared.h"

#define X(id, name) id,
enum { KERNELS(X) PIPES };
#undef X
#define X(id, name) #name,
static const char *const names[PIPES] = {KERNELS(X)};
#undef X
#define X(name, bytes) name##_SIZE = bytes,
enum { STRUCTS(X) };
#undef X

// What a device is and has, as in `device.blood`.
enum { PROCESSOR = 1, SHARED_MEMORY = 2, RAY_HARDWARE = 4 };

// Faster ways that can be left out, as in `device.blood`.
enum { SLIM_KERNELS = 1, DIRECT_MEMORY = 2, METALFX = 4, FIRST_HITS = 8, OIDN = 16, TRIANGLES = 32, WAVES = 64 };
static uint32_t shortcuts;    // the ones in use

// Units traced at once: enough to fill the GPU, few enough to keep their slots small.
#define UNITS 4096
// A unit's slot: four float4s for each of its pixels.
#define SLOT_SIZE (RAYS_WIDE * TALL * 64)
// Says that a root is that of a single tree with everything, as in `flat.blood`.
#define ONE_TREE (1u << 30)
// The bytes of a `Placing`.
#define PLACING 48
// Which numbers of `Params` the bridges look at.
enum { WIDTH = 0, HEIGHT = 1, ACROSS = 2, BATCH = 3, BOUNCES = 4, ROOT = 6, LIGHTS_THERE = 7, LENS_RADIUS = 11, SUN_PICK = 27, GUIDES = 39, FLAT = 52, CLEAR = 53, MEMORY = 54, MOVED = 55, DRAWN = 67, GLOW_AT = 75 };
// Where the pixels in a list for the GPU start. Before them it has how many groups they are, in three numbers, and how many pixels.
enum { LIST = 4 };
// Quick paths take three kernels for each bounce, so there is an end to it.
enum { MOST_BOUNCES = 8 };
// How many lamps there can be without rays, and how wide the square pictures are that have their shadows.
enum { MOST_BULBS = 48, SHADE_SIZE = 2048 };
// What `how` of a `Developer` says about a film that `sharpen` made.
enum { COVER_ON_FILM = 16 };

typedef struct { uint32_t w, h, across; int32_t step; } Clean;
typedef struct { uint32_t w, h, across; float gain; uint32_t how, sums, counted; float glow; } Developer;
// The start of a `Drawing`, which is all that matters here, and some numbers further on.
typedef struct { uint32_t w, h, top, rows, first, traced, side, shading, more[16]; float line, inner, wobble, rest[9]; } Drawing;
enum { STRAY = 3 };
_Static_assert(sizeof(Clean) == Clean_SIZE && sizeof(Developer) == Developer_SIZE && sizeof(Drawing) == Drawing_SIZE, "these differ from the kernel's");

static int32_t fail(uint8_t *err, size_t cap, const char *what) {
    size_t n = strlen(what) < cap ? strlen(what) : cap;
    memcpy(err, what, n);
    if (n < cap) memset(err + n, 0, cap - n);
    return -1;
}

// Drawings go in bands, whose cells take this much memory, or more if a few rows need it.
#define BAND ((size_t)48 << 20)
// Where the next band ends, and what has to be traced around it for the lines that reach into it.
static void next_band(Drawing *d, uint32_t top) {
    float most = d->line > d->inner ? d->line : d->inner;
    uint32_t around = most > 0 ? (uint32_t)(most + 1.5f * d->wobble) + STRAY : 0, fit = (uint32_t)(BAND / ((size_t)d->w * d->side * d->side * Dab_SIZE));
    uint32_t rows = fit > 2 * around + 16 ? fit - 2 * around : 16;
    d->top = top;
    d->rows = d->h - top < rows ? d->h - top : rows;
    d->first = top > around ? top - around : 0;
    d->traced = (d->h - top - d->rows > around ? top + d->rows + around : d->h) - d->first;
}

// The buffers that make up a scene.
enum { NODES, TRIS, NORMALS, INSTANCES, MATERIALS, LIGHTS, PAINTS, SHEETS, TEXELS, LAYERS, SKY, SCENE };
// What some scenes need of the kernels that trace, as in `gpu.blood`, and whether `FIRST_HITS` is left out. There is a version
// for each mix.
enum { WITH_PAINT = 1, WITH_LAYERS = 2, EVERYTHING = 3, ONE_BY_ONE = 4, MIXES = 8 };
static uint32_t mix_for(uint32_t what) { return (shortcuts & SLIM_KERNELS ? what : EVERYTHING) | (shortcuts & FIRST_HITS ? 0 : ONE_BY_ONE); }

// What each instance is made of, for drawing it: its first triangle, and how many there are.
static uint32_t *runs;
static size_t instances, drawable;    // how many instances, and how many triangles with all copies
// The camera and size of the last drawing of what is seen, for the light and for the picture. Any change to the scene forgets them.
enum { FOR_LIGHT, FOR_PICTURE, FOR_REPORT, VIEWS };
static struct { uint32_t p[Params_SIZE / 4]; int places; } drawn[VIEWS];
static void forget_drawn(void) { for (int i = 0; i < VIEWS; i++) drawn[i].places = 0; }

int32_t kiln_gpu_upload_runs(const uint32_t *d, size_t n) {
    uint32_t *more = realloc(runs, n * 4 + 4);
    if (!more) return -1;
    memcpy(runs = more, d, n * 4);
    instances = n / 2;
    drawable = 0;
    for (size_t i = 0; i < instances; i++) drawable += runs[i * 2 + 1];
    forget_drawn();
    return 0;
}

// Where each of them is at most: the lowest corner and the highest one.
static float *spans;
static size_t spanned;
int32_t kiln_gpu_upload_spans(const float *d, size_t n) {
    float *more = realloc(spans, n * 4 + 4);
    if (!more) return -1;
    memcpy(spans = more, d, n * 4);
    spanned = n / 6;
    return 0;
}

// Rays hardly mind how many triangles there are, and drawing does, so there is a limit. Without perspective there is no telling how far depth goes.
static size_t most_drawable = (size_t)3 << 20;
static bool can_draw(const uint32_t *p) { return shortcuts & TRIANGLES && drawable <= most_drawable && !p[FLAT]; }
static bool is_drawn(int view, const uint32_t *p, int places) {
    const uint32_t *was = drawn[view].p;
    if (drawn[view].places < places || was[WIDTH] != p[WIDTH] || was[HEIGHT] != p[HEIGHT] || was[FLAT] != p[FLAT]) return false;
    // The place, right, up and forward.
    for (int i = 8; i < 24; i += 4) if (memcmp(was + i, p + i, 12)) return false;
    return true;
}
// The next instances from `at` on that are copies of one thing, which go in one call.
static size_t alike(size_t at) {
    size_t n = 1;
    while (at + n < instances && !memcmp(runs + at * 2, runs + (at + n) * 2, 8)) n++;
    return n;
}

// Writes `len` bytes at `at`, growing the buffer when it is too small. Each bridge has its own.
static int32_t send(int which, size_t at, const void *data, size_t len);

// Slices arrive as an element count, so each type has its own entry point.
int32_t kiln_gpu_upload_nodes(uint64_t first, const void *d, size_t n) { return send(NODES, first * Node_SIZE, d, n * Node_SIZE); }
int32_t kiln_gpu_upload_tris(uint64_t first, const void *d, size_t n) { return send(TRIS, first * Tri_SIZE, d, n * Tri_SIZE); }
int32_t kiln_gpu_upload_normals(uint64_t first, const void *d, size_t n) { return send(NORMALS, first * Normals_SIZE, d, n * Normals_SIZE); }
int32_t kiln_gpu_upload_paints(uint64_t first, const void *d, size_t n) { return send(PAINTS, first * Paint_SIZE, d, n * Paint_SIZE); }
int32_t kiln_gpu_upload_texels(uint64_t first, const void *d, size_t n) { return send(TEXELS, first * 4, d, n); }
int32_t kiln_gpu_upload_sheets(const void *d, size_t n) { return send(SHEETS, 0, d, n * Sheet_SIZE); }
int32_t kiln_gpu_upload_layers(const void *d, size_t n) { return send(LAYERS, 0, d, n * Layer_SIZE); }
int32_t kiln_gpu_upload_sky(const void *d, size_t n) { return send(SKY, 0, d, n * SkyCell_SIZE); }
int32_t kiln_gpu_upload_instances(const void *d, size_t n) { return send(INSTANCES, 0, d, n * Instance_SIZE); }
int32_t kiln_gpu_upload_materials(const void *d, size_t n) { return send(MATERIALS, 0, d, n * Material_SIZE); }
int32_t kiln_gpu_upload_lights(const void *d, size_t n) { return send(LIGHTS, 0, d, n * LightTri_SIZE); }
