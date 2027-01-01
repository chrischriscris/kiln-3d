// Hands buffers to Metal and runs the kernels.
// One scene and one device per process, so state lives in file statics.
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#include <dlfcn.h>
#include <stdatomic.h>
#include "bridge.h"
#include "oidn.h"

static const char kernel_source[] = {
#embed "shared.h"
    ,
#embed "kernel.slang"
    , 0};
// The same and more, for films only.
static const char steady_source[] = {
#embed "shared.h"
    ,
#embed "kernel.slang"
    ,
#embed "metalfx.metal"
    , 0};

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
// Kernels that trace come in several versions; see `RICH` in the kernel. Only the first is built at the start.
static id<MTLComputePipelineState> pipes[PIPES], mixed[MIXES][SOLID + 1];
static id<MTLLibrary> library;
static uint32_t mix;
static id<MTLBuffer> scene[SCENE], film, rays, guides[2], scratch[3], pixels, slots, units, counts;
static id<MTLBuffer> clean;   // the scratch buffer that holds the smooth film, if there is one
static id<MTLBuffer> cover, lines, dabs, few, bits, masks;   // how much of a pixel is something, and what drawing takes
static uint32_t film_width, film_height;
static bool sharp;            // whether `sharpen` made what is on the film
static id<MTLBuffer> little;  // the same as small as the light of it
// While things move, the light is traced on one film and the picture made on another. Here is the one that isn't in use.
enum { FILM = 14, ROOM = 10 };    // `ROOM` is where `dabs` is
static struct { __strong id<MTLBuffer> all[FILM]; uint32_t w, h; } other;
static id<MTLBuffer> past[2], eye;   // the light of the picture before, and room for that of the next one
static id<MTLBuffer> chosen, moved;  // which pixels get new light, and how far what they show has come
static id<MTLBuffer> stood, bore;    // where instances stood then, and what the triangles were
static bool rebent;                  // whether they have changed since
// What the camera sees, for `look` in the kernel, and the textures it is drawn on.
static id<MTLBuffer> seen[VIEWS];
static id<MTLBuffer> known_seen;   // the one for the kernels that come next
static id<MTLTexture> what[VIEWS], depth[VIEWS];

static void trade(void) {
    __strong id<MTLBuffer> *mine[FILM] = {&film, &guides[0], &guides[1], &scratch[0], &scratch[1], &scratch[2], &pixels, &counts, &cover, &lines, &dabs, &few, &bits, &clean};
    for (int i = 0; i < FILM; i++) { id<MTLBuffer> b = *mine[i]; *mine[i] = other.all[i]; other.all[i] = b; }
    uint32_t w = film_width, h = film_height;
    film_width = other.w; film_height = other.h;
    other.w = w; other.h = h;
}

// Has a film of this size, whatever is on it.
static bool have_film(uint32_t width, uint32_t height) {
    if (!film || film_width != width || film_height != height) {
        film_width = width;
        film_height = height;
        film = guides[0] = guides[1] = pixels = cover = lines = dabs = few = bits = counts = nil;
        for (int i = 0; i < 3; i++) scratch[i] = nil;
        film = [device newBufferWithLength:(NSUInteger)width * height * 16 options:MTLResourceStorageModeShared];
    }
    clean = nil;
    return film != nil;
}

static MTLFunctionConstantValues *constants(uint32_t with) {
    MTLFunctionConstantValues *v = [MTLFunctionConstantValues new];
    bool paint = with & WITH_PAINT, layers = with & WITH_LAYERS, alone = with & ONE_BY_ONE;
    [v setConstantValue:&paint type:MTLDataTypeBool atIndex:0];
    [v setConstantValue:&layers type:MTLDataTypeBool atIndex:1];
    [v setConstantValue:&alone type:MTLDataTypeBool atIndex:2];
    return v;
}

static bool build(uint32_t with, int from, int to, __strong id<MTLComputePipelineState> *out) {
    MTLFunctionConstantValues *v = constants(with);
    __block _Atomic bool well = true;
    dispatch_apply(to - from, DISPATCH_APPLY_AUTO, ^(size_t k) {
        int i = from + (int)k;
        // Few pictures are drawings or in a window, so nobody waits for these at the start.
        bool wave = i == SEEK || i == SEEK_ONE || i == COAT || i == STRIDE || i == BLOCK || i == BLOCK_ONE || i == SET_OFF || i == TALLY || i == HARVEST;
        if (to - from > 1 && !wave && (i == INTEGRATE || i == DRAW || i == CHOOSE || i == QUICK || i == SHARPEN || (i >= TRACK && i < SOLID) || (i >= SOFT_START && i < DEVELOP) || i > GATHER)) return;
        if (i == COAT && !(with & WITH_LAYERS)) return;
        id<MTLFunction> f = [library newFunctionWithName:@(names[i]) constantValues:v error:nil];
        out[i] = f ? [device newComputePipelineStateWithFunction:f error:nil] : nil;
        if (!out[i]) well = false;
    });
    return well;
}

int32_t kiln_gpu_needs(uint32_t what) {
    @autoreleasepool {
        mix = mix_for(what);
        return !mix || mixed[mix][SOLID] || build(mix, INTEGRATE, SOLID + 1, mixed[mix]) ? 0 : -1;
    }
}

static int32_t open_now(uint8_t *err, size_t cap) {
    static bool opened;
    if (opened) return 0;
    @autoreleasepool {
        // Asking for the default one goes by way of the window server, which takes 20 ms. Few Macs have more than one.
        NSArray<id<MTLDevice>> *all = MTLCopyAllDevices();
        device = all.count == 1 ? all[0] : MTLCreateSystemDefaultDevice();
        if (!device) return fail(err, cap, "this Mac has no Metal GPU available");
        queue = [device newCommandQueue];
        NSError *e = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:@(kernel_source) options:nil error:&e];
        if (!lib) return fail(err, cap, e.localizedDescription.UTF8String);
        library = lib;
        if (!build(0, INTEGRATE, PIPES, pipes)) return fail(err, cap, "the GPU program didn't compile");
        opened = true;
        return 0;
    }
}

// That takes a while, and so does reading a scene, so both can go on at once. The next `kiln_gpu_open` waits for this one.
static dispatch_block_t opening;
static uint8_t opening_said[512];
static int32_t opening_gave;
void kiln_gpu_ready(void) {
    if (device || opening) return;
    opening = dispatch_block_create_with_qos_class(0, QOS_CLASS_USER_INITIATED, 0, ^{ opening_gave = open_now(opening_said, sizeof opening_said); });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), opening);
}

int32_t kiln_gpu_open(uint8_t *err, size_t cap) {
    if (!opening) return open_now(err, cap);
    dispatch_block_wait(opening, DISPATCH_TIME_FOREVER);
    opening = nil;
    memcpy(err, opening_said, cap < sizeof opening_said ? cap : sizeof opening_said);
    return opening_gave;
}

void kiln_gpu_name(uint8_t *out, size_t cap) {
    @autoreleasepool { fail(out, cap, device.name.UTF8String); }
}

void kiln_gpu_driver(uint8_t *out, size_t cap) {
    @autoreleasepool { fail(out, cap, [@"Metal, macOS " stringByAppendingString:NSProcessInfo.processInfo.operatingSystemVersionString].UTF8String); }
}

// Every chip from the M3 on, which is Apple's ninth family, finds hits in hardware. Older ones only have the functions for it.
uint32_t kiln_gpu_traits(void) {
    return (device.hasUnifiedMemory ? SHARED_MEMORY : 0) | ([device supportsFamily:MTLGPUFamilyApple9] ? RAY_HARDWARE : 0);
}

static Class metalfx(void);

// Memory is always shared here, so there is no other way to leave out.
uint32_t kiln_gpu_shortcuts(void) { return SLIM_KERNELS | FIRST_HITS | TRIANGLES | WAVES | ([metalfx() supportsDevice:device] ? METALFX : 0) | (*oidn_path ? OIDN : 0); }

void kiln_gpu_use(uint32_t which) { shortcuts = which; }
uint32_t kiln_gpu_one_tree(void) { return shortcuts & WAVES ? 1 : 0; }

// Nothing is in flight after `settle`, so writing in place is safe.
// Asking a buffer for its `contents` keeps it until the next pool is emptied, and the threads that call have none.
// Work that nobody has waited for yet, the last of it. The processor may only touch what that uses after `settle`.
static id<MTLCommandBuffer> flying;
static _Atomic bool lost;    // whether any of it failed
static void settle(void) {
    [flying waitUntilCompleted];
    flying = nil;
}

// What `kiln_gpu_light` keeps from one picture to the next: the scene as its lamps see it, for so many of them, with those lamps; smaller
// textures; and what is around.
static id<MTLTexture> shades;
static size_t shaded;
static uint8_t shaded_by[MOST_BULBS * Bulb_SIZE];
static id<MTLBuffer> halves[4];    // of what is seen in half the size: the shape, how open that is, and which lamps reach it before and after neighbours are asked
static id<MTLBuffer> hollows, drops;      // how open each eighth place of the picture is, as far as it can see
static id<MTLBuffer> soft[9];      // for what a lens leaves out of focus: how wide points get, the picture in half the size with the same, tiles of that twice, and what is behind, in front, how much that covers, and all of it together
enum { LEFT_SIZE = 64 };
static id<MTLBuffer> left;         // what lamps want to know of each pixel
static bool lit;                   // whether the film has the light of this: the parameters, how many lamps there were and what they are, and the camera's lines
static uint8_t lit_by[Params_SIZE + 4 + MOST_BULBS * Bulb_SIZE], lined_by[Params_SIZE + Drawing_SIZE];
static bool lined;
static bool glass_known;           // whether `glass_there` has looked at this scene
static uint32_t dabbed;            // whether `dabs` has what lines need: 1, or 2 with the colour of what is there
static id<MTLBuffer> pictures;
static NSMutableDictionary<NSNumber *, id<MTLTexture>> *each_picture;    // by sheet
// What has changed in them since, from which byte to which.
enum { MOST_WET = 64 };
static size_t wet[MOST_WET][2], wets;
static id<MTLTexture> around[2];
static uint8_t met_for[Params_SIZE];    // what `kiln_gpu_ask` was told, until the scene changes
// Pictures that are still being made while the next ones are prepared: their pixels, and what each of them shows.
enum { SOON = 12 };
// `given` stays taken for as long as the encoder reads the pixels.
static struct { id<MTLBuffer> pixels, met; id<MTLCommandBuffer> by; dispatch_semaphore_t given; } soon[SOON];
static uint32_t next_soon, coming;

// While there are any, the GPU reads the scene of theirs, so what changes goes to another copy. Each knows the places where it has
// missed something, and what was at work when it was last the one to use. What moves is spread all over a large scene, so places
// that are far from each other stay apart: all that lies between them can be a hundred megabytes for every frame.
enum { COPIES = SOON + 1, PLACES = 64, NEAR = 1 << 14 };
typedef struct { id<MTLBuffer> b; id<MTLCommandBuffer> by; size_t n, at[PLACES][2]; } Copy;
static Copy copies[SCENE][COPIES];
static int current[SCENE];
static uint64_t launches, moved_at[SCENE];     // how much has been sent to the GPU, and how much of that when each went to the copy it has
static bool is_done(id<MTLCommandBuffer> cb) { return !cb || cb.status >= MTLCommandBufferStatusCompleted; }

// What the copy in use has yet to get from the one before it. Most of that is about to be replaced, so it waits until someone looks.
static struct { id<MTLBuffer> from; size_t n, at[PLACES * 2][2]; } owed[SCENE];
static bool owing;
static void bring(int slot, size_t a, size_t b) { memcpy((char *)scene[slot].contents + a, (const char *)owed[slot].from.contents + a, b - a); }
static void catch_up(void) {
    if (!owing) return;
    @autoreleasepool {
        for (int slot = 0; slot < SCENE; slot++) {
            for (size_t i = 0; i < owed[slot].n; i++) bring(slot, owed[slot].at[i][0], owed[slot].at[i][1]);
            owed[slot].n = 0;
            owed[slot].from = nil;
        }
    }
    owing = false;
}
// Which of those places has all of this, or -1 if none has any of it. What only has a part of it is brought now.
static int owes(int slot, size_t a, size_t b) {
    for (size_t i = 0; i < owed[slot].n; i++) {
        size_t *p = owed[slot].at[i];
        if (p[0] <= a && p[1] >= b) return (int)i;
        if (p[0] >= b || p[1] <= a) continue;
        bring(slot, p[0], p[1]);
        size_t *last = owed[slot].at[--owed[slot].n];
        p[0] = last[0]; p[1] = last[1];
        i--;
    }
    return -1;
}
// Someone writes this part of place `i`, so only what is left and right of it is still missing.
static void pay(int slot, int i, size_t a, size_t b) {
    size_t *p = owed[slot].at[i], end = p[1];
    p[1] = a;
    if (end > b) {
        if (owed[slot].n < PLACES * 2) { size_t *q = owed[slot].at[owed[slot].n++]; q[0] = b; q[1] = end; } else bring(slot, b, end);
    }
}

static void move_on(int slot) {
    Copy *all = copies[slot], *now = all + current[slot];
    if (now->b != scene[slot]) {
        for (int i = 0; i < COPIES; i++) all[i] = (Copy){0};
        now->b = scene[slot];
    }
    now->by = flying;
    int k = -1;
    for (int i = 0; i < COPIES && k < 0; i++) if (i != current[slot] && all[i].b && is_done(all[i].by)) k = i;
    for (int i = 0; i < COPIES && k < 0; i++) if (i != current[slot] && !all[i].b) k = i;
    if (k < 0) { settle(); return; }
    Copy *to = all + k;
    size_t len = scene[slot].length;
    if (!to->b) *to = (Copy){[device newBufferWithLength:len options:MTLResourceStorageModeShared], nil, 1, {{0, len}}};
    if (!to->b) { settle(); return; }
    // Places can lie over each other, as they grow. Then a part that was paid in one would still be owed in the other.
    size_t n = 0, (*at)[2] = owed[slot].at;
    for (size_t i = 0; i < to->n; i++) {
        size_t a = to->at[i][0], b = to->at[i][1];
        for (size_t j = 0; j < n; j++) if (at[j][0] <= b && at[j][1] >= a) {
            if (at[j][0] < a) a = at[j][0];
            if (at[j][1] > b) b = at[j][1];
            n--;
            at[j][0] = at[n][0]; at[j][1] = at[n][1];
            j = -1;
        }
        at[n][0] = a; at[n++][1] = b;
    }
    owed[slot].n = n;
    owed[slot].from = now->b;
    owing = true;
    to->n = 0;
    to->by = nil;
    current[slot] = k;
    scene[slot] = to->b;
}
static void missed(int slot, size_t at, size_t len) {
    for (int i = 0; i < COPIES; i++) {
        Copy *c = &copies[slot][i];
        if (!c->b || c->b == scene[slot]) continue;
        // It joins the place next to it, or the nearest if there are too many.
        size_t k = c->n, least = c->n < PLACES ? NEAR : SIZE_MAX;
        for (size_t j = 0; j < c->n; j++) {
            size_t *p = c->at[j], away = at > p[1] ? at - p[1] : p[0] > at + len ? p[0] - at - len : 0;
            if (away < least) { least = away; k = j; }
        }
        size_t *p = c->at[k];
        if (k == c->n) { c->n++; p[0] = at; p[1] = at + len; }
        else { if (at < p[0]) p[0] = at; if (at + len > p[1]) p[1] = at + len; }
    }
}

static int32_t send(int slot, size_t at, const void *data, size_t len) {
    @autoreleasepool {
        if (!coming) settle();
        memset(met_for, 0, sizeof met_for);
        if (!scene[slot] || scene[slot].length < at + len) {
            // Metal refuses empty buffers. A scene without lights still needs something bound.
            id<MTLBuffer> b = [device newBufferWithLength:at + len + (at + len) / 4 + 256 options:MTLResourceStorageModeShared];
            if (!b) return -1;
            catch_up();
            if (at) memcpy(b.contents, scene[slot].contents, at < scene[slot].length ? at : scene[slot].length);
            scene[slot] = b;
            for (int i = 0; i < COPIES; i++) copies[slot][i] = (Copy){0};
        } else {
            if (!len) return 0;
            int k = owes(slot, at, at + len);
            if (!memcmp((char *)(k < 0 ? scene[slot] : owed[slot].from).contents + at, data, len)) return 0;
            if (moved_at[slot] != launches && !is_done(flying)) { catch_up(); move_on(slot); moved_at[slot] = launches; k = owes(slot, at, at + len); }
            if (k >= 0) pay(slot, k, at, at + len);
        }
        memcpy((char *)scene[slot].contents + at, data, len);
        missed(slot, at, len);
        lit = lined = glass_known = false;
        if (slot == TRIS) rebent = true;
        if (slot == TRIS || slot == INSTANCES) { forget_drawn(); shaded = 0; }
        if (slot == SHEETS || (slot == TEXELS && wets == MOST_WET)) pictures = nil;
        else if (slot == TEXELS) { wet[wets][0] = at; wet[wets++][1] = at + len; }
        return 0;
    }
}

// Everything of the scene that only ever grows goes, and its copies with it. What is at work keeps its own.
void kiln_gpu_start_over(void) {
    @autoreleasepool {
        catch_up();
        const int grown[] = {NODES, TRIS, NORMALS, PAINTS};
        for (int i = 0; i < 4; i++) {
            scene[grown[i]] = nil;
            for (int k = 0; k < COPIES; k++) copies[grown[i]][k] = (Copy){0};
        }
    }
}

int32_t kiln_gpu_begin(uint32_t width, uint32_t height) {
    @autoreleasepool {
        settle();
        lit = lined = false;
        NSUInteger size = (NSUInteger)width * height * 16;
        if ((film_width != width || film_height != height) && other.w == width && other.h == height) trade();
        if (!have_film(width, height)) return -1;
        // Whoever makes the film this small doesn't need it any more.
        if (width * height <= 64) { for (int i = 0; i < FILM; i++) other.all[i] = nil; other.w = other.h = 0; bore = little = chosen = moved = known_seen = seen[0] = seen[1] = seen[2] = nil; for (int i = 0; i < VIEWS; i++) what[i] = depth[i] = nil; forget_drawn(); oidn_forget(); }
        counts = nil;
        sharp = false;
        little = nil;
        memset(film.contents, 0, size);
        for (int i = 0; i < 2; i++) if (guides[i]) memset(guides[i].contents, 0, size);
        if (cover) memset(cover.contents, 0, cover.length);
        return 0;
    }
}

// The kernel to use, for the scene at hand.
static id<MTLComputePipelineState> pipe_for(int pipe) {
    __strong id<MTLComputePipelineState> *all = mix && pipe <= SOLID ? mixed[mix] : pipes;
    if (!all[pipe]) build(all == pipes ? 0 : mix, pipe, pipe + 1, all);
    return all[pipe];
}

// Everything a kernel that traces gets after its parameters: the scene, with three more buffers in between.
#define BOUND 15
#define ITS_SCENE(a, b, c, ...) {scene[0], scene[1], scene[2], scene[3], scene[4], scene[5], a, b, c, scene[6], scene[7], scene[8], scene[9], scene[10], known_seen ?: scene[NODES], ##__VA_ARGS__}

static id<MTLRenderPipelineState> drawer;
static id<MTLDepthStencilState> nearer;

static bool can_draw_with(int view, uint32_t w, uint32_t h) {
    if (!drawer) {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [library newFunctionWithName:@"cornerMain"];
        d.fragmentFunction = [library newFunctionWithName:@"seenMain"];
        d.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint;
        d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        if (d.vertexFunction && d.fragmentFunction) drawer = [device newRenderPipelineStateWithDescriptor:d error:nil];
        MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new];
        z.depthCompareFunction = MTLCompareFunctionGreater;
        z.depthWriteEnabled = YES;
        nearer = [device newDepthStencilStateWithDescriptor:z];
        if (!drawer || !nearer) return false;
    }
    if (what[view].width != w || what[view].height != h) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG32Uint width:w height:h mipmapped:NO];
        t.usage = MTLTextureUsageRenderTarget;
        t.storageMode = MTLStorageModePrivate;
        what[view] = [device newTextureWithDescriptor:t];
        t.pixelFormat = MTLPixelFormatDepth32Float;
        // Nobody reads it afterwards, so Apple's chips needn't have it in memory at all.
        if ([device supportsFamily:MTLGPUFamilyApple1]) t.storageMode = MTLStorageModeMemoryless;
        depth[view] = [device newTextureWithDescriptor:t];
    }
    return what[view] && depth[view];
}

// Has the first `places` of `PLACE` drawn for this camera, if that can be, and says so in `p`. The next kernels get it.
// Kernels that come one after the other share an encoder, as starting one takes a while. Anything else ends it first.
static id<MTLComputeCommandEncoder> kernels;
static void end_kernels(void) {
    [kernels endEncoding];
    kernels = nil;
}

static void draw_all(id<MTLRenderCommandEncoder> enc) {
    [enc setVertexBuffer:scene[TRIS] offset:0 atIndex:2];
    [enc setVertexBuffer:scene[INSTANCES] offset:0 atIndex:4];
    for (size_t i = 0, n; i < instances; i += n) {
        n = alike(i);
        if (runs[i * 2 + 1]) [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:runs[i * 2] * 3 vertexCount:runs[i * 2 + 1] * 3 instanceCount:n baseInstance:i];
    }
}

// All four of `PLACE` at once, on chips that keep a tile's samples at hand. Nothing but the result gets to memory.
static bool see_all(id<MTLCommandBuffer> cb, const uint32_t *p, id<MTLBuffer> to) {
    static id<MTLRenderPipelineState> four, out;
    static id<MTLTexture> colours, depths;
    static bool tried;
    if (!tried && [device supportsFamily:MTLGPUFamilyApple5] && [device supportsTextureSampleCount:4]) {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [library newFunctionWithName:@"cornerMain"];
        d.fragmentFunction = [library newFunctionWithName:@"seenMain"];
        d.rasterSampleCount = 4;
        d.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint;
        d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        four = [device newRenderPipelineStateWithDescriptor:d error:nil];
        MTLTileRenderPipelineDescriptor *t = [MTLTileRenderPipelineDescriptor new];
        t.tileFunction = [library newFunctionWithName:@"copySeenMain"];
        t.rasterSampleCount = 4;
        t.colorAttachments[0].pixelFormat = MTLPixelFormatRG32Uint;
        t.threadgroupSizeMatchesTileSize = YES;
        if (t.tileFunction) out = [device newRenderPipelineStateWithTileDescriptor:t options:0 reflection:nil error:nil];
    }
    tried = true;
    if (!four || !out) return false;
    uint32_t w = p[WIDTH], h = p[HEIGHT];
    if (colours.width != w || colours.height != h) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG32Uint width:w height:h mipmapped:NO];
        t.textureType = MTLTextureType2DMultisample;
        t.sampleCount = 4;
        t.usage = MTLTextureUsageRenderTarget;
        t.storageMode = MTLStorageModeMemoryless;
        colours = [device newTextureWithDescriptor:t];
        t.pixelFormat = MTLPixelFormatDepth32Float;
        depths = [device newTextureWithDescriptor:t];
    }
    if (!colours || !depths) return false;
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    d.colorAttachments[0].texture = colours;
    d.colorAttachments[0].loadAction = MTLLoadActionClear;
    d.colorAttachments[0].storeAction = MTLStoreActionDontCare;
    d.colorAttachments[0].clearColor = MTLClearColorMake(0xffffffffu, 0xffffffffu, 0, 0);
    d.depthAttachment.texture = depths;
    d.depthAttachment.loadAction = MTLLoadActionClear;
    d.depthAttachment.storeAction = MTLStoreActionDontCare;
    d.depthAttachment.clearDepth = 0;
    // `PLACE` in the kernel.
    const MTLSamplePosition places[4] = {{0.5f, 0.5f}, {0.625f, 0.125f}, {0.125f, 0.6875f}, {0.875f, 0.8125f}};
    [d setSamplePositions:places count:4];
    uint32_t own[Params_SIZE / 4];
    memcpy(own, p, sizeof own);
    own[BATCH] = 0;
    end_kernels();
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:d];
    [enc setRenderPipelineState:four];
    [enc setDepthStencilState:nearer];
    [enc setVertexBytes:own length:sizeof own atIndex:0];
    draw_all(enc);
    [enc setRenderPipelineState:out];
    [enc setTileBytes:own length:sizeof own atIndex:0];
    [enc setTileBuffer:to offset:0 atIndex:1];
    [enc dispatchThreadsPerTile:MTLSizeMake(enc.tileWidth, enc.tileHeight, 1)];
    [enc endEncoding];
    return true;
}

// What of a scene matters here, by where it is in the kernel's structs.
enum { TO_WORLD = PLACING, OF_ROOT = 96, OF_MATERIAL = 100, OF_FLAGS = 108, IS_SHEER = 16, SEE_THROUGH = 32, CUTOFF = 40 };
static const float *at_bytes(const id<MTLBuffer> b, size_t at) { catch_up(); return (const float *)((const char *)b.contents + at); }

// How far ahead the corners of these boxes go, which `to` puts in their place.
static float furthest(const uint32_t *p, const float *box, int n, const float *to) {
    const float *f = (const float *)p;
    float most = 0;
    for (int i = 0; i < n * 8; i++) {
        const float *lo = box + (i & 8), *hi = lo + 4;
        float v[3], w[3], far = 0;
        for (int x = 0; x < 3; x++) v[x] = w[x] = (i >> x & 1 ? hi : lo)[x];
        if (to) for (int x = 0; x < 3; x++) w[x] = to[x] * v[0] + to[3 + x] * v[1] + to[6 + x] * v[2] + to[9 + x];
        for (int x = 0; x < 3; x++) far += (w[x] - f[8 + x]) * f[20 + x];
        if (far < INFINITY) most = fmaxf(most, far);
    }
    return most;
}

// Without perspective nothing says how far depth goes, so that has to be found out.
static void gauge(uint32_t *p) {
    // One over how far the furthest thing is.
    float most = 0;
    if (!(p[ROOT] >> 28)) most = furthest(p, at_bytes(scene[NODES], (size_t)p[ROOT] * Node_SIZE), 2, NULL);
    // A single thing has no tree above it.
    else for (size_t i = 0; i < instances; i++) {
        const uint32_t *it = (const uint32_t *)at_bytes(scene[INSTANCES], i * Instance_SIZE);
        const float *to = (const float *)it + TO_WORLD / 4;
        if (!(it[OF_ROOT / 4] >> 28)) { most = fmaxf(most, furthest(p, at_bytes(scene[NODES], (size_t)it[OF_ROOT / 4] * Node_SIZE), 2, to)); continue; }
        for (uint32_t k = 0; k < runs[i * 2 + 1]; k++) {
            const float *t = at_bytes(scene[TRIS], (size_t)(runs[i * 2] + k) * Tri_SIZE);
            for (int c = 0; c < 3; c++) {
                float v[8];
                for (int x = 0; x < 3; x++) v[x] = v[4 + x] = t[x] + (c ? t[c * 3 + x] : 0);
                most = fmaxf(most, furthest(p, v, 1, to));
            }
        }
    }
    float k = 1 / (most * 1.001f + 1e-6f);
    memcpy(p + MEMORY, &k, 4);
}

static void see(id<MTLCommandBuffer> cb, int view, uint32_t *p, int places) {
    p[DRAWN] = 0;
    // Only reports know how to look at what lies flat.
    const bool flat = view == FOR_REPORT && p[FLAT] == 1;
    uint32_t round[Params_SIZE / 4];
    memcpy(round, p, sizeof round);
    if (flat) round[FLAT] = 0;
    if (!can_draw(round)) return;
    uint32_t w = p[WIDTH], h = p[HEIGHT];
    if (!is_drawn(view, p, places)) {
        NSUInteger layer = (NSUInteger)w * h * 8;
        if (!can_draw_with(view, w, h)) return;
        if (seen[view].length < layer * places) seen[view] = [device newBufferWithLength:layer * places options:MTLResourceStorageModePrivate];
        if (!seen[view]) return;
        uint32_t own[Params_SIZE / 4];
        memcpy(own, p, sizeof own);
        if (flat) gauge(own);
        bool all = places == 4 && see_all(cb, p, seen[view]);
        for (int k = 0; k < places && !all; k++) {
            own[BATCH] = k;
            MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
            d.colorAttachments[0].texture = what[view];
            d.colorAttachments[0].loadAction = MTLLoadActionClear;
            d.colorAttachments[0].storeAction = MTLStoreActionStore;
            d.colorAttachments[0].clearColor = MTLClearColorMake(0xffffffffu, 0xffffffffu, 0, 0);
            d.depthAttachment.texture = depth[view];
            d.depthAttachment.loadAction = MTLLoadActionClear;
            d.depthAttachment.storeAction = MTLStoreActionDontCare;
            d.depthAttachment.clearDepth = 0;
            end_kernels();
            id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:d];
            [enc setRenderPipelineState:drawer];
            [enc setDepthStencilState:nearer];
            [enc setVertexBytes:own length:sizeof own atIndex:0];
            draw_all(enc);
            [enc endEncoding];
            end_kernels();
            id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
            [copy copyFromTexture:what[view] sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:seen[view] destinationOffset:k * layer destinationBytesPerRow:w * 8 destinationBytesPerImage:layer];
            [copy endEncoding];
        }
        memcpy(drawn[view].p, p, sizeof own);
        drawn[view].places = places;
    }
    p[DRAWN] = places;
    known_seen = seen[view];
}

// Does `w` by `h` pixels, or those in the list that starts at number `from` of `list`.
static void encode_any(id<MTLCommandBuffer> cb, int pipe, const void *params, size_t len, int n, const id<MTLBuffer> __unsafe_unretained *b, uint32_t w, uint32_t h, id<MTLBuffer> list, uint32_t from) {
    if (!kernels) kernels = [cb computeCommandEncoder];
    // Only these leave the film as it is, or put light on it.
    if (!((pipe >= GROUND && pipe <= GLASS) || (pipe >= AGREE && pipe <= SPILL_UP) || pipe == DEVELOP || pipe == FIRST_HIT || pipe == DRAW || pipe == EDGES || pipe == INK)) lit = lined = false;
    id<MTLComputeCommandEncoder> enc = kernels;
    id<MTLComputePipelineState> p = pipe_for(pipe);
    [enc setComputePipelineState:p];
    [enc setBytes:params length:len atIndex:0];
    for (int i = 0; i < n; i++) [enc setBuffer:b[i] offset:0 atIndex:i + 1];
    // A tile past a kernel's limit gives garbage without an error.
    NSUInteger side = pipe <= SOLID ? RAYS_WIDE : BLUR_WIDE;
    while (side * side > p.maxTotalThreadsPerThreadgroup) side /= 2;
    if (list) [enc dispatchThreadgroupsWithIndirectBuffer:list indirectBufferOffset:from * 4 threadsPerThreadgroup:MTLSizeMake(RAYS_WIDE, TALL, 1)];
    else [enc dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(side, side, 1)];
}
static void encode(id<MTLCommandBuffer> cb, int pipe, const void *params, size_t len, int n, const id<MTLBuffer> __unsafe_unretained *b, uint32_t w, uint32_t h) { encode_any(cb, pipe, params, len, n, b, w, h, nil, 0); }
static void encode_list(id<MTLCommandBuffer> cb, int pipe, const void *params, size_t len, int n, const id<MTLBuffer> __unsafe_unretained *b, id<MTLBuffer> list, uint32_t from) { encode_any(cb, pipe, params, len, n, b, 0, 0, list, from); }

// Goes on while the GPU works. The next `finish` says whether that went well.
static void launch(id<MTLCommandBuffer> cb) {
    [cb addCompletedHandler:^(id<MTLCommandBuffer> done) { if (done.status != MTLCommandBufferStatusCompleted) lost = true; }];
    end_kernels();
    catch_up();
    [cb commit];
    launches++;
    flying = cb;
}
static int32_t finish(id<MTLCommandBuffer> cb, uint8_t *err, size_t cap) {
    end_kernels();
    catch_up();
    [cb commit];
    [cb waitUntilCompleted];
    flying = nil;
    if (cb.status == MTLCommandBufferStatusCompleted && !atomic_exchange(&lost, false)) return 0;
    forget_drawn();
    return fail(err, cap, cb.error.localizedDescription.UTF8String ?: "the GPU stopped");
}

// Runs a kernel that traces the scene, for a whole picture.
static int32_t run(int pipe, const void *params, id<MTLBuffer> out, uint8_t *err, size_t cap) {
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        const uint32_t *size = params;
        const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(out, out, out);
        encode(cb, pipe, params, Params_SIZE, BOUND, b, size[WIDTH], size[HEIGHT]);
        return finish(cb, err, cap);
    }
}

// Paths that go on together, a bounce at a time. More fill the GPU better, and each takes 250 bytes.
enum { TOGETHER = 256 * 1024, EARLY = 9, GO = 0, IN_LAYERS, ASKING, LISTS };
static id<MTLBuffer> path_rays, path_mets, path_walks, path_asked, path_coats, path_lists[LISTS + 1], path_tally, path_turns;

static bool wander(id<MTLCommandBuffer> cb, uint32_t *p, size_t n) {
    const int one = p[ROOT] & ONE_TREE ? 1 : 0;    // the kernel for that comes right after the other
    if (one) p[ROOT] -= ONE_TREE;
    size_t paths = 0, most = 0;
    // Each unit's paths come right after those of the one before.
    uint32_t *unit = units.contents;
    for (size_t i = 0, k = 0; i < n; i++, k++) {
        size_t own = unit[i * 4 + 2] * RAYS_WIDE * TALL;
        if (k == UNITS || most + own > TOGETHER) most = k = 0;
        unit[i * 4 + 3] = (uint32_t)most;
        most += own;
        if (most > paths) paths = most;
    }
    if (path_rays.length < paths * PATH_RAY) path_rays = path_coats = nil;
    if (!path_rays || (mix & WITH_LAYERS && !path_coats)) {
        __block bool well = true;
        id<MTLBuffer> (^make)(size_t) = ^(size_t each) { id<MTLBuffer> b = [device newBufferWithLength:paths * each options:MTLResourceStorageModePrivate]; well = well && b; return b; };
        path_rays = make(PATH_RAY); path_mets = make(PATH_MET); path_walks = make(PATH_WALK); path_asked = make(PATH_ASKED);
        if (mix & WITH_LAYERS) path_coats = make(PATH_COAT);
        for (int i = 0; i <= LISTS; i++) path_lists[i] = make(4);
        path_tally = [device newBufferWithLength:LISTS * 4 options:MTLResourceStorageModeShared];
        path_turns = [device newBufferWithLength:LISTS * 32 options:MTLResourceStorageModePrivate];
        if (!well || !path_tally || !path_turns) { path_rays = nil; return false; }
    }
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeConcurrent];
    const MTLSize group = MTLSizeMake(RAYS_WIDE * TALL, 1, 1);
    const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(path_rays, path_walks, path_mets);
    for (size_t at = 0, many; at < n; at += many) {
        for (many = 1; at + many < n && unit[(at + many) * 4 + 3];) many++;
        [enc setBytes:p length:Params_SIZE atIndex:0];
        for (int i = 0; i < BOUND; i++) [enc setBuffer:b[i] offset:0 atIndex:i + 1];
        void (^then)(int) = ^(int pipe) { [enc memoryBarrierWithScope:MTLBarrierScopeBuffers]; [enc setComputePipelineState:pipe_for(pipe)]; };
        // Turns how many are on every `by`th list from `from` on into work.
        void (^tally)(uint32_t, uint32_t, int) = ^(uint32_t from, uint32_t by, int many) {
            uint32_t which[2] = {from, by};
            then(TALLY);
            [enc setBytes:which length:8 atIndex:0];
            [enc setBuffer:path_tally offset:0 atIndex:1];
            [enc setBuffer:path_turns offset:0 atIndex:2];
            [enc dispatchThreads:MTLSizeMake(many, 1, 1) threadsPerThreadgroup:MTLSizeMake(many, 1, 1)];
            [enc setBytes:p length:Params_SIZE atIndex:0];
            for (int i = 0; i < 2; i++) [enc setBuffer:scene[i] offset:0 atIndex:i + 1];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
        };
        void (^each)(int, int) = ^(int pipe, int list) {
            [enc setComputePipelineState:pipe_for(pipe)];
            [enc dispatchThreadgroupsWithIndirectBuffer:path_turns indirectBufferOffset:list * 32 + (pipe == SEEK + one || pipe == BLOCK + one ? 16 : 0) threadsPerThreadgroup:group];
        };
        then(SET_OFF);
        [enc setBuffer:units offset:at * Unit_SIZE atIndex:9];
        [enc setBuffer:units offset:at * Unit_SIZE atIndex:22];
        [enc setBuffer:path_tally offset:0 atIndex:16];
        [enc setBuffer:path_lists[GO] offset:0 atIndex:17];
        [enc setBuffer:path_lists[IN_LAYERS] offset:0 atIndex:18];
        [enc setBuffer:path_asked offset:0 atIndex:20];
        [enc setBuffer:path_lists[ASKING] offset:0 atIndex:21];
        [enc setBuffer:path_coats ?: path_mets offset:0 atIndex:23];
        [enc setBuffer:path_turns offset:0 atIndex:24];
        [enc dispatchThreads:MTLSizeMake(many * RAYS_WIDE * TALL, 1, 1) threadsPerThreadgroup:group];
        tally(GO, 1, LISTS);
        [enc setBuffer:path_mets offset:0 atIndex:9];
        // Then `restMain` does what is left, unless that is next to nothing anyway.
        const uint32_t all = p[BOUNCES] + 1, waves = all <= EARLY + 1 && p[FLAT] != 2 ? all : EARLY;
        for (uint32_t i = 0; i < waves; i++) {
            // Who goes on is on one list, and who still will afterwards on another.
            [enc setBuffer:path_lists[i & 1 ? LISTS : GO] offset:0 atIndex:17];
            [enc setBuffer:path_lists[i & 1 ? GO : LISTS] offset:0 atIndex:19];
            each(SEEK + one, GO);
            if (mix & WITH_LAYERS) {
                tally(IN_LAYERS, 1, 1);
                each(COAT, IN_LAYERS);
            }
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            each(STRIDE, GO);
            tally(GO, 2, 2);
            // Beside the next `seek`, as they don't touch the same things.
            each(BLOCK + one, ASKING);
        }
        if (waves != all) {
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            [enc setBuffer:path_lists[waves & 1 ? LISTS : GO] offset:0 atIndex:17];
            // It takes the tree of trees.
            uint32_t own[Params_SIZE / 4];
            memcpy(own, p, sizeof own);
            if (one) own[ROOT] = p[MEMORY];
            [enc setBytes:own length:sizeof own atIndex:0];
            each(REST, GO);
            [enc setBytes:p length:Params_SIZE atIndex:0];
        }
        then(HARVEST);
        [enc setBuffer:path_walks offset:0 atIndex:1];
        [enc setBuffer:slots offset:0 atIndex:2];
        [enc setBuffer:rays offset:at * 8 atIndex:3];
        [enc setBuffer:units offset:at * Unit_SIZE atIndex:4];
        [enc dispatchThreads:MTLSizeMake(many * RAYS_WIDE * TALL, 1, 1) threadsPerThreadgroup:group];
        then(GATHER);
        p[BATCH] = (uint32_t)many;
        [enc setBytes:p length:Params_SIZE atIndex:0];
        [enc setBuffer:slots offset:0 atIndex:1];
        [enc setBuffer:units offset:at * Unit_SIZE atIndex:2];
        [enc setBuffer:film offset:0 atIndex:3];
        for (int i = 0; i < 2; i++) [enc setBuffer:guides[i] ?: film offset:0 atIndex:4 + i];
        [enc setBuffer:cover ?: film offset:0 atIndex:6];
        [enc dispatchThreadgroups:MTLSizeMake(many, 1, 1) threadsPerThreadgroup:MTLSizeMake(RAYS_WIDE, TALL, 1)];
    }
    [enc endEncoding];
    return true;
}

// Traces units and adds them to the film. `traced` receives how many rays each took.
int32_t kiln_gpu_samples(const void *params, const void *list, size_t n, uint32_t *traced, size_t traced_len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        uint32_t p[Params_SIZE / 4];
        memcpy(p, params, sizeof p);
        bool guided = p[GUIDES];
        for (int i = 0; i < 2 && guided; i++) if (!guides[i]) {
            guides[i] = [device newBufferWithLength:film.length options:MTLResourceStorageModeShared];
            if (guides[i]) memset(guides[i].contents, 0, film.length);
        }
        if (p[CLEAR] && !cover) {
            cover = [device newBufferWithLength:film.length / 4 options:MTLResourceStorageModeShared];
            if (!cover) return fail(err, cap, "out of GPU memory");
            memset(cover.contents, 0, cover.length);
        }
        if (!slots) slots = [device newBufferWithLength:UNITS * SLOT_SIZE options:MTLResourceStorageModePrivate];
        if (units.length < n * Unit_SIZE) {
            units = [device newBufferWithLength:n * Unit_SIZE options:MTLResourceStorageModeShared];
            rays = [device newBufferWithLength:n * 8 options:MTLResourceStorageModeShared];
        }
        if (!slots || !units || !rays || (guided && !(guides[0] && guides[1]))) return fail(err, cap, "out of GPU memory");
        memcpy(units.contents, list, n * Unit_SIZE);
        memset(rays.contents, 0, rays.length);
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        end_kernels();
        const bool waves = shortcuts & WAVES;
        if (waves && !wander(cb, p, n)) return fail(err, cap, "out of GPU memory");
        id<MTLComputeCommandEncoder> enc = waves ? nil : [cb computeCommandEncoder];
        for (size_t at = 0; at < n && !waves; at += UNITS) {
            p[BATCH] = (uint32_t)(n - at < UNITS ? n - at : UNITS);
            [enc setBytes:p length:sizeof p atIndex:0];
            MTLSize groups = MTLSizeMake(p[BATCH], 1, 1), tile = MTLSizeMake(RAYS_WIDE, TALL, 1);
            const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(slots, rays, units);
            [enc setComputePipelineState:pipe_for(INTEGRATE)];
            for (int i = 0; i < BOUND; i++) [enc setBuffer:b[i] offset:i == 8 ? at * Unit_SIZE : i == 7 ? at * 8 : 0 atIndex:i + 1];
            [enc dispatchThreadgroups:groups threadsPerThreadgroup:tile];
            [enc setComputePipelineState:pipes[GATHER]];
            [enc setBuffer:slots offset:0 atIndex:1];
            [enc setBuffer:units offset:at * Unit_SIZE atIndex:2];
            [enc setBuffer:film offset:0 atIndex:3];
            for (int i = 0; i < 2; i++) [enc setBuffer:guides[i] ?: film offset:0 atIndex:4 + i];
            [enc setBuffer:cover ?: film offset:0 atIndex:6];
            [enc dispatchThreadgroups:groups threadsPerThreadgroup:tile];
        }
        [enc endEncoding];
        int32_t r = finish(cb, err, cap);
        memcpy(traced, rays.contents, (n * 2 < traced_len ? n * 2 : traced_len) * 4);
        return r;
    }
}

// Says how many samples each tile has. Comes before `denoise` and `develop`.
int32_t kiln_gpu_count(const uint32_t *list, size_t n) {
    @autoreleasepool {
        settle();
        clean = nil;
        if (!counts) counts = [device newBufferWithLength:n * 4 options:MTLResourceStorageModeShared];
        if (!counts) return -1;
        memcpy(counts.contents, list, n * 4);
        return 0;
    }
}

// Draws: colours in steps onto the film unless the light is real, and lines beside it. `how` is a `Drawing`.
// ---- Drawings in plain colours without lines, by laying triangles over each other. See `leafMain` in the kernel.

typedef struct { uint32_t tri, inst; } Sheet_;
typedef struct { float n[3], from, to; size_t many; } Pile;    // sheets that lie one on top of the other, and how far they are
enum { PILES = 32, MOST_SHEER = 1 << 21 };

// The see-through triangles from the back to the front, or false if that isn't the same for all pixels.
static bool lay_out(const uint32_t *p, id<MTLBuffer> __strong *out, size_t *count) {
    const float *f = (const float *)p, *eye = f + 8, *ahead = f + 20;
    size_t all = 0;
    *count = 0;
    for (size_t i = 0; i < instances; i++) {
        const uint32_t *it = (const uint32_t *)at_bytes(scene[INSTANCES], i * Instance_SIZE);
        const float *m = at_bytes(scene[MATERIALS], (size_t)it[OF_MATERIAL / 4] * Material_SIZE);
        if (runs[i * 2 + 1] && m[SEE_THROUGH / 4] > 0) return false;
        if (it[OF_FLAGS / 4] & IS_SHEER && m[CUTOFF / 4] < 0) all += runs[i * 2 + 1];
    }
    if (!all) return true;
    if (all > MOST_SHEER) return false;
    static uint32_t *room;
    static size_t fits;
    if (fits < all) { free(room); room = malloc(all * 2 * 16); fits = room ? all : 0; if (!room) return false; }
    typedef struct { uint32_t key, tri, inst, pile; } Entry;
    Entry *e = (Entry *)room, *spare = e + all;
    Pile piles[PILES];
    int many = 0, last = 0;
    size_t n = 0;
    for (size_t i = 0; i < instances; i++) {
        const uint32_t *it = (const uint32_t *)at_bytes(scene[INSTANCES], i * Instance_SIZE);
        if (!(it[OF_FLAGS / 4] & IS_SHEER) || at_bytes(scene[MATERIALS], (size_t)it[OF_MATERIAL / 4] * Material_SIZE)[CUTOFF / 4] >= 0) continue;
        const float *w = (const float *)it + TO_WORLD / 4;
        for (uint32_t k = 0; k < runs[i * 2 + 1]; k++) {
            uint32_t tri = runs[i * 2] + k;
            const float *t = at_bytes(scene[TRIS], (size_t)tri * Tri_SIZE);
            float a[3], b[3], c[3], g[3];
            for (int x = 0; x < 3; x++) {
                a[x] = w[x] * t[0] + w[3 + x] * t[1] + w[6 + x] * t[2] + w[9 + x] - eye[x];
                b[x] = w[x] * t[3] + w[3 + x] * t[4] + w[6 + x] * t[5];
                c[x] = w[x] * t[6] + w[3 + x] * t[7] + w[6 + x] * t[8];
            }
            for (int x = 0; x < 3; x++) g[x] = b[(x + 1) % 3] * c[(x + 2) % 3] - b[(x + 2) % 3] * c[(x + 1) % 3];
            float len = sqrtf(g[0] * g[0] + g[1] * g[1] + g[2] * g[2]);
            if (!(len > 0)) continue;
            // From the side there is nothing to see of it.
            float facing = (g[0] * ahead[0] + g[1] * ahead[1] + g[2] * ahead[2]) / len;
            if (facing < 0) { len = -len; facing = -facing; }
            if (p[FLAT] && facing < 1e-5f) continue;
            for (int x = 0; x < 3; x++) g[x] /= len;
            for (int tried = 0; tried <= many; tried++, last = last + 1 >= many ? 0 : last + 1)
                if (tried < many && piles[last].n[0] * g[0] + piles[last].n[1] * g[1] + piles[last].n[2] * g[2] > 0.99999f) break;
                else if (tried == many) {
                    if (many == PILES) return false;
                    piles[last = many++] = (Pile){{g[0], g[1], g[2]}, INFINITY, -INFINITY, 0};
                    break;
                }
            Pile *q = piles + last;
            float far = a[0] * ahead[0] + a[1] * ahead[1] + a[2] * ahead[2], fb = far + b[0] * ahead[0] + b[1] * ahead[1] + b[2] * ahead[2], fc = far + c[0] * ahead[0] + c[1] * ahead[1] + c[2] * ahead[2];
            q->from = fminf(q->from, fminf(far, fminf(fb, fc)));
            q->to = fmaxf(q->to, fmaxf(far, fmaxf(fb, fc)));
            q->many++;
            // How far the sheet is from the eye decides what is in front, wherever one looks. The furthest goes first.
            float off = a[0] * q->n[0] + a[1] * q->n[1] + a[2] * q->n[2];
            if (!p[FLAT]) off = fabsf(off);
            uint32_t key;
            memcpy(&key, &off, 4);
            key = key >> 31 ? key : ~key & 0x7fffffffu;
            e[n++] = (Entry){key, tri, (uint32_t)i, (uint32_t)last};
        }
    }
    // One pile goes after the other if they are apart.
    size_t first[PILES];
    for (int i = 0; i < many; i++) {
        first[i] = 0;
        for (int k = 0; k < many; k++) {
            if (k == i) continue;
            if (piles[k].from < piles[i].to && piles[i].from < piles[k].to) return false;
            if (piles[k].from + piles[k].to > piles[i].from + piles[i].to || (piles[k].from + piles[k].to == piles[i].from + piles[i].to && k < i)) first[i] += piles[k].many;
        }
    }
    for (int shift = 0; shift < 32; shift += 8) {
        size_t start[257] = {0};
        for (size_t i = 0; i < n; i++) start[(e[i].key >> shift & 255) + 1]++;
        for (int i = 0; i < 256; i++) start[i + 1] += start[i];
        for (size_t i = 0; i < n; i++) spare[start[e[i].key >> shift & 255]++] = e[i];
        Entry *was = e; e = spare; spare = was;
    }
    id<MTLBuffer> b = [device newBufferWithLength:n * sizeof(Sheet_) + 8 options:MTLResourceStorageModeShared];
    if (!b) return false;
    Sheet_ *to = b.contents;
    for (size_t i = 0; i < n; i++) to[first[e[i].pile]++] = (Sheet_){e[i].tri, e[i].inst};
    *out = b;
    *count = n;
    return true;
}

static id<MTLRenderPipelineState> leaf_pipe(NSString *corners, NSString *paint, bool over, MTLFunctionConstantValues *v) {
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [library newFunctionWithName:corners];
    d.fragmentFunction = [library newFunctionWithName:paint constantValues:v error:nil];
    d.rasterSampleCount = 4;
    d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
    c.pixelFormat = MTLPixelFormatRGBA16Float;
    c.blendingEnabled = over;
    c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne;
    c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    return d.vertexFunction && d.fragmentFunction ? [device newRenderPipelineStateWithDescriptor:d error:nil] : nil;
}

static bool lay_sheets(const void *params, const Drawing *how) {
    static id<MTLRenderPipelineState> of[MIXES][4];
    static id<MTLDepthStencilState> writes, asks;
    static id<MTLTexture> colours, depths;
    uint32_t p[Params_SIZE / 4];
    memcpy(p, params, sizeof p);
    uint32_t side = how->side / 2, w = how->w * side, h = how->h * side;
    if (!side || !(shortcuts & TRIANGLES) || drawable > most_drawable || p[FLAT] > 1 || w > 16384 || h > 16384) return false;
    if (![device supportsFamily:MTLGPUFamilyApple5] || ![device supportsTextureSampleCount:4]) return false;
    id<MTLBuffer> order = nil;
    size_t sheer = 0;
    if (!lay_out(p, &order, &sheer)) return false;
    __strong id<MTLRenderPipelineState> *all = of[mix];
    if (!all[0]) {
        MTLFunctionConstantValues *v = constants(mix);
        all[0] = leaf_pipe(@"leafMain", @"solidLeafMain", false, v);
        all[1] = leaf_pipe(@"leafMain", @"holedLeafMain", false, v);
        all[2] = leaf_pipe(@"sheerLeafMain", @"holedLeafMain", true, v);
        MTLTileRenderPipelineDescriptor *t = [MTLTileRenderPipelineDescriptor new];
        t.tileFunction = [library newFunctionWithName:@"gatherLeavesMain" constantValues:v error:nil];
        t.rasterSampleCount = 4;
        t.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
        t.threadgroupSizeMatchesTileSize = YES;
        if (t.tileFunction) all[3] = [device newRenderPipelineStateWithTileDescriptor:t options:0 reflection:nil error:nil];
        MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new];
        z.depthCompareFunction = MTLCompareFunctionGreater;
        asks = [device newDepthStencilStateWithDescriptor:z];
        z.depthWriteEnabled = YES;
        writes = [device newDepthStencilStateWithDescriptor:z];
    }
    if (!all[0] || !all[1] || !all[2] || !all[3] || !writes || !asks) return false;
    if (colours.width != w || colours.height != h) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:w height:h mipmapped:NO];
        t.textureType = MTLTextureType2DMultisample;
        t.sampleCount = 4;
        t.usage = MTLTextureUsageRenderTarget;
        t.storageMode = MTLStorageModeMemoryless;
        colours = [device newTextureWithDescriptor:t];
        t.pixelFormat = MTLPixelFormatDepth32Float;
        depths = [device newTextureWithDescriptor:t];
    }
    if (!cover) cover = [device newBufferWithLength:film.length / 4 options:MTLResourceStorageModeShared];
    if (!colours || !depths || !cover) return false;
    if (p[FLAT]) gauge(p);
    p[BATCH] = side;
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
    d.colorAttachments[0].texture = colours;
    d.colorAttachments[0].loadAction = MTLLoadActionClear;
    d.colorAttachments[0].storeAction = MTLStoreActionDontCare;
    d.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
    d.depthAttachment.texture = depths;
    d.depthAttachment.loadAction = MTLLoadActionClear;
    d.depthAttachment.storeAction = MTLStoreActionDontCare;
    d.depthAttachment.clearDepth = 0;
    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:d];
    const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(film, cover, film);
    [enc setVertexBytes:p length:sizeof p atIndex:0];
    [enc setFragmentBytes:p length:sizeof p atIndex:0];
    [enc setVertexBuffer:scene[TRIS] offset:0 atIndex:2];
    [enc setVertexBuffer:scene[INSTANCES] offset:0 atIndex:4];
    for (int i = 0; i < BOUND; i++) if (i < 6 || i > 8) [enc setFragmentBuffer:b[i] offset:0 atIndex:i + 1];
    // First what hides things, then what has holes, and last what one sees through.
    [enc setDepthStencilState:writes];
    for (int holes = 0; holes < 2; holes++) {
        [enc setRenderPipelineState:all[holes]];
        for (size_t i = 0, n; i < instances; i += n) {
            n = alike(i);
            if (!runs[i * 2 + 1]) continue;
            const uint32_t *it = (const uint32_t *)at_bytes(scene[INSTANCES], i * Instance_SIZE);
            if (it[OF_FLAGS / 4] & IS_SHEER) {
                n = 1;
                if (!holes || at_bytes(scene[MATERIALS], (size_t)it[OF_MATERIAL / 4] * Material_SIZE)[CUTOFF / 4] < 0) continue;
            } else {
                for (size_t k = 1; k < n; k++) if (((const uint32_t *)at_bytes(scene[INSTANCES], (i + k) * Instance_SIZE))[OF_FLAGS / 4] & IS_SHEER) n = k;
                if (holes) continue;
            }
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:runs[i * 2] * 3 vertexCount:runs[i * 2 + 1] * 3 instanceCount:n baseInstance:i];
        }
    }
    if (sheer) {
        [enc setDepthStencilState:asks];
        [enc setRenderPipelineState:all[2]];
        [enc setVertexBuffer:order offset:0 atIndex:16];
        [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:sheer * 3];
    }
    [enc setRenderPipelineState:all[3]];
    [enc setTileBytes:p length:sizeof p atIndex:0];
    for (int i = 0; i < BOUND - 1; i++) if (i != 8) [enc setTileBuffer:b[i] offset:0 atIndex:i + 1];
    float gain = how->rest[4];
    [enc setTileBytes:&gain length:4 atIndex:9];
    [enc dispatchThreadsPerTile:MTLSizeMake(enc.tileWidth, enc.tileHeight, 1)];
    [enc endEncoding];
    launch(cb);
    return true;
}

int32_t kiln_gpu_draw(const void *params, const void *how, uint32_t hard, uint8_t *err, size_t cap) {
    Drawing d;
    memcpy(&d, how, sizeof d);
    @autoreleasepool {
        // These come without a `begin`, which would clear a film that is about to be written all over.
        if (d.shading == 2 && !(d.line > 0) && !(d.inner > 0) && !hard) {
            if ((film_width != d.w || film_height != d.h) && other.w == d.w && other.h == d.h) trade();
            if (!have_film(d.w, d.h)) return fail(err, cap, "out of GPU memory");
            if (lay_sheets(params, &d)) {
                counts = nil;
                sharp = lit = lined = false;
                little = nil;
                return 0;
            }
            if (kiln_gpu_begin(d.w, d.h)) return fail(err, cap, "out of GPU memory");
        }
    }
    if (lined && lit && !memcmp(lined_by, params, Params_SIZE) && !memcmp(lined_by + Params_SIZE, how, Drawing_SIZE)) return 0;
    // What isn't real light fills the film.
    if (d.shading) lit = false;
    lined = lit;
    memcpy(lined_by, params, Params_SIZE);
    memcpy(lined_by + Params_SIZE, how, Drawing_SIZE);
    for (int i = DRAW; i < PIPES; i = i == DRAW ? VOTE : i + 1) @autoreleasepool {
        if (!pipe_for(i)) return fail(err, cap, "the GPU program for drawings didn't compile");
    }
    for (uint32_t top = 0; top < d.h; top += d.rows) @autoreleasepool {
        next_band(&d, top);
        size_t cells = (size_t)d.w * d.traced * Dab_SIZE, all = cells * d.side * d.side;
        if (!cover) cover = [device newBufferWithLength:film.length / 4 options:MTLResourceStorageModeShared];
        if (!lines) lines = [device newBufferWithLength:film.length / 4 options:MTLResourceStorageModeShared];
        if (dabs.length < all) dabs = [device newBufferWithLength:all options:MTLResourceStorageModePrivate];
        if (hard && few.length < cells) few = [device newBufferWithLength:cells options:MTLResourceStorageModePrivate];
        size_t each = (size_t)d.w * d.traced * 4, blocks = (size_t)((d.w + 7) / 8) * ((d.traced + 7) / 8) * 4;
        if (bits.length < each + blocks) bits = [device newBufferWithLength:each + blocks options:MTLResourceStorageModePrivate];
        id<MTLBuffer> drawing = [device newBufferWithBytes:&d length:sizeof d options:MTLResourceStorageModeShared], from = hard ? few : dabs;
        size_t row = ((d.w + 31) / 32 + 3) * 4;
        if (masks.length < 2 * row * d.traced) masks = [device newBufferWithLength:2 * row * d.traced options:MTLResourceStorageModePrivate];
        if (!cover || !lines || !dabs || !from || !bits || !masks || !drawing) return fail(err, cap, "out of GPU memory");
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        uint32_t p[Params_SIZE / 4];
        memcpy(p, params, sizeof p);
        if (d.side == 1) see(cb, FOR_PICTURE, p, 1);
        const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(dabs, drawing, dabs);
        // Light has done that already, but for what is see-through.
        p[GUIDES] = d.side == 1 && !hard && d.rows == d.h ? dabbed : 0;
        encode(cb, DRAW, p, sizeof p, BOUND, b, d.w * d.side, d.traced * d.side);
        dabbed = 0;
        if (hard) encode(cb, VOTE, &d, sizeof d, 2, (const id<MTLBuffer> __unsafe_unretained[]){dabs, few}, d.w, d.traced);
        uint32_t side = d.side;
        if (hard) d.side = 1;
        end_kernels();
        id<MTLBlitCommandEncoder> clear = [cb blitCommandEncoder];
        [clear fillBuffer:bits range:NSMakeRange(each, blocks) value:0];
        [clear fillBuffer:masks range:NSMakeRange(0, 2 * row * d.traced) value:0];
        [clear endEncoding];
        encode(cb, EDGES, &d, sizeof d, 3, (const id<MTLBuffer> __unsafe_unretained[]){from, bits, masks}, d.w, d.traced);
        encode(cb, INK, &d, sizeof d, 6, (const id<MTLBuffer> __unsafe_unretained[]){from, bits, film, cover, lines, masks}, d.w, d.rows);
        d.side = side;
        launch(cb);
    }
    return 0;
}

// Finds how the light has changed since the picture before, and smooths it.
int32_t kiln_gpu_recall(const void *params, const void *was, size_t was_len, const void *list, size_t n, uint8_t *err, size_t cap) {
    // Things move now, so it will be a while until that is needed again.
    oidn_forget();
    @autoreleasepool {
        settle();
        uint32_t none[Params_SIZE / 4] = {0}, p[Params_SIZE / 4];
        memcpy(p, params, sizeof p);
        p[MOVED] = n > 0;
        if (p[BOUNCES] > MOST_BOUNCES) p[BOUNCES] = MOST_BOUNCES;
        const uint32_t *size = was_len && past[0] ? was : none;
        if (past[0].length < (size_t)size[WIDTH] * size[HEIGHT] * 64) size = none;
        NSUInteger all = (NSUInteger)film_width * film_height * 64;
        for (int i = 0; i < 2; i++) if (!guides[i]) guides[i] = [device newBufferWithLength:film.length options:MTLResourceStorageModeShared];
        if (chosen.length < (all / 64 + LIST) * 4) chosen = [device newBufferWithLength:(all / 64 + LIST) * 4 options:MTLResourceStorageModeShared];
        if (moved.length < all / 4) moved = [device newBufferWithLength:all / 4 options:MTLResourceStorageModePrivate];
        if (past[1].length < all) past[1] = [device newBufferWithLength:all options:MTLResourceStorageModePrivate];
        if (!eye) eye = [device newBufferWithLength:Params_SIZE options:MTLResourceStorageModeShared];
        // Shine has a picture of its own, below the other one.
        for (int i = 0; i < 3; i++) if (scratch[i].length < film.length * (i < 2 ? 2 : 1)) scratch[i] = [device newBufferWithLength:film.length * (i < 2 ? 2 : 1) options:MTLResourceStorageModeShared];
        // The larger film has room for paths that aren't done yet, as it isn't in use until `sharpen`.
        NSUInteger room = all / 64 * 144;
        if (other.all[ROOM].length < room) other.all[ROOM] = [device newBufferWithLength:room options:MTLResourceStorageModePrivate];
        id<MTLBuffer> later = other.all[ROOM];
        if (stood.length < n * PLACING) stood = [device newBufferWithLength:n * PLACING + 256 options:MTLResourceStorageModeShared];
        id<MTLBuffer> tris = scene[TRIS];
        // Nobody knows what they were if nobody asked.
        if ((!n && rebent) || bore.length != tris.length) bore = nil;
        bool known = bore != nil;
        if (n && !known) bore = [device newBufferWithLength:tris.length options:MTLResourceStorageModePrivate];
        if (!guides[0] || !guides[1] || !chosen || !moved || !scratch[2] || !past[1] || !eye || !later || (n && !(stood && bore))) return fail(err, cap, "out of GPU memory");
        memcpy(eye.contents, size, Params_SIZE);
        if (n) memcpy(stood.contents, list, n * PLACING);
        Clean c = {film_width, film_height, 0, 1};
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        id<MTLBuffer> a = scratch[0], b = scratch[1], shape = scratch[2], old = past[0] ?: past[1];
        see(cb, FOR_LIGHT, p, 1);
        if (n) {
            const id<MTLBuffer> __unsafe_unretained its[BOUND] = ITS_SCENE(moved, stood, known ? bore : tris);
            encode(cb, TRACK, p, sizeof p, BOUND, its, c.w, c.h);
            if (!known || rebent) {
                end_kernels();
                id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
                [copy copyFromBuffer:tris sourceOffset:0 toBuffer:bore destinationOffset:0 size:tris.length];
                [copy endEncoding];
            }
        }
        rebent = false;
        static const uint32_t start[LIST] = {0, 1, 1, 0};
        memcpy(chosen.contents, start, sizeof start);
        const id<MTLBuffer> __unsafe_unretained some[BOUND + 4] = ITS_SCENE(film, guides[0], guides[1], old, eye, moved, chosen), found[BOUND + 1] = ITS_SCENE(later, guides[0], guides[1], chosen), last[BOUND + 1] = ITS_SCENE(film, later, later, chosen), meeting[BOUND] = ITS_SCENE(later, chosen, chosen);
        encode(cb, CHOOSE, p, sizeof p, BOUND + 4, some, c.w, c.h);
        encode_list(cb, QUICK, p, sizeof p, BOUND + 1, found, chosen, 0);
        for (uint32_t i = 1; i == 1 || i < p[BOUNCES]; i++) {
            if (i > 1) encode_list(cb, ANSWER, p, sizeof p, BOUND, meeting, chosen, 0);
            encode_list(cb, MEET, p, sizeof p, BOUND, meeting, chosen, 0);
            encode_list(cb, ONWARD, p, sizeof p, BOUND + 1, found, chosen, 0);
        }
        encode_list(cb, GLOW, p, sizeof p, BOUND, meeting, chosen, 0);
        encode_list(cb, REACH, p, sizeof p, BOUND + 1, last, chosen, 0);
        encode(cb, SOFT_START, &c, sizeof c, 5, (const id<MTLBuffer> __unsafe_unretained[]){film, guides[0], guides[1], a, shape}, c.w, c.h);
        encode(cb, RECALL, p, sizeof p, 7, (const id<MTLBuffer> __unsafe_unretained[]){a, shape, old, past[1], eye, moved, b}, c.w, c.h * 2);
        // Without any picture before it, there is more to smooth.
        for (int i = 0; i < (size[WIDTH] ? 4 : 5); i++, c.step *= 2) {
            encode(cb, SOFT_BLUR, &c, sizeof c, 3, (const id<MTLBuffer> __unsafe_unretained[]){b, shape, a}, c.w, c.h * 2);
            id<MTLBuffer> t = a; a = b; b = t;
        }
        launch(cb);
        clean = b;
        if (!p[MEMORY]) return 0;
        id<MTLBuffer> t = past[0];
        past[0] = past[1];
        past[1] = t;
        return 0;
    }
}

static void empty_list(id<MTLCommandBuffer> cb, id<MTLBuffer> none, id<MTLBuffer> list, uint32_t from) {
    end_kernels();
    id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
    [copy copyFromBuffer:none sourceOffset:0 toBuffer:list destinationOffset:from * 4 size:LIST * 4];
    [copy endEncoding];
}

int32_t kiln_gpu_sharpen(const void *params, uint8_t *err, size_t cap) {
    @autoreleasepool {
        uint32_t p[Params_SIZE / 4];
        memcpy(p, params, sizeof p);
        if (!clean) return fail(err, cap, "there is no light to put on it");
        id<MTLBuffer> light = clean, shape = scratch[2];
        little = clean == scratch[0] ? scratch[1] : scratch[0];
        p[ACROSS] = film_width;
        p[BATCH] = film_height;
        trade();
        if (!have_film(p[WIDTH], p[HEIGHT])) return fail(err, cap, "out of GPU memory");
        float sun;
        memcpy(&sun, p + SUN_PICK, sizeof sun);
        for (int i = 0; i < 3; i++) if (!scratch[i]) scratch[i] = [device newBufferWithLength:film.length options:MTLResourceStorageModeShared];
        id<MTLBuffer> spots = scratch[0], sunny = scratch[1], list = scratch[2];
        // Lines need this later, and until then it has room for trimmed edges.
        if (dabs.length < film.length) dabs = [device newBufferWithLength:film.length options:MTLResourceStorageModePrivate];
        if (!spots || !sunny || !list || !dabs) return fail(err, cap, "out of GPU memory");
        static const uint32_t start[LIST] = {0, 1, 1, 0};
        id<MTLBuffer> none = [device newBufferWithBytes:start length:sizeof start options:MTLResourceStorageModeShared];
        counts = nil;
        sharp = true;
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        uint32_t w = p[WIDTH], h = p[HEIGHT];
        see(cb, FOR_PICTURE, p, 4);
        const id<MTLBuffer> __unsafe_unretained b[BOUND + 2] = ITS_SCENE(film, shape, light, spots, sunny);
        const id<MTLBuffer> __unsafe_unretained edge[BOUND + 2] = ITS_SCENE(film, spots, sunny, list, dabs), hard[BOUND + 3] = ITS_SCENE(shape, light, spots, sunny, list, dabs);
        encode(cb, SHARPEN, p, sizeof p, BOUND + 2, b, w, h);
        const id<MTLBuffer> __unsafe_unretained first[BOUND + 1] = ITS_SCENE(film, spots, sunny, list), more[BOUND] = ITS_SCENE(spots, sunny, list);
        const uint32_t second = LIST + w * h, third = 2 * second + w * h;
        if (sun > 0) {
            empty_list(cb, none, list, 0);
            encode(cb, GLIMPSE, p, sizeof p, BOUND, first, (w + 1) / 2, (h + 1) / 2);
            encode(cb, GUESS, p, sizeof p, 4, (const id<MTLBuffer> __unsafe_unretained[]){film, spots, sunny, list}, w, h);
            encode_list(cb, PEEK, p, sizeof p, BOUND + 1, first, list, 0);
            empty_list(cb, none, list, second);
        }
        empty_list(cb, none, list, 0);
        empty_list(cb, none, list, third);
        encode(cb, CORNERS, p, sizeof p, 3, (const id<MTLBuffer> __unsafe_unretained[]){spots, sunny, list}, w, h);
        encode_list(cb, TRIM, p, sizeof p, BOUND + 2, edge, list, 0);
        encode_list(cb, MEND, p, sizeof p, BOUND + 3, hard, list, third);
        encode_list(cb, PASTE, p, sizeof p, 3, (const id<MTLBuffer> __unsafe_unretained[]){film, list, dabs}, list, 0);
        if (sun > 0) {
            encode_list(cb, SHADE, p, sizeof p, BOUND, more, list, second);
            encode_list(cb, EVEN, p, sizeof p, 4, (const id<MTLBuffer> __unsafe_unretained[]){spots, sunny, list, list}, list, second);
            encode_list(cb, SHINE, p, sizeof p, 4, (const id<MTLBuffer> __unsafe_unretained[]){film, spots, sunny, list}, list, second);
        }
        Clean c = {w, h, p[ACROSS], (int32_t)p[BATCH]};
        encode(cb, SHRINK, &c, sizeof c, 2, (const id<MTLBuffer> __unsafe_unretained[]){film, little}, c.across, p[BATCH]);
        launch(cb);
        return 0;
    }
}

int32_t kiln_gpu_solid(const void *params, uint8_t *err, size_t cap) { return run(SOLID, params, film, err, cap); }

// The first run of each filter spends most of its time compiling it: 0.17 s, whatever the size. Give it a queue of its own and
// reserve the first place in it for the picture. Nothing can read that picture until we commit it.
static id<MTLCommandQueue> smoothing;
static id<MTLCommandBuffer> handoff;
static dispatch_block_t pending;
static bool smoothed;
static __weak id<MTLBuffer> known[3];

static Oidn oidn_new_device(void) {
    if (!smoothing) smoothing = [device newCommandQueue];
    if (!smoothing) return NULL;
    const void *q = (__bridge const void *)smoothing;
    return oidn.NewMetalDevice(&q, 1);
}

static bool ready_for(uint32_t how) {
    if (sieve.w != film_width || sieve.h != film_height || sieve.how != how) return false;
    for (int i = 0; i < 3; i++) if (known[i] != scratch[i]) return false;
    return true;
}

static bool smooth_with_oidn(uint32_t how) {
    if (!oidn_open()) return false;
    if (!ready_for(how)) {
        oidn_forget();
        Oidn b[3];
        for (int i = 0; i < 3; i++) b[i] = oidn.NewSharedBufferFromMetal(oidn_device, (__bridge const void *)(known[i] = scratch[i]));
        if (!oidn_ready(b, film_width, film_height, how)) return false;
    }
    return oidn_run();
}

// Single pictures that aren't large have faster ways. The processor needs nothing compiled, so it does those with little to trace.
// Else light, colours and normals each get a device and a queue of their own, to compile side by side while the picture is traced. That
// takes twice the memory, so larger ones go the usual way, one after another: at 1280x720 it would be 400 MB more for 0.2 s.
enum { USUAL, APART, PROCESSOR_DOES };
enum { MOST_APART = 640 * 360 };
static int way;
static struct { Oidn device, filter; id<MTLCommandQueue> queue; id<MTLCommandBuffer> handoff; bool well; } lanes[3];
static dispatch_group_t lanes_at_work[3];
static Oidn processor;

// It only goes by the picture, as files must be the same on every run, and the two don't agree to the last digit.
static int way_for(uint32_t how, uint32_t samples) {
    uint64_t n = (uint64_t)film_width * film_height;
    if (how == BEST && n * (25 + samples) < 6000000) return PROCESSOR_DOES;
    if (how == QUICK_LOOK && n * (6 + samples) < 4400000) return PROCESSOR_DOES;
    return how == BEST && n <= MOST_APART ? APART : USUAL;
}

// What it does it with, from `kiln_gpu_warm` to the picture.
static struct { Oidn buffers[3], filters[3]; } own;

static void ready_processor(uint32_t how) {
    if (!oidn_load() || !(processor = processor ?: oidn.NewDevice(OIDN_PROCESSOR))) return;
    oidn.CommitDevice(processor);
    for (int i = 0; i < 3; i++) own.buffers[i] = oidn.NewSharedBuffer(processor, scratch[i].contents, (size_t)film_width * film_height * 16);
    for (int i = how == BEST ? 2 : 0; i >= 0; i--) oidn.CommitFilter(own.filters[i] = oidn_filter(processor, i, own.buffers, film_width, film_height, how));
}

static bool smooth_by_processor(void) {
    for (int i = 2; i >= 0; i--) if (own.filters[i]) oidn.ExecuteFilter(own.filters[i]);
    const char *what = NULL;
    return processor && own.filters[0] && !oidn.GetDeviceError(processor, &what);
}

static void forget_processor(void) {
    for (int i = 0; i < 3; i++) {
        if (own.filters[i]) oidn.ReleaseFilter(own.filters[i]);
        if (own.buffers[i]) oidn.ReleaseBuffer(own.buffers[i]);
    }
    memset(&own, 0, sizeof own);
}

// Lane `n` smooths what `i` says, as in `sieve`.
static bool smooth_in_lane(int n, int i, const id<MTLBuffer> __strong *pictures_in) {
    if (!lanes[n].device) {
        const void *q = (__bridge const void *)lanes[n].queue;
        if (!(lanes[n].device = oidn.NewMetalDevice(&q, 1))) return false;
        oidn.CommitDevice(lanes[n].device);
    }
    Oidn b[3], d = lanes[n].device;
    for (int k = 0; k < 3; k++) b[k] = oidn.NewSharedBufferFromMetal(d, (__bridge const void *)pictures_in[k]);
    Oidn f = oidn_filter(d, i, b, film_width, film_height, BEST);
    oidn.CommitFilter(f);
    oidn.ExecuteFilter(f);
    const char *what = NULL;
    bool well = !oidn.GetDeviceError(d, &what);
    oidn.ReleaseFilter(f);
    for (int k = 0; k < 3; k++) oidn.ReleaseBuffer(b[k]);
    return well;
}

static bool room_to_smooth(void) {
    for (int i = 0; i < 3; i++) if (!scratch[i]) {
        scratch[i] = [device newBufferWithLength:film.length options:MTLResourceStorageModeShared];
        if (!scratch[i]) return false;
    }
    return true;
}

static bool start_lanes(void) {
    for (int i = 0; i < 3; i++) {
        if (!lanes[i].queue) lanes[i].queue = [device newCommandQueue];
        if (!(lanes[i].handoff = [lanes[i].queue commandBuffer])) return false;
        lanes[i].well = false;
    }
    for (int i = 0; i < 3; i++) {
        [lanes[i].handoff enqueue];
        lanes_at_work[i] = dispatch_group_create();
        dispatch_group_async(lanes_at_work[i], dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool { lanes[i].well = smooth_in_lane(i, i, scratch); } });
    }
    return true;
}

// Colours and normals first, and then the light, which goes by them.
static bool finish_lanes(void) {
    bool well = true;
    for (int i = 2; i > 0; i--) [lanes[i].handoff commit];
    for (int i = 2; i >= 0; i--) {
        if (!i) [lanes[i].handoff commit];
        dispatch_group_wait(lanes_at_work[i], DISPATCH_TIME_FOREVER);
        lanes_at_work[i] = nil;
        lanes[i].handoff = nil;
        well &= lanes[i].well;
    }
    return well;
}

// `samples` is how many the picture will get.
void kiln_gpu_warm(uint32_t how, uint32_t samples) {
    @autoreleasepool {
        way = USUAL;
        if (how == OWN_WAY || !(shortcuts & OIDN) || *oidn_trouble || !room_to_smooth()) return;
        way = way_for(how, samples);
        if (way == PROCESSOR_DOES) {
            forget_processor();
            pending = dispatch_block_create(0, ^{ @autoreleasepool { ready_processor(how); } });
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), pending);
            return;
        }
        if (way == APART) {
            if (!oidn_load() || !start_lanes()) way = USUAL;
            return;
        }
        if (ready_for(how)) return;
        if (!smoothing) smoothing = [device newCommandQueue];
        if (!(handoff = [smoothing commandBuffer])) return;
        [handoff enqueue];
        pending = dispatch_block_create(0, ^{
            @autoreleasepool { smoothed = smooth_with_oidn(how); }
        });
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), pending);
    }
}

void kiln_gpu_cool(void) {
    @autoreleasepool {
        if (lanes_at_work[0]) finish_lanes();
        way = USUAL;
        if (!pending) { forget_processor(); return; }
        // Even a failed trace must let the queue go on.
        if (handoff) [handoff commit];
        dispatch_block_wait(pending, DISPATCH_TIME_FOREVER);
        pending = nil;
        handoff = nil;
    }
}

int32_t kiln_gpu_denoise(uint32_t how, uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (!guides[1] || !counts || !room_to_smooth()) return fail(err, cap, "out of GPU memory");
        Clean c = {film_width, film_height, (film_width + 7) / 8, 1};
        if (how != OWN_WAY && shortcuts & OIDN && (pending || lanes_at_work[0] || !*oidn_trouble)) {
            id<MTLCommandBuffer> give = handoff ?: [queue commandBuffer];
            encode(give, HAND_OUT, &c, sizeof c, 7, (const id<MTLBuffer> __unsafe_unretained[]){film, guides[0], guides[1], counts, scratch[0], scratch[1], scratch[2]}, c.w, c.h);
            handoff = nil;
            if (finish(give, err, cap)) { kiln_gpu_cool(); return -1; }
            int now = way;
            if (now == APART) smoothed = finish_lanes();
            else if (pending) kiln_gpu_cool();
            else if (now == USUAL) smoothed = smooth_with_oidn(how);
            if (now == PROCESSOR_DOES) {
                smoothed = smooth_by_processor();
                forget_processor();
            }
            // If either of those can't do it, the usual way will.
            if (now != USUAL) {
                way = USUAL;
                if (!smoothed && !*oidn_trouble) {
                    give = [queue commandBuffer];
                    encode(give, HAND_OUT, &c, sizeof c, 7, (const id<MTLBuffer> __unsafe_unretained[]){film, guides[0], guides[1], counts, scratch[0], scratch[1], scratch[2]}, c.w, c.h);
                    if (finish(give, err, cap)) return -1;
                    smoothed = smooth_with_oidn(how);
                }
            }
            if (smoothed) {
                clean = scratch[0];
                return 1;
            }
        }
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        id<MTLBuffer> a = scratch[0], b = scratch[1], shape = scratch[2];
        encode(cb, CLEAN_START, &c, sizeof c, 6, (const id<MTLBuffer> __unsafe_unretained[]){film, guides[0], guides[1], a, shape, counts}, c.w, c.h);
        encode(cb, CLEAN_SPIKES, &c, sizeof c, 4, (const id<MTLBuffer> __unsafe_unretained[]){a, shape, b, counts}, c.w, c.h);
        for (int i = 0; i < 5; i++, c.step *= 2) {
            encode(cb, CLEAN_BLUR, &c, sizeof c, 4, (const id<MTLBuffer> __unsafe_unretained[]){b, shape, a, counts}, c.w, c.h);
            id<MTLBuffer> t = a; a = b; b = t;
        }
        encode(cb, CLEAN_END, &c, sizeof c, 4, (const id<MTLBuffer> __unsafe_unretained[]){b, guides[0], a, counts}, c.w, c.h);
        clean = a;
        return finish(cb, err, cap);
    }
}

// Every texture again in half its size, and half that, and so on. First come the places of the largest of each.
static bool have_pictures(void) {
    if (pictures && !wets) return true;
    catch_up();
    const uint32_t *sheets = scene[SHEETS].contents;    // first, width, height and flags
    size_t n = scene[SHEETS].length / Sheet_SIZE, texels = scene[TEXELS].length / 4;
    // Those that the GPU is still looking at stay as they are.
    id<MTLBuffer> old = pictures;
    pictures = [device newBufferWithLength:(n ? n : 1) * sizeof(MTLResourceID) options:MTLResourceStorageModeShared];
    if (!pictures) return false;
    if (old && old.length != pictures.length) old = nil;
    if (old) memcpy(pictures.contents, old.contents, pictures.length); else memset(pictures.contents, 0, pictures.length);
    MTLResourceID *ids = pictures.contents;
    if (!old) each_picture = [NSMutableDictionary new];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
    for (size_t i = 0; i < n; i++) {
        const uint32_t *t = sheets + i * 4;
        if (!t[1] || !t[2] || (size_t)t[0] + (size_t)t[1] * t[2] > texels || t[1] > 16384 || t[2] > 16384) continue;
        if (old) {
            bool changed = false;
            for (size_t k = 0; k < wets; k++) if (wet[k][0] < ((size_t)t[0] + (size_t)t[1] * t[2]) * 4 && wet[k][1] > (size_t)t[0] * 4) changed = true;
            if (!changed) continue;
        }
        // As they are, not as light, or mixes would look different.
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:t[1] height:t[2] mipmapped:YES];
        d.storageMode = MTLStorageModePrivate;
        id<MTLTexture> x = [device newTextureWithDescriptor:d];
        // The kernel reads this one the slow way then.
        if (!x) continue;
        [copy copyFromBuffer:scene[TEXELS] sourceOffset:(size_t)t[0] * 4 sourceBytesPerRow:t[1] * 4 sourceBytesPerImage:(size_t)t[1] * t[2] * 4 sourceSize:MTLSizeMake(t[1], t[2], 1) toTexture:x destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        if (x.mipmapLevelCount > 1) [copy generateMipmapsForTexture:x];
        ids[i] = x.gpuResourceID;
        each_picture[@(i)] = x;
    }
    [copy endEncoding];
    [cb commit];
    wets = 0;
    return true;
}

// Keeps the film, which is a picture of all that is around some place, for `kiln_gpu_light`.
int32_t kiln_gpu_surround(uint8_t *err, size_t cap) {
    @autoreleasepool {
        enum { WIDE = 256, TALL_ = 128, HALF = WIDE * TALL_ / 4, HAZY = 7 };
        if (!around[0]) for (int i = 0; i < 2; i++) {
            MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float width:WIDE >> i height:TALL_ >> i mipmapped:NO];
            if (i) { t.textureType = MTLTextureType2DArray; t.arrayLength = HAZY; }
            t.storageMode = MTLStorageModePrivate;
            around[i] = [device newTextureWithDescriptor:t];
        }
        id<MTLBuffer> flat = [device newBufferWithLength:(WIDE * TALL_ + (HAZY + 1) * HALF) * 8 options:MTLResourceStorageModePrivate];
        if (!around[0] || !around[1] || !flat) return fail(err, cap, "out of GPU memory");
        uint32_t p[Params_SIZE / 4] = {0};
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        for (uint32_t i = 0; i < HAZY + 2; i++) {
            p[BATCH] = i;
            encode(cb, SURROUND, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){clean ?: film, flat}, WIDE >> !!i, TALL_ >> !!i);
        }
        end_kernels();
        id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
        [copy copyFromBuffer:flat sourceOffset:0 sourceBytesPerRow:WIDE * 8 sourceBytesPerImage:WIDE * TALL_ * 8 sourceSize:MTLSizeMake(WIDE, TALL_, 1) toTexture:around[0] destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        for (int k = 0; k < HAZY; k++) [copy copyFromBuffer:flat sourceOffset:(WIDE * TALL_ + (k + 1) * HALF) * 8 sourceBytesPerRow:WIDE / 2 * 8 sourceBytesPerImage:HALF * 8 sourceSize:MTLSizeMake(WIDE / 2, TALL_ / 2, 1) toTexture:around[1] destinationSlice:k destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
        [copy endEncoding];
        launch(cb);
        return 0;
    }
}

// Which part of which picture a lamp's shadows are in, and the camera for one of its sides, see `reaches` in the kernel.
typedef struct { float at[3], rest[13], light[3]; uint32_t side; float right[3], soft, up[3], near, fwd[3]; uint32_t tile; float edge, full; uint32_t closer; } Lamp;
_Static_assert(sizeof(Lamp) == Bulb_SIZE, "a lamp has another size");
static bool ways(const Lamp *b) { return b->tile >> 24 & 1; }
static bool is_sheer(size_t i) { return ((const uint32_t *)at_bytes(scene[INSTANCES], i * Instance_SIZE))[OF_FLAGS / 4] & IS_SHEER; }
// Whether a lamp may see anything of an instance, where a face looks along `z` and reaches as far as `x` and `y` say for each metre ahead.
static bool in_shade_of(const Lamp *b, const float *x, const float *y, const float *z, size_t i) {
    if (i >= spanned) return true;
    const float *s = spans + i * 6;
    if (ways(b)) {
        // `wide` of a ball is how far its light matters.
        float away = 0, far = b->rest[4];
        for (int j = 0; j < 3; j++) { float d = fmaxf(fmaxf(s[j] - b->at[j], b->at[j] - s[j + 3]), 0); away += d * d; }
        if (away > far * far) return false;
    }
    for (int k = 0; k < 5; k++) {
        const float *side = k < 2 ? x : y, sign = k & 1 ? -1 : 1;
        float most = 0;
        for (int j = 0; j < 3; j++) {
            float n = z[j] + (k < 4 ? sign * side[j] : 0);
            most += n * ((n > 0 ? s[j + 3] : s[j]) - b->at[j]);
        }
        if (most < (k < 4 ? 0 : b->near)) return false;
    }
    return true;
}
static void draw_shade(id<MTLRenderCommandEncoder> enc, const Lamp *b, int face, bool sheer) {
    float own[Params_SIZE / 4] = {0}, wide[3] = {0}, tall[3] = {0};
    memcpy(own + 8, b->at, 12);
    uint32_t x = (b->tile >> 8 & 255) * 64, y = (b->tile >> 16 & 255) * 64;
    if (ways(b)) {
        int k = face % 3;
        own[12 + (k + 1) % 3] = own[16 + (k + 2) % 3] = 1.25f;
        own[20 + k] = face < 3 ? 1 : -1;
        wide[(k + 1) % 3] = tall[(k + 2) % 3] = 1 / 1.25f;
        x += k * b->side; y += face / 3 * b->side;
    } else {
        for (int i = 0; i < 2; i++) {
            const float *v = i ? b->up : b->right;
            float q = v[0] * v[0] + v[1] * v[1] + v[2] * v[2];
            for (int j = 0; j < 3; j++) own[12 + 4 * i + j] = v[j] / q;
        }
        memcpy(own + 20, b->fwd, 12);
        memcpy(wide, b->right, 12);
        memcpy(tall, b->up, 12);
    }
    own[15] = b->near;
    ((uint32_t *)own)[WIDTH] = ((uint32_t *)own)[HEIGHT] = b->side;
    [enc setViewport:(MTLViewport){x, y, b->side, b->side, 0, 1}];
    [enc setVertexBytes:own length:sizeof own atIndex:0];
    for (size_t i = 0, m; i < instances; i += m) {
        m = alike(i);
        bool is = is_sheer(i);
        if (is != sheer || !in_shade_of(b, wide, tall, own + 20, i)) { m = 1; continue; }
        for (size_t k = 1; k < m; k++) if (is_sheer(i + k) != is || !in_shade_of(b, wide, tall, own + 20, i + k)) m = k;
        if (runs[i * 2 + 1]) [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:runs[i * 2] * 3 vertexCount:runs[i * 2 + 1] * 3 instanceCount:m baseInstance:i];
    }
}

// The scene as each lamp sees it.
static bool have_shades(id<MTLCommandBuffer> cb, const Lamp *bulbs, size_t n) {
    static id<MTLRenderPipelineState> caster, holed;
    static id<MTLDepthStencilState> closer;
    // Which of its layers have to be drawn again. How bright a lamp is doesn't matter for that.
    uint32_t stale = 0;
    for (size_t k = 0; k < (n > shaded ? n : shaded); k++) {
        const Lamp *is = k < n ? bulbs + k : NULL, *was = k < shaded ? (const Lamp *)shaded_by + k : NULL;
        if (is && !is->side) is = NULL;
        if (was && !was->side) was = NULL;
        if (is && was && !memcmp(is->at, was->at, 12) && is->rest[4] == was->rest[4] && !memcmp(&is->side, &was->side, offsetof(Lamp, tile) - offsetof(Lamp, side)) && !((is->tile ^ was->tile) & 0x1ffffff)) continue;
        if (is) stale |= 1u << (is->tile & 255);
        if (was) stale |= 1u << (was->tile & 255);
    }
    if (shades && !stale) return true;
    if (!caster) {
        MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
        d.vertexFunction = [library newFunctionWithName:@"casterMain"];
        d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
        caster = [device newRenderPipelineStateWithDescriptor:d error:nil];
        d.vertexFunction = [library newFunctionWithName:@"sheerCasterMain"];
        d.fragmentFunction = [library newFunctionWithName:@"sheerShadeMain" constantValues:constants(WITH_PAINT) error:nil];
        holed = [device newRenderPipelineStateWithDescriptor:d error:nil];
        MTLDepthStencilDescriptor *z = [MTLDepthStencilDescriptor new];
        z.depthCompareFunction = MTLCompareFunctionGreater;
        z.depthWriteEnabled = YES;
        closer = [device newDepthStencilStateWithDescriptor:z];
        if (!caster || !holed || !closer) return false;
    }
    uint32_t layers = 1;
    for (size_t k = 0; k < n; k++) if (bulbs[k].side && (bulbs[k].tile & 255) >= layers) layers = (bulbs[k].tile & 255) + 1;
    if (!shades || shades.arrayLength < layers) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatDepth32Float width:SHADE_SIZE height:SHADE_SIZE mipmapped:NO];
        t.textureType = MTLTextureType2DArray;
        t.arrayLength = layers;
        t.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        t.storageMode = MTLStorageModePrivate;
        shades = [device newTextureWithDescriptor:t];
        if (!shades) return false;
        stale = ~0u;
    }
    end_kernels();
    for (uint32_t layer = 0; layer < layers; layer++) {
        if (!(stale >> layer & 1)) continue;
        MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
        d.depthAttachment.texture = shades;
        d.depthAttachment.slice = layer;
        d.depthAttachment.loadAction = MTLLoadActionClear;
        d.depthAttachment.storeAction = MTLStoreActionStore;
        d.depthAttachment.clearDepth = 0;
        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:d];
        [enc setRenderPipelineState:caster];
        [enc setDepthStencilState:closer];
        [enc setVertexBuffer:scene[TRIS] offset:0 atIndex:2];
        [enc setVertexBuffer:scene[INSTANCES] offset:0 atIndex:4];
        bool some = false;
        for (size_t i = 0; i < instances && !some; i++) some = is_sheer(i);
        for (int sheer = 0; sheer < 1 + some; sheer++) {
            if (sheer) {
                const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(film, cover, film);
                [enc setRenderPipelineState:holed];
                for (int i = 0; i < BOUND; i++) if (i < 6 || i > 8) [enc setFragmentBuffer:b[i] offset:0 atIndex:i + 1];
            }
            for (size_t k = 0; k < n; k++) if (bulbs[k].side && (bulbs[k].tile & 255) == layer) for (int f = 0; f < (ways(bulbs + k) ? 6 : 1); f++) draw_shade(enc, bulbs + k, f, sheer);
        }
        [enc endEncoding];
    }
    memcpy(shaded_by, bulbs, n * Bulb_SIZE);
    shaded = n;
    return true;
}

// Whether anything may need rays, being glass or a mirror, and whether some of the glass is `COATED`, with patterns or pictures.
enum { HAS_RAYS = 1, COATED = 2 };
static uint32_t glass_there(void) {
    static uint32_t is;
    if (glass_known) return is;
    catch_up();
    struct { float color[3]; float rough; float glow[3]; float metal, clear; uint32_t rest[19]; uint32_t tex[4], layer, layers, plain; float widest; } *m = (void *)scene[MATERIALS].contents;
    struct { float to[24]; uint32_t root, material, object, flags, rest[4]; } *it = (void *)scene[INSTANCES].contents;
    _Static_assert(sizeof *m == Material_SIZE && sizeof *it == Instance_SIZE, "as in the kernel");
    is = 0;
    for (size_t i = 0; i < instances; i++) {
        size_t k = it[i].material;
        // Layers and pictures can make anything smooth.
        if (m[k].clear > 0 || m[k].rough < 0.3f || m[k].layers || m[k].tex[1] != ~0u) is |= HAS_RAYS;
        if (m[k].clear > 0 && (m[k].layers || it[i].flags & 8)) is |= COATED;
    }
    glass_known = true;
    return is;
}

// Makes a picture without any rays. Comes after `kiln_gpu_surround`.
int32_t kiln_gpu_light(const void *params, const void *bulbs, size_t n, uint8_t *err, size_t cap) {
    @autoreleasepool {
        uint32_t p[Params_SIZE / 4];
        memcpy(p, params, sizeof p);
        uint32_t w = p[WIDTH], h = p[HEIGHT];
        size_t half = (size_t)((w + 1) / 2) * ((h + 1) / 2);
        if (n > MOST_BULBS) n = MOST_BULBS;
        // Films often stand still for a while.
        uint32_t many = (uint32_t)n;
        if (lit && film_width == w && film_height == h && !memcmp(lit_by, params, Params_SIZE) && !memcmp(lit_by + Params_SIZE, &many, 4) && !memcmp(lit_by + Params_SIZE + 4, bulbs, n * Bulb_SIZE)) return 0;
        lined = false;
        const bool lens = ((const float *)p)[LENS_RADIUS] > 0;
        for (int k = 0; k < PIPES; k++) if ((k >= GROUND && k <= GLASS) || (k >= AGREE && k <= (lens ? LENS_BACK : SOOTHE))) if (!pipe_for(k)) return fail(err, cap, "the GPU program didn't compile");
        if (!have_film(w, h)) return fail(err, cap, "out of GPU memory");
        for (int i = 0; i < 3; i++) if (!scratch[i]) scratch[i] = [device newBufferWithLength:film.length options:MTLResourceStorageModeShared];
        for (int i = 0; i < 4; i++) if (halves[i].length < half * (i % 2 ? 4 : 8)) halves[i] = [device newBufferWithLength:half * (i % 2 ? 4 : 8) options:MTLResourceStorageModePrivate];
        uint32_t glass = glass_there();
        size_t rays = (size_t)w * h * (glass ? 3 : 2) / 2 * LEFT_SIZE;
        if (left.length < rays) left = [device newBufferWithLength:rays options:MTLResourceStorageModePrivate];
        if (dabs.length < (size_t)w * h * Dab_SIZE) dabs = [device newBufferWithLength:(size_t)w * h * Dab_SIZE options:MTLResourceStorageModePrivate];
        if (hollows.length < half / 4 + 2 * (w + h)) hollows = [device newBufferWithLength:half / 4 + 2 * (w + h) options:MTLResourceStorageModePrivate];
        const size_t blurred[9] = {(size_t)w * h * 4, half * 8, half * 4, half / 8 + w + h, half / 8 + w + h, half * 8, half * 8, half * 4, (size_t)w * h * 8};
        for (int i = 0; i < 9 && lens; i++) if (soft[i].length < blurred[i]) if (!(soft[i] = [device newBufferWithLength:blurred[i] options:MTLResourceStorageModePrivate])) return fail(err, cap, "out of GPU memory");
        if (!around[0] || !around[1] || !have_pictures() || !scratch[0] || !scratch[1] || !scratch[2] || !dabs || !left || !halves[0] || !halves[1] || !halves[2] || !halves[3] || !hollows) return fail(err, cap, "out of GPU memory");
        counts = nil;
        sharp = true;
        // Finer pictures of shadows come last, and aren't lamps.
        for (p[LIGHTS_THERE] = (uint32_t)n; p[LIGHTS_THERE] && ((const Lamp *)bulbs)[p[LIGHTS_THERE] - 1].closer >> 31;) p[LIGHTS_THERE]--;
        id<MTLBuffer> lamps = [device newBufferWithBytes:bulbs length:(n ? n : 1) * Bulb_SIZE options:MTLResourceStorageModeShared], spots = scratch[0], list = scratch[1], about = scratch[2];
        static const uint32_t start[LIST] = {0, 1, 1, 0};
        id<MTLBuffer> none = [device newBufferWithBytes:start length:sizeof start options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        uint32_t second = LIST + w * h, spares = 2 * second + LIST + w * h / 2 * 3, doubts = spares + LIST + w * h / 8;
        empty_list(cb, none, list, 0);
        empty_list(cb, none, list, second);
        empty_list(cb, none, list, 2 * second);
        empty_list(cb, none, list, spares);
        empty_list(cb, none, list, doubts);
        see(cb, FOR_PICTURE, p, 4);
        if (!have_shades(cb, lamps.contents, n)) return fail(err, cap, "out of GPU memory");
        id<MTLBuffer> shape = halves[0], rough = halves[1], asked = halves[2], known = halves[3];
        const id<MTLBuffer> __unsafe_unretained first[BOUND] = ITS_SCENE(shape, lamps, asked), its[BOUND + 7] = ITS_SCENE(film, lamps, lamps, about, about, pictures, spots, list, left, dabs);
        end_kernels();
        kernels = [cb computeCommandEncoder];
        [kernels setTexture:shades atIndex:0];
        [kernels setTexture:around[0] atIndex:1];
        [kernels setTexture:around[1] atIndex:2];
        for (id<MTLTexture> x in each_picture.objectEnumerator) [kernels useResource:x usage:MTLResourceUsageRead];
        encode(cb, GROUND, p, sizeof p, BOUND, first, (w + 1) / 2, (h + 1) / 2);
        encode(cb, AGREE, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){asked, known}, (w + 1) / 2, (h + 1) / 2);
        encode(cb, CREASE, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){shape, rough}, (w + 1) / 2, (h + 1) / 2);
        encode(cb, HOLLOWS, p, sizeof p, 3, (const id<MTLBuffer> __unsafe_unretained[]){shape, asked, hollows}, (w + 7) / 8, (h + 7) / 8);
        encode(cb, SOOTHE, p, sizeof p, 6, (const id<MTLBuffer> __unsafe_unretained[]){shape, rough, known, asked, about, hollows}, (w + 1) / 2, (h + 1) / 2);
        encode(cb, LAMPLIGHT, p, sizeof p, BOUND + 7, its, w, h);
        // Glass writes over how far away it is.
        if (lens) encode(cb, LENS_FAR, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){left, soft[0]}, w, h);
        encode(cb, LAMPS, p, sizeof p, BOUND + 7, its, w, h);
        encode_list(cb, SPLIT, p, sizeof p, BOUND + 7, its, list, 0);
        encode_list(cb, RIM, p, sizeof p, BOUND + 7, its, list, 2 * second);
        // Glass and mirrors: the rays of pixels, those of edges, and those of pixels whose neighbours see something else.
        const uint32_t from[3] = {second, spares, doubts};
        const int pierce = glass & COATED ? PIERCE_COATED : PIERCE, steps[9][2] = {{pierce, 0}, {pierce, 1}, {BEHIND, 0}, {BEHIND, 1}, {DOUBT, 0}, {pierce, 2}, {BEHIND, 2}, {MELT, 0}, {MELT, 1}};
        for (int i = 0; i < 9 && glass && p[DRAWN] == 4; i++) {
            const int step = steps[i][0];
            p[BATCH] = steps[i][1];
            encode_list(cb, step, p, sizeof p, BOUND + 7, its, list, from[p[BATCH]]);
        }
        encode_list(cb, JOIN, p, sizeof p, BOUND + 7, its, list, 0);
        if (p[DRAWN] != 4) encode_list(cb, GLASS, p, sizeof p, BOUND + 7, its, list, second);
        if (lens) {
            const uint32_t w2 = (w + 1) / 2, h2 = (h + 1) / 2;
            encode(cb, LENS_SMALL, p, sizeof p, 4, (const id<MTLBuffer> __unsafe_unretained[]){film, soft[0], soft[1], soft[2]}, w2, h2);
            encode(cb, LENS_TILE, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){soft[2], soft[3]}, (w2 + 7) / 8, (h2 + 7) / 8);
            encode(cb, LENS_REACH, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){soft[3], soft[4]}, (w2 + 7) / 8, (h2 + 7) / 8);
            encode(cb, LENS_BLUR, p, sizeof p, 6, (const id<MTLBuffer> __unsafe_unretained[]){soft[1], soft[2], soft[4], soft[5], soft[6], soft[7]}, w2, h2);
            encode(cb, LENS_END, p, sizeof p, 8, (const id<MTLBuffer> __unsafe_unretained[]){film, soft[0], soft[2], soft[4], soft[5], soft[6], soft[7], soft[8]}, w, h);
            encode(cb, LENS_BACK, p, sizeof p, 2, (const id<MTLBuffer> __unsafe_unretained[]){soft[8], film}, w, h);
        }
        dabbed = p[GUIDES];
        lit = true;
        memcpy(lit_by, params, Params_SIZE);
        memcpy(lit_by + Params_SIZE, &many, 4);
        memcpy(lit_by + Params_SIZE + 4, bulbs, n * Bulb_SIZE);
        launch(cb);
        return 0;
    }
}

// Blurs what is brighter than white into what `developMain` lays on top. See `Spill` in the kernel.
static bool encode_spill(id<MTLCommandBuffer> cb, const Developer *d) {
    struct { uint32_t w, h, from, to, wide, tall, to_wide, to_tall; float part, all; } s[12] = {{0}};
    for (int k = SPILL_TAKE; k <= SPILL_UP; k++) if (!pipe_for(k)) return false;
    uint32_t w = (d->w + 1) / 2, h = (d->h + 1) / 2, at = 0;
    float sum = 0;
    int n = 0;
    // How far each of them reaches doesn't depend on how large the picture is, only on its height.
    for (float r = 2.0f / d->h; n < 12 && w > 1 && h > 1; r *= 2, n++) {
        const float near = log2f(r / 0.003f) + 1, wide = log2f(0.06f / r) + 1;
        if (wide <= 0) break;
        s[n].w = d->w; s[n].h = d->h; s[n].from = at; s[n].wide = w; s[n].tall = h;
        sum += s[n].part = fminf(fmaxf(near, 0), 1) * fminf(wide, 1);
        at += w * h; w = (w + 1) / 2; h = (h + 1) / 2;
    }
    if (drops.length < (size_t)at * 8) drops = [device newBufferWithLength:(size_t)at * 8 options:MTLResourceStorageModePrivate];
    if (!drops || !n) return false;
    encode(cb, SPILL_TAKE, d, sizeof *d, 3, (const id<MTLBuffer> __unsafe_unretained[]){clean ?: film, counts ?: film, drops}, s[0].wide, s[0].tall);
    for (int k = 0; k + 1 < n; k++) {
        s[k].to = s[k + 1].from; s[k].to_wide = s[k + 1].wide; s[k].to_tall = s[k + 1].tall;
        encode(cb, SPILL_DOWN, s + k, sizeof *s, 1, &drops, s[k].to_wide, s[k].to_tall);
    }
    for (int k = n - 2; k >= 0; k--) {
        s[k].to = s[k].from; s[k].to_wide = s[k].wide; s[k].to_tall = s[k].tall;
        s[k].from = s[k + 1].from; s[k].wide = s[k + 1].wide; s[k].tall = s[k + 1].tall;
        s[k].part /= sum;
        // The last one hasn't been weighed yet.
        s[k].all = k == n - 2 ? s[n - 1].part / sum : 1;
        encode(cb, SPILL_UP, s + k, sizeof *s, 1, &drops, s[k].to_wide, s[k].to_tall);
        s[k].from = s[k].to; s[k].wide = s[k].to_wide; s[k].tall = s[k].to_tall;
    }
    return true;
}

static bool encode_pixels(id<MTLCommandBuffer> cb, float gain, uint32_t how, float glow, __strong id<MTLBuffer> *to) {
    if ((*to).length < film.length / 4) *to = [device newBufferWithLength:film.length / 4 options:MTLResourceStorageModeShared];
    if (!*to) return false;
    Developer d = {film_width, film_height, (film_width + 7) / 8, gain, how | (sharp ? COVER_ON_FILM : 0), counts && !clean, counts != nil, glow};
    if (glow > 0 && !encode_spill(cb, &d)) return false;
    encode(cb, DEVELOP, &d, sizeof d, 6, (const id<MTLBuffer> __unsafe_unretained[]){clean ?: film, *to, counts ?: film, cover ?: film, lines ?: film, glow > 0 ? drops : film}, film_width, film_height);
    return true;
}

int32_t kiln_gpu_develop(float gain, uint32_t how, float glow, uint8_t *out, size_t len, uint8_t *err, size_t cap) {
    @autoreleasepool {
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        if (!encode_pixels(cb, gain, how, glow, &pixels)) return fail(err, cap, "out of GPU memory");
        int32_t r = finish(cb, err, cap);
        memcpy(out, pixels.contents, len < pixels.length ? len : pixels.length);
        return r;
    }
}

// Like `kiln_gpu_develop`, but gives a number to `kiln_gpu_collect` the pixels with, together with what each of `small` shows.
int32_t kiln_gpu_develop_soon(float gain, uint32_t how, const void *small_one, uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (coming >= SOON) return fail(err, cap, "too many pictures at once");
        // Some are met before others that came first.
        uint32_t k = next_soon;
        while (soon[k].by) k = (k + 1) % SOON;
        const uint32_t *size = small_one;
        size_t len = (size_t)size[WIDTH] * size[HEIGHT] * First_SIZE;
        if (!soon[k].given) soon[k].given = dispatch_semaphore_create(1);
        dispatch_semaphore_wait(soon[k].given, DISPATCH_TIME_FOREVER);
        dispatch_semaphore_signal(soon[k].given);
        if (soon[k].met.length < len) soon[k].met = [device newBufferWithLength:len options:MTLResourceStorageModeShared];
        if (!soon[k].met) return fail(err, cap, "out of GPU memory");
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        uint32_t p[Params_SIZE / 4];
        memcpy(p, small_one, sizeof p);
        see(cb, FOR_REPORT, p, 1);
        const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(soon[k].met, soon[k].met, soon[k].met);
        encode(cb, FIRST_HIT, p, Params_SIZE, BOUND, b, size[WIDTH], size[HEIGHT]);
        if (!encode_pixels(cb, gain, how, ((const float *)small_one)[GLOW_AT], &soon[k].pixels)) { end_kernels(); return fail(err, cap, "out of GPU memory"); }
        launch(cb);
        soon[k].by = cb;
        coming++;
        next_soon = (k + 1) % SOON;
        return k;
    }
}

// Waits for that picture and says what each pixel of the small one shows. Its pixels stay where they are, for `press` and `kiln_movie_frame_from`.
int32_t kiln_gpu_meet(uint32_t k, void *first, size_t count, uint8_t *err, size_t cap) {
    @autoreleasepool {
        if (k >= SOON || !soon[k].by) return fail(err, cap, "no such picture");
        [soon[k].by waitUntilCompleted];
        bool well = soon[k].by.status == MTLCommandBufferStatusCompleted && !atomic_exchange(&lost, false);
        soon[k].by = nil;
        coming--;
        if (!well) { forget_drawn(); return fail(err, cap, "the GPU stopped"); }
        size_t all = count * First_SIZE;
        memcpy(first, soon[k].met.contents, all < soon[k].met.length ? all : soon[k].met.length);
        return 0;
    }
}

int32_t kiln_gpu_collect(uint32_t k, uint8_t *out, size_t len, void *first, size_t count, uint8_t *err, size_t cap) {
    if (kiln_gpu_meet(k, first, count, err, cap)) return -1;
    memcpy(out, soon[k].pixels.contents, len < soon[k].pixels.length ? len : soon[k].pixels.length);
    return 0;
}

// For `movie.m`, which reads them on another thread and says when it is done.
const uint8_t *kiln_gpu_lend(uint32_t k, size_t len) {
    if (k >= SOON || soon[k].by || soon[k].pixels.length < len) return NULL;
    dispatch_semaphore_wait(soon[k].given, DISPATCH_TIME_FOREVER);
    return soon[k].pixels.contents;
}
void kiln_gpu_give_back(uint32_t k) { dispatch_semaphore_signal(soon[k].given); }

// Lays a small picture over that one, with `much` of what it hides. The same as `Stamp.press`.
void kiln_gpu_press(uint32_t k, const uint8_t *stamp, size_t len, uint32_t x, uint32_t y, uint32_t w, uint32_t h, uint32_t across, float much) {
    if (k >= SOON || x + w > across || (size_t)w * h * 4 > len || (size_t)across * (y + h) * 4 > soon[k].pixels.length) return;
    uint8_t *to = soon[k].pixels.contents;
    float m = fminf(fmaxf(much, 0), 1) / 255;
    dispatch_apply((h + 15) / 16, DISPATCH_APPLY_AUTO, ^(size_t band) {
        for (size_t row = band * 16; row < h && row < band * 16 + 16; row++) {
            const uint8_t *from = stamp + row * w * 4;
            uint8_t *out = to + ((y + row) * across + x) * 4;
            for (size_t i = 0; i < w; i++, from += 4, out += 4) {
                if (!from[3]) continue;
                float a = from[3] * m, below = out[3] / 255.0f * (1 - a), all = a + below;
                if (!(all > 0)) continue;
                for (int c = 0; c < 3; c++) out[c] = (uint8_t)((from[c] * a + out[c] * below) / all + 0.5f);
                out[3] = (uint8_t)(all * 255 + 0.5f);
            }
        }
    });
}

void kiln_gpu_film(float *out, size_t len) {
    @autoreleasepool {
        settle();
        id<MTLBuffer> from = clean ?: sharp ? little : film;
        memcpy(out, from.contents, len * 4 < from.length ? len * 4 : from.length);
    }
}

// Where light comes from: a `Glint` for every bit of it. As many paths as `params` says, one for each `Pick`.
int32_t kiln_gpu_account(const void *params, const void *list, size_t n, void *out, size_t count, uint8_t *err, size_t cap) {
    @autoreleasepool {
        const uint32_t *p = params;
        if (p[BATCH] > n || (size_t)p[BATCH] * p[ACROSS] > count) return fail(err, cap, "no room for the answer");
        id<MTLBuffer> to = [device newBufferWithLength:count * Glint_SIZE options:MTLResourceStorageModeShared], from = [device newBufferWithBytes:list length:n * Pick_SIZE options:MTLResourceStorageModeShared];
        if (!to || !from) return fail(err, cap, "out of GPU memory");
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(to, from, from);
        encode(cb, ACCOUNT, params, Params_SIZE, BOUND, b, ACCOUNT_WIDE, (p[BATCH] + ACCOUNT_WIDE - 1) / ACCOUNT_WIDE);
        int32_t r = finish(cb, err, cap);
        memcpy(out, to.contents, count * Glint_SIZE);
        return r;
    }
}

// What the centre of every pixel sees, as a `First` each.
// What `first_hit` will be asked, so that the GPU can start on it, and what it found.
static id<MTLBuffer> met;
void kiln_gpu_ask(const void *params) {
    @autoreleasepool {
        settle();
        const uint32_t *size = params;
        size_t len = (size_t)size[WIDTH] * size[HEIGHT] * First_SIZE;
        if (met.length < len) met = [device newBufferWithLength:len options:MTLResourceStorageModeShared];
        if (!met) return;
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(met, met, met);
        encode(cb, FIRST_HIT, params, Params_SIZE, BOUND, b, size[WIDTH], size[HEIGHT]);
        launch(cb);
        memcpy(met_for, params, Params_SIZE);
    }
}

int32_t kiln_gpu_first_hit(const void *params, void *out, size_t count, uint8_t *err, size_t cap) {
    @autoreleasepool {
        size_t out_len = count * First_SIZE;
        if (met.length >= out_len && !memcmp(met_for, params, Params_SIZE)) {
            settle();
            memset(met_for, 0, Params_SIZE);
            if (atomic_exchange(&lost, false)) return fail(err, cap, "the GPU stopped");
            memcpy(out, met.contents, out_len);
            return 0;
        }
        id<MTLBuffer> b = [device newBufferWithLength:out_len options:MTLResourceStorageModeShared];
        if (!b) return fail(err, cap, "out of GPU memory");
        int32_t r = run(FIRST_HIT, params, b, err, cap);
        memcpy(out, b.contents, out_len);
        return r;
    }
}

// ---- Films, through MetalFX's denoiser. It keeps what earlier frames found, and moves it along with what they show.

enum { DEPTH, MOTION, DIFFUSE, SPECULAR, NORMAL, ROUGH, LIGHT, STEADY, TEXTURES };
enum { FOLLOW, HAND_OVER = EVERYTHING + 1,  COMPARE, SPREAD, TAKE_BACK, STEPS };
// Which numbers of `Params` make up the camera.
enum { CAM_POS = 8, CAM_RIGHT = 12, CAM_UP = 16, CAM_FWD = 20 };
// Depth has no far end, and this near one.
#define NEAR 0.01f
static id<MTLFXTemporalDenoisedScaler> scaler;
static id<MTLTexture> textures[TEXTURES];
static id<MTLComputePipelineState> step_pipes[STEPS];
static id<MTLBuffer> placed, bent;
static bool history;

// Only films need it, so it isn't linked, which would slow every start down.
static Class metalfx(void) {
    static bool tried;
    if (!tried) dlopen("/System/Library/Frameworks/MetalFX.framework/MetalFX", RTLD_NOW);
    tried = true;
    return NSClassFromString(@"MTLFXTemporalDenoisedScalerDescriptor");
}

// The first of them come in versions too, and one film needs only one.
static bool build_steps(void) {
    static id<MTLLibrary> lib;
    if (!lib) lib = [device newLibraryWithSource:@(steady_source) options:nil error:nil];
    NSString *const steps[STEPS] = {@"followMain", @"followMain", @"followMain", @"followMain", @"handOverMain", @"compareMain", @"spreadMain", @"takeBackMain"};
    for (int i = 0; i < STEPS; i++) {
        if (step_pipes[i] || (i < HAND_OVER && i != (int)(mix & EVERYTHING))) continue;
        id<MTLFunction> f = [lib newFunctionWithName:steps[i] constantValues:constants(i < HAND_OVER ? i : 0) error:nil];
        step_pipes[i] = f ? [device newComputePipelineStateWithFunction:f error:nil] : nil;
        if (!step_pipes[i]) return false;
    }
    return true;
}

// Makes a denoiser for the size of the film, if it may have one. It crashes on a few pixels, and takes some 230 bytes for
// each, which is a lot for very large ones.
static bool build_scaler(void) {
    if (film_width < 16 || film_height < 16 || (uint64_t)film_width * film_height * 230 > device.recommendedMaxWorkingSetSize / 4) return false;
    if (scaler && scaler.outputWidth == film_width && scaler.outputHeight == film_height) return true;
    scaler = nil;
    MTLFXTemporalDenoisedScalerDescriptor *d = [metalfx() new];
    const MTLPixelFormat four = MTLPixelFormatRGBA16Float, formats[TEXTURES] = {MTLPixelFormatR32Float, MTLPixelFormatRG16Float, four, four, four, MTLPixelFormatR16Float, four, four};
    d.depthTextureFormat = formats[DEPTH];
    d.motionTextureFormat = formats[MOTION];
    d.diffuseAlbedoTextureFormat = formats[DIFFUSE];
    d.specularAlbedoTextureFormat = formats[SPECULAR];
    d.normalTextureFormat = formats[NORMAL];
    d.roughnessTextureFormat = formats[ROUGH];
    d.colorTextureFormat = formats[LIGHT];
    d.outputTextureFormat = formats[STEADY];
    d.inputWidth = d.outputWidth = film_width;
    d.inputHeight = d.outputHeight = film_height;
    // Otherwise the first frames get a simpler one while it compiles, and a film would differ from run to run.
    d.requiresSynchronousInitialization = YES;
    id<MTLFXTemporalDenoisedScaler> s = [d newTemporalDenoisedScalerWithDevice:device];
    if (!s) return false;
    const MTLTextureUsage uses[TEXTURES] = {s.depthTextureUsage, s.motionTextureUsage, s.diffuseAlbedoTextureUsage, s.specularAlbedoTextureUsage, s.normalTextureUsage, s.roughnessTextureUsage, s.colorTextureUsage, s.outputTextureUsage};
    for (int i = 0; i < TEXTURES; i++) {
        MTLTextureDescriptor *t = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[i] width:film_width height:film_height mipmapped:NO];
        t.storageMode = MTLStorageModePrivate;
        t.usage = uses[i] | MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        textures[i] = [device newTextureWithDescriptor:t];
        if (!textures[i]) return false;
    }
    s.depthTexture = textures[DEPTH];
    s.motionTexture = textures[MOTION];
    s.diffuseAlbedoTexture = textures[DIFFUSE];
    s.specularAlbedoTexture = textures[SPECULAR];
    s.normalTexture = textures[NORMAL];
    s.roughnessTexture = textures[ROUGH];
    s.colorTexture = textures[LIGHT];
    s.outputTexture = textures[STEADY];
    s.motionVectorScaleX = s.motionVectorScaleY = 1;
    s.depthReversed = YES;
    scaler = s;
    history = false;
    return true;
}

// Hands MetalFX the camera, which looks along +z of its own space.
static void aim(const float *p) {
    simd_float3 at = {p[CAM_POS], p[CAM_POS + 1], p[CAM_POS + 2]}, right = {p[CAM_RIGHT], p[CAM_RIGHT + 1], p[CAM_RIGHT + 2]};
    simd_float3 up = {p[CAM_UP], p[CAM_UP + 1], p[CAM_UP + 2]}, fwd = {p[CAM_FWD], p[CAM_FWD + 1], p[CAM_FWD + 2]};
    float x = simd_length(right), y = simd_length(up);
    right /= x;
    up /= y;
    scaler.worldToViewMatrix = simd_matrix((simd_float4){right.x, up.x, fwd.x, 0}, (simd_float4){right.y, up.y, fwd.y, 0}, (simd_float4){right.z, up.z, fwd.z, 0},
        (simd_float4){-simd_dot(right, at), -simd_dot(up, at), -simd_dot(fwd, at), 1});
    scaler.viewToClipMatrix = simd_matrix((simd_float4){1 / x, 0, 0, 0}, (simd_float4){0, 1 / y, 0, 0}, (simd_float4){0, 0, 0, 1}, (simd_float4){0, 0, NEAR, 0});
}

static void encode_step(id<MTLCommandBuffer> cb, int step, const void *params, size_t len, int n, const id<MTLBuffer> __unsafe_unretained *b, int m, const id<MTLTexture> __unsafe_unretained *t) {
    end_kernels();
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:step_pipes[step]];
    [enc setBytes:params length:len atIndex:0];
    for (int i = 0; i < n; i++) [enc setBuffer:b[i] offset:0 atIndex:i + 1];
    for (int i = 0; i < m; i++) [enc setTexture:t[i] atIndex:i];
    [enc dispatchThreads:MTLSizeMake(film_width, film_height, 1) threadsPerThreadgroup:MTLSizeMake(RAYS_WIDE, TALL, 1)];
    [enc endEncoding];
}

int32_t kiln_gpu_follow(const void *params, const void *was, size_t was_len, const void *list, size_t n, uint8_t *err, size_t cap) {
    @autoreleasepool {
        // MetalFX counts on perspective, and OIDN does better by itself.
        if (!(shortcuts & METALFX) || ((const uint32_t *)params)[FLAT] || (shortcuts & OIDN && oidn_open()) || !build_scaler()) return 1;
        if (!build_steps()) return fail(err, cap, "the GPU program for films didn't compile");
        if (!was_len) history = false;
        if (placed.length < n * PLACING) placed = [device newBufferWithLength:n * PLACING + 256 options:MTLResourceStorageModeShared];
        id<MTLBuffer> tris = scene[TRIS], cam = [device newBufferWithBytes:was_len ? was : params length:Params_SIZE options:MTLResourceStorageModeShared];
        bool known = history && bent.length == tris.length;
        if (!known) bent = [device newBufferWithLength:tris.length options:MTLResourceStorageModePrivate];
        if (!placed || !bent || !cam) return fail(err, cap, "out of GPU memory");
        memcpy(placed.contents, list, n * PLACING);
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        const id<MTLBuffer> __unsafe_unretained b[BOUND] = ITS_SCENE(cam, placed, known ? bent : tris);
        encode_step(cb, FOLLOW + (int)(mix & EVERYTHING), params, Params_SIZE, BOUND, b, ROUGH + 1, (const id<MTLTexture> __unsafe_unretained *)(void *)textures);
        end_kernels();
        id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
        [copy copyFromBuffer:tris sourceOffset:0 toBuffer:bent destinationOffset:0 size:tris.length];
        [copy endEncoding];
        aim(params);
        return finish(cb, err, cap);
    }
}

int32_t kiln_gpu_steady(float gain, uint8_t *err, size_t cap) {
    if (kiln_gpu_denoise(OWN_WAY, err, cap) < 0) return -1;
    @autoreleasepool {
        Developer d = {film_width, film_height, (film_width + 7) / 8, gain, 0, 0, 0, 0};
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        id<MTLTexture> light = textures[LIGHT], steady = textures[STEADY];
        encode_step(cb, HAND_OVER, &d, sizeof d, 2, (const id<MTLBuffer> __unsafe_unretained[]){film, counts}, 1, &light);
        scaler.shouldResetHistory = !history;
        [scaler encodeToCommandBuffer:cb];
        history = true;
        // MetalFX is done with what it was given, so two of those textures can serve again.
        const id<MTLTexture> __unsafe_unretained t[3] = {steady, light, textures[MOTION]};
        encode_step(cb, COMPARE, &d, sizeof d, 4, (const id<MTLBuffer> __unsafe_unretained[]){film, counts, guides[0], clean}, 2, t);
        encode_step(cb, SPREAD, &d, sizeof d, 0, NULL, 3, t);
        encode_step(cb, TAKE_BACK, &d, sizeof d, 1, &clean, 3, t);
        return finish(cb, err, cap);
    }
}
