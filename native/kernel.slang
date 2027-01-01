// The GPU program, for Metal and for Vulkan. A Mac compiles this file as Metal when Kiln starts. For Vulkan,
// `native/build_vulkan.sh` compiles it as Slang ahead of time. The words that differ come first, and
// the entry points last.
#ifndef KILN_SHARED                   // the Mac puts it in front of this file
#include "shared.h"
#endif
#ifdef __METAL_VERSION__
#include <metal_stdlib>
using namespace metal;
#define CONST constant
#define REF(T) thread T&              // an argument the function changes
#define IN(T) thread const T&         // one it only reads
#define AT(T) device const T&         // something in a buffer
#define UNIFORM(T) constant T&
#define BUF(T) device const T*
#define RWBUF(T) device T*
#define COUNTERS device atomic_uint*
#define TABLE(name) constant float* name
#define MUTATING
#define TRACE template <bool ANY> static bool trace
#define INTEGRATES template <bool QUICK> static void integrate
// The renderer builds a version of its kernels without these for scenes that have none: textures, vertex colours and
// holes, and then surfaces made of layers and skies made of pictures.
constant bool RICH [[function_constant(0)]];
constant bool LAYERED [[function_constant(1)]];
constant bool ONE_BY_ONE [[function_constant(2)]];   // not all first hits before the rest, see `integrate`
typedef packed_float2 float2p;
typedef packed_float3 float3p;
typedef uchar4 Bytes;                 // four numbers from 0 to 255
static float4 unpackBytes(Bytes b) { return float4(b) * (1.0f / 255.0f); }
static Bytes packBytes(float4 c) { return uchar4(c * 255 + 0.5f); }
static float4 unorm4(uint x) { return unpack_unorm4x8_to_float(x); }
static float2 unorm2(uint x) { return unpack_unorm2x16_to_float(x); }
static uint packHalves(float2 v) { return as_type<uint>(half2(v)); }
static float2 unpackHalves(uint x) { return float2(as_type<half2>(x)); }
static float asfloat(uint x) { return as_type<float>(x); }
static uint bitsOf(Bytes b) { return as_type<uint>(b); }
static float3 asfloat(int3 x) { return as_type<float3>(x); }
static uint asuint(float x) { return as_type<uint>(x); }
static int3 asint(float3 x) { return as_type<int3>(x); }
static float3 choose(bool3 c, float3 yes, float3 no) { return select(no, yes, c); }
static void count(COUNTERS c, uint i, uint n) { atomic_fetch_add_explicit(&c[i], n, memory_order_relaxed); }
static uint take(COUNTERS c, uint i) { return atomic_fetch_add_explicit(&c[i], 1, memory_order_relaxed); }
static void put(COUNTERS c, uint i, uint v) { atomic_store_explicit(&c[i], v, memory_order_relaxed); }
static void turnOn(COUNTERS c, uint i, uint v) { atomic_fetch_or_explicit(&c[i], v, memory_order_relaxed); }
static uint readOf(COUNTERS c, uint i) { return atomic_load_explicit(&c[i], memory_order_relaxed); }
#define ENTRY(wide, tall) kernel void // the bridge says how big groups are
#define SLOT(n, what) what [[buffer(n)]]
#define GROUP(at, group) uint3 at [[thread_position_in_threadgroup]], uint3 group [[threadgroup_position_in_grid]]
#define PIXEL(px) uint3 px [[thread_position_in_grid]]
#else
#define CONST static const
#define REF(T) inout T
#define IN(T) T
#define AT(T) T
#define UNIFORM(T) ConstantBuffer<T>
#define BUF(T) StructuredBuffer<T>
#define RWBUF(T) RWStructuredBuffer<T>
#define COUNTERS RWStructuredBuffer<uint>
#define TABLE(name) float name[9]
#define MUTATING [mutating]
#define TRACE static bool trace<let ANY : bool>
#define INTEGRATES static void integrate<let QUICK : bool>
[[vk::constant_id(0)]] const bool RICH = true;
[[vk::constant_id(1)]] const bool LAYERED = true;
[[vk::constant_id(2)]] const bool ONE_BY_ONE = false;
typedef float2 float2p;
typedef float3 float3p;
typedef uint Bytes;
#define mix lerp
#define max3 largest
#define min3 smallest
#define reverse_bits reversebits
#define popcount countbits
#define INFINITY asfloat(0x7f800000u)
#define M_PI_F 3.14159265358979323846f
#define M_1_PI_F 0.318309886183790671538f
static float largest(float a, float b, float c) { return max(a, max(b, c)); }
static float smallest(float a, float b, float c) { return min(a, min(b, c)); }
static float4 unorm4(uint x) { return float4(x & 255, (x >> 8) & 255, (x >> 16) & 255, x >> 24) * (1.0f / 255.0f); }
static float2 unorm2(uint x) { return float2(x & 65535, x >> 16) * (1.0f / 65535.0f); }
static float4 unpackBytes(Bytes b) { return unorm4(b); }
static uint bitsOf(Bytes b) { return b; }
static Bytes packBytes(float4 c) { uint4 v = uint4(c * 255 + 0.5f); return v.x | v.y << 8 | v.z << 16 | v.w << 24; }
static uint packHalves(float2 v) { return packHalf2x16(v); }
static float2 unpackHalves(uint x) { return unpackHalf2x16ToFloat(x); }
static float3 choose(bool3 c, float3 yes, float3 no) { return select(c, yes, no); }
static void count(COUNTERS c, uint i, uint n) { InterlockedAdd(c[i], n); }
static void turnOn(COUNTERS c, uint i, uint v) { InterlockedOr(c[i], v); }
static uint clz(uint x) { return x == 0 ? 32 : 31 - firstbithigh(x); }
static uint ctz(uint x) { return x == 0 ? 32 : firstbitlow(x); }
static uint take(COUNTERS c, uint i) { uint was; InterlockedAdd(c[i], 1, was); return was; }
static void put(COUNTERS c, uint i, uint v) { c[i] = v; }
static uint readOf(COUNTERS c, uint i) { return c[i]; }
#define ENTRY(wide, tall) [shader("compute")] [numthreads(wide, tall, 1)] void
#define SLOT(n, what) [[vk::binding(n)]] what
#define GROUP(at, group) uint3 at : SV_GroupThreadID, uint3 group : SV_GroupID
#define PIXEL(px) uint3 px : SV_DispatchThreadID
#endif

CONST uint LEAF = 1u << 31;
CONST uint EXIT = 0xffffffffu;
CONST uint NONE = 0xffffffffu;
CONST uint SMOOTH = 1u, LAMP = 2u, FLOOR = 4u, PAINTED = 8u, SHEER = 16u, UNLINED = 32u, BEAM = 64u, BOXY = 128u, BARREL = 256u;

// The children sit in the last numbers of `lmin` and `lmax`. Whole float4s load faster than packed parts.
struct Node { float4 lmin, lmax, rmin, rmax; };
struct Tri { float3p v0, e1, e2; };
struct Normals { uint n[3]; };
struct Placing { float3p x, y, z, at; };
struct Instance { Placing toObject, toWorld; uint root, material, object, flags, paint, rest, seat, fade; };
struct Material { float3p color; float roughness; float3p emission; float metallic; float transmission, ior, cutoff, bumps; float kept[16]; uint tex[4]; uint layer, layers, plain; float widest; };
struct Paint { float2p uv[3]; uint tint[3]; };
struct Sheet { uint first, w, h, flags; };
// One layer of a surface. `x`, `y` and `z` are the pattern's axes, `at` moves it, and lengths are in metres. Below 0,
// `roughness` and `metallic` leave what is there.
struct Layer {
    float3p color; float amount;
    float3p x; float roughness;
    float3p y; float metallic;
    float3p z; float height;
    float3p at; float vary;
    float3p size; float gap;
    float cover, soft, warp, shift;
    uint kind, flags, detail, seed;
    uint tex[4];                         // colour, roughness, metal, normals
    float glow, bumps;
    float share;                         // how much of it there is on average, by itself
};
struct SkyCell { float keep; uint alias; float share; };   // `share`: how likely it is, 1 on average
CONST uint CLAMP_X = 1u, CLAMP_Y = 2u, NEAREST = 4u, ROUND = 8u, SEA = 16u;   // `ROUND`: a row of colours from the middle out
struct LightTri { float3p v0, e1, e2, radiance; float keep; uint alias; uint flags; uint who; };   // `who`: the number of the object that glows, or that of its material and `A_LAMP`
struct Params {
    uint width, height, across, batch;          // `across`: tiles in a row. `batch`: the units traced at once, or the first row for `firstHit`
    uint maxBounces, seed, root, lightCount;
    float3p camPos; float lensRadius;
    float3p camRight; float focus;
    float3p camUp; float clampIndirect;
    float3p camFwd; float lightPdf;      // pdf per unit area, per unit of radiance luminance
    float3p envBottom; float sunPick;    // chance a light sample goes to the sun
    float3p envTop; float sunCosMax;
    float3p sunDir; uint tent;           // towards the sun. `tent`: where in a pixel rays go through, see `gpu.blood`
    float3p sunRadiance; uint guides;    // whether to fill the guide buffers
    float3p skyTint; float skyPick;      // a sky from a picture, and the chance a light sample goes there
    float3p backdrop; uint sky;          // its sheet
    float skyTurn; uint skyWide, skyTall, hasBackdrop;
    uint flat, clear, memory, moved;     // no perspective: `camRight` and `camUp` are metres. Whether what is behind everything is left out. How many pictures `recall` goes back, and whether more than the camera moved
    float3p key; float keyArea;          // the lamp that `sharpen` takes care of instead of the sun: its middle, how large it looks from in front,
    float3p keyFace; uint keyWho;        // which way it shines, or 0 for all ways, and what `who` says about it, or 0 without one
    float3p keyRadiance; uint drawn;     // for how many of `PLACE` there is something in `seen`
    float3p mist; float mistAmount;      // fog: its colour, and how thick it is per metre, or 0 without any
    float mistFrom, mistHigh, mistGround; float glow;   // how far away it starts, in how many metres it thins out, or 0 if it is the same everywhere, and where it lies. `glow`: see `Developer`
};
#ifdef __METAL_VERSION__
struct Picture { texture2d<float> t; };
#define PICTURES BUF(Picture)
#endif
struct Scene {
    BUF(Node) nodes; BUF(Tri) tris; BUF(Normals) normals;
    BUF(Instance) inst; BUF(Material) mats; BUF(LightTri) lights;
    BUF(Paint) paints; BUF(Sheet) sheets; BUF(Bytes) texels;
    BUF(Layer) layers; BUF(SkyCell) cells;
    BUF(uint2) seen;                     // see `look`
#ifdef __METAL_VERSION__
    PICTURES pictures;                   // see `smoothAt`
#endif
};

static float lum(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }
static float3 xform(AT(Placing) m, float3 p) { return float3(m.x) * p.x + float3(m.y) * p.y + float3(m.z) * p.z + float3(m.at); }
static float3 xformDir(AT(Placing) m, float3 d) { return float3(m.x) * d.x + float3(m.y) * d.y + float3(m.z) * d.z; }

// ---- Owen-scrambled Sobol points (Laine-Karras hash), a fresh pair for every decision along the path.

static uint hash(uint x) { x ^= x >> 16; x *= 0x21f0aaadu; x ^= x >> 15; x *= 0xd35a2d97u; x ^= x >> 15; return x; }
static uint owen(uint x, uint seed) {   // works on bit-reversed input, returns bit-reversed output
    x += seed; x ^= x * 0x6c50b47cu; x ^= x * 0xb82f1e52u; x ^= x * 0xc7afe638u; x ^= x * 0x8d22f6e6u;
    return x;
}
struct Rng {
    uint index, seed, dim;
    MUTATING float2 next2() {
        uint s = hash(seed + 0x9e3779b9u * dim++);
        uint i = reverse_bits(owen(reverse_bits(index), s));
        uint v = i;                       // second Sobol dimension: Pascal's triangle mod 2
        v ^= v >> 16; v ^= (v & 0xff00ff00u) >> 8; v ^= (v & 0xf0f0f0f0u) >> 4; v ^= (v & 0xccccccccu) >> 2; v ^= (v & 0xaaaaaaaau) >> 1;
        uint2 r = uint2(reverse_bits(owen(i, hash(s ^ 0x5bd1e995u))), reverse_bits(owen(v, hash(s ^ 0x2545f491u))));
        return float2(r >> 8) * 5.9604644775390625e-8f;
    }
};

// ---- Tracing

struct Hit { float t; float2 uv; uint tri, inst, steps; };

static int wrap(int x, int n, bool stop) { return stop ? clamp(x, 0, n - 1) : ((x % n) + n) % n; }
static float4 texel(IN(Scene) s, Sheet t, int x, int y, bool srgb) {
    float4 c = unpackBytes(s.texels[t.first + wrap(y, t.h, (t.flags & CLAMP_Y) != 0) * t.w + wrap(x, t.w, (t.flags & CLAMP_X) != 0)]);
    if (srgb) c.rgb = choose(c.rgb <= 0.04045f, c.rgb * (1 / 12.92f), pow((c.rgb + 0.055f) * (1 / 1.055f), 2.4f));
    return c;
}
static float4 textureAt(IN(Scene) s, uint k, float2 uv, bool srgb) {
    Sheet t = s.sheets[k];
    if ((t.flags & ROUND) != 0) uv = float2(length(uv), 0.5f);
    float2 p = clamp(uv, -1e4f, 1e4f) * float2(t.w, t.h);
    if ((t.flags & NEAREST) != 0) return texel(s, t, int(floor(p.x)), int(floor(p.y)), srgb);
    p -= 0.5f;
    float2 f = floor(p), w = p - f;
    int x = int(f.x), y = int(f.y);
    return mix(mix(texel(s, t, x, y, srgb), texel(s, t, x + 1, y, srgb), w.x), mix(texel(s, t, x, y + 1, srgb), texel(s, t, x + 1, y + 1, srgb), w.x), w.y);
}
// The same from smaller versions of the picture, for a spot that is `wide` pictures across, so that nothing finer than a pixel
// flickers. The bridge gives quick films their sheets as textures, which have those, and the GPU reads them far faster.
static float4 smoothAt(IN(Scene) s, uint k, float2 uv, float wide, bool srgb) {
#ifdef __METAL_VERSION__
    Sheet t = s.sheets[k];
    if (wide > 0 && (t.flags & (ROUND | NEAREST)) == 0 && !is_null_texture(s.pictures[k].t)) {
        texture2d<float> x = s.pictures[k].t;
        constexpr sampler both(filter::linear, mip_filter::linear, address::repeat), none(filter::linear, mip_filter::linear, address::clamp_to_edge);
        constexpr sampler across(filter::linear, mip_filter::linear, s_address::repeat, t_address::clamp_to_edge), down(filter::linear, mip_filter::linear, s_address::clamp_to_edge, t_address::repeat);
        auto at = level(log2(max(wide * sqrt(float(t.w) * float(t.h)), 1.0f)));
        uint ends = t.flags & (CLAMP_X | CLAMP_Y);
        float4 c = ends == 0 ? x.sample(both, uv, at) : ends == CLAMP_X ? x.sample(down, uv, at) : ends == CLAMP_Y ? x.sample(across, uv, at) : x.sample(none, uv, at);
        if (srgb) c.rgb = c.rgb * (c.rgb * (c.rgb * 0.305306011f + 0.682171111f) + 0.012522878f);
        return c;
    }
#endif
    return textureAt(s, k, uv, srgb);
}
static float2 uvAt(AT(Paint) p, float2 b) { return float2(p.uv[0]) * (1 - b.x - b.y) + float2(p.uv[1]) * b.x + float2(p.uv[2]) * b.y; }
static float4 tintAt(AT(Paint) p, float2 b) {
    return unorm4(p.tint[0]) * (1 - b.x - b.y) + unorm4(p.tint[1]) * b.x + unorm4(p.tint[2]) * b.y;
}
// How much of a spot there is.
static float solidAt(IN(Scene) s, AT(Instance) it, uint tri, float2 b) {
    if ((it.flags & PAINTED) == 0) return 1;
    AT(Paint) p = s.paints[tri + it.paint];
    uint k = s.mats[it.material].tex[0];
    return tintAt(p, b).a * (k != NONE ? textureAt(s, k, uvAt(p, b), false).a : 1);
}
CONST uint LAMPS = 1u, FAINT = 2u, HALVES = 4u, ALONE = 8u, SOLIDS = 16u;   // `ALONE`: nothing but what glows, and `SOLIDS`: no glass
// Whether light passes a see-through spot. Partly see-through ones let some of the rays by, picked by a hash of the hit.
// Drawings have no grain: with `FAINT` a ray stops at whatever can be seen, and with `HALVES` at what is mostly there.
static bool passes(IN(Scene) s, AT(Instance) it, uint tri, float2 b, float dist, uint how) {
    AT(Material) m = s.mats[it.material];
    float a = solidAt(s, it, tri, b);
    if (m.cutoff >= 0) return a < m.cutoff;
    if ((how & (FAINT | HALVES)) != 0) return a < ((how & FAINT) != 0 ? 0.002f : 0.5f);
    return float(hash(asuint(dist) ^ hash(asuint(b.x) ^ tri)) >> 8) * 5.9604644775390625e-8f >= -m.cutoff * a;
}

static float2 slab(float3 lo, float3 hi, float3 o, float3 inv, float tmax) {
    float3 a = (lo - o) * inv, b = (hi - o) * inv;
    float3 n = min(a, b), f = max(a, b);
    return float2(max(max(n.x, n.y), max(n.z, 0.0f)), min(min(f.x, f.y), min(f.z, tmax)));
}
static float3 safeInv(float3 d) { return 1.0f / choose(abs(d) < 1e-20f, choose(d < 0, float3(-1e-20f), float3(1e-20f)), d); }

// `LAMPS`: whether to hit the surfaces of `lights`. Only bounced rays do, and only from the front,
// so a light never blocks the view or casts a shadow.
TRACE(IN(Scene) s, uint root, float3 wo, float3 wd, float tmax, uint how, REF(Hit) hit) {
    uint stack[64];
    int sp = 0;
    float3 o = wo, d = wd, winv = safeInv(wd), inv = winv;
    uint cur = root, inst = NONE;
    bool cull = false, sheer = false;
    hit.t = tmax; hit.inst = NONE; hit.steps = 0;
    while (true) {
        hit.steps++;
        if ((cur & LEAF) == 0) {
            Node n = s.nodes[cur];
            uint left = asuint(n.lmin.w), right = asuint(n.lmax.w);
            float2 a = slab(n.lmin.xyz, n.lmax.xyz, o, inv, hit.t), b = slab(n.rmin.xyz, n.rmax.xyz, o, inv, hit.t);
            bool l = a.x <= a.y, r = b.x <= b.y;
            if (l && r) {
                bool near = a.x <= b.x;
                stack[sp++] = near ? right : left;
                cur = near ? left : right;
                continue;
            }
            if (l || r) { cur = l ? left : right; continue; }
        } else if (inst == NONE) {
            inst = cur & 0x0fffffffu;
            AT(Instance) it = s.inst[inst];
            cull = (it.flags & LAMP) != 0; sheer = RICH && (it.flags & SHEER) != 0;
            if ((cull && (how & LAMPS) == 0) || ((how & ALONE) != 0 && lum(float3(s.mats[it.material].emission)) <= 0) || ((how & SOLIDS) != 0 && s.mats[it.material].transmission > 0)) {
                inst = NONE;
                if (sp == 0) break;
                cur = stack[--sp];
                continue;
            }
            o = xform(it.toObject, wo); d = xformDir(it.toObject, wd); inv = safeInv(d);   // d keeps its length, so t is the same in both spaces
            stack[sp++] = EXIT;
            cur = it.root;
            continue;
        } else {
            uint first = cur & 0x0fffffffu, last = first + ((cur >> 28) & 7u);
            for (uint i = first; i <= last; i++) {
                AT(Tri) t = s.tris[i];
                float3 e1 = t.e1, e2 = t.e2, p = cross(d, e2);
                float k = 1.0f / dot(e1, p);
                float3 q = o - float3(t.v0);
                float u = dot(q, p) * k;
                float3 r = cross(q, e1);
                float v = dot(d, r) * k, dist = dot(e2, r) * k;
                if (u >= 0 && v >= 0 && u + v <= 1 && dist > 0 && dist < hit.t && !(cull && k < 0)) {
                    if (RICH && sheer && passes(s, s.inst[inst], i, float2(u, v), dist, how)) continue;
                    hit.t = dist; hit.uv = float2(u, v); hit.tri = i; hit.inst = inst;
                    if (ANY) return true;
                }
            }
        }
        if (sp == 0) break;
        cur = stack[--sp];
        if (cur == EXIT) {
            inst = NONE; o = wo; d = wd; inv = winv;
            if (sp == 0) break;
            cur = stack[--sp];
        }
    }
    return hit.inst != NONE;
}

// Graphics cards draw triangles faster than anything finds what a ray hits, so for quick pictures they draw which one each
// pixel shows, and of which instance. `seen` has that for the middles of all pixels, and after them for more places in each.
CONST uint PLACES = 4u;
// In sixteenths, as Apple's chips can draw all four at once then.
CONST float2 PLACE[4] = { {0.5f, 0.5f}, {0.625f, 0.125f}, {0.125f, 0.6875f}, {0.875f, 0.8125f} };
// Most pixels show one triangle at all of their places. Then only the first is in `seen`, with this bit on its triangle, and nobody
// has to write or read the other three.
CONST uint ALL_SAME = 0x80000000u;
static bool allSame(uint2 what) { return what.y != NONE && (what.y & ALL_SAME) != 0; }

static uint2 shownAt(UNIFORM(Params) P, IN(Scene) s, uint at) {
    uint all = P.width * P.height;
    uint2 what = s.seen[at < all ? at : at % all];
    if (at >= all && !allSame(what)) what = s.seen[at];
    return uint2(what.x, what.y & ~ALL_SAME);
}

// What a ray from the camera hits, where `at` is its number in `seen`, or `NONE` for all other rays. The drawing only says
// which triangle to try, so the hit is as exact as any. Holes in it, or an edge that is off, take a ray after all.
static bool look(UNIFORM(Params) P, IN(Scene) s, uint at, float3 o, float3 d, uint how, REF(Hit) hit) {
    if (P.drawn != 0 && at != NONE) {
        uint2 what = shownAt(P, s, at);
        hit.t = INFINITY; hit.inst = NONE; hit.steps = 0;
        if (what.x == NONE) return false;
        AT(Instance) it = s.inst[what.x];
        AT(Tri) t = s.tris[what.y];
        float3 on = xform(it.toObject, o), dn = xformDir(it.toObject, d), e1 = t.e1, e2 = t.e2, p = cross(dn, e2), q = on - float3(t.v0), r = cross(q, e1);
        float k = 1.0f / dot(e1, p), u = dot(q, p) * k, v = dot(dn, r) * k, dist = dot(e2, r) * k;
        // Cards round corners to a part of a pixel.
        const float off = 0.05f;
        if (u >= -off && v >= -off && u + v <= 1 + off && dist > 0 && dist < INFINITY) {
            float2 b = max(float2(u, v), 0.0f);
            b /= max(b.x + b.y, 1.0f);
            if (!(RICH && (it.flags & SHEER) != 0 && passes(s, it, what.y, b, dist, how))) {
                hit.t = dist; hit.uv = b; hit.tri = what.y; hit.inst = what.x;
                return true;
            }
        }
    }
    return trace<false>(s, P.root, o, d, INFINITY, how, hit);
}

// Nudges a point off its surface by a few float steps, so it can't hit itself at any scale.
static float3 offsetRay(float3 p, float3 n) {
    int3 i = int3(256.0f * n);
    int3 way = int3(p.x < 0 ? -1 : 1, p.y < 0 ? -1 : 1, p.z < 0 ? -1 : 1);
    float3 q = asfloat(asint(p) + i * way);
    return choose(abs(p) < 1.0f / 32.0f, p + n * (1.0f / 65536.0f), q);
}

static uint packRoot(float3 c) { uint3 v = uint3(sqrt(saturate(c)) * 1023 + 0.5f); return v.x | v.y << 10 | v.z << 20; }
static float3 unpackRoot(uint x) { float3 c = float3(uint3(x, x >> 10, x >> 20) & 1023u) * (1.0f / 1023); return c * c; }
static uint packNormal(float3 n) {
    n /= abs(n.x) + abs(n.y) + abs(n.z);
    float2 e = n.xy;
    if (n.z < 0) e = float2((1 - abs(n.y)) * (n.x >= 0 ? 1 : -1), (1 - abs(n.x)) * (n.y >= 0 ? 1 : -1));
    uint2 v = uint2(saturate(e * 0.5f + 0.5f) * 65535 + 0.5f);
    return v.x | v.y << 16;
}
static float3 unpackNormal(uint x) {
    float2 e = unorm2(x) * 2 - 1;
    float3 n = float3(e, 1 - abs(e.x) - abs(e.y));
    float t = max(-n.z, 0.0f);
    n.x += n.x >= 0 ? -t : t;
    n.y += n.y >= 0 ? -t : t;
    return normalize(n);
}

// A material with its textures looked up at one spot.
struct Look { float3 color, emission; float roughness, metallic, transmission, ior; bool sampled; uint mat; };
struct Surface { float3 p, ng, ns; bool front; uint inst; Look m; };

// ---- Surfaces made of layers. Each one paints a pattern over what is below it. The patterns are worked out right here, so
// they are as sharp up close as from afar and take no memory. `foot` is how wide a pixel is on the surface.

CONST uint ALL = 0u, NOISE = 1u, CELLS = 2u, BRICKS = 3u, WOOD = 4u, VEINS = 5u, WEAVE = 6u, SPECKLES = 7u, STRIPES = 8u, CHECKS = 9u, TOP = 10u, RAMP = 11u, IMAGE = 12u;
CONST uint COLORED = 1u, EACH = 2u, IN_WORLD = 4u, AROUND = 8u, ONCE = 16u;
CONST uint SIDES = 5u;                    // these bits and up: 0 for all sides, or 1 + 2 * axis, and 1 more for the one that looks down that axis
CONST uint RELIEF = 1u << 31;             // in `layers`: some layer has a height

static float part(uint h) { return float(h >> 8) * 5.9604644775390625e-8f; }
static uint hashAt(int3 p, uint seed) { return hash(uint(p.x) * 0x8da6b343u + uint(p.y) * 0xd8163841u + uint(p.z) * 0xcb1ab31fu + seed); }
static float3 scatter(uint h) { return float3(uint3(h, h >> 10, h >> 20) & 1023u) * (1.0f / 1024); }

static uint4 stirred(uint4 h) { h ^= h >> 16; h *= 0x21f0aaadu; h ^= h >> 15; h *= 0xd35a2d97u; h ^= h >> 15; return h; }
static float4 across(uint4 h) { return float4(h & 1023u) * (2.0f / 1024) - 1; }

// Grids stand askew, or flat sides of things would show them. And back again, for slopes.
static float3 askew(float3 p) { return float3(0.8f * p.y + 0.6f * p.z, -0.8f * p.x + 0.36f * p.y - 0.48f * p.z, -0.6f * p.x - 0.48f * p.y + 0.64f * p.z); }
static float3 upright(float3 g) { return float3(-0.8f * g.y - 0.6f * g.z, 0.8f * g.x + 0.36f * g.y - 0.48f * g.z, 0.6f * g.x - 0.48f * g.y + 0.64f * g.z); }

// Goes up and down smoothly, about once per unit, with an average of 0 and a spread of 1. Gives its slope in xyz, and itself in w.
static float4 noise(float3 p, uint seed) {
    p = askew(p);
    float3 f = floor(p), w = p - f, u = w * w * w * (w * (w * 6 - 15) + 10), du = 30 * w * w * (w * (w - 2) + 1);
    int3 i = int3(f);
    // Four corners at a time.
    uint4 h = uint(i.x) * 0x8da6b343u + uint(i.y) * 0xd8163841u + uint(i.z) * 0xcb1ab31fu + seed + uint4(0u, 0x8da6b343u, 0xd8163841u, 0x8da6b343u + 0xd8163841u);
    uint4 low = stirred(h), top = stirred(h + 0xcb1ab31fu);
    float4 x = float4(w.x, w.x - 1, w.x, w.x - 1), y = float4(w.y, w.y, w.y - 1, w.y - 1);
    float4 ax = across(low), ay = across(low >> 10), az = across(low >> 20), bx = across(top), by = across(top >> 10), bz = across(top >> 20);
    float4 va = ax * x + ay * y + az * w.z, vb = bx * x + by * y + bz * (w.z - 1);
    float4 v = mix(va, vb, u.z), gx = mix(ax, bx, u.z), gy = mix(ay, by, u.z), gz = mix(az, bz, u.z) + du.z * (vb - va);
    float2 v2 = mix(v.xy, v.zw, u.y), x2 = mix(gx.xy, gx.zw, u.y), y2 = mix(gy.xy, gy.zw, u.y) + du.y * (v.zw - v.xy), z2 = mix(gz.xy, gz.zw, u.y);
    float3 g = float3(mix(x2.x, x2.y, u.x) + du.x * (v2.y - v2.x), mix(y2.x, y2.y, u.x), mix(z2.x, z2.y, u.x));
    return float4(upright(g), mix(v2.x, v2.y, u.x)) * 5.24f;
}
// The same with finer and finer detail, down to what a pixel can show.
static float4 fractal(float3 p, uint detail, uint seed, float foot) {
    float4 sum = 0;
    float all = 0, k = 1, fast = 1;
    for (uint i = 0; i < detail; i++) {
        if (i > 0 && foot > 0.7f) break;
        sum += noise(p, seed + i * 0x9e3779b9u) * float4(float3(fast), 1) * k; all += k * k;
        k *= 0.55f; foot *= 2.03f; fast *= 2.03f; p = p * 2.03f + 7.1f;
    }
    return sum / sqrt(all);
}
// A smooth step from `low` to `high`, and how steep it is there.
static float2 rising(float low, float high, float x) { float t = saturate((x - low) / (high - low)); return float2(t * t * (3 - 2 * t), 6 * t * (1 - t) / (high - low)); }
// Noise as evenly spread numbers from 0 to 1, so that `cover` is the share that gets covered.
static float even(float n) { return 1 / (1 + exp(-1.7f * n)); }
static float2 covered(float v, float cover, float soft) {
    soft = min(soft, 2 * min(cover, 1 - cover));                               // or its edges would add to one side only
    float low = 1 - cover - 0.5f * soft;
    return rising(low, low + soft + 1e-4f, v);
}

struct Spot { float3 q, n, p, g; };       // place and normal: on the thing itself, at rest and in metres, and in the world
struct Cell { uint id; float mask; float3 g; };   // the brick, plank or cell of the last layer that has any, and the slope of `mask`

// Where a pattern for flat things is on this spot: from the side it faces most. `u` and `v` are where its two directions go.
static float2 flatten(AT(Layer) y, float3 q, float3 n, uint dice, float wide, REF(float3) u, REF(float3) v, REF(int) side) {
    float3 a = abs(n);
    if (y.kind == IMAGE || y.kind == WEAVE) { a *= a; a *= a; a *= a; }       // these can melt into each other around a bend
    else a = a.z >= max(a.x, a.y) ? float3(0, 0, 1) : a.x > a.y ? float3(1, 0, 0) : float3(0, 1, 0);
    float x = part(dice) * (a.x + a.y + a.z);
    side = x < a.z ? 2 : x < a.z + a.x ? 0 : 1;
    u = float3(1, 0, 0); v = float3(0, 1, 0);
    if (side == 2) return q.xy;
    v = float3(0, 0, 1);
    if ((y.flags & AROUND) != 0) {
        float r = max(length(q.xy), 1e-6f), full = 2 * M_PI_F * r / wide;
        if ((y.flags & ONCE) == 0) full = max(round(full), 1.0f);              // whole ones all the way around
        side = 3;
        u = float3(-q.y, q.x, 0) / r;
        return float2(atan2(q.x, -q.y) / (2 * M_PI_F) * full * wide, q.z);      // starts in front
    }
    u = side == 0 ? float3(0, n.x < 0 ? -1.0f : 1.0f, 0) : float3(n.y < 0 ? 1.0f : -1.0f, 0, 0);
    return float2(dot(u, q), q.z);
}

// How much of a layer there is at a spot, and how far it rises, both from 0 to 1. `g` is the slope of how far it rises, per
// `size`, and so is `c.g`.
static float2 plain(AT(Layer) y, float3 q, float3 v, float3 n, float up, uint dice, float foot, REF(Cell) c, REF(float2) uv, REF(float3) wu, REF(float3) wv, REF(float3) g) {
    float3 size = y.size;
    float fine = foot / size.x, seen = saturate(1.6f - 2 * fine);               // patterns smaller than a pixel even out
    uint seed = y.seed;
    float4 f = 0;
    // Worked out in one place, so that neighbours with other patterns do it together.
    if (y.kind == NOISE || y.kind == VEINS || y.kind == TOP || y.kind == RAMP) f = fractal(y.kind == RAMP ? q / size.x : v, y.detail, seed, fine);
    if (y.kind == NOISE) {
        float e = even(f.w);
        float2 m = covered(e, y.cover, y.soft);
        g = f.xyz * (1.7f * e * (1 - e) * m.y);
        return m.xx;
    }
    if (y.kind == VEINS) {
        float w = y.cover * (0.6f + 0.5f * even(noise(v * 0.7f, seed + 5).w));
        // Divided by how fast it changes, so that veins are as wide everywhere.
        float fast = max(length(f.xyz), 0.6f) / 3;
        // What is thinner than a pixel gets as wide as one, and fainter by as much.
        float in_ = max(w * (1 - y.soft) - 1.5f * fine, 0.0f), out_ = w + 1.5f * fine + 1e-4f, k = min(w * (2 - y.soft) / (in_ + out_), 1.0f);
        float2 m = rising(in_, out_, abs(f.w) / fast);
        g = f.xyz * ((f.w < 0 ? m.y : -m.y) / fast * k);
        return float2(k - k * m.x);
    }
    if (y.kind == WOOD) {
        // A board, cut from a trunk that lies along x. Rings darken slowly and end at once, and fibres run along them.
        float2 off = q.yz / size.x - float2(3, -11);
        float4 bent = noise(float3(q.x * 0.05f, q.yz * 0.22f) / size.x, seed), fibre = noise(float3(q.x * 0.06f, q.yz * 5) / size.x, seed + 1) * (0.22f * saturate(2 - 10 * fine));
        float r = length(off) + y.warp * 1.6f * bent.w, ring = floor(r), s = r - ring, k = 0.55f + 0.45f * part(hashAt(int3(int(ring), 0, 0), seed));
        float2 dark = rising(0.1f, 0.85f, s), end = rising(0.93f, 1.0f + fine, s);
        float m = saturate(dark.x * (1 - end.x) * k + fibre.w);
        if (m > 0 && m < 1) g = ((float3(0, off / length(off)) + bent.xyz * float3(0.05f, 0.22f, 0.22f) * (y.warp * 1.6f)) * (k * (dark.y * (1 - end.x) - dark.x * end.y)) + fibre.xyz * float3(0.06f, 5, 5)) * (size / size.x * seen);
        m = mix(0.4f, m, seen);
        return float2(m, m);
    }
    if (y.kind == SPECKLES) {
        // One in every cell or none, all of it inside, so there is only one to look at.
        v = askew(v);
        float3 f = floor(v);
        uint h = hashAt(int3(f), seed);
        float r = 0.18f + 0.3f * part(hash(h + 1));
        float3 to = v - f - (r + (1 - 2 * r) * scatter(h));
        c.id = hash(h + 2);
        float off = length(to), there = part(hash(h + 3)) < y.cover ? 1.0f : 0.0f;
        float2 m = there * rising(-0.5f * fine, y.soft * r + 0.5f * fine + 1e-4f, r - off);
        c.mask = mix(y.share, m.x, seen);
        c.g = g = upright(to) * (-m.y * seen / max(off, 1e-6f));
        return float2(c.mask, c.mask);
    }
    if (y.kind == CELLS) {
        float3 cell0 = floor(v), one = 0, two = 0;
        float first = 9, second = 9;
        for (int k = 0; k < 27; k++) {
            int3 i = int3(cell0) + int3(k % 3, k / 3 % 3, k / 9) - 1;
            uint h = hashAt(i, seed);
            float3 to = float3(i) + scatter(h) - v;
            float d = dot(to, to);
            if (d < first) { second = first; two = one; first = d; one = to; c.id = h; } else if (d < second) { second = d; two = to; }
        }
        c.id = hash(c.id + 2);
        first = max(sqrt(first), 1e-6f); second = sqrt(second);
        float d = (second - first) * 0.5f - 0.5f * y.gap / size.x;
        float2 m = rising(-0.5f * fine, 0.5f * fine + 0.02f + 0.1f * y.soft, d), high = rising(0.0f, 0.04f + 0.4f * y.soft, d);
        float3 way = (one / first - two / second) * 0.5f;
        c.mask = m.x; c.g = way * m.y; g = way * high.y;
        return float2(m.x, high.x);
    }
    if (y.kind == STRIPES) {
        float f = floor(v.x), x = v.x - f, e = max(0.5f * y.soft * min(y.cover, 1 - y.cover), 0.5f * fine) + 1e-4f;
        c.id = hashAt(int3(int(f), 0, 0), seed);
        float2 m = rising(-e, e, min(x, y.cover - x));
        c.mask = mix(y.cover, m.x, seen);
        c.g = g = float3(x < y.cover - x ? m.y : -m.y, 0, 0) * seen;
        return float2(c.mask, c.mask);
    }
    if (y.kind == TOP) {
        f *= 0.09f * y.warp;
        float2 m = covered(saturate(up * 0.5f + 0.5f + f.w), y.cover, y.soft);
        g = f.xyz * m.y;
        return m.xx;
    }
    if (y.kind == RAMP) {
        f *= 0.3f * y.warp;
        float2 m = rising(0.0f, 1.0f, 1 - v.z + f.w);
        g = (f.xyz * size / size.x - float3(0, 0, 1)) * m.y;
        return m.xx;
    }
    if (y.kind == ALL) return float2(1, 1);
    // What is left is flat.
    int side = 0;
    uv = flatten(y, v * size, n, dice, y.kind == CHECKS ? 2 * size.x : size.x, wu, wv, side) / size.xy;
    if (y.kind == IMAGE) {
        if ((y.flags & ONCE) == 0) return float2(1, 0);
        uv += 0.5f;
        // What goes around has nothing on its lid.
        return float2(all(uv > 0) && all(uv < 1) && (side == 3 || (y.flags & AROUND) == 0) ? 1.0f : 0.0f, 0);
    }
    float2 at = floor(uv), x = uv - at;
    if (y.kind == CHECKS) {
        float2 e = min(x, 1 - x);
        int2 i = int2(at);
        c.id = hashAt(int3(i, side), seed);
        float m = ((i.x + i.y) & 1) != 0 ? 1.0f : 0.0f;
        c.mask = m = mix(m, 0.5f, saturate(1 - 2 * min(e.x, e.y) / max(fine, 1e-6f)));
        return float2(m, m);
    }
    if (y.kind == BRICKS) {
        float push = y.shift < 0 ? part(hashAt(int3(int(at.y), 7, side), seed)) : y.shift * at.y, along = uv.x + push, col = floor(along);
        c.id = hashAt(int3(int(col), int(at.y), side), seed);
        float2 l = float2(along - col, x.y) * size.xy, e = min(l, size.xy - l);
        float d = min(e.x, e.y) - 0.5f * y.gap, w = max(0.25f * y.gap, 0.5f * foot);
        float2 m = rising(-w, w, d), high = rising(-w, w + y.soft * 0.25f * min(size.x, size.y), d);
        float3 way = (e.x < e.y ? wu * (l.x < e.x + 1e-9f ? 1.0f : -1.0f) : wv * (l.y < e.y + 1e-9f ? 1.0f : -1.0f)) * size;
        c.mask = m.x; c.g = way * m.y; g = way * high.y;
        return float2(m.x, high.x);
    }
    // Threads that go over and under each other. `cover` says how often the ones across are on top.
    int2 i = int2(at);
    int every = clamp(int(round(1 / max(min(y.cover, 1 - y.cover), 0.1f))), 2, 10);
    bool odd = (((i.x + i.y) % every) + every) % every == 0, level = odd != (y.cover > 0.5f);
    x -= 0.5f;
    float2 t = level ? x : x.yx;                                               // along the thread, and across it
    c.id = hashAt(level ? int3(0, i.y, 1) : int3(i.x, 0, 2), seed);
    float round = sqrt(max(1 - 3.4f * t.y * t.y, 0.0f)), arc = 0.55f + 0.45f * cos(t.x * M_PI_F);
    float2 slope = float2(-round * 0.45f * M_PI_F * sin(t.x * M_PI_F), -3.4f * t.y / max(round, 0.2f) * arc) * seen;
    if (!level) slope = slope.yx;
    g = (wu * (slope.x / size.x) + wv * (slope.y / size.y)) * size;
    return float2(mix(y.cover, level ? 1.0f : 0.0f, seen), round * arc * seen);
}

// The same, bent out of shape. From here on slopes are per metre.
static float2 pattern(AT(Layer) y, float3 q, float3 n, float up, uint dice, float foot, bool rough, REF(Cell) c, REF(float2) uv, REF(float3) wu, REF(float3) wv, REF(float3) g) {
    float3 size = y.size, v = q / size;
    float4 a = 0, b = 0, d = 0;
    if (y.warp > 0 && !rough && y.kind != WOOD && y.kind != TOP && y.kind != RAMP) for (uint i = 0; i < 3; i++) {
        float4 x = fractal(v, 2, y.seed + 11 + i, foot / size.x) * (y.warp * 0.3f);
        if (i == 0) a = x; else if (i == 1) b = x; else d = x;
    }
    float2 got = plain(y, q, v + float3(a.w, b.w, d.w), n, up, dice, foot, c, uv, wu, wv, g);
    g = (g + a.xyz * g.x + b.xyz * g.y + d.xyz * g.z) / size;
    c.g = (c.g + a.xyz * c.g.x + b.xyz * c.g.y + d.xyz * c.g.z) / size;
    return got;
}

static float3 turned(AT(Layer) y, float3 v) { return float3(y.x) * v.x + float3(y.y) * v.y + float3(y.z) * v.z; }

// A path that was blurred by its last bounces can't tell patterns that are small next to how far it came since: many such paths meet
// all of one, and its average brings the same light with less noise and in no time. `blur` is what bounces add to `spread`, and
// this many times that is about how wide the bounce sends light.
CONST float WIDER = 10;

// Paints all layers on one spot. `reach` is 0, or how large a pattern has to be to matter. Adds how steep they make it: `steep` for what lies on the thing itself, and `steepWorld`.
static void paintLayers(IN(Scene) s, AT(Material) m, Spot at, uint seat, uint dice, float foot, float reach, REF(Look) look, REF(float3) steep, REF(float3) steepWorld) {
    Cell c = { 0u, 1.0f, float3(0) };
    uint count = m.layers & ~RELIEF;
    for (uint k = 0; k < count; k++) {
        AT(Layer) y = s.layers[m.layer + k];
        bool world = (y.flags & IN_WORLD) != 0;
        float3 q = (world ? at.p : at.q) - float3(y.at), n = world ? at.g : at.n;
        q = float3(dot(float3(y.x), q), dot(float3(y.y), q), dot(float3(y.z), q));
        n = float3(dot(float3(y.x), n), dot(float3(y.y), n), dot(float3(y.z), n));
        uint side = y.flags >> SIDES;
        if (side != 0) {
            float3 w = world ? at.g : at.n, a = abs(w);
            uint axis = (side - 1) >> 1;
            float along = axis == 0 ? w.x : axis == 1 ? w.y : w.z;
            if ((side & 1) != 0) along = -along;
            if (along < max3(a.x, a.y, a.z) - 1e-4f) continue;
        }
        // No two bricks have the same grain, and no two copies of a thing the same stains.
        bool each = (y.flags & EACH) != 0;
        if (each) q += (scatter(c.id) - 0.5f) * 40 * y.size.x;
        bool loose = y.kind == NOISE || y.kind == VEINS || y.kind == WOOD || y.kind == SPECKLES || y.kind == CELLS;
        if (loose && !world) q += (scatter(hash(seat * 2 + 1)) - 0.5f) * 40 * y.size.x;
        Cell own = { 0u, 1.0f, float3(0) };
        float2 uv = 0;
        float3 wu = 0, wv = 0, g = 0;
        float2 got;
        bool small = reach > min3(y.size.x, y.size.y, y.size.z) && y.kind != IMAGE && y.kind != ALL;
        if (small) {
            got = y.kind == TOP ? covered(saturate(at.g.z * 0.5f + 0.5f), y.cover, y.soft).xx : y.kind == RAMP ? rising(0.0f, 1.0f, 1 - q.z / y.size.z).xx : float2(y.share);
            own.mask = got.x;
        } else got = pattern(y, q, n, at.g.z, dice, max(foot, reach), reach > 0, own, uv, wu, wv, g);
        float mask = y.amount * (each ? c.mask : 1.0f);
        float3 rise = turned(y, g) * (y.height * mask);
        if (each) rise += c.g * (y.height * y.amount * got.y);
        float3 color = y.color;
        if (y.kind == IMAGE) {
            uv.y = -uv.y;
            if (y.tex[0] != NONE) { float4 x = textureAt(s, y.tex[0], uv, true); color *= x.rgb; got.x *= x.a; }
            if (y.tex[3] != NONE) {
                float3 x = textureAt(s, y.tex[3], uv, false).xyz * 2 - 1;
                float2 b = x.xy / max(x.z, 0.1f) * (y.bumps * mask * got.x);
                rise -= turned(y, wu * b.x + wv * b.y);
            }
        }
        if (world) steepWorld += rise; else steep += rise;
        if (y.kind == BRICKS || y.kind == CELLS || y.kind == SPECKLES || y.kind == STRIPES || y.kind == CHECKS) {
            own.g = turned(y, own.g);
            if (each) { own.g = own.g * c.mask + c.g * own.mask; own.mask *= c.mask; }
            c = own;
        }
        mask *= got.x;
        if (y.vary > 0 && reach < y.size.x) color *= max(1 + y.vary * saturate(1.6f - 2 * max(foot, reach) / y.size.x) * (own.id != 0 ? 2 * part(own.id) - 1 : reach > 0 ? 0.0f : 0.5f * noise(q / (y.size.x * 3), y.seed + 21).w), 0.0f);
        if ((y.flags & COLORED) != 0) { look.color = mix(look.color, color, mask); look.transmission *= 1 - mask; look.emission = mix(look.emission, color * y.glow, mask); }
        if (y.roughness >= 0) look.roughness = mix(look.roughness, y.roughness * (y.tex[1] != NONE ? textureAt(s, y.tex[1], uv, false).g : 1), mask);
        if (y.metallic >= 0) look.metallic = mix(look.metallic, y.metallic * (y.tex[2] != NONE ? textureAt(s, y.tex[2], uv, false).r : 1), mask);
    }
    look.color = saturate(look.color);
}

// `v`, which lies in the triangle a, b, as it is on the triangle c, d.
static float3 carry(float3 v, float3 a, float3 b, float3 c, float3 d) {
    float aa = dot(a, a), ab = dot(a, b), bb = dot(b, b), va = dot(v, a), vb = dot(v, b), det = aa * bb - ab * ab;
    return det > 0 ? (c * (bb * va - ab * vb) + d * (aa * vb - ab * va)) / det : float3(0);
}

static void basis(float3 n, REF(float3) t, REF(float3) b) {
    float s = n.z >= 0 ? 1.0f : -1.0f, a = -1 / (s + n.z), c = n.x * n.y * a;
    t = float3(1 + s * n.x * n.x * a, s * c, -s * n.x);
    b = float3(c, s + n.y * n.y * a, -n.y);
}

// `spread` says how fast a ray gets wider. After a rough bounce small things can't be told apart, so they are left out.
CONST float BLURRED = 0.01f;
static float pixelSpread(UNIFORM(Params) P) { return 2 * length(float3(P.camUp)) / P.height; }
// The same for the first stretch of a camera's ray, which without perspective doesn't get wider.
static float firstSpread(UNIFORM(Params) P, float t) { return P.flat == 1 ? pixelSpread(P) / max(t, 1e-6f) : pixelSpread(P); }

static void coat(IN(Scene) s, IN(Hit) h, AT(Instance) it, AT(Material) m, float spread, float blur, REF(Surface) r) {
    // Where this is on the thing at rest, so that patterns stay put when it bends.
    AT(Tri) t = s.tris[h.tri];
    AT(Tri) rest = s.tris[h.tri + it.rest];
    float3 big = float3(length(float3(it.toWorld.x)), length(float3(it.toWorld.y)), length(float3(it.toWorld.z)));
    float3 e1 = float3(rest.e1) * big, e2 = float3(rest.e2) * big, w1 = xformDir(it.toWorld, t.e1), w2 = xformDir(it.toWorld, t.e2);
    Spot at;
    at.q = float3(rest.v0) * big + e1 * h.uv.x + e2 * h.uv.y;
    at.n = normalize(cross(e1, e2));
    if ((it.flags & SMOOTH) != 0 && it.rest == 0) {
        AT(Normals) n = s.normals[h.tri];
        at.n = normalize((unpackNormal(n.n[0]) * (1 - h.uv.x - h.uv.y) + unpackNormal(n.n[1]) * h.uv.x + unpackNormal(n.n[2]) * h.uv.y) / big);
    }
    at.p = r.p; at.g = r.ns;
    uint dice = hash(asuint(h.uv.x) ^ hash(asuint(h.uv.y) ^ h.tri));
    float foot = max(h.t * spread, 1e-5f);
    float3 steep = 0, slope = 0, u, v;
    paintLayers(s, m, at, it.seat, dice, foot, h.t * blur * WIDER, r.m, steep, slope);
    r.m.sampled = false;
    if ((m.layers & RELIEF) == 0 || spread > BLURRED) return;
    basis(r.ng, u, v);
    slope += u * dot(steep, carry(u, w1, w2, e1, e2)) + v * dot(steep, carry(v, w1, w2, e1, e2));
    slope -= r.ns * dot(slope, r.ns);
    float most = length(slope);
    if (most > 4) slope *= 4 / most;
    r.ns = normalize(r.ns - slope);
}

// The normal of a triangle, and the one there without any relief. They go through the inverse transpose. A mirrored
// instance flips the winding.
static float3 normalOf(IN(Scene) s, IN(Hit) h, REF(float3) ng) {
    AT(Instance) it = s.inst[h.inst];
    AT(Tri) t = s.tris[h.tri];
    float3 c0 = it.toObject.x, c1 = it.toObject.y, c2 = it.toObject.z;
    float3 g = cross(float3(t.e1), float3(t.e2));
    ng = normalize(float3(dot(c0, g), dot(c1, g), dot(c2, g)));
    if ((it.flags & SMOOTH) == 0) return ng;
    AT(Normals) n = s.normals[h.tri];
    float3 m = unpackNormal(n.n[0]) * (1 - h.uv.x - h.uv.y) + unpackNormal(n.n[1]) * h.uv.x + unpackNormal(n.n[2]) * h.uv.y;
    m = normalize(float3(dot(c0, m), dot(c1, m), dot(c2, m)));
    return dot(m, ng) < 0 ? -m : m;
}
// Where a place would be if the surface were as round as its shading says, so that the shadow where it turns away from a light
// doesn't show its triangles (Hanika).
static float3 rounded(IN(Scene) s, IN(Hit) h, float3 p) {
    AT(Instance) it = s.inst[h.inst];
    if ((it.flags & SMOOTH) == 0) return p;
    AT(Tri) t = s.tris[h.tri];
    AT(Normals) n = s.normals[h.tri];
    float3 a = float3(t.e1) * h.uv.x + float3(t.e2) * h.uv.y, b = a - float3(t.e1), c = a - float3(t.e2);
    float3 l = unpackNormal(n.n[0]), m = unpackNormal(n.n[1]), k = unpackNormal(n.n[2]);
    float3 up = l * (-min(dot(a, l), 0.0f) * (1 - h.uv.x - h.uv.y)) + m * (-min(dot(b, m), 0.0f) * h.uv.x) + k * (-min(dot(c, k), 0.0f) * h.uv.y);
    return p + xformDir(it.toWorld, up);
}
static float3 bareNormal(IN(Scene) s, IN(Hit) h, float3 wo) {
    float3 ng, n = normalOf(s, h, ng);
    return dot(ng, wo) > 0 ? n : -n;
}

// No real edge is perfectly sharp: it is a little round, and catches the light. This leans the normal of a box or a cylinder over as it gets near
// one, by 45 degrees at the edge itself. The shape stays as it is. Where `foot`, the width of a pixel there, is more than the edge is
// wide, the edge gets as wide as that and leans less, so that it doesn't flicker.
static void soften(IN(Scene) s, IN(Hit) h, float3 wo, float foot, REF(Surface) r) {
    AT(Instance) it = s.inst[h.inst];
    if ((it.flags & (BOXY | BARREL)) == 0) return;
    AT(Tri) t = s.tris[h.tri];
    float3 q = float3(t.v0) + float3(t.e1) * h.uv.x + float3(t.e2) * h.uv.y, g = cross(float3(t.e1), float3(t.e2)), a = abs(g), lean = 0;
    float3 x = it.toWorld.x, y = it.toWorld.y, z = it.toWorld.z, big = float3(length(x), length(y), length(z));
    float soft = asfloat(it.paint), wide = max(soft, foot), much = soft / wide;
    if ((it.flags & BOXY) != 0) {
        float3 k = saturate(1 - (0.5f - abs(q)) * big / wide) * choose(q < 0, float3(-1), float3(1));
        if (a.x < max(a.y, a.z)) lean += x * (k.x / big.x);
        if (a.y < max(a.x, a.z)) lean += y * (k.y / big.y);
        if (a.z < max(a.x, a.y)) lean += z * (k.z / big.z);
    } else if (a.z > max(a.x, a.y)) {
        float far = max(length(q.xy), 1e-6f);
        float3 out = (x * q.x + y * q.y) / far;
        float size = length(out);
        lean = out * (saturate(1 - (0.5f - far) * size / wide) / size);
    } else lean = z * (saturate(1 - (0.5f - abs(q.z)) * big.z / wide) * (q.z < 0 ? -1.0f : 1.0f) / big.z);
    // Normals of something mirrored look the other way.
    if (dot(r.ng, xformDir(it.toWorld, a.z > max(a.x, a.y) ? float3(0, 0, q.z) : (it.flags & BARREL) != 0 ? float3(q.x, q.y, 0) : a.x > a.y ? float3(q.x, 0, 0) : float3(0, q.y, 0))) < 0) lean = -lean;
    // The far side of a round edge is seen from so low that there is next to nothing of it.
    if (dot(lean, wo) * dot(r.ng, wo) < 0) much *= 0.25f;
    r.ns = normalize(r.ns + lean * much);
}

// No two copies of a thing come out in quite the same colour. How much lighter and how much warmer this one is lies in its flags.
static void tell(IN(Scene) s, REF(Surface) r) {
    uint own = s.inst[r.inst].flags >> 16;
    if (own == 0) return;
    float light = (float(own & 255u) - 128) * (1.0f / 254), warm = (float(own >> 8) - 128) * (0.3f / 254);
    r.m.color = saturate(r.m.color * (1 + light) * float3(1 + warm, 1, 1 - warm));
}

// Something else is what the picture is about, so this goes pale: towards one colour, matte, and without its own light. `fade` has that
// colour in three bytes, by its root, and then how far it goes there. What it glows with still lights the rest.
static void pale(IN(Scene) s, REF(Surface) r) {
    uint own = s.inst[r.inst].fade;
    if (own >> 24 == 0) return;
    float much = float(own >> 24) * (1.0f / 255);
    float3 to = unorm4(own).rgb;
    r.m.color = mix(r.m.color, to * to, much);
    r.m.emission *= 1 - much;
    r.m.metallic *= 1 - much;
    r.m.roughness = mix(r.m.roughness, max(r.m.roughness, 0.6f), much);
}

// `print` is how wide a pixel is there, for textures that have smaller versions, and `foot` the same for edges.
static Surface uncoated(IN(Scene) s, IN(Hit) h, float3 wo, float blur, float print, float foot) {
    AT(Instance) it = s.inst[h.inst];
    AT(Tri) t = s.tris[h.tri];
    Surface r;
    r.inst = h.inst;
    r.p = xform(it.toWorld, float3(t.v0) + float3(t.e1) * h.uv.x + float3(t.e2) * h.uv.y);
    r.ns = normalOf(s, h, r.ng);
    soften(s, h, wo, foot, r);
    r.front = dot(r.ng, wo) > 0;
    uint mat = it.material;
    // Blurred enough, a surface is its average.
    bool dull = LAYERED && s.mats[mat].layers != 0 && h.t * blur * WIDER > s.mats[mat].widest;
    if (dull) mat = s.mats[mat].plain;
    AT(Material) m = s.mats[mat];
    Look look = { m.color, m.emission, m.roughness, m.metallic, m.transmission, m.ior, !dull && (!RICH || m.tex[2] == NONE), mat };
    r.m = look;
    if (RICH && (it.flags & PAINTED) != 0) {
        AT(Paint) p = s.paints[h.tri + it.paint];
        float2 uv = uvAt(p, h.uv), ua = float2(p.uv[1]) - float2(p.uv[0]), ub = float2(p.uv[2]) - float2(p.uv[0]);
        float wide = print > 0 ? print * sqrt(abs(ua.x * ub.y - ua.y * ub.x) / max(length(cross(xformDir(it.toWorld, t.e1), xformDir(it.toWorld, t.e2))), 1e-20f)) : 0.0f;
        float4 tint = tintAt(p, h.uv);
        r.m.color *= tint.rgb;
        bool sea = m.tex[0] != NONE && (s.sheets[m.tex[0]].flags & SEA) != 0;
        if (sea) {
            // Foam lies where long and short waves together push the water into itself, and breaks up into bubbles as it gets old.
            float fold = 2 * (tint.a + smoothAt(s, m.tex[0], uv, wide, false).r) - 2;
            float holes = smoothAt(s, m.tex[1], float2(uv.x * 6.13f + uv.y * 2.71f, uv.y * 6.13f - uv.x * 2.71f), wide * 6.7f, false).r;
            float foam = smoothstep(0.0f, 0.22f, -fold - holes * 0.45f);
            r.m.color = mix(r.m.color, float3(0.78f), foam);
            r.m.roughness = mix(r.m.roughness, 0.7f, foam);
        } else if (m.tex[0] != NONE) r.m.color *= smoothAt(s, m.tex[0], uv, wide, true).rgb;
        if (m.tex[1] != NONE && !sea) { float2 x = smoothAt(s, m.tex[1], uv, wide, false).gb; r.m.roughness *= x.x; r.m.metallic *= x.y; }
        if (m.tex[2] != NONE) r.m.emission *= smoothAt(s, m.tex[2], uv, wide, true).rgb;
        if (m.tex[3] != NONE) {
            float2 a = float2(p.uv[1]) - float2(p.uv[0]), b = float2(p.uv[2]) - float2(p.uv[0]);
            float det = a.x * b.y - a.y * b.x;
            float3 u = xformDir(it.toWorld, (float3(t.e1) * b.y - float3(t.e2) * a.y) * sign(det));
            float3 v = xformDir(it.toWorld, (float3(t.e1) * b.x - float3(t.e2) * a.x) * sign(det));   // up in the picture, where v grows downwards
            float3 x = smoothAt(s, m.tex[3], uv, wide, false).xyz * 2 - 1;
            x.xy *= m.bumps;
            u -= r.ns * dot(u, r.ns); v -= r.ns * dot(v, r.ns);
            if (det != 0 && dot(u, u) > 0 && dot(v, v) > 0) r.ns = normalize(normalize(u) * x.x + normalize(v) * x.y + r.ns * max(x.z, 1e-3f));
        }
        if (sea && r.front) {
            // Waves too short for the mesh can lean so that they would mirror what is under water. There they mirror what is just above it.
            float3 on = reflect(-wo, r.ns);
            float low = dot(on, r.ng);
            if (low < 0.02f) r.ns = normalize(wo + normalize(on + r.ng * (0.02f - low)));
        }
    }
    return r;
}
static Surface faced(Surface r, float3 wo) {
    if (!r.front) { r.ng = -r.ng; r.ns = -r.ns; }
    // An interpolated normal can face away from the viewer near silhouettes. Tilt it back just enough.
    float c = dot(r.ns, wo);
    if (c < 0.01f) r.ns = normalize(r.ns + wo * (0.01f - c));
    return r;
}

// Cloth has fibres that stand up from it. Seen from the side there are more of them in the way, and what light goes through them comes
// out paler, so soft cloth has a bright rim. `kept` is only about glass, so other materials have this in its first number, plus 1.
static void fuzz(IN(Scene) s, float3 wo, REF(Surface) r) {
    float much = s.mats[r.m.mat].kept[0] - 1;
    if (much <= 0 || s.mats[r.m.mat].transmission > 0) return;
    float c = 1 - saturate(dot(r.ns, wo));
    r.m.color = mix(r.m.color, sqrt(max(r.m.color, 0.0f)), much * c * c * (1 - r.m.metallic));
}

static Surface surface(IN(Scene) s, IN(Hit) h, float3 wo, float spread, float blur, float print = 0) {
    Surface r = uncoated(s, h, wo, blur, print, h.t * spread);
    AT(Instance) it = s.inst[h.inst];
    // Blurred ones have one without layers instead.
    if (LAYERED && s.mats[r.m.mat].layers != 0) coat(s, h, it, s.mats[r.m.mat], spread, blur, r);
    r = faced(r, wo);
    tell(s, r);
    fuzz(s, wo, r);
    pale(s, r);
    return r;
}

// ---- Materials. Everything is in a frame where z is the shading normal.

struct Bsdf { uint kind; float alpha; float3 color, f0; float ior, diffuse, pSpec, comp; bool delta; };
CONST uint PLASTIC = 0, METAL = 1, GLASS = 2;

static float fresnel(float c, float eta) {   // eta = far side / near side
    float g2 = eta * eta - 1 + c * c;
    if (g2 <= 0) return 1;
    float g = sqrt(g2), a = (g - c) / (g + c), b = (c * (g + c) - 1) / (c * (g - c) + 1);
    return 0.5f * a * a * (1 + b * b);
}
static float D(float3 h, float a) { float k = h.z * h.z * (a * a - 1) + 1; return a * a / (M_PI_F * k * k); }
static float lambda(float3 w, float a) { float c2 = w.z * w.z; return 0.5f * (sqrt(1 + a * a * max(1 - c2, 0.0f) / c2) - 1); }
static float3 sampleH(float3 wo, float a, float2 u) {   // visible normals, spherical-cap form
    float3 v = normalize(float3(a * wo.xy, wo.z));
    float phi = 2 * M_PI_F * u.x, z = (1 - u.y) * (1 + v.z) - v.z, r = sqrt(saturate(1 - z * z));
    float3 h = float3(r * cos(phi), r * sin(phi), z) + v;
    return normalize(float3(a * h.xy, max(h.z, 1e-6f)));
}
// Glint of light a GGX surface reflects in total, as scale and bias on F0 (MaterialX's fit).
static float2 ggxAlbedo(float x, float y) {
    float x2 = x * x, y2 = y * y;
    float4 r = float4(0.1003f, 0.9345f, 1, 1) + float4(-0.6303f, -2.323f, -1.765f, 0.2281f) * x + float4(9.748f, 2.229f, 8.263f, 15.94f) * y
        + float4(-2.038f, -3.748f, 11.53f, -55.83f) * x * y + float4(29.34f, 1.424f, 28.96f, 13.08f) * x2 + float4(-8.245f, -0.7684f, -7.507f, 41.26f) * y2
        + float4(-26.44f, 1.436f, -36.11f, 54.9f) * x2 * y + float4(19.99f, 0.2913f, 15.86f, 300.2f) * x * y2 + float4(-5.448f, 0.6286f, 33.37f, -285.1f) * x2 * y2;
    return saturate(r.xy / r.zw);
}

// How much of the light a surface gives back in all, as what is under its shine and as shine. Glass counts as the first.
static void givesBack(IN(Look) m, float c, REF(float3) under, REF(float3) shine) {
    float f0 = (m.ior - 1) / (m.ior + 1), rough = max(m.roughness, 0.03f);
    float2 ab = ggxAlbedo(saturate(c), rough * rough);
    float e = m.ior > 1.0001f ? saturate(f0 * f0 * ab.x + ab.y) : 0;
    under = (1 - m.metallic) * mix(m.color * (1 - e), float3(1), m.transmission);
    shine = (1 - m.metallic) * (1 - m.transmission) * e + m.metallic * m.color;
}
// That shine and a roughness in one number. No number stands for something that isn't one.
static float packShine(float3 c, float rough) {
    uint3 v = uint3(sqrt(saturate(c)) * 255 + 0.5f);
    return asfloat(v.x | v.y << 8 | v.z << 16 | uint(saturate(rough) * 125 + 1.5f) << 24);
}
static float4 shineOf(float x) {
    uint v = asuint(x);
    float3 c = float3(uint3(v, v >> 8, v >> 16) & 255u) * (1.0f / 255);
    return float4(c * c, saturate((float(v >> 24) - 1) * (1.0f / 125)));
}

static Bsdf makeBsdf(IN(Scene) s, IN(Look) m, float cosO, bool front, float pick) {
    Bsdf b;
    b.color = m.color;
    // Choosing one lobe at random with its own weight as the probability cancels the weight.
    b.kind = pick < m.metallic ? METAL : (pick - m.metallic < (1 - m.metallic) * m.transmission ? GLASS : PLASTIC);
    b.delta = m.roughness < 0.03f && b.kind != PLASTIC;
    float rough = max(m.roughness, 0.03f);
    b.alpha = rough * rough;
    b.ior = front ? m.ior : 1 / m.ior;
    b.diffuse = 0; b.pSpec = 1; b.comp = 1; b.f0 = m.color;
    float2 ab = ggxAlbedo(saturate(cosO), b.alpha);
    if (b.kind == PLASTIC) {
        b.ior = m.ior;
        float f0 = (m.ior - 1) / (m.ior + 1); f0 *= f0;
        float e = m.ior > 1.0001f ? saturate(f0 * ab.x + ab.y) : 0;
        b.diffuse = 1 - e;
        float d = b.diffuse * max3(b.color.x, b.color.y, b.color.z);
        b.pSpec = e > 0 ? clamp(e / (e + d), 0.1f, 1.0f) : 0;
    } else if (b.kind == METAL && !b.delta) {
        b.comp = 1 / max(ab.x + ab.y, 0.1f) - 1;   // energy lost to light bouncing between microfacets
    } else if (b.kind == GLASS && !b.delta) {
        float x = saturate(cosO) * 7;
        int i = min(int(x), 6), side = front ? 0 : 8;
        b.comp = 1 / mix(s.mats[m.mat].kept[side + i], s.mats[m.mat].kept[side + i + 1], x - i);
    }
    return b;
}

// Returns f * |cos| and the pdf for a pair of directions. Mirror-like lobes return zero.
static float3 evalBsdf(IN(Bsdf) b, float3 wo, float3 wi, REF(float) pdf) {
    pdf = 0;
    if (b.delta) return 0;
    if (b.kind == GLASS) {
        bool refl = wi.z > 0;
        float3 h = normalize(refl ? wo + wi : wo + wi * b.ior);
        if (h.z < 0) h = -h;
        float co = dot(wo, h), ci = dot(wi, h);
        if (co <= 0 || (refl ? ci <= 0 : ci >= 0)) return 0;
        float F = fresnel(co, b.ior), d = D(h, b.alpha), lo = lambda(wo, b.alpha), li = lambda(wi, b.alpha);
        float vis = d * co / ((1 + lo) * wo.z);    // pdf of h
        if (refl) {
            pdf = F * vis / (4 * co);
            return pdf * (1 + lo) / (1 + lo + li) * b.comp;
        }
        float k = co + b.ior * ci;
        pdf = (1 - F) * vis * b.ior * b.ior * -ci / (k * k);
        return sqrt(b.color) * (pdf * (1 + lo) / (1 + lo + li) * b.comp);
    }
    if (wi.z <= 0) return 0;
    float3 f = 0;
    if (b.pSpec > 0) {
        float3 h = normalize(wo + wi);
        float c = dot(wo, h), d = D(h, b.alpha), lo = lambda(wo, b.alpha), li = lambda(wi, b.alpha);
        float spec = d / (4 * wo.z * (1 + lo + li));
        pdf = b.pSpec * d / (4 * wo.z * (1 + lo));
        if (b.kind == METAL) {
            float s = 1 - c, s2 = s * s;
            f = (b.f0 + (1 - b.f0) * (s2 * s2 * s)) * (1 + b.f0 * b.comp) * spec;
        } else {
            f = fresnel(c, b.ior) * spec;
        }
    }
    if (b.kind == PLASTIC) {
        f += b.color * (b.diffuse * wi.z * M_1_PI_F);
        pdf += (1 - b.pSpec) * wi.z * M_1_PI_F;
    }
    return f;
}

// Samples a direction; returns throughput (f * cos / pdf).
static float3 sampleBsdf(IN(Bsdf) b, float3 wo, float2 u, float pick, REF(float3) wi, REF(float) pdf) {
    pdf = 0;
    if (b.kind == GLASS) {
        float3 h = b.delta ? float3(0, 0, 1) : sampleH(wo, b.alpha, u);
        float co = dot(wo, h);
        if (co <= 0) return 0;
        float F = fresnel(co, b.ior);
        bool refl = pick < F;
        if (refl) wi = 2 * co * h - wo;
        else {
            float e = 1 / b.ior, k = 1 - e * e * (1 - co * co);
            wi = (e * co - sqrt(max(k, 0.0f))) * h - e * wo;
        }
        if (refl != (wi.z > 0)) return 0;
        float3 tint = refl ? float3(1) : sqrt(b.color);
        if (b.delta) return tint;
        evalBsdf(b, wo, wi, pdf);
        float lo = lambda(wo, b.alpha), li = lambda(wi, b.alpha);
        return tint * ((1 + lo) / (1 + lo + li) * b.comp);
    }
    if (b.delta) {
        wi = float3(-wo.xy, wo.z);
        float s = 1 - wo.z, s2 = s * s;
        return b.f0 + (1 - b.f0) * (s2 * s2 * s);
    }
    if (pick < b.pSpec) {
        float3 h = sampleH(wo, b.alpha, u);
        wi = 2 * dot(wo, h) * h - wo;
    } else {
        float r = sqrt(u.x), phi = 2 * M_PI_F * u.y;
        wi = float3(r * cos(phi), r * sin(phi), sqrt(max(1 - u.x, 1e-7f)));
    }
    float3 f = evalBsdf(b, wo, wi, pdf);
    return pdf > 0 ? f / pdf : float3(0);
}

// ---- Path tracing

static float3 environment(UNIFORM(Params) P, float3 d) { return mix(float3(P.envBottom), float3(P.envTop), sqrt(saturate(d.z))); }
static float sunPdf(UNIFORM(Params) P) { return P.sunPick / (2 * M_PI_F * (1 - P.sunCosMax)); }

// A sky that is a picture. The middle of it is straight ahead, along +y, and it goes on to the right.
static float2 skyAt(UNIFORM(Params) P, float3 d) {
    float u = 0.5f + atan2(d.x, d.y) / (2 * M_PI_F) + P.skyTurn;
    return float2(u - floor(u), acos(clamp(d.z, -1.0f, 1.0f)) / M_PI_F);
}
static float3 skyWay(UNIFORM(Params) P, float2 uv) {
    float phi = (uv.x - 0.5f - P.skyTurn) * 2 * M_PI_F, th = uv.y * M_PI_F;
    return float3(sin(th) * sin(phi), sin(th) * cos(phi), cos(th));
}
static float3 skyTexel(IN(Scene) s, Sheet t, int x, int y) {
    uint v = bitsOf(s.texels[t.first + clamp(y, 0, int(t.h) - 1) * t.w + wrap(x, t.w, false)]);
    return float3(uint3(v, v >> 9, v >> 18) & 511u) * exp2(float(v >> 27) - 24);
}
static float3 skyColor(IN(Scene) s, UNIFORM(Params) P, float2 uv) {
    Sheet t = s.sheets[P.sky];
    float2 p = uv * float2(t.w, t.h) - 0.5f, f = floor(p), w = p - f;
    int x = int(f.x), y = int(f.y);
    return float3(P.skyTint) * mix(mix(skyTexel(s, t, x, y), skyTexel(s, t, x + 1, y), w.x), mix(skyTexel(s, t, x, y + 1), skyTexel(s, t, x + 1, y + 1), w.x), w.y);
}
static float skyPdf(IN(Scene) s, UNIFORM(Params) P, float2 uv) {
    uint x = min(uint(uv.x * P.skyWide), P.skyWide - 1), y = min(uint(uv.y * P.skyTall), P.skyTall - 1);
    return P.skyPick * s.cells[y * P.skyWide + x].share / (2 * M_PI_F * M_PI_F * max(sin(uv.y * M_PI_F), 1e-5f));
}
// A picture of everything around a place, and which way it has what.
static float3 wayOf(float2 uv) {
    float a = (uv.x - 0.5f) * 2 * M_PI_F, b = uv.y * M_PI_F;
    return float3(sin(b) * sin(a), sin(b) * cos(a), cos(b));
}
static float2 disk(float2 u) { float r = sqrt(u.x), p = 2 * M_PI_F * u.y; return r * float2(cos(p), sin(p)); }
static float tent(float u) { return u < 0.5f ? sqrt(2 * u) - 1 : 1 - sqrt(2 - 2 * u); }

// What a camera without a lens sees at a place in the picture, counted in pixels.
static void sight(UNIFORM(Params) P, float2 px, REF(float3) o, REF(float3) d) {
    float2 ndc = float2(px.x / P.width * 2 - 1, 1 - px.y / P.height * 2);
    float3 aside = float3(P.camRight) * ndc.x + float3(P.camUp) * ndc.y;
    o = float3(P.camPos) + (P.flat != 0 ? aside : float3(0));
    d = P.flat != 0 ? float3(P.camFwd) : normalize(float3(P.camFwd) + aside);
}
// How much of what is `t` away along `d` is hidden by fog.
static float fogged(UNIFORM(Params) P, float3 o, float3 d, float t) {
    if (P.mistAmount <= 0) return 0;
    float len = min(t, 1e6f) - P.mistFrom;
    if (len <= 0) return 0;
    if (P.mistHigh > 0) {
        // How much there is below each end: all of it down to where it lies, and less and less above.
        float a = o.z + d.z * P.mistFrom - P.mistGround, b = a + d.z * len, h = P.mistHigh;
        if (abs(b - a) < 1e-3f * h) len *= exp(-max(a, 0.0f) / h);
        else len *= ((b < 0 ? b : h * (1 - exp(-b / h))) - (a < 0 ? a : h * (1 - exp(-a / h)))) / (b - a);
    }
    return 1 - exp(-P.mistAmount * max(len, 0.0f));
}
static void cameraRay(UNIFORM(Params) P, float2 px, float2 lens, REF(float3) o, REF(float3) d) {
    // All that is around it.
    if (P.flat == 2) { o = P.camPos; d = wayOf(px / float2(P.width, P.height)); return; }
    float2 ndc = float2(px.x / P.width * 2 - 1, 1 - px.y / P.height * 2);
    float3 dir = float3(P.camFwd) + float3(P.camRight) * ndc.x + float3(P.camUp) * ndc.y;
    o = P.camPos;
    if (P.lensRadius > 0) {
        float2 l = disk(lens) * P.lensRadius;
        float3 off = normalize(float3(P.camRight)) * l.x + normalize(float3(P.camUp)) * l.y;
        dir = dir * P.focus - off;
        o += off;
    } else if (P.flat != 0) {
        o += dir - float3(P.camFwd);
        dir = P.camFwd;
    }
    d = normalize(dir);
}

// Pictures while things move have light from few pixels, which is too coarse for a surface's own relief. So it is found
// without, and with it, how the light there leans: for light from one side, that is the way along the surface to walk under
// it. Where the average of that is `lean`, a normal n that isn't the surface's own, m, gets dot(n, m + lean) times as much.
static float3 leaning(float3 w, float3 n) {
    float c = dot(w, n);
    return c > 0 ? (w - n * c) / max(c, 0.12f) : float3(0);
}
// How much that holds: not for what shines, where relief moves reflections around.
static float evenness(IN(Look) m) { return (1 - m.metallic) * (1 - m.transmission) * smoothstep(0.15f, 0.45f, m.roughness); }

// What a path that meets nothing sees there: the sky, and the sun if it is right there. `others` is how much more often lights
// that aren't the sun were looked for.
static float3 beyond(IN(Scene) s, UNIFORM(Params) P, float3 d, float lastPdf, float others, REF(float3) sun) {
    float3 sky;
    if (LAYERED && P.sky != NONE) {
        float2 uv = skyAt(P, d);
        sky = skyColor(s, P, uv);
        if (lastPdf > 0) { float pl = skyPdf(s, P, uv) * others; sky *= lastPdf * lastPdf / (lastPdf * lastPdf + pl * pl); }
    } else sky = environment(P, d);
    sun = 0;
    if (P.sunPick > 0 && others == 1 && dot(d, float3(P.sunDir)) >= P.sunCosMax) sun = float3(P.sunRadiance) * (lastPdf > 0 ? lastPdf * lastPdf / (lastPdf * lastPdf + sunPdf(P) * sunPdf(P)) : 1);
    return sky;
}
// How much of its light a lamp sends at an angle from straight ahead that has this cosine. Its material has where its beam ends and
// where that begins to fade.
static float sends(AT(Material) m, float ahead) { return smoothstep(m.kept[0], m.kept[1], ahead); }
// How much a glowing surface counts that a path ran into, as lights are looked for too.
static float runInto(UNIFORM(Params) P, IN(Surface) sf, float3 d, float t, float lastPdf, float others) {
    if (lastPdf <= 0 || !sf.m.sampled) return 1;
    float pl = others * P.lightPdf * lum(sf.m.emission) * t * t / max(dot(sf.ng, -d), 1e-6f);
    return lastPdf * lastPdf / (lastPdf * lastPdf + pl * pl);
}

// A place on some light: which way and how far it is, how bright, and how likely it was to be picked, which is 0 if it doesn't shine this way.
struct Aim { float3 wi, Le; float dist, pl; uint who; };
CONST uint THE_SUN = 0xfffffffeu, THE_SKY = 0xfffffffdu, BEHIND = 0xfffffffcu, A_LAMP = 1u << 31;   // who gives light, or else the number of an object

static Aim aimed(IN(Scene) s, UNIFORM(Params) P, float3 p, float2 ul, float2 us) {
    Aim a;
    a.Le = 0; a.dist = INFINITY; a.pl = 0;
    if (us.x < P.sunPick) {
        float3 st, sb;
        basis(P.sunDir, st, sb);
        float c = 1 - ul.x * (1 - P.sunCosMax), r = sqrt(max(1 - c * c, 0.0f)), ph = 2 * M_PI_F * ul.y;
        a.wi = st * (r * cos(ph)) + sb * (r * sin(ph)) + float3(P.sunDir) * c;
        a.Le = P.sunRadiance; a.pl = sunPdf(P); a.who = THE_SUN;
    } else if (LAYERED && us.x < P.sunPick + P.skyPick) {
        uint n = P.skyWide * P.skyTall, i = min(uint((us.x - P.sunPick) / P.skyPick * n), n - 1);
        if (us.y >= s.cells[i].keep) i = s.cells[i].alias;
        float2 uv = (float2(i % P.skyWide, i / P.skyWide) + ul) / float2(P.skyWide, P.skyTall);
        a.wi = skyWay(P, uv);
        a.Le = skyColor(s, P, uv); a.pl = skyPdf(s, P, uv); a.who = THE_SKY;
    } else {
        float x = (us.x - P.sunPick - P.skyPick) / (1 - P.sunPick - P.skyPick) * P.lightCount;
        uint li = min(uint(x), P.lightCount - 1);
        if (us.y >= s.lights[li].keep) li = s.lights[li].alias;
        AT(LightTri) lt = s.lights[li];
        if (ul.x + ul.y > 1) ul = 1 - ul;
        float3 to = float3(lt.v0) + float3(lt.e1) * ul.x + float3(lt.e2) * ul.y - p;
        float d2 = dot(to, to);
        a.dist = sqrt(d2);
        a.wi = to / a.dist; a.who = lt.who;
        float cl = -dot(normalize(cross(float3(lt.e1), float3(lt.e2))), a.wi);
        if ((lt.flags & LAMP) == 0) cl = abs(cl);
        if (cl > 1e-6f) { a.Le = lt.radiance; a.pl = P.lightPdf * lum(a.Le) * d2 / cl; if ((lt.flags & BEAM) != 0) a.Le *= sends(s.mats[lt.who & ~A_LAMP], cl); }
    }
    return a;
}

// Some samples of one tile of 8 by 8 pixels. Each unit has a slot of its own to put its sums in: light, two guides, and
// how many samples met anything if someone wants to know.
// A picture keeps its guides in two buffers, because some drivers allow 128 MB in each at most.
struct Unit { uint tile, first, count, room; };       // `room`: the first of its paths, see `Walk`
static uint slotOf(UNIFORM(Params) P, uint unit, uint2 at) { return (unit * 64 + at.y * 8 + at.x) * (P.clear != 0 ? 4 : 3); }

// A path after its first bounce, and how many samples a unit has at most: `SLICE` in `effort.blood`.
struct Path { float3p o, d, beta, L, tint; float lastPdf, spread, blur, far; uint n, dim, guided; };
CONST uint MOST = 16;
// The number just under one above 0, so that rounding doesn't send a look meant for the sun to the sky.
static float below(float x) { return asfloat(asuint(x) - 1u); }
// How many places on lamps a path looks at from where it is, before it sends a ray to one of them, the sun or the sky.
CONST uint AIMS = 6;

// Which light a finished picture's path asks for from where it is: the way to it and what it gives if nothing is in the way, or nothing.
// Several places on lights are looked at, and one ray goes to one of them: the more often, the more it would give. What comes back counts
// for all of them, so none was looked at in vain. One of them is on the sun and one in the sky, if there are such, and the rest are spread
// over the lamps. What shines nearly as narrowly as the sun is wide looks at three places on it, as few of them shine back.
static float3 chosen(UNIFORM(Params) P, IN(Scene) s, IN(Surface) sf, IN(Bsdf) b, float3 wo, float3 t, float3 bt, float2 ul, float2 us, float pick, REF(float3) wi, REF(float) dist) {
    uint suns = P.sunPick > 0 ? (b.alpha * b.alpha < 18 * (1 - P.sunCosMax) ? 3u : 1u) : 0u, skies = LAYERED && P.skyPick > 0 ? 1u : 0u, lamps = P.lightCount > 0 ? AIMS : 0u;
    float total = 0, own = 0, rest = 1 - P.sunPick - P.skyPick;
    float3 give = 0;
    wi = 0; dist = 0;
    for (uint j = 0; j < suns + skies + lamps; j++) {
        float2 uj = ul + float2(0.7548776662f, 0.5698402910f) * float(j), vj = float2(0, us.y + 0.6180339887f * float(j));
        uj -= floor(uj); vj.y -= floor(vj.y);
        float scale;
        if (j < suns) { vj.x = min((us.x + float(j)) * P.sunPick / float(suns), below(P.sunPick)); scale = P.sunPick / float(suns); }
        else if (j < suns + skies) { vj.x = min(P.sunPick + us.x * P.skyPick, below(P.sunPick + P.skyPick)); scale = P.skyPick; }
        else { vj.x = max(1 - rest + rest * (us.x + float(j - suns - skies)) / float(lamps), P.sunPick + P.skyPick); scale = rest / float(lamps); }
        Aim a = aimed(s, P, sf.p, uj, vj);
        if (!(a.pl > 0)) continue;
        float3 wl = float3(dot(a.wi, t), dot(a.wi, bt), dot(a.wi, sf.ns));
        float pb;
        float3 f = dot(a.wi, sf.ng) * wl.z > 0 ? evalBsdf(b, wo, wl, pb) : float3(0);
        float3 c = f * a.Le * (scale * a.pl / (a.pl * a.pl + pb * pb));
        float worth = lum(c);
        if (!(worth > 0) || !(worth < INFINITY)) continue;
        total += worth;
        float p = worth / total;
        if (pick < p) { give = c; own = worth; wi = a.wi; dist = a.dist; pick /= p; } else pick = (pick - p) / (1 - p);
    }
    return own > 0 ? give * (total / own) : float3(0);
}

// How much of what a surface gives back, `f`, is shine.
static float3 shineIn(IN(Bsdf) b, float3 f, float3 wi) {
    if (b.kind != PLASTIC) return b.kind == METAL ? 1.0f : 0.0f;
    return saturate(1 - b.color * (b.diffuse * max(wi.z, 0.0f) * M_1_PI_F) / max(f, 1e-12f));
}

// What some samples of a pixel add up to.
struct Sums { float4 light, guideA, guideB; float met; uint traced, steps; };

// A quick path goes through one kernel for each of its bounces, and through others in between that do nothing but trace. Those
// are several times as fast at it. Here is what waits meanwhile: whether two lamps at most reach where it was, what they give if so,
// and how it goes on.
struct Ask { float3 o, d, lit, shone; float dist; };
struct Later {
    Ask asks[2];
    float3 L, shine, flat, way, lean;
    bool direct;
    bool going, again;                // whether it goes on, and whether it has come here before
    float3 o, d, beta, share, tint;
    float lastPdf, spread, blur, far;
    bool guided, keyless;
    bool sheltered;                   // whether all that is left to ask is if it sees the sky
    uint dim, bounce;
    Hit hit;                          // what it met, if it has been here before
};

// `n` is the first of `count` samples. `QUICK` is for pictures while things move.
INTEGRATES(UNIFORM(Params) P, IN(Scene) s, uint2 px, uint n, uint count, REF(Sums) sums, REF(Later) later) {
    uint id = px.y * P.width + px.x;
    float4 acc = 0;                   // rgb sum, plus luminance of odd samples to estimate noise
    uint end = n + count, traced = 0, steps = 0, bounce = 0;
    float3 o, d, L = 0, beta = 1;
    float lastPdf = 0;                // 0: the last bounce can't be sampled by lights (camera or mirror)
    bool fresh = true;
    // For the denoiser: colour and squared brightness, then normal and nearness (1 / distance, so the sky is 0), of what the pixel shows.
    // Mirrors show what is in them.
    float4 ga = 0, gb = 0;
    float3 tint = 1;
    float far = 0, spread = 0, blur = 0, met = 0;
    bool guided = false;
    // For pictures while things move: which way the light comes from where the guides are, see `leaning`.
    float3 way = 0, flat = 0;
    float others = 1;
    // And the part of it that is shine, how much of what the path still finds is, and what the surface makes of that.
    float3 shine = 0, share = 0;
    float gloss = 0;
    bool keyless = false;             // whether the last bounce was where `sharpen` sees to the lamp
    Rng rng;
    // The first stretch of all samples comes first, and the rest of each path waits here. So neighbours look at the same things
    // at the same time, and nobody has to paint a surface in full while the others are at their third bounce. Either way, a pixel
    // whose path is over goes on with another right away, so that SIMD lanes don't sit idle.
    Path kept[QUICK ? 1 : MOST];
    uint waiting = 0;
    bool starting = !QUICK && !ONE_BY_ONE;
    if (QUICK && later.again) {
        rng.index = n; rng.seed = hash(id ^ hash(P.seed)); rng.dim = later.dim;
        d = later.d; o = 0; L = later.L; shine = later.shine; flat = later.flat; way = later.way;
        beta = later.beta; share = later.share; tint = later.tint;
        lastPdf = later.lastPdf; spread = later.spread; blur = later.blur; far = later.far;
        guided = later.guided; keyless = later.keyless;
        bounce = later.bounce; fresh = false;
    }
    while (true) {
        if (fresh) {
            rng.index = n; rng.seed = hash(id ^ hash(P.seed)); rng.dim = 0;
            float2 j = rng.next2(), lens = 0;
            if (P.lensRadius > 0) lens = rng.next2();
            cameraRay(P, float2(px) + (QUICK ? float2(0.5f) : P.tent != 0 ? float2(tent(j.x), tent(j.y)) + 0.5f : j), lens, o, d);
            L = 0; beta = 1; lastPdf = 0; bounce = 0; fresh = false;
            tint = 1; far = 0; guided = P.guides == 0; spread = pixelSpread(P); blur = 0;
            way = 0; flat = 0; others = 1;
            if (QUICK) { shine = 0; share = 0; gloss = 0; keyless = false; }
        }
        bool done = false;
        Hit h;
        traced++;
        float3 add = 0;
        bool found = false;
        if (QUICK && later.again) { h = later.hit; found = h.inst != NONE; }
        else if (QUICK) found = look(P, s, id, o, d, 0u, h);
        else found = trace<false>(s, P.root, o, d, INFINITY, bounce > 0 ? LAMPS : 0u, h);
        if (!found) {
            float3 sun;
            add = beyond(s, P, d, lastPdf, others, sun);
            // A lamp has that one, see `Stage.fast`.
            if (QUICK || P.flat != 2 || bounce > 0) add += sun;
            if (bounce == 0 && P.hasBackdrop != 0) add = P.backdrop;
            if (bounce == 0 && P.clear != 0) add = 0;
            done = true;
            if (!guided) { ga.xyz += tint; guided = true; }
        }
        steps += h.steps;
        if (!QUICK && P.mistAmount > 0 && lastPdf == 0 && P.flat != 2 && (found || bounce > 0 || P.clear == 0)) {
            float part = fogged(P, o, d, found ? h.t : INFINITY);
            L += beta * part * float3(P.mist);
            beta *= 1 - part;
        }
        Surface sf;
        if (!done) {
            if (bounce == 0) { met += 1; if (P.flat != 0) spread = firstSpread(P, h.t); }
            sf = surface(s, h, -d, spread, blur);
            // A camera that looks all around may be inside of someone's head.
            if (!QUICK && P.flat == 2 && bounce == 0 && !sf.front) { o = offsetRay(sf.p, sf.ng * -1.0f); continue; }
            float3 e = sf.m.emission;
            // `Stage.fast` has made lamps of these.
            if (!QUICK && P.flat == 2 && bounce == 0 && P.keyWho != 0 && sf.m.sampled) e = 0;
            if (QUICK && keyless && (s.inst[h.inst].flags & LAMP) != 0 && (A_LAMP | s.inst[h.inst].material) == P.keyWho) e = 0;
            keyless = false;
            if (lum(e) > 0) {
                add = e * runInto(P, sf, d, h.t, lastPdf, others);
                if ((s.inst[h.inst].flags & BEAM) != 0) add *= sends(s.mats[sf.m.mat], dot(sf.ng, -d));
            }
            done = bounce >= P.maxBounces;
            far += h.t;
            if (!guided && (done || lum(e) > 0)) { ga.xyz += tint; gb += float4(QUICK ? bareNormal(s, h, -d) : sf.ns, 1 / far); guided = true; }
        }
        add *= beta;
        if (bounce > 0 && P.clampIndirect > 0) add *= min(1.0f, P.clampIndirect / max(lum(add), 1e-9f));
        if (QUICK) { shine += add * share; add *= 1 - share; }
        L += add;

        if (!done) {
            float3 t, bt;
            bool here = QUICK && !guided;
            if (here) {
                flat = bareNormal(s, h, -d);
                sf.ns = normalize(mix(sf.ns, flat, evenness(sf.m)));
            }
            basis(sf.ns, t, bt);
            float3 wo = float3(dot(-d, t), dot(-d, bt), dot(-d, sf.ns));
            float2 pick = rng.next2(), ub = rng.next2();
            Bsdf b = makeBsdf(s, sf.m, wo.z, sf.front, pick.x);
            if (!guided) {
                if (b.delta && b.kind == METAL && bounce < 6) tint *= b.f0;
                else if (QUICK) {
                    float3 under, over;
                    givesBack(sf.m, wo.z, under, over);
                    ga.xyz = tint * under;
                    gloss = packShine(tint * over, sf.m.roughness);
                    gb = float4(flat, 1 / far);     // relief would keep `recall` from going on
                    guided = true;
                } else {
                    ga.xyz += tint * (b.kind == PLASTIC ? b.color * b.diffuse + (1 - b.diffuse) : b.kind == METAL ? b.f0 : float3(1));
                    gb += float4(sf.ns, 1 / far);
                    guided = true;
                }
            }

            // `sharpen` finds what the sun does to what is seen, so here all looks go to the other lights.
            bool sunless = QUICK && here && b.kind != GLASS && P.sunPick > 0 && P.keyWho == 0;
            keyless = QUICK && here && guided && b.kind != GLASS && P.keyWho != 0;
            others = !sunless ? 1.0f : P.sunPick < 1 ? 1 / (1 - P.sunPick) : 1e6f;
            // Lamps are asked for by name there, unless something nearly mirrors them. So the last ray only has to find the sky.
            bool sheltered = QUICK && later.again && bounce + 1 >= P.maxBounces && !b.delta && b.kind != GLASS && b.alpha > 0.1f;
            if (QUICK) later.sheltered = sheltered;
            if (!b.delta && (P.lightCount > 0 || P.skyPick > 0 || P.sunPick > 0 && !sunless)) {
                float2 ul = rng.next2(), us = rng.next2();
                if (!QUICK) {
                    float3 wi;
                    float dist;
                    float3 give = chosen(P, s, sf, b, wo, t, bt, ul, us, rng.next2().x, wi, dist);
                    if (lum(give) > 0) {
                        Hit sh;
                        traced++;
                        bool blocked = trace<true>(s, P.root, offsetRay(sf.p, dot(wi, sf.ng) > 0 ? sf.ng : -sf.ng), wi, dist * 0.9999f, 0u, sh);
                        steps += sh.steps;
                        if (!blocked) {
                            float3 c = beta * give;
                            if (bounce > 0 && P.clampIndirect > 0) c *= min(1.0f, P.clampIndirect / max(lum(c), 1e-9f));
                            L += c;
                        }
                    }
                } else {
                    if (sunless) us.x = max(mix(P.sunPick, 1.0f, us.x), P.sunPick);
                    Aim a = aimed(s, P, sf.p, ul, us);
                    float3 wi = a.wi, Le = a.Le;
                    float dist = a.dist, pl = keyless && a.who == P.keyWho ? 0.0f : a.pl * others;
                    if (pl > 0) {
                        float3 wl = float3(dot(wi, t), dot(wi, bt), dot(wi, sf.ns));
                        float pb, side = dot(wi, sf.ng);
                        float3 f = side * wl.z > 0 ? evalBsdf(b, wo, wl, pb) : float3(0);
                        if (max3(f.x, f.y, f.z) > 0) {
                            // A kernel of its own sends the ray.
                            traced++;
                            float3 c = beta * f * Le * (sheltered && a.who != THE_SKY && a.who != THE_SUN ? 1 / pl : pl / (pl * pl + pb * pb)), over = here ? shineIn(b, f, wl) : share;
                            if (bounce > 0 && P.clampIndirect > 0) c *= min(1.0f, P.clampIndirect / max(lum(c), 1e-9f));
                            Ask q = { offsetRay(sf.p, side > 0 ? sf.ng : -sf.ng), wi, c * (1 - over), c * over, dist * 0.9999f };
                            // The first lamp is that of what the pixel shows, as `lean` needs to know which one that was.
                            if (all(isfinite(c))) { if (here) later.asks[0] = q; else later.asks[1] = q; }
                            if (here && guided) { later.direct = true; later.lean = leaning(wi, flat); }
                        }
                    }
                }
            }

            float3 wi;
            // The lobe pick is spent, so rescale nothing and use its partner for reflect/refract.
            beta *= sampleBsdf(b, wo, ub, pick.y, wi, lastPdf);
            float3 w = t * wi.x + bt * wi.y + sf.ns * wi.z;
            if (here && guided) { float p; share = b.delta ? float3(b.kind == METAL ? 1.0f : 0.0f) : shineIn(b, evalBsdf(b, wo, wi, p), wi); }
            float side = dot(w, sf.ng);
            float q = max3(beta.x, beta.y, beta.z);
            if (!(q > 0) || side * wi.z <= 0) done = true;
            else {
                o = offsetRay(sf.p, side > 0 ? sf.ng : -sf.ng);
                d = normalize(w);
                if (here && guided) way = leaning(d, flat);
                if (lastPdf > 0) { blur += 0.03f / sqrt(lastPdf); spread += 0.03f / sqrt(lastPdf); }
                if (++bounce > 3) {
                    q = min(q, 0.95f);
                    if (rng.next2().x >= q) done = true; else beta /= q;
                }
            }
        }
        if (starting && !done) {
            Path k = { o, d, beta, L, tint, lastPdf, spread, blur, far, n, rng.dim, guided ? 1u : 0u };
            kept[waiting++] = k;
        }
        if (done) {
            if (all(isfinite(L))) { acc += float4(L, (n & 1) != 0 ? lum(L) : 0); ga.w += lum(L) * lum(L); }
            if (!guided) ga.xyz += tint;
        }
        if (QUICK) {
            // Whoever sees to the last stretch knows nothing of guides.
            if (!done && !guided && later.again && bounce >= P.maxBounces) { ga.xyz = tint; gb = float4(bareNormal(s, h, -d), 1 / far); guided = true; }
            if (!all(isfinite(L)) || !all(isfinite(shine))) { L = 0; shine = 0; }
            later.L = L; later.shine = shine; later.flat = flat; later.way = way;
            later.going = !done && all(isfinite(beta));
            later.o = o; later.d = d; later.beta = beta; later.share = share; later.tint = tint;
            later.lastPdf = lastPdf; later.spread = spread; later.blur = blur; later.far = far;
            later.guided = guided; later.keyless = keyless; later.dim = rng.dim; later.bounce = bounce;
            ga.w = gloss;
            break;
        }
        if (ONE_BY_ONE) {
            fresh = done;
            if (done && ++n == end) break;
            continue;
        }
        if (starting) {
            fresh = ++n != end;
            if (fresh) continue;
            starting = false; done = true;
        }
        if (done) {
            if (waiting == 0) break;
            Path k = kept[--waiting];
            o = k.o; d = k.d; beta = k.beta; L = k.L; tint = k.tint; lastPdf = k.lastPdf; spread = k.spread; blur = k.blur; far = k.far; n = k.n; guided = k.guided != 0;
            rng.index = n; rng.seed = hash(id ^ hash(P.seed)); rng.dim = k.dim;
            bounce = 1; others = 1;
        }
    }
    sums.light = acc; sums.guideA = ga; sums.guideB = gb; sums.met = met; sums.traced = traced; sums.steps = steps;
}
// Nine numbers of four for each path. Directions along the surface are all that is left of where light came from.
CONST uint LATER = 9u;
CONST uint GOING = 1u, GUIDED = 2u, KEYLESS = 4u, DIRECT = 8u, FACED = 16u, SHELTERED = 32u, GLOWS = 64u;
static void keep(IN(Later) l, RWBUF(uint4) later, uint at) {
    float3 u, v;
    bool round = any(l.flat != 0);
    uint n = round ? packNormal(l.flat) : 0u;
    basis(round ? unpackNormal(n) : float3(0, 0, 1), u, v);
    float3 lit[2] = { float3(0), float3(0) }, shone[2] = { float3(0), float3(0) };
    float2 dist = 0;
    // The room for the second lamp has the way it goes on, until there is one.
    later[at + 1] = uint4(0, 0, 0, packNormal(l.d));
    for (uint k = 0; k < 2; k++) {
        Ask a = l.asks[k];
        if (a.dist <= 0) continue;
        later[at + k] = uint4(asuint(a.o.x), asuint(a.o.y), asuint(a.o.z), packNormal(a.d));
        lit[k] = min(a.lit, 60000.0f); shone[k] = min(a.shone, 60000.0f);
        if (k == 0) dist.x = a.dist; else dist.y = a.dist;
    }
    float3 L = min(l.L, 60000.0f), shine = min(l.shine, 60000.0f), beta = min(l.beta, 60000.0f);
    later[at + 2] = uint4(asuint(dist.x), asuint(dist.y), packHalves(L.xy), packHalves(float2(L.z, dot(l.way, u))));
    later[at + 3] = uint4(packHalves(float2(dot(l.way, v), dot(l.lean, u))), packHalves(float2(dot(l.lean, v), 0)), packHalves(shine.xy), packHalves(float2(shine.z, 0)));
    later[at + 4] = uint4(packHalves(lit[0].xy), packHalves(float2(lit[0].z, shone[0].x)), packHalves(shone[0].yz), packHalves(lit[1].xy));
    later[at + 5] = uint4(packHalves(float2(lit[1].z, shone[1].x)), packHalves(shone[1].yz), n, NONE);
    later[at + 6] = uint4(asuint(l.o.x), asuint(l.o.y), asuint(l.o.z), packNormal(l.d));
    later[at + 7] = uint4(packHalves(beta.xy), packHalves(float2(beta.z, l.share.x)), packHalves(l.share.yz), asuint(l.lastPdf));
    uint flags = (l.going ? GOING : 0u) | (l.guided ? GUIDED : 0u) | (l.keyless ? KEYLESS : 0u) | (l.direct ? DIRECT : 0u) | (round ? FACED : 0u) | (l.sheltered ? SHELTERED : 0u);
    later[at + 8] = uint4(packHalves(float2(l.spread, l.blur)), asuint(l.far), packRoot(l.tint), flags | (l.dim & 255u) << 8 | l.bounce << 16);
}

// What it was, once `meet` has put what it met where its ray was.
static Later kept(RWBUF(uint4) later, uint at) {
    uint4 a = later[at + 2], b = later[at + 3], c = later[at + 4], e = later[at + 5], f = later[at + 6], g = later[at + 7], h = later[at + 8], r = later[at];
    float2 l0 = unpackHalves(a.w), b0 = unpackHalves(b.x), c1 = unpackHalves(c.y), g1 = unpackHalves(g.y), h0 = unpackHalves(h.x);
    Later l;
    float3 u, v;
    l.flat = (h.w & FACED) != 0 ? unpackNormal(e.z) : float3(0);
    basis((h.w & FACED) != 0 ? l.flat : float3(0, 0, 1), u, v);
    l.L = float3(unpackHalves(a.z), l0.x); l.shine = float3(unpackHalves(b.z), unpackHalves(b.w).x);
    l.way = u * l0.y + v * b0.x; l.lean = u * b0.y + v * unpackHalves(b.y).x;
    Ask first = { float3(asfloat(r.x), asfloat(r.y), asfloat(r.z)), unpackNormal(r.w), float3(unpackHalves(c.x), c1.x), float3(c1.y, unpackHalves(c.z)), asfloat(a.x) };
    l.asks[0] = first; l.asks[1] = first; l.asks[1].dist = 0;
    l.direct = (h.w & DIRECT) != 0; l.going = (h.w & GOING) != 0; l.again = true;
    l.guided = (h.w & GUIDED) != 0; l.keyless = (h.w & KEYLESS) != 0; l.dim = h.w >> 8 & 255u; l.bounce = h.w >> 16; l.sheltered = false;
    l.o = 0; l.d = unpackNormal(later[at + 1].w);
    l.beta = float3(unpackHalves(g.x), g1.x); l.share = float3(g1.y, unpackHalves(g.z)); l.lastPdf = asfloat(g.w);
    l.spread = h0.x; l.blur = h0.y; l.far = asfloat(h.y); l.tint = unpackRoot(h.z);
    l.hit.t = asfloat(f.x); l.hit.uv = float2(asfloat(f.y), asfloat(f.z)); l.hit.tri = f.w; l.hit.inst = e.w; l.hit.steps = 0;
    return l;
}

static void meet(UNIFORM(Params) P, IN(Scene) s, RWBUF(uint4) later, uint at) {
    if ((later[at + 8].w & GOING) == 0) return;
    uint4 r = later[at + 6];
    Hit h;
    trace<false>(s, P.root, float3(asfloat(r.x), asfloat(r.y), asfloat(r.z)), unpackNormal(r.w), INFINITY, LAMPS, h);
    later[at + 6] = uint4(asuint(h.t), asuint(h.uv.x), asuint(h.uv.y), h.tri);
    later[at + 5].w = h.inst;
}

// Answers the second question, so that there is room for the next one.
static void answer(UNIFORM(Params) P, IN(Scene) s, RWBUF(uint4) later, uint at) {
    uint4 a = later[at + 2], b = later[at + 3], r = later[at + 1], c = later[at + 4], e = later[at + 5];
    float far = asfloat(a.y);
    if ((later[at + 8].w & GOING) == 0 || far <= 0) return;
    later[at + 1] = uint4(0, 0, 0, later[at + 6].w);
    later[at + 2].y = 0;
    Hit h;
    if (trace<true>(s, P.root, float3(asfloat(r.x), asfloat(r.y), asfloat(r.z)), unpackNormal(r.w), far, 0u, h)) return;
    float2 l0 = unpackHalves(a.w), e0 = unpackHalves(e.x);
    float3 L = float3(unpackHalves(a.z), l0.x) + float3(unpackHalves(c.w), e0.x), shine = float3(unpackHalves(b.z), unpackHalves(b.w).x) + float3(e0.y, unpackHalves(e.y));
    L = min(L, 60000.0f); shine = min(shine, 60000.0f);
    later[at + 2] = uint4(a.x, 0, packHalves(L.xy), packHalves(float2(L.z, l0.y)));
    later[at + 3] = uint4(b.x, b.y, packHalves(shine.xy), packHalves(float2(shine.z, 0)));
}

// The end of a path only matters if it glows. Most have asked for lamps already, and this finds the nearest one for the others.
// What `reached` has to ask then is only whether anything is in front of that, or of the sky.
static void glow(UNIFORM(Params) P, IN(Scene) s, RWBUF(uint4) later, uint at) {
    uint4 k = later[at + 8];
    if ((k.w & GOING) == 0 || (k.w & SHELTERED) != 0) return;
    uint4 r = later[at + 6], g = later[at + 7];
    float3 d = unpackNormal(r.w), ng;
    Hit h;
    if (!trace<false>(s, P.root, float3(asfloat(r.x), asfloat(r.y), asfloat(r.z)), d, INFINITY, LAMPS | ALONE, h)) return;
    AT(Instance) it = s.inst[h.inst];
    AT(Material) m = s.mats[it.material];
    float3 e = m.emission;
    float2 g1 = unpackHalves(g.y);
    float lastPdf = asfloat(g.w);
    bool shown = RICH && (it.flags & PAINTED) != 0 && m.tex[2] != NONE;
    if (shown) e *= textureAt(s, m.tex[2], uvAt(s.paints[h.tri + it.paint], h.uv), true).rgb;
    else if (lastPdf > 0) {
        normalOf(s, h, ng);
        float pl = P.lightPdf * lum(e) * h.t * h.t / max(abs(dot(ng, d)), 1e-6f);
        e *= lastPdf * lastPdf / (lastPdf * lastPdf + pl * pl);
    }
    if ((it.flags & BEAM) != 0) { normalOf(s, h, ng); e *= sends(m, abs(dot(ng, d))); }
    if ((k.w & KEYLESS) != 0 && (it.flags & LAMP) != 0 && (A_LAMP | it.material) == P.keyWho) e = 0;
    e = min(e * float3(unpackHalves(g.x), g1.x), 60000.0f);
    later[at + 7] = uint4(packHalves(e.xy), packHalves(float2(e.z, g1.y)), g.z, g.w);
    later[at + 8] = uint4(k.x, asuint(h.t * 0.9999f), k.z, k.w | GLOWS);
}

// The light of a quick path, once it is known which lamps reach it and where it ends.
static float4 reached(UNIFORM(Params) P, IN(Scene) s, BUF(uint4) later, uint at) {
    uint4 a = later[at + 2], b = later[at + 3], c = later[at + 4], e = later[at + 5], g = later[at + 7];
    uint flags = later[at + 8].w;
    float2 l0 = unpackHalves(a.w), b0 = unpackHalves(b.x), c1 = unpackHalves(c.y), e0 = unpackHalves(e.x);
    float3 L = float3(unpackHalves(a.z), l0.x), shine = float3(unpackHalves(b.z), unpackHalves(b.w).x);
    float3 lit[2] = { float3(unpackHalves(c.x), c1.x), float3(unpackHalves(c.w), e0.x) }, shone[2] = { float3(c1.y, unpackHalves(c.z)), float3(e0.y, unpackHalves(e.y)) };
    float2 way = float2(l0.y, b0.x), lean = float2(b0.y, unpackHalves(b.y).x), dist = float2(asfloat(a.x), asfloat(a.y));
    float direct = 0;
    for (uint k = 0; k < 2; k++) {
        float far = k == 0 ? dist.x : dist.y;
        if (far <= 0) continue;
        uint4 r = later[at + k];
        Hit h;
        if (trace<true>(s, P.root, float3(asfloat(r.x), asfloat(r.y), asfloat(r.z)), unpackNormal(r.w), far, 0u, h)) continue;
        L += lit[k]; shine += shone[k];
        if (k == 0 && (flags & DIRECT) != 0) direct = lum(lit[0]);
    }
    if ((flags & GOING) != 0) {
        uint4 r = later[at + 6];
        float2 g1 = unpackHalves(g.y);
        float3 share = float3(g1.y, unpackHalves(g.z)), add = float3(unpackHalves(g.x), g1.x), sun, d = unpackNormal(r.w);
        bool glows = (flags & GLOWS) != 0;
        Hit h;
        if (trace<true>(s, P.root, float3(asfloat(r.x), asfloat(r.y), asfloat(r.z)), d, glows ? asfloat(later[at + 8].y) : INFINITY, 0u, h)) add = 0;
        else if (!glows) { add *= beyond(s, P, d, asfloat(g.w), 1, sun); add += float3(unpackHalves(g.x), g1.x) * sun; }
        if (P.clampIndirect > 0) add *= min(1.0f, P.clampIndirect / max(lum(add), 1e-9f));
        shine += add * share; L += add * (1 - share);
    }
    float l = lum(L);
    lean = l > 0 && (flags & FACED) != 0 ? (lean * direct + max(l - direct, 0.0f) * way) / l : float2(0);
    // Two of each fit into one.
    L = min(L, 60000.0f); shine = min(shine, 60000.0f);
    return float4(asfloat(packHalves(L.xy)), asfloat(packHalves(float2(L.z, lean.x))), asfloat(packHalves(float2(lean.y, shine.x))), asfloat(packHalves(shine.yz)));
}

static void integrateUnit(UNIFORM(Params) P, IN(Scene) s, RWBUF(float4) slots, COUNTERS rays, BUF(Unit) units, uint2 at, uint group) {
    Unit unit = units[group];
    uint2 px = uint2(unit.tile % P.across, unit.tile / P.across) * 8 + at;
    if (px.x >= P.width || px.y >= P.height) return;
    Sums a;
    Later none;
    integrate<false>(P, s, px, unit.first, unit.count, a, none);
    uint slot = slotOf(P, group, at);
    slots[slot] = a.light; slots[slot + 1] = a.guideA; slots[slot + 2] = a.guideB;
    if (P.clear != 0) slots[slot + 3] = a.met;
    count(rays, group * 2, a.traced);
    count(rays, group * 2 + 1, a.steps);
}

#ifdef __METAL_VERSION__
// ---- Finished pictures, one bounce of many paths at a time

// `integrate` as kernels of their own: one that finds what rays hit, one for what happens there, and one that asks whether a light
// is in the way. Apple's chips are several times as fast at the first and the last when there is nothing else in them, as many more
// threads fit then, and nobody waits for a neighbour's longer path. Paths stay where they are, and lists say which ones go on.
struct Ray { float3p o; float far; float3p d; uint how; };
struct Met { float t; float2p uv; uint tri, inst; };
struct Walk { float3p beta, L, tint, n; float lastPdf, spread, blur, far, near; uint dim, state, traced, steps, stepsToLights, home; };
struct Asked { float3p o; float far; float3p d, c; };
struct Coat { float3p color, emission, n; float roughness, metallic, transmission; };
static_assert(sizeof(Ray) == PATH_RAY && sizeof(Met) == PATH_MET && sizeof(Walk) == PATH_WALK && sizeof(Asked) == PATH_ASKED && sizeof(Coat) == PATH_COAT, "a path has another size in shared.h");
CONST uint BOUNCE = 0xffffu, SHOWN = 1u << 16, STAYED = 1u << 17, COATED = 1u << 18;    // `state`: the bounce, whether the guides are known, and whether it was over at once

// All samples of a pixel are next to each other, and so are pixels. `home` says which sample a path is, of which pixel of which unit.
static uint2 pixelIn(uint k) { return uint2((k & 1) | (k >> 1 & 2) | (k >> 2 & 4), (k >> 1 & 1) | (k >> 2 & 2) | (k >> 3 & 4)); }
static uint2 pixelOf(UNIFORM(Params) P, Unit unit, uint home) { return uint2(unit.tile % P.across, unit.tile / P.across) * 8 + pixelIn(home >> 4 & 63); }

// Notes who goes on. Those that work together stay together.
static void goOn(COUNTERS tally, uint which, RWBUF(uint) list, bool on, uint i) {
    uint n = simd_sum(on ? 1u : 0u), k = simd_prefix_exclusive_sum(on ? 1u : 0u), first = 0;
    if (n == 0) return;
    if (simd_is_first()) first = atomic_fetch_add_explicit(&tally[which], n, memory_order_relaxed);
    first = simd_broadcast_first(first);
    if (on) list[first + k] = i;
}

// What happens where a path hit something, or nothing. `asks` says whether light may come from `ask`. Gives whether the path goes on.
// `WHOLE`: also finds what layers look like there.
template <bool WHOLE> static bool stride(UNIFORM(Params) P, IN(Scene) s, uint2 px, uint n, REF(Ray) ray, IN(Met) met, AT(Coat) coat, REF(Walk) w, REF(Asked) ask, REF(bool) asks) {
    uint bounce = w.state & BOUNCE;
    bool guided = (w.state & SHOWN) != 0;
    float3 d = ray.d, beta = w.beta;
    float3 add = 0;
    bool done = false;
    asks = false;
    if (P.mistAmount > 0 && w.lastPdf == 0 && P.flat != 2 && (met.inst != NONE || bounce > 0 || P.clear == 0)) {
        float part = fogged(P, ray.o, d, met.inst != NONE ? met.t : INFINITY);
        w.L = float3(w.L) + beta * part * float3(P.mist);
        beta *= 1 - part;
    }
    Surface sf;
    if (met.inst == NONE) {
        float3 sun;
        add = beyond(s, P, d, w.lastPdf, 1, sun);
        // A lamp has that one, see `Stage.fast`.
        if (P.flat != 2 || bounce > 0) add += sun;
        if (bounce == 0 && P.hasBackdrop != 0) add = P.backdrop;
        if (bounce == 0 && P.clear != 0) add = 0;
        done = true;
        if (!guided) w.state |= SHOWN;
    } else {
        Hit h = { met.t, met.uv, met.tri, met.inst, 0 };
        if (bounce == 0 && P.flat != 0) w.spread = firstSpread(P, h.t);
        if (WHOLE) sf = surface(s, h, -d, w.spread, w.blur);
        else sf = uncoated(s, h, -d, w.blur, 0, h.t * w.spread);
        if (!WHOLE && LAYERED && (w.state & COATED) != 0) {
            sf.m.color = coat.color; sf.m.emission = coat.emission; sf.m.roughness = coat.roughness; sf.m.metallic = coat.metallic; sf.m.transmission = coat.transmission;
            sf.m.sampled = false; sf.ns = coat.n;
            w.state &= ~COATED;
        }
        if (!WHOLE) { sf = faced(sf, -d); tell(s, sf); fuzz(s, -d, sf); pale(s, sf); }
        // A camera that looks all around may be inside of someone's head.
        if (P.flat == 2 && bounce == 0 && !sf.front) { ray.o = offsetRay(sf.p, sf.ng * -1.0f); return true; }
        float3 e = sf.m.emission;
        // `Stage.fast` has made lamps of these.
        if (P.flat == 2 && bounce == 0 && P.keyWho != 0 && sf.m.sampled) e = 0;
        if (lum(e) > 0) {
            add = e * runInto(P, sf, d, h.t, w.lastPdf, 1);
            if ((s.inst[h.inst].flags & BEAM) != 0) add *= sends(s.mats[sf.m.mat], dot(sf.ng, -d));
        }
        done = bounce >= P.maxBounces;
        w.far += h.t;
        if (!guided && (done || lum(e) > 0)) { w.n = sf.ns; w.near = 1 / w.far; w.state |= SHOWN; guided = true; }
    }
    add *= beta;
    if (bounce > 0 && P.clampIndirect > 0) add *= min(1.0f, P.clampIndirect / max(lum(add), 1e-9f));
    w.L = float3(w.L) + add;
    if (done) { if (bounce == 0) w.state |= STAYED; return false; }

    Rng rng;
    rng.index = n; rng.seed = hash((px.y * P.width + px.x) ^ hash(P.seed)); rng.dim = w.dim;
    float3 t, bt;
    basis(sf.ns, t, bt);
    float3 wo = float3(dot(-d, t), dot(-d, bt), dot(-d, sf.ns));
    float2 pick = rng.next2(), ub = rng.next2();
    Bsdf b = makeBsdf(s, sf.m, wo.z, sf.front, pick.x);
    if (!guided) {
        if (b.delta && b.kind == METAL && bounce < 6) w.tint = float3(w.tint) * b.f0;
        else {
            w.tint = float3(w.tint) * (b.kind == PLASTIC ? b.color * b.diffuse + (1 - b.diffuse) : b.kind == METAL ? b.f0 : float3(1));
            w.n = sf.ns; w.near = 1 / w.far; w.state |= SHOWN;
        }
    }
    if (!b.delta && (P.lightCount > 0 || P.skyPick > 0 || P.sunPick > 0)) {
        float2 ul = rng.next2(), us = rng.next2();
        float3 to;
        float dist;
        float3 c = beta * chosen(P, s, sf, b, wo, t, bt, ul, us, rng.next2().x, to, dist);
        if (lum(c) > 0) {
            if (bounce > 0 && P.clampIndirect > 0) c *= min(1.0f, P.clampIndirect / max(lum(c), 1e-9f));
            ask.o = offsetRay(sf.p, dot(to, sf.ng) > 0 ? sf.ng : -sf.ng); ask.far = dist * 0.9999f; ask.d = to; ask.c = c;
            asks = true;
        }
    }
    float3 wi;
    // The lobe pick is spent, so rescale nothing and use its partner for reflect/refract.
    beta *= sampleBsdf(b, wo, ub, pick.y, wi, w.lastPdf);
    float3 way = t * wi.x + bt * wi.y + sf.ns * wi.z;
    float side = dot(way, sf.ng), q = max3(beta.x, beta.y, beta.z);
    if (!(q > 0) || side * wi.z <= 0) done = true;
    else {
        ray.o = offsetRay(sf.p, side > 0 ? sf.ng : -sf.ng);
        ray.d = normalize(way); ray.how = LAMPS;
        if (w.lastPdf > 0) { w.blur += 0.03f / sqrt(w.lastPdf); w.spread += 0.03f / sqrt(w.lastPdf); }
        w.state++;
        if (++bounce > 3) {
            q = min(q, 0.95f);
            if (rng.next2().x >= q) done = true; else beta /= q;
        }
    }
    if (done && (w.state & BOUNCE) == 0) w.state |= STAYED;
    w.beta = beta; w.dim = rng.dim;
    return !done;
}

// The same sums as those of `integrate`, in the same order.
static void harvest(UNIFORM(Params) P, BUF(Walk) walks, RWBUF(float4) slots, COUNTERS rays, Unit unit, uint group, uint k) {
    uint2 at = pixelIn(k), px = uint2(unit.tile % P.across, unit.tile / P.across) * 8 + at;
    if (px.x >= P.width || px.y >= P.height) return;
    float4 acc = 0, ga = 0, gb = 0;
    float met = 0;
    uint traced = 0, steps = 0;
    for (uint j = 0; j < 2 * unit.count; j++) {
        uint m = j < unit.count ? j : 2 * unit.count - 1 - j, n = unit.first + m;
        AT(Walk) w = walks[unit.room + k * unit.count + m];
        if (((w.state & STAYED) != 0) != (j < unit.count)) continue;
        float3 L = w.L;
        if (all(isfinite(L))) { acc += float4(L, (n & 1) != 0 ? lum(L) : 0); ga.w += lum(L) * lum(L); }
        ga.xyz += float3(w.tint);
        gb += float4(float3(w.n), w.near);
        met += w.far > 0 ? 1 : 0;
        traced += w.traced; steps += w.steps + w.stepsToLights;
    }
    uint slot = slotOf(P, group, at);
    slots[slot] = acc; slots[slot + 1] = ga; slots[slot + 2] = gb;
    if (P.clear != 0) slots[slot + 3] = met;
    count(rays, group * 2, traced);
    count(rays, group * 2 + 1, steps);
}
#endif

// Adds what units brought to the picture. A tile's units stand in a row, and the first one's group adds
// them all, in order, so that the sum never depends on timing.
static void gather(UNIFORM(Params) P, BUF(float4) slots, BUF(Unit) units, RWBUF(float4) film, RWBUF(float4) guideA, RWBUF(float4) guideB, RWBUF(float) cover, uint2 at, uint g, uint groups) {
    uint tile = units[g].tile;
    if (g > 0 && units[g - 1].tile == tile) return;
    uint2 px = uint2(tile % P.across, tile / P.across) * 8 + at;
    if (px.x >= P.width || px.y >= P.height) return;
    uint id = px.y * P.width + px.x;
    float met = P.clear != 0 ? cover[id] : 0;
    float4 a = film[id], b = 0, c = 0;
    if (P.guides != 0) { b = guideA[id]; c = guideB[id]; }
    for (; g < groups && units[g].tile == tile; g++) {
        uint slot = slotOf(P, g, at);
        a += slots[slot]; b += slots[slot + 1]; c += slots[slot + 2];
        if (P.clear != 0) met += slots[slot + 3].x;
    }
    film[id] = a;
    if (P.guides != 0) { guideA[id] = b; guideB[id] = c; }
    if (P.clear != 0) cover[id] = met;
}

// What the centre of each pixel sees, in rows from `top` on. `back` has the seat of the instance above its lowest bit. Reports and `inspect` read this.
struct First { float3p p; uint object; float3p n; uint back; };

static void firstHit(UNIFORM(Params) P, IN(Scene) s, RWBUF(First) found, uint2 px, uint top) {
    float3 o, d;
    sight(P, float2(px.x, px.y + top) + 0.5f, o, d);
    First f = { float3(0), NONE, float3(0), 0 };
    Hit h;
    if (look(P, s, (px.y + top) * P.width + px.x, o, d, FAINT, h)) {
        Surface sf = surface(s, h, -d, firstSpread(P, h.t), 0);
        f.p = sf.p; f.object = s.inst[h.inst].object; f.n = sf.ns; f.back = (sf.front ? 0u : 1u) | s.inst[h.inst].seat << 1;
    }
    found[px.y * P.width + px.x] = f;
}

// Where the light in a pixel comes from. The same paths as in `integrate`, but every bit of light is written down by itself,
// with who gave it, instead of added up.
struct Pick { uint pixel, n; };                      // a pixel, and which of its samples
struct Glint { float3p light; uint who, by, kind; }; // `by`: what it came off last on its way to the eye, or what is in the way
CONST uint OVER = 0u;                                // no more of this path
CONST uint OWN = 1u, STRAIGHT = 2u, BOUNCED = 3u;    // from what is seen itself, straight from a light, and off something else
// These don't reach the eye, and are only told about what is seen itself. Light that something keeps away, light from behind
// the surface, as if it were in front, and a lamp that shines another way.
CONST uint BLOCKED = 4u, AWAY = 5u, ELSEWHERE = 6u;
CONST uint COLOUR = 7u;                              // what is seen: `light` is its colour, and `by` how metallic, see-through and rough it is

// `batch` paths, with `across` shares for each.
static void account(UNIFORM(Params) P, IN(Scene) s, BUF(Pick) picks, RWBUF(Glint) shares, uint at) {
    Pick k = picks[at];
    uint to = at * P.across, end = to + P.across - 1;
    Rng rng;
    rng.index = k.n; rng.seed = hash(k.pixel ^ hash(P.seed)); rng.dim = 0;
    float3 o, d, beta = 1;
    float2 j = rng.next2(), lens = 0;
    if (P.lensRadius > 0) lens = rng.next2();
    cameraRay(P, float2(k.pixel % P.width, k.pixel / P.width) + (P.tent != 0 ? float2(tent(j.x), tent(j.y)) + 0.5f : j), lens, o, d);
    float lastPdf = 0, spread = pixelSpread(P), blur = 0;
    uint by = NONE;                                   // the first thing after what is seen that isn't glass
    for (uint bounce = 0; bounce <= P.maxBounces; bounce++) {
        Hit h;
        uint kind = bounce == 0 ? OWN : by == NONE ? STRAIGHT : BOUNCED;
        float most = bounce > 0 && P.clampIndirect > 0 ? P.clampIndirect : INFINITY;
        if (!trace<false>(s, P.root, o, d, INFINITY, bounce > 0 ? LAMPS : 0u, h)) {
            float3 sun, sky = beyond(s, P, d, lastPdf, 1, sun);
            bool back = bounce == 0 && P.hasBackdrop != 0;
            if (back) { sky = P.backdrop; sun = 0; }
            if (bounce == 0 && P.clear != 0) { sky = 0; sun = 0; }
            float less = min(1.0f, most / max(lum(beta * (sky + sun)), 1e-9f));
            Glint a = { beta * sky * less, back ? BEHIND : THE_SKY, by, kind }, b = { beta * sun * less, THE_SUN, by, kind };
            if (to < end && any(sky > 0)) shares[to++] = a;
            if (to < end && any(sun > 0)) shares[to++] = b;
            break;
        }
        if (bounce == 0 && P.flat != 0) spread = firstSpread(P, h.t);
        Surface sf = surface(s, h, -d, spread, blur);
        uint it = s.inst[h.inst].object;
        if (bounce == 0) {
            Glint a = { sf.m.color, it, bitsOf(packBytes(float4(sf.m.metallic, sf.m.transmission, sf.m.roughness, 0))), COLOUR };
            if (to < end) shares[to++] = a;
        }
        if (lum(sf.m.emission) > 0) {
            float3 e = beta * sf.m.emission * runInto(P, sf, d, h.t, lastPdf, 1);
            if ((s.inst[h.inst].flags & BEAM) != 0) e *= sends(s.mats[sf.m.mat], dot(sf.ng, -d));
            Glint a = { e * min(1.0f, most / max(lum(e), 1e-9f)), it != NONE ? it : A_LAMP | s.inst[h.inst].material, by, kind };
            if (to < end) shares[to++] = a;
        }
        if (bounce >= P.maxBounces) break;

        float3 t, bt;
        basis(sf.ns, t, bt);
        float3 wo = float3(dot(-d, t), dot(-d, bt), dot(-d, sf.ns));
        float2 pick = rng.next2(), ub = rng.next2();
        Bsdf b = makeBsdf(s, sf.m, wo.z, sf.front, pick.x);
        if (bounce > 0 && by == NONE && b.kind != GLASS) by = it;
        if (!b.delta && (P.lightCount > 0 || P.skyPick > 0 || P.sunPick > 0)) {
            float2 ul = rng.next2(), us = rng.next2();
            Aim a = aimed(s, P, sf.p, ul, us);
            float3 wl = float3(dot(a.wi, t), dot(a.wi, bt), dot(a.wi, sf.ns));
            float pb = 0, side = dot(a.wi, sf.ng);
            float3 f = a.pl > 0 && side * wl.z > 0 ? evalBsdf(b, wo, wl, pb) : float3(0);
            Glint r = { float3(0), a.who, by, ELSEWHERE };
            bool told = bounce == 0;
            if (max3(f.x, f.y, f.z) > 0) {
                float3 so = offsetRay(sf.p, side > 0 ? sf.ng : -sf.ng);
                Hit sh;
                float3 c = beta * f * a.Le;
                if (!trace<true>(s, P.root, so, a.wi, a.dist * 0.9999f, 0u, sh)) {
                    c *= a.pl / (a.pl * a.pl + pb * pb);
                    r.kind = bounce == 0 || by == NONE ? STRAIGHT : BOUNCED;
                    told = true;
                } else if (told) {
                    // The nearest of what is in the way.
                    r.by = trace<false>(s, P.root, so, a.wi, a.dist * 0.9999f, 0u, sh) ? s.inst[sh.inst].object : NONE;
                    r.kind = BLOCKED;
                    c /= a.pl;
                    most = P.clampIndirect > 0 ? P.clampIndirect : INFINITY;
                }
                r.light = c * min(1.0f, most / max(lum(c), 1e-9f));
            } else if (a.pl > 0) {
                r.kind = AWAY;
                r.light = b.color * a.Le * (M_1_PI_F / a.pl);
            }
            if (told && to < end) shares[to++] = r;
        }

        float3 wi;
        beta *= sampleBsdf(b, wo, ub, pick.y, wi, lastPdf);
        float3 w = t * wi.x + bt * wi.y + sf.ns * wi.z;
        float side = dot(w, sf.ng), q = max3(beta.x, beta.y, beta.z);
        if (!(q > 0) || side * wi.z <= 0) break;
        o = offsetRay(sf.p, side > 0 ? sf.ng : -sf.ng);
        d = normalize(w);
        if (lastPdf > 0) { blur += 0.03f / sqrt(lastPdf); spread += 0.03f / sqrt(lastPdf); }
        if (bounce >= 3) {
            q = min(q, 0.95f);
            if (rng.next2().x >= q) break;
            beta /= q;
        }
    }
    Glint none = { float3(0), 0, 0, OVER };
    shares[to] = none;
}

// The solid view: colours and shapes under a lamp at the camera's shoulder, with object outlines and
// a metre grid on planes. No noise, and it doesn't care whether the scene has lights.
static void solid(UNIFORM(Params) P, IN(Scene) s, RWBUF(float4) film, uint2 px) {
    const float2 at[4] = { {0.375f, 0.125f}, {0.875f, 0.375f}, {0.125f, 0.625f}, {0.625f, 0.875f} };
    float3 lamp = normalize(-normalize(float3(P.camFwd)) + 0.6f * normalize(float3(P.camUp)) - 0.4f * normalize(float3(P.camRight)));
    float3 sum = 0;
    uint seen[4];
    for (int i = 0; i < 4; i++) {
        float3 o, d;
        sight(P, float2(px) + at[i], o, d);
        Hit h;
        seen[i] = NONE;
        if (!trace<false>(s, P.root, o, d, INFINITY, 0u, h)) { sum += mix(float3(0.32f), float3(0.45f, 0.5f, 0.56f), saturate(d.z + 0.3f)); continue; }
        Surface sf = surface(s, h, -d, firstSpread(P, h.t), 0);
        AT(Instance) it = s.inst[h.inst];
        Look m = sf.m;
        float3 e = m.emission, c = lum(e) > 0 ? e / max3(e.x, e.y, e.z) : mix(float3(m.color), float3(0.7f, 0.8f, 0.85f), 0.5f * m.transmission);
        seen[i] = h.inst;
        float shine = m.metallic * pow(saturate(dot(sf.ns, normalize(lamp - d))), 40.0f);
        c = lum(e) > 0 ? c : c * (0.3f + 0.7f * saturate(dot(sf.ns, lamp) * 0.75f + 0.25f)) + 0.35f * shine;
        if ((it.flags & FLOOR) != 0) {
            float3 a = abs(sf.ng);
            float2 g = a.z > 0.9f ? sf.p.xy : a.y > 0.9f ? sf.p.xz : sf.p.yz;
            float wide = 1.5f * h.t * firstSpread(P, h.t) / max(abs(dot(sf.ng, d)), 0.05f);
            float2 l = abs(g - round(g));
            if (min(l.x, l.y) < wide * 0.5f) c = mix(c, c * 0.6f, saturate(0.15f / wide));
        }
        sum += c;
    }
    int same = 0;
    for (int i = 1; i < 4; i++) same += seen[i] == seen[0] ? 1 : 0;
    film[px.y * P.width + px.x] = float4(sum * (same == 3 ? 0.25f : 0.25f * 0.35f), 0);
}

// ---- Drawing: colours in steps and lines, without a random number in it. Each pixel is a few cells, 4 by 4 at best. The
// first pass finds what each of them shows, the next which of them are on an edge, and the last makes pixels of both.
// It goes in bands, as so many cells take a lot of memory.

struct Drawing {
    uint width, height, top, rows;           // the picture, and the band of it that comes out
    uint first, traced, side, shading;       // what is traced for that, with some more around it. `side`: cells along a side of a pixel
    float3p key; uint here;                  // where the light comes from: a direction, or a place if `here`
    float3p shade; uint steps;               // what shadows do to white
    float3p paper; uint pattern;
    float3p ink; uint own;                   // the colour of lines, or whether they are a darker version of what they are on
    float line, inner, wobble, coarse;       // half their width, how far they stray and how large the pattern is, in pixels
    uint seed, shine; float foot, gain;      // `foot`: how wide a pixel is, at a distance of 1 unless the camera is flat
    uint soft, spare0, spare1, spare2;       // whether lines fade out at their edges, for when a pixel is a single cell
};
CONST uint REAL = 0u, STEPS = 1u, PLAIN = 2u, PAPER = 3u;
CONST uint HATCH = 1u, DOTS = 2u;

// What a cell shows. `id` has the object, the piece of it, and whether it wants no lines. The colour is packed by its root.
struct Dab { uint id, n; float z; uint c; };
CONST uint QUIET = 1u << 31;

// The normal without what a surface's own relief does to it, which would tear the steps apart.
static float3 roundNormal(IN(Scene) s, IN(Hit) h, float3 wo) {
    AT(Instance) it = s.inst[h.inst];
    AT(Tri) t = s.tris[h.tri];
    float3 c0 = it.toObject.x, c1 = it.toObject.y, c2 = it.toObject.z, g = cross(float3(t.e1), float3(t.e2)), m = g;
    if ((it.flags & SMOOTH) != 0) {
        AT(Normals) n = s.normals[h.tri];
        m = unpackNormal(n.n[0]) * (1 - h.uv.x - h.uv.y) + unpackNormal(n.n[1]) * h.uv.x + unpackNormal(n.n[2]) * h.uv.y;
    }
    float3 ng = float3(dot(c0, g), dot(c1, g), dot(c2, g)), ns = normalize(float3(dot(c0, m), dot(c1, m), dot(c2, m)));
    return dot(ng, wo) * dot(ns, ng) < 0 ? -ns : ns;
}

// How dark a place is under a pattern: `dark` of it is covered. `at` counts in the pattern's own size.
static bool marked(uint pattern, float2 at, float dark) {
    float2 q = float2(at.x + at.y, at.x - at.y) * 0.70710678f;
    if (pattern == HATCH) {
        if (abs(q.x - round(q.x)) < 0.17f + 0.08f * dark) return true;
        return dark > 0.6f && abs(q.y - round(q.y)) < 0.17f;
    }
    float2 c = q - round(q);
    return dot(c, c) < dark * 0.17f;
}

static float3 encoded(float3 c) { return choose(c <= 0.0031308f, c * 12.92f, 1.055f * pow(c, float3(1 / 2.4f)) - 0.055f); }
static float3 decoded(float3 c) { return choose(c <= 0.04045f, c * (1 / 12.92f), pow((c + 0.055f) * (1 / 1.055f), float3(2.4f))); }

static float3 painted(UNIFORM(Params) P, IN(Scene) s, AT(Drawing) D, IN(Surface) sf, float3 n, float3 d, float2 px) {
    Look m = sf.m;
    float bright = max3(m.emission.x, m.emission.y, m.emission.z);
    if (bright > 0 && D.shading != PAPER) return m.emission / max(bright, 1.0f);
    float3 base = D.shading == PAPER ? float3(D.paper) : m.color;
    if (D.shading == PLAIN) return base;
    float3 l = D.here != 0 ? normalize(float3(D.key) - sf.p) : float3(D.key);
    float v = dot(n, l);
    if (v > 0.06f && dot(sf.ng, l) > 0) {
        Hit h;
        float3 to = float3(D.key) - sf.p;
        if (trace<true>(s, P.root, offsetRay(sf.p, sf.ng), l, D.here != 0 ? length(to) * 0.9999f : INFINITY, HALVES, h)) v = 0;
    } else v = 0;
    float light = v <= 0 ? 0 : min(ceil(v * (D.steps - 1) * 1.15f) / (D.steps - 1), 1.0f);
    // Polished metal shows bands of what is around it, the way drawn chrome does.
    if (m.metallic > 0.5f && m.roughness < 0.45f && D.shading == STEPS) {
        float up = reflect(d, n).z;
        base *= up > 0.45f ? 1.25f : up > 0.05f ? 0.95f : up > -0.12f ? 0.4f : 0.7f;
    }
    float3 c = base;
    if (light < 1) {
        // Shadows on what isn't in focus go pale with it, or they would be the darkest thing there.
        if (D.pattern == 0) c = base * mix(float3(D.shade), float3(1), max(light, 0.6f * float(s.inst[sf.inst].fade >> 24) * (1.0f / 255)));
        else if (marked(D.pattern, px / D.coarse, 1 - light)) c = D.shading == PAPER ? float3(D.ink) : base * float3(D.shade);
    }
    if (D.shine != 0 && light > 0 && D.shading == STEPS && m.roughness < 0.5f) {
        float wide = 0.06f + 0.5f * m.roughness;
        if (dot(n, normalize(l - d)) > cos(wide)) c = mix(base, float3(1), 0.85f);
    }
    return c;
}

static void draw(UNIFORM(Params) P, IN(Scene) s, AT(Drawing) D, RWBUF(Dab) dabs, uint2 at) {
    uint2 px = at / D.side, k = at % D.side;
    // No two cells of a pixel are in one line, which makes slanted edges as smooth as 16 steps can.
    float2 within = (float2(k) + (float2(k.y, k.x) + 0.5f) / D.side) / D.side, place = float2(px.x, px.y + D.first) + within;
    float3 o, d, sum = 0, left = 1;
    sight(P, place, o, d);
    Dab b = { NONE, 0u, INFINITY, 0u };
    // Glass is a tint over what is behind it. What is partly there and in front of everything else lies over it as in
    // drawing programs and browsers, which mix colours as they are written: `veil` is that, and `open` what it leaves.
    float3 veil = 0;
    float past = 0, open = 1;
    int panes = 0;
    bool bare = false;
    for (int i = 0; i < 40; i++) {
        Hit h;
        // With one cell in a pixel, it is the pixel's middle.
        if (!look(P, s, i == 0 && D.side == 1 ? (at.y + D.first) * P.width + at.x : NONE, o, d, FAINT, h)) {
            float3 c = 0;
            if (P.clear == 0 || panes > 0) {

                if (P.hasBackdrop != 0) c = P.backdrop;
                else if (D.shading == PAPER) c = D.paper;
                else if (LAYERED && P.sky != NONE) { c = skyColor(s, P, skyAt(P, d)) * D.gain; c = c / (1 + lum(c)); }
                else c = environment(P, d);
            } else bare = true;
            sum += left * saturate(c);
            break;
        }
        past += h.t;
        float3 n = roundNormal(s, h, -d);
        if (i == 0) {
            AT(Instance) it = s.inst[h.inst];
            b.id = (it.flags & UNLINED) != 0 ? QUIET : 0;
            b.id |= (it.object % 0x7fffu) << 16 | (it.seat & 0xffffu);
            b.n = packNormal(n);
            b.z = h.t * dot(d, float3(P.camFwd));
        }
        // Lines of one colour don't ask what they are on.
        if (D.shading == REAL && D.own == 0) break;
        Surface sf = surface(s, h, -d, firstSpread(P, past), 0);
        if (D.shading == REAL) { sum = sf.m.color; break; }
        AT(Instance) on = s.inst[h.inst];
        float there = RICH && (on.flags & SHEER) != 0 && s.mats[on.material].cutoff < 0 ? solidAt(s, on, h.tri, h.uv) : 1;
        float3 c = painted(P, s, D, sf, n, d, place);
        float through = D.shading == PAPER ? 0 : 0.75f * sf.m.transmission;
        if (there < 1 && panes == 0) { veil += open * there * encoded(saturate(c)); open *= 1 - there; }
        else {
            sum += left * there * c * (1 - through);
            left *= mix(float3(1), sf.m.color * through, there);
        }
        if (there < 1) {
            // Whatever comes next may be as close as the next sheet of paper, so this takes the smallest step that gets there.
            if (open < 0.004f) break;
            o = sf.p + d * (4e-7f * (max3(abs(sf.p.x), abs(sf.p.y), abs(sf.p.z)) + h.t));
            continue;
        }
        if (max3(left.x, left.y, left.z) < 0.02f || ++panes == 6) break;
        o = offsetRay(sf.p, -sf.ng);
    }
    if (open < 1) sum = bare ? decoded(veil / (1 - open)) * (1 - open) : decoded(veil + open * encoded(saturate(sum)));
    // Two bits are left for how much of it there is. The cells of a pixel round it differently.
    b.c = packRoot(sum) | uint((bare ? 1 - open : 1.0f) * 3 + (k.x * 4 + (k.y * 2 + k.x) % 4 + 0.5f) / (D.side * 4)) << 30;
    dabs[at.y * D.width * D.side + at.x] = b;
}

// For pixel art: one cell for each pixel, the one that most of its cells agree on. An average would blur.
static void vote(UNIFORM(Drawing) D, BUF(Dab) dabs, RWBUF(Dab) few, uint2 px) {
    uint best = 0, most = 0, all = D.side * D.side, front = NONE;
    float near = INFINITY;
    for (uint i = 0; i < all; i++) {
        Dab o = dabs[(px.y * D.side + i / D.side) * D.width * D.side + px.x * D.side + i % D.side];
        if (o.z < near) { near = o.z; front = o.id; }
    }
    for (uint i = 0; i < all; i++) {
        uint a = (px.y * D.side + i / D.side) * D.width * D.side + px.x * D.side + i % D.side, like = 0;
        uint id = dabs[a].id, c = dabs[a].c;
        for (uint j = 0; j < all; j++) {
            Dab o = dabs[(px.y * D.side + j / D.side) * D.width * D.side + px.x * D.side + j % D.side];
            // Those of the same thing count, and more so in the same colour.
            if (o.id == id) like += o.c == c ? 17 : 16;
        }
        // What is in front needs only a third of a pixel, or poles and strings would come and go.
        if (id == front) like *= 2;
        if (like > most) { most = like; best = a; }
    }
    few[px.y * D.width + px.x] = dabs[best];
}

// Whether a line goes along the side `d` of a cell: 0 for none, 1 for one within a thing, and 2 for one around it. Only
// the nearer of the two cells has it.
static uint edgeAt(UNIFORM(Drawing) D, BUF(Dab) dabs, int2 p, int2 d) {
    int w = int(D.width * D.side), h = int(D.traced * D.side);
    int2 q = p + d, before = p - d, after = q + d;
    if (any(q < 0) || q.x >= w || q.y >= h) return 0;
    Dab a = dabs[p.y * w + p.x], b = dabs[q.y * w + q.x];
    if (a.id == NONE || (a.id & QUIET) != 0) return 0;
    if (b.id == NONE || (b.id & QUIET) != 0) return 2;
    bool nearer = a.z < b.z || (a.z == b.z && d.x + d.y > 0);
    if (a.id >> 16 != b.id >> 16) return nearer ? 2 : 0;
    if (a.id != b.id) return nearer ? 1 : 0;
    // A jump in depth or direction that isn't just a slope or a bend: the cells before and after change far less.
    float3 na = unpackNormal(a.n), nb = unpackNormal(b.n);
    float slope = 0, bend = 0, foot = abs(D.foot) * (D.foot < 0 ? 1 : a.z), turn = 1 - dot(na, nb);
    if (abs(a.z - b.z) <= 4 * foot && (d.x + d.y < 0 || turn <= 0.12f)) return 0;
    if (all(before >= 0) && before.x < w && before.y < h) {
        Dab c = dabs[before.y * w + before.x];
        if (c.id == a.id) { slope = abs(c.z - a.z); bend = 1 - dot(unpackNormal(c.n), na); }
    }
    if (all(after >= 0) && after.x < w && after.y < h) {
        Dab c = dabs[after.y * w + after.x];
        if (c.id == a.id) { slope = max(slope, abs(c.z - b.z)); bend = max(bend, 1 - dot(unpackNormal(c.n), nb)); }
    }
    if (abs(a.z - b.z) > 3 * slope + 4 * foot) return nearer ? 1 : 0;
    return d.x + d.y > 0 && turn > 0.12f && turn > 4 * bend ? 1 : 0;
}

// Which cells of a pixel have lines, a bit for each: those within things, then from bit 16 those around them.
// After the bits of each pixel comes whether each 8 by 8 of them have any. Most don't.
static uint blockAt(UNIFORM(Drawing) D, uint2 px) { return D.width * D.traced + (px.y / 8) * ((D.width + 7) / 8) + px.x / 8; }
// The same once more with a bit for each pixel, so that a look at one number tells of 32 in a row: first those around things, then those within.
// There is an empty number at both ends of a row.
static uint maskRow(UNIFORM(Drawing) D) { return (D.width + 31) / 32 + 3; }
static void mark(UNIFORM(Drawing) D, COUNTERS masks, uint2 px, uint outer) {
    turnOn(masks, ((outer != 0 ? 0 : D.traced) + px.y) * maskRow(D) + px.x / 32 + 1, 1u << (px.x & 31));
}
static uint maskAt(UNIFORM(Drawing) D, BUF(uint) masks, bool outer, int x, int y) {
    uint at = ((outer ? 0 : D.traced) + y) * maskRow(D) + uint(x + 32) / 32, off = uint(x) & 31u;
    return off == 0 ? masks[at] : masks[at] >> off | masks[at + 1] << (32 - off);
}
static void edges(UNIFORM(Drawing) D, BUF(Dab) dabs, RWBUF(uint) bits, COUNTERS masks, uint2 px) {
    uint all = 0;
    if (D.side == 1) {
        // The same as below, but most pixels are done after one look at what is around them.
        int2 p = int2(px);
        Dab a = dabs[px.y * D.width + px.x];
        uint e = 0;
        if (a.id != NONE && (a.id & QUIET) == 0) for (int k = 0; k < 4; k++) {
            int2 d = k == 0 ? int2(1, 0) : k == 1 ? int2(0, 1) : k == 2 ? int2(-1, 0) : int2(0, -1), q = p + d;
            if (any(q < 0) || q.x >= int(D.width) || q.y >= int(D.traced)) continue;
            Dab b = dabs[q.y * int(D.width) + q.x];
            // Lines within things that nobody draws.
            if (D.inner <= 0 && b.id != NONE && b.id >> 16 == a.id >> 16) continue;
            if (b.id == a.id && abs(a.z - b.z) <= 4 * abs(D.foot) * (D.foot < 0 ? 1 : a.z) && (k > 1 || dot(unpackNormal(a.n), unpackNormal(b.n)) >= 0.88f)) continue;
            e = max(e, edgeAt(D, dabs, p, d));
        }
        bits[px.y * D.width + px.x] = e == 0 ? 0u : 1u << (e - 1) * 16;
        if (e != 0) { bits[blockAt(D, px)] = 1; mark(D, masks, px, e - 1); }
        return;
    }
    for (uint i = 0; i < D.side * D.side; i++) {
        int2 p = int2(px * D.side + uint2(i % D.side, i / D.side));
        uint e = max(max(edgeAt(D, dabs, p, int2(1, 0)), edgeAt(D, dabs, p, int2(0, 1))), max(edgeAt(D, dabs, p, int2(-1, 0)), edgeAt(D, dabs, p, int2(0, -1))));
        if (e > 0) all |= 1u << (i + (e - 1) * 16);
    }
    bits[px.y * D.width + px.x] = all;
    if (all != 0) bits[blockAt(D, px)] = 1;
}

static float2 sway(float2 p, uint seed) {
    float2 f = floor(p), w = p - f, v[4];
    w = w * w * (3 - 2 * w);
    for (int i = 0; i < 4; i++) {
        uint h = hash(uint(int(f.x) + i % 2) ^ hash(uint(int(f.y) + i / 2) ^ hash(seed)));
        v[i] = unorm2(h) * 2 - 1;
    }
    return mix(mix(v[0], v[1], w.x), mix(v[2], v[3], w.x), w.y);
}

static void ink(UNIFORM(Drawing) D, BUF(Dab) dabs, BUF(uint) bits, BUF(uint) masks, RWBUF(float4) film, RWBUF(float) cover, RWBUF(Bytes) lines, uint2 at) {
    uint id = (at.y + D.top) * D.width + at.x, all = D.side * D.side;
    int2 px = int2(at.x, at.y + D.top - D.first);
    if (D.shading != REAL) {
        float3 sum = 0;
        float met = 0;
        for (uint i = 0; i < all; i++) {
            Dab b = dabs[(px.y * D.side + i / D.side) * D.width * D.side + px.x * D.side + i % D.side];
            sum += unpackRoot(b.c);
            met += float(b.c >> 30) * (1.0f / 3);
        }
        film[id] = float4(sum / all, 0);
        cover[id] = met / all;
    }
    float most = max(D.line, D.inner), soft = 0;
    uint around = 0, within = 0, arounds = 0, withins = 0;
    float3 sum = 0;
    float n = 0;
    if (most > 0) {
        float2 off = 0;
        if (D.wobble > 0) {
            float2 p = float2(at.x, at.y + D.top) * (1080.0f / D.height);
            off = (sway(p / 34, D.seed) + 0.5f * sway(p / 13, D.seed + 1)) * D.wobble;
        }
        int2 step = int2(floor(off));
        off -= float2(step);
        int r = int(ceil(most)) + 1;
        bool some = false;
        int2 last = int2(D.width, D.traced) - 1, a = clamp(px + step - r, int2(0), last) / 8, z = clamp(px + step + r, int2(0), last) / 8;
        for (int y = a.y; y <= z.y; y++) for (int x = a.x; x <= z.x; x++) if (bits[blockAt(D, uint2(x, y) * 8)] != 0) some = true;
        if (some && D.soft != 0 && D.own == 0 && r <= 15) {
            // The nearest on either side in each row will do.
            float2 near = INFINITY;
            for (int y = -r; y <= r; y++) {
                int2 q = px + step + int2(-r, y);
                if (q.y < 0 || q.y >= int(D.traced) || q.x < -31 || q.x > int(D.width)) continue;
                for (int k = 0; k < (D.inner > 0 ? 2 : 1); k++) {
                    uint v = maskAt(D, masks, k == 0, q.x, q.y) & ((1u << (2 * r + 1)) - 1), a = v & ((2u << r) - 1), z = v >> (r + 1);
                    if (v == 0) continue;
                    arounds += popcount(v);
                    float x = a != 0 ? 31 - int(clz(a)) - r - off.x : INFINITY, w = z != 0 ? int(ctz(z)) + 1 - off.x : INFINITY, h = y - off.y;
                    float2 d = min(x * x, w * w) + h * h;
                    if (k == 0) near.x = min(near.x, d.x);
                    else near.y = min(near.y, d.x);
                }
            }
            if (D.line > 0) soft = saturate(D.line + 0.5f - sqrt(near.x));
            if (D.inner > 0) soft = max(soft, saturate(D.inner + 0.5f - sqrt(near.y)));
        } else if (some) for (int y = -r; y <= r; y++) for (int x = -r; x <= r; x++) {
            int2 q = px + step + int2(x, y);
            if (any(q < 0) || q.x >= int(D.width) || q.y >= int(D.traced)) continue;
            uint b = bits[q.y * D.width + q.x];
            if (b == 0) continue;
            withins += popcount(b & 0xffffu); arounds += popcount(b >> 16);
            for (uint i = 0; i < all; i++) {
                bool outer = (b >> (i + 16) & 1) != 0;
                float reach = outer ? D.line : D.inner;
                if (reach <= 0 || (!outer && (b >> i & 1) == 0)) continue;
                float2 c = float2(x, y) + (float2(i % D.side, i / D.side) + 0.5f) / D.side - off;
                if (D.soft != 0) { soft = max(soft, saturate(reach + 0.5f - length(c - 0.5f))); if (D.own != 0) { sum += unpackRoot(dabs[q.y * D.width + q.x].c); n += 1; } continue; }
                uint found = 0;
                for (uint j = 0; j < all; j++) {
                    float2 to = (float2(j % D.side, j / D.side) + 0.5f) / D.side - c;
                    if (dot(to, to) <= reach * reach) found |= 1u << j;
                }
                if (outer) around |= found;
                else within |= found;
                if (found != 0 && D.own != 0) { sum += unpackRoot(dabs[(q.y * D.side + i / D.side) * D.width * D.side + q.x * D.side + i % D.side].c); n += 1; }
            }
        }
    }
    // A few lone cells are where a model isn't quite closed, and no line.
    uint least = 2 * D.side, inked = (arounds >= least ? around : 0) | (withins >= least ? within : 0);
    float much = 0;
    for (uint j = 0; j < all; j++) much += float(inked >> j & 1);
    if (D.soft != 0) much = arounds + withins >= 2 ? soft : 0;
    float3 c = D.own != 0 && n > 0 ? sum / n * 0.12f : float3(D.ink);
    lines[id] = packBytes(float4(encoded(c), much / all));
}

// ---- Denoising: an edge-avoiding blur that widens only where the image is noisy (after SVGF).
// Colour is divided by the surface's own colour first, so only lighting gets blurred.

struct Clean { uint width, height, across; int step; };

// Films and guides hold sums, and `counts` how many samples each tile has.
static float countAt(BUF(uint) counts, uint across, uint2 px) { return max(counts[px.y / 8 * across + px.x / 8], 1u); }

// What a pixel shows, packed because every step reads it many times per pixel, and reading is what takes the time.
struct Shape { float3 n, own; float near; };
static uint4 packShape(Shape s) { return uint4(packHalves(s.n.xy), packHalves(float2(s.n.z, s.own.x)), packHalves(s.own.yz), asuint(s.near)); }
static Shape shapeAt(BUF(uint4) shape, uint i) {
    uint4 v = shape[i];
    float2 a = unpackHalves(v.x), b = unpackHalves(v.y), c = unpackHalves(v.z);
    Shape s = { float3(a, b.x), float3(b.y, c), asfloat(v.w) };
    return s;
}
// How different two pixels' surfaces are: normals, then distance.
static float apart(IN(Shape) a, IN(Shape) b, float slope, float dist, float firm) {
    // Averaged normals are left unnormalized: a pixel half covered by something is unlike one fully covered.
    float3 n = a.n - b.n;
    return firm * dot(n, n) + abs(a.near - b.near) / (slope * dist + 0.002f * a.near + 1e-6f);
}
static float unlike(IN(Shape) a, IN(Shape) b, float slope, float dist) { return apart(a, b, slope, dist, 32); }
static uint cell(UNIFORM(Clean) C, int2 p) { return clamp(p.y, 0, int(C.height) - 1) * C.width + clamp(p.x, 0, int(C.width) - 1); }
static float slopeAt(UNIFORM(Clean) C, BUF(uint4) g, int2 p) {
    float z = asfloat(g[cell(C, p)].w);
    float x = min(abs(asfloat(g[cell(C, p + int2(1, 0))].w) - z), abs(asfloat(g[cell(C, p - int2(1, 0))].w) - z));
    float y = min(abs(asfloat(g[cell(C, p + int2(0, 1))].w) - z), abs(asfloat(g[cell(C, p - int2(0, 1))].w) - z));
    return max(x, y) * 1.5f;
}

// Film and guides in; lighting with its variance, and packed guides, out.
static void cleanStart(UNIFORM(Clean) C, BUF(float4) film, BUF(float4) guideA, BUF(float4) guideB, RWBUF(float4) light, RWBUF(uint4) shape, BUF(uint) counts, uint2 px) {
    uint i = px.y * C.width + px.x;
    float n = countAt(counts, C.across, px);
    float4 a = guideA[i] / n, g = guideB[i] / n;
    float3 c = film[i].rgb / n;
    float k = lum(a.rgb) + 0.02f, v = max(a.w - lum(c) * lum(c), 0.0f) / max(n - 1, 1.0f);
    light[i] = float4(c / (a.rgb + 0.02f), v / (k * k));
    Shape s = { g.xyz, a.rgb, g.w };
    shape[i] = packShape(s);
}

// Evens out the variance, which is itself noisy, and pulls lone bright pixels down to their neighbours.
static void cleanSpikes(UNIFORM(Clean) C, BUF(float4) light, BUF(uint4) shape, RWBUF(float4) smooth, BUF(uint) counts, uint2 px) {
    int2 p = int2(px);
    uint i = cell(C, p);
    Shape here = shapeAt(shape, i);
    if (here.near == 0) { smooth[i] = float4(light[i].rgb, 0); return; }       // the sky has no noise, and the sun is not a spike
    float slope = slopeAt(C, shape, p), sum = 0, w = 0, first = 0, second = 0, mean = 0, sq = 0;
    for (int y = -3; y <= 3; y++) for (int x = -3; x <= 3; x++) {
        uint j = cell(C, p + int2(x, y));
        float4 c = light[j];
        float k = exp(-unlike(here, shapeAt(shape, j), slope, length(float2(x, y)))), l = lum(c.rgb);
        sum += k * c.w; w += k; mean += k * l; sq += k * l * l;
        if (max(abs(x), abs(y)) == 1) { if (l > first) { second = first; first = l; } else second = max(second, l); }
    }
    w = max(w, 1e-4f);
    // With few samples a pixel can miss a light every time and look falsely sure, so its neighbours get a say.
    float around = max(sq / w - (mean / w) * (mean / w), 0.0f), v = max(sum / w, around * saturate(1.5f / countAt(counts, C.across, px)));
    float l = lum(light[i].rgb), top = second + 2 * sqrt(v);
    smooth[i] = float4(light[i].rgb * (l > top ? top / l : 1.0f), v);
}

static void cleanBlur(UNIFORM(Clean) C, BUF(float4) light, BUF(uint4) shape, RWBUF(float4) smooth, BUF(uint) counts, uint2 px) {
    const float kernel1[3] = { 0.375f, 0.25f, 0.0625f };
    int2 p = int2(px);
    uint i = cell(C, p);
    Shape here = shapeAt(shape, i);
    if (here.near == 0) { smooth[i] = light[i]; return; }
    float slope = slopeAt(C, shape, p), l = lum(light[i].rgb), v = 0, vw = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { float k = kernel1[abs(x)] * kernel1[abs(y)]; v += k * light[cell(C, p + int2(x, y))].w; vw += k; }
    float soft = 3.0f * sqrt(v / vw) + 1e-5f;
    float4 sum = 0;
    float w = 0;
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        int2 q = p + int2(x, y) * C.step;
        if (any(q < 0) || q.x >= int(C.width) || q.y >= int(C.height)) continue;
        uint j = q.y * C.width + q.x;
        float4 c = light[j];
        float k = kernel1[abs(x)] * kernel1[abs(y)] * countAt(counts, C.across, uint2(q));
        if (i != j) {
            Shape there = shapeAt(shape, j);
            float3 dc = there.own - here.own;
            k *= exp(-unlike(here, there, slope, length(float2(x, y)) * C.step) - abs(lum(c.rgb) - l) / soft - dot(dc, dc) * 40);
        }
        sum += float4(c.rgb * k, c.w * k * k);
        w += k;
    }
    smooth[i] = float4(sum.rgb / w, sum.w / (w * w));
}

// Averages out, and how far off they may still be, squared.
static void cleanEnd(UNIFORM(Clean) C, BUF(float4) light, BUF(float4) guideA, RWBUF(float4) smooth, BUF(uint) counts, uint2 px) {
    uint i = px.y * C.width + px.x;
    float3 own = guideA[i].rgb / countAt(counts, C.across, px) + 0.02f;
    smooth[i] = float4(light[i].rgb * own, light[i].w * lum(own) * lum(own));
}

// What a denoiser that isn't Kiln's wants to know: averages of light, colours and normals.
static void handOut(UNIFORM(Clean) C, BUF(float4) film, BUF(float4) guideA, BUF(float4) guideB, BUF(uint) counts, RWBUF(float4) light, RWBUF(float4) own, RWBUF(float4) normal, uint2 px) {
    uint i = px.y * C.width + px.x;
    float n = countAt(counts, C.across, px);
    light[i] = float4(film[i].rgb / n, 0);
    own[i] = float4(guideA[i].rgb / n, 0);
    normal[i] = float4(guideB[i].xyz / n, 0);
}

// ---- Pictures while things move. The light is traced for few pixels, and goes on with that of the pictures before.
// Then a larger picture finds shapes and colours without any noise, and puts that light on them.

// Few pixels need more than that. A list of them keeps all of the GPU busy: first how many groups it takes, as whoever
// starts them reads it, then how many pixels, then which. There are two in a row.
CONST uint LIST = 4;
static void enlist(COUNTERS list, uint from, uint id) {
    uint k = take(list, from + 3);
    if (k % (RAYS_WIDE * TALL) == 0) take(list, from);
    put(list, from + LIST + k, id);
}

// The light of a pixel, without the surface's own colour: `off` is how far off it may be, and `lean` as `leaning` has it.
struct Glow { float3 c; float off; float3 lean; };
static uint4 packGlow(IN(Glow) g) { return uint4(packHalves(min(g.c.xy, 60000.0f)), packHalves(min(float2(g.c.z, g.off), 60000.0f)), packHalves(g.lean.xy), packHalves(float2(g.lean.z, 0))); }
static Glow glowAt(BUF(uint4) light, uint i) {
    uint4 v = light[i];
    float2 a = unpackHalves(v.x), b = unpackHalves(v.y);
    Glow g = { float3(a, b.x), b.y, float3(unpackHalves(v.z), unpackHalves(v.w).x) };
    return g;
}
// These pictures have few pixels, so round things get by with less care.
CONST float LOOSE = 10.0f;
// How many times more than noise explains older light may differ from that of the last few pictures.
CONST float KEEN = 1.2f;
// Light comes from more than one point, so what faces away from most of it isn't black. More is softer.
CONST float SOFT = 0.5f;
// How many looks at a place are enough to go on without a new one, and what the film has then.
CONST uint ENOUGH = 8u, UNTRACED = 0xffffffffu;

// Film and guides in, of one sample for each pixel. Light and packed guides out: first all of the light under the shine, then
// that of the shine, which has its roughness instead of `lean`.
static void softStart(UNIFORM(Clean) C, BUF(float4) film, BUF(float4) guideA, BUF(float4) guideB, RWBUF(uint4) light, RWBUF(uint4) shape, uint2 px) {
    uint i = px.y * C.width + px.x;
    float4 c = film[i], a = guideA[i], g = guideB[i], over = shineOf(a.w);
    if (asuint(c.x) == UNTRACED) {
        Shape s = { g.xyz, a.rgb + over.rgb, g.w };
        shape[i] = packShape(s);
        light[i] = uint4(0, 0, 0, packHalves(float2(0, 1)));
        light[C.width * C.height + i] = uint4(0, 0, packHalves(float2(over.w, 0)), packHalves(float2(0, 1)));
        return;
    }
    float2 x = unpackHalves(asuint(c.x)), y = unpackHalves(asuint(c.y)), z = unpackHalves(asuint(c.z)), w = unpackHalves(asuint(c.w));
    float3 t = 0, b = 0;
    if (g.w > 0) basis(g.xyz, t, b);
    Glow l = { float3(x, y.x) / (a.rgb + 0.02f), 0, t * y.y + b * z.x }, m = { float3(z.y, w) / (over.rgb + 0.02f), 0, float3(over.w, 0, 0) };
    light[i] = packGlow(l);
    light[C.width * C.height + i] = packGlow(m);
    Shape s = { g.xyz, a.rgb + over.rgb, g.w };
    shape[i] = packShape(s);
}

// How far what a pixel shows has come since the last picture. Only for what is seen itself: mirrors don't tell.
static void track(UNIFORM(Params) P, IN(Scene) s, RWBUF(float4) moved, BUF(Placing) placed, BUF(Tri) bent, uint2 px) {
    float3 o, d;
    sight(P, float2(px) + 0.5f, o, d);
    Hit h;
    float4 m = 0;
    if (look(P, s, px.y * P.width + px.x, o, d, 0u, h)) {
        AT(Tri) t = bent[h.tri];
        m.xyz = xform(placed[h.inst], float3(t.v0) + float3(t.e1) * h.uv.x + float3(t.e2) * h.uv.y) - (o + d * h.t);
    }
    moved[px.y * P.width + px.x] = m;
}

// Where a place was in the last picture, in pixels, and how far. What mirrors show counts as standing behind them.
struct Then { float2 at; float far; bool there; };
static Then whereWas(UNIFORM(Params) P, BUF(Params) was, BUF(float4) moved, uint2 px, float near) {
    Then t = { float2(0), 0, false };
    int wide = int(was[0].width), tall = int(was[0].height);
    if (wide == 0) return t;
    float3 o, d;
    sight(P, float2(px) + 0.5f, o, d);
    float3 v = o + d / near - float3(was[0].camPos), right = float3(was[0].camRight), up = float3(was[0].camUp);
    if (P.moved != 0) v += moved[px.y * P.width + px.x].xyz;
    float z = dot(v, float3(was[0].camFwd));
    t.far = was[0].flat != 0 ? z : length(v);
    float2 at = float2(dot(v, right) / dot(right, right), dot(v, up) / dot(up, up)) / (was[0].flat != 0 ? 1.0f : max(z, 1e-6f));
    t.at = float2(at.x * 0.5f + 0.5f, 0.5f - at.y * 0.5f) * float2(wide, tall) - 0.5f;
    t.there = z > 1e-6f && all(t.at > -1.0f) && t.at.x < wide && t.at.y < tall;
    return t;
}
static float3 keptNormal(uint4 p) {
    float2 n = unpackHalves(p.z);
    return float3(n, sqrt(saturate(1 - dot(n, n))) * (unpackHalves(p.w).y < 0 ? -1.0f : 1.0f));
}
// How many pictures shine may come from. What is smooth shows something else from every side.
static float shineMemory(float rough) { return 3 + 40 * rough; }

// What the light of a pixel is for, as `integrate` has it, without finding any light. Then lists those that need some: the ones
// that the pictures before know little about, and every other one of the rest, which take turns.
static void chooseWhere(UNIFORM(Params) P, IN(Scene) s, RWBUF(float4) film, RWBUF(float4) guideA, RWBUF(float4) guideB, BUF(uint4) before, BUF(Params) was, BUF(float4) moved, COUNTERS list, uint2 px) {
    uint i = px.y * P.width + px.x;
    if (was[0].width == 0 || ((px.x + px.y + P.seed) & 1) == 0) { enlist(list, 0, i); return; }
    float3 o, d, tint = 1;
    sight(P, float2(px) + 0.5f, o, d);
    float far = 0;
    for (int bounce = 0;; bounce++) {
        Hit h;
        if (!look(P, s, bounce > 0 ? NONE : i, o, d, bounce > 0 ? LAMPS : 0u, h)) break;
        far += h.t;
        Surface sf = surface(s, h, -d, bounce == 0 && P.flat != 0 ? firstSpread(P, h.t) : pixelSpread(P), 0);
        if (sf.m.metallic >= 0.5f && sf.m.roughness < 0.03f && bounce < 6 && lum(sf.m.emission) <= 0) {
            tint *= sf.m.color;
            o = offsetRay(sf.p, sf.ng);
            d = reflect(d, sf.ns);
            continue;
        }
        // What glows itself, or is a mix of a mirror and something else, is left to `integrate`.
        if (lum(sf.m.emission) > 0 || sf.m.roughness < 0.03f && sf.m.metallic + sf.m.transmission > 0) break;
        float3 flat = bareNormal(s, h, -d), under, over;
        Then t = whereWas(P, was, moved, px, 1 / far);
        if (!t.there) break;
        givesBack(sf.m, dot(-d, normalize(mix(sf.ns, flat, evenness(sf.m)))), under, over);
        int2 q = int2(floor(t.at));
        float2 f = t.at - floor(t.at);
        uint wide = was[0].width, tall = was[0].height;
        float found = 0, many = 0, shiny = 0, enough = min(float(ENOUGH), 0.5f * P.memory);
        for (int k = 0; k < 4; k++) {
            int2 c = q + int2(k & 1, k >> 1);
            if (any(c < 0) || c.x >= int(wide) || c.y >= int(tall)) continue;
            uint j = c.y * wide + c.x;
            uint4 p = before[2 * j];
            float2 e = unpackHalves(p.w);
            if (e.x == 0 || dot(keptNormal(p), flat) < 0.9f || abs(e.x * t.far - 1) > 0.02f) continue;
            float share = ((k & 1) != 0 ? f.x : 1 - f.x) * ((k >> 1) != 0 ? f.y : 1 - f.y);
            found += share; many += share * abs(e.y); shiny += share * abs(unpackHalves(before[2 * (wide * tall + j)].w).y);
        }
        if (found < 0.5f || many < enough * found) break;
        // Little shine may be off by more.
        if (lum(over) > 0.1f * lum(under) && (shiny < enough * found || shineMemory(sf.m.roughness) < 2 * enough)) break;
        film[i] = float4(asfloat(UNTRACED), 0, 0, 0);
        guideA[i] = float4(tint * under, packShine(tint * over, sf.m.roughness));
        guideB[i] = float4(flat, 1 / far);
        return;
    }
    enlist(list, 0, i);
}

// What a pixel keeps for the next picture takes two of these: its light, the root of the average of its squared brightness,
// two parts of its normal, nearness, and how many pictures are in it, below 0 if the third part of the normal is. Then
// the light of the last few pictures only, and how it leans.
static void recall(UNIFORM(Params) P, BUF(uint4) light, BUF(uint4) shape, BUF(uint4) before, RWBUF(uint4) after, BUF(Params) was, BUF(float4) moved, RWBUF(uint4) out, uint2 px) {
    int w = int(P.width), h = int(P.height), x = int(px.x), y = int(px.y);
    // The rows below those of the picture are its shine.
    uint n = P.width * P.height, part = px.y / P.height, at0 = part * n;
    y -= int(part * P.height); px.y = uint(y);
    uint i = px.y * P.width + px.x, to = 2 * (at0 + i);
    Shape here = shapeAt(shape, i);
    Glow g = glowAt(light, at0 + i);
    bool fresh = unpackHalves(light[at0 + i].w).y == 0;
    if (here.near == 0) { after[to] = uint4(0); after[to + 1] = uint4(0); out[at0 + i] = light[at0 + i]; return; }       // the sky has no noise, and the sun is not a spike
    // How much nearness changes from one pixel to the next, on the flatter side, which is the one without an edge.
    #define NEAR_AT(a, b) asfloat(shape[clamp(b, 0, h - 1) * w + clamp(a, 0, w - 1)].w)
    float across = min(abs(NEAR_AT(x + 1, y) - here.near), abs(NEAR_AT(x - 1, y) - here.near)), down = min(abs(NEAR_AT(x, y + 1) - here.near), abs(NEAR_AT(x, y - 1) - here.near));
    #undef NEAR_AT
    // What the pixels around say: how bright it is, and how much that differs. Lone bright ones come down to their neighbours.
    float slope = 1.5f * max(across, down), seen = 0, mean = 0, sq = 0, first = 0, second = 0, most = 0, share = 0, rival = 0;
    float3 all = 0;
    for (int v = -3; v <= 3; v++) for (int u = -3; u <= 3; u++) {
        uint j = clamp(y + v, 0, h - 1) * w + clamp(x + u, 0, w - 1);
        uint4 e = light[at0 + j];
        if (unpackHalves(e.w).y != 0) continue;
        float3 c = float3(unpackHalves(e.x), unpackHalves(e.y).x);
        float k = exp(-apart(here, shapeAt(shape, j), slope, length(float2(u, v)), LOOSE)), l = lum(c);
        seen += k; all += k * c; mean += k * l; sq += k * l * l;
        if (k * l > most * share) { most = l; share = k; }
        if (j != i && k > 0.1f) rival = max(rival, l);
        // Next to each other, only every other pixel may have new light.
        if (j != i && max(abs(u), abs(v)) <= 2) { if (l > first) { second = first; first = l; } else second = max(second, l); }
    }
    // The brightest of all would make itself look normal, so what is too bright is judged without it.
    float rest = max(seen - share, 1e-4f), usual = max(mean - share * most, 0.0f) / rest;
    float calm = rest > 4 ? sqrt(max((sq - share * most * most) / rest - usual * usual, 0.0f)) : INFINITY;
    seen = max(seen, 1e-4f);
    mean /= seen;
    float around = max(sq / seen - mean * mean, 0.0f), wild = sqrt(around), l = lum(g.c), top = second + min(2 * wild, 3 * calm);
    // Few looks at a surface find what shines, so those are always bright and rarely side by side.
    if (part > 0) top = max(top, rival);
    if (l > top) g.c *= top / l;
    l = min(l, top);
    float square = l * l, many = 0;
    if (!fresh) { g.c = all / seen; l = mean; square = sq / seen; }
    float3 quick = g.c;
    int wide = int(was[0].width), tall = int(was[0].height);
    if (wide > 0) {
        Then then = whereWas(P, was, moved, px, here.near);
        float2 at = then.at;
        float far = then.far;
        if (then.there) {
            float2 f = at - floor(at);
            int2 q = int2(floor(at));
            float3 sum = 0, late = 0, lean = 0;
            float squares = 0, found = 0, near = 1 / far, drift = 0, noise = 0, k1 = 0, k2 = 0;
            for (int k = 0; k < 16; k++) {
                int2 c = q + int2(k & 3, k >> 2) - 1;
                if (any(c < 0) || c.x >= wide || c.y >= tall) continue;
                uint j = 2 * (int(part) * wide * tall + c.y * wide + c.x);
                uint4 p = before[j];
                float2 a = unpackHalves(p.x), b = unpackHalves(p.y), e = unpackHalves(p.w);
                if (e.x == 0) continue;
                if (dot(keptNormal(p), here.n) < 0.9f || abs(e.x - near) > 0.02f * near + 2 * (across + down)) continue;
                uint4 r = before[j + 1];
                float2 by = abs(float2(c) - at);
                float3 slow = float3(a, b.x), last = float3(unpackHalves(r.x), unpackHalves(r.y).x);
                // Whether the last few pictures say the same as all, together with the pixels around.
                float even = exp(-0.5f * dot(by, by)), dim = lum(slow);
                drift += even * (lum(last) - dim); noise += even * max(b.y * b.y - dim * dim, 0.0f);
                k1 += even; k2 += even * even;
                if (max(by.x, by.y) >= 1) continue;
                float share = (1 - by.x) * (1 - by.y);
                sum += share * slow;
                squares += share * b.y * b.y;
                late += share * last;
                lean += share * float3(unpackHalves(r.y).y, unpackHalves(r.z));
                many += share * abs(e.y);
                found += share;
            }
            if (found > 0.05f) {
                // What was farther away then is only known roughly.
                float closer = max(here.near * far, 1.0f);
                many = min(many / found / (closer * closer), part > 0 ? min(float(P.memory), shineMemory(g.lean.x)) : float(P.memory));
                sum /= found; late /= found; lean /= found; squares /= found;
                // The last few pictures know best how bright it is now, and what is around says how much they may be off.
                float few = min(many, 2.0f);
                quick = fresh ? mix(g.c, late, few / (few + 1)) : late;
                float old = lum(sum), now = lum(quick), may = wild + 0.02f * now, k = abs(old - now) > may ? 1 - may / abs(old - now) : 0.0f;
                k = max(k, smoothstep(KEEN, 2 * KEEN, abs(drift / k1) / (sqrt(0.25f * noise / k1 * k2 / (k1 * k1)) + 0.01f * now + 1e-6f)));
                if (k > 0) {
                    sum = mix(sum, quick, k);
                    squares = mix(squares, now * now, k);
                    many = mix(many, few, k);
                }
                float keep = fresh ? many / (many + 1) : 1.0f, a = keep * old, b = (1 - keep) * l;
                g.lean = mix(g.lean, lean, a + b > 0 ? a / (a + b) : keep);
                g.c = mix(g.c, sum, keep);
                square = mix(square, squares, keep);
            } else many = 0;
        }
    }
    // Without any light of its own, it goes by what is around, and that counts for little.
    many = fresh ? many + 1 : max(many, 0.25f);
    after[to] = uint4(packHalves(min(g.c.xy, 60000.0f)), packHalves(min(float2(g.c.z, sqrt(square)), 60000.0f)), packHalves(here.n.xy), packHalves(float2(here.near, here.n.z < 0 ? -many : many)));
    after[to + 1] = uint4(packHalves(min(quick.xy, 60000.0f)), packHalves(float2(min(quick.z, 60000.0f), g.lean.x)), packHalves(g.lean.yz), 0u);
    // How far off this may be. A few pictures don't know that by themselves, so the pixels around have a say.
    l = lum(g.c);
    g.off = sqrt(mix(around, max(square - l * l, 0.0f), saturate((many - 2) / 6)) / many);
    out[at0 + i] = packGlow(g);
}

// Like `cleanBlur`.
static void softBlur(UNIFORM(Clean) C, BUF(uint4) light, BUF(uint4) shape, RWBUF(uint4) smooth, uint2 px) {
    const float kernel1[3] = { 0.375f, 0.25f, 0.0625f };
    // As in `recall`, shine comes after the rest.
    uint part = px.y / C.height, at0 = part * C.width * C.height;
    int2 p = int2(px) - int2(0, int(part * C.height));
    uint i = cell(C, p);
    Shape here = shapeAt(shape, i);
    if (here.near == 0) { smooth[at0 + i] = light[at0 + i]; return; }
    Glow g = glowAt(light, at0 + i);
    // What a smooth surface shows is as sharp as itself.
    float rough = part > 0 ? g.lean.x : 1.0f, narrow = part > 0 ? 1 / (0.5f * rough * rough + 0.002f) : 0.0f;
    if (C.step > 40 * rough) { smooth[at0 + i] = light[at0 + i]; return; }
    float slope = slopeAt(C, shape, p), l = lum(g.c), v = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { float o = unpackHalves(light[at0 + cell(C, p + int2(x, y))].y).y; v += kernel1[abs(x)] * kernel1[abs(y)] * o * o; }
    float soft = 3.0f * sqrt(v / 0.765625f) + 1e-5f, w = 0, lit = 0;
    Glow sum = { float3(0), 0, float3(0) };
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        int2 q = p + int2(x, y) * C.step;
        if (any(q < 0) || q.x >= int(C.width) || q.y >= int(C.height)) continue;
        uint j = q.y * C.width + q.x;
        Glow c = glowAt(light, at0 + j);
        float k = kernel1[abs(x)] * kernel1[abs(y)], m = lum(c.c);
        if (i != j) {
            Shape there = shapeAt(shape, j);
            float3 dc = there.own - here.own;
            k *= exp(-apart(here, there, slope, length(float2(x, y)) * C.step, LOOSE) - abs(m - l) / soft - dot(dc, dc) * 40 - 2 * (1 - dot(here.n, there.n)) * narrow);
        }
        sum.c += k * c.c; sum.off += k * k * c.off * c.off; sum.lean += k * m * c.lean;
        w += k; lit += k * m;
    }
    g.c = sum.c / w; g.off = sqrt(sum.off) / w; g.lean = lit > 0 ? sum.lean / lit : g.lean;
    smooth[at0 + i] = packGlow(g);
}

// A spot that the sun may shine on, which side of it is out, and what the sun looks like there when nothing is in between.
// `straight` if no mirror shows it.
struct Sunlit { float3 p, n, c; bool straight; };

// The light that these pictures look at so closely, as seen from some place: the sun, or else a lamp. Either is a disk.
struct Key { float3 dir; float cosMax, dist; };
static Key keyFrom(UNIFORM(Params) P, float3 p) {
    Key k = { float3(P.sunDir), P.sunCosMax, INFINITY };
    if (P.keyWho == 0) return k;
    float3 to = float3(P.key) - p;
    float d2 = max(dot(to, to), 1e-12f);
    k.dist = sqrt(d2); k.dir = to / k.dist;
    float seen = any(float3(P.keyFace) != 0) ? max(-dot(k.dir, float3(P.keyFace)), 0.0f) : 1.0f;
    k.cosMax = 1 - min(P.keyArea * seen / (2 * M_PI_F * d2), 0.5f);
    return k;
}

// All lobes of `evalBsdf` at once, except for glass. `ab` is the surface's `ggxAlbedo` and `e` how much of the light its coat reflects.
static float3 sunOn(UNIFORM(Params) P, IN(Surface) sf, float3 wo, float2 ab, float e, bool flat) {
    Key key = keyFrom(P, sf.p);
    float3 d = key.dir;
    float o = dot(wo, sf.ns), i = dot(d, sf.ns);
    if (key.cosMax >= 1 || i <= 0 || o <= 0 || flat && dot(d, sf.ng) <= 0) return 0;
    // The sun is a disk. What shines spreads its middle as far as it reaches.
    float disk = 1 - key.cosMax, rough = max(sf.m.roughness, 0.03f), alpha = sqrt(rough * rough * rough * rough + 0.5f * disk);
    float3 h = normalize(wo + d);
    float c = dot(wo, h), s = 1 - c, s2 = s * s;
    float spec = D(float3(0, 0, dot(h, sf.ns)), alpha) / (4 * o * (1 + lambda(float3(0, 0, o), alpha) + lambda(float3(0, 0, i), alpha)));
    float3 metal = (sf.m.color + (1 - sf.m.color) * (s2 * s2 * s)) * (1 + sf.m.color * (1 / max(ab.x + ab.y, 0.1f) - 1)) * spec;
    float3 plain = sf.m.color * ((1 - e) * i * M_1_PI_F) + (sf.m.ior > 1.0001f ? fresnel(c, sf.m.ior) * spec : 0.0f);
    return mix((1 - sf.m.transmission) * plain, metal, sf.m.metallic) * float3(P.sunRadiance) * (2 * M_PI_F * disk);
}

// What a place in the picture shows, without its light. Mirrors show what is in them. `cover` is 0 where nothing is, and
// `rise` the normal with the surface's own relief. `place` is one of `PLACE`. `shine` comes on top of its own colour.
static Shape glance(UNIFORM(Params) P, IN(Scene) s, uint2 px, uint place, REF(float) cover, REF(float3) rise, REF(float3) shine, REF(Sunlit) sun) {
    Shape f = { float3(0), float3(1), 0 };
    Sunlit none = { float3(0), float3(0), float3(0), false };
    sun = none;
    float3 o, d, tint = 1;
    sight(P, float2(px) + PLACE[place], o, d);
    float far = 0;
    cover = 1; rise = 0; shine = 0;
    for (int bounce = 0;; bounce++) {
        Hit h;
        if (!look(P, s, bounce > 0 || place >= P.drawn ? NONE : (place * P.height + px.y) * P.width + px.x, o, d, bounce > 0 ? LAMPS : 0u, h)) {
            float3 c = environment(P, d);
            if (LAYERED && P.sky != NONE) c = skyColor(s, P, skyAt(P, d));
            if (P.sunPick > 0 && P.keyWho == 0 && dot(d, float3(P.sunDir)) >= P.sunCosMax) c += float3(P.sunRadiance);
            if (bounce == 0 && P.hasBackdrop != 0) c = P.backdrop;
            if (bounce == 0 && P.clear != 0) { c = 0; cover = 0; }
            f.own = tint * c;
            return f;
        }
        // A pixel covers more of what it sees from the side. Nothing evens out what is finer than that.
        float3 bare = bareNormal(s, h, -d);
        far += h.t;
        // What is out of focus stays sharp until hands rest, but its patterns don't: they are cheap to blur.
        float blur = P.flat != 0 ? 0.0f : P.lensRadius * abs(1 / P.focus - 1 / far), wide = (bounce == 0 ? firstSpread(P, h.t) : pixelSpread(P)) + blur;
        Surface sf = surface(s, h, -d, min(wide / clamp(dot(bare, -d), 0.1f, 1.0f), BLURRED), 0);
        if (sf.m.metallic >= 0.5f && sf.m.roughness < 0.03f && bounce < 6 && lum(sf.m.emission) <= 0) {
            tint *= sf.m.color;
            o = offsetRay(sf.p, sf.ng);
            d = reflect(d, sf.ns);
            continue;
        }
        sun.p = sf.front ? rounded(s, h, sf.p) : sf.p; sun.n = sf.ng; sun.straight = bounce == 0;
        // As `integrate` has it, with every lobe at once.
        if (lum(sf.m.emission) <= 0) {
            float f0 = (sf.m.ior - 1) / (sf.m.ior + 1), rough = max(sf.m.roughness, 0.03f);
            // Waves far away are finer than a pixel, and would only be specks.
            float level = saturate(dot(bare, -d));
            float2 ab = ggxAlbedo(mix(level, saturate(dot(sf.ns, -d)), saturate(5 * level - 0.4f)), rough * rough);
            float e = sf.m.ior > 1.0001f ? saturate(f0 * f0 * ab.x + ab.y) : 0;
            if (P.sunPick > 0) sun.c = tint * sunOn(P, sf, -d, ab, e, !sf.front || (s.inst[h.inst].flags & SMOOTH) == 0);
            if (P.keyWho != 0 && any(float3(P.keyFace) != 0)) sun.c *= sends(s.mats[P.keyWho & ~A_LAMP], dot(normalize(sf.p - float3(P.key)), float3(P.keyFace)));
            shine = tint * ((1 - sf.m.metallic) * (1 - sf.m.transmission) * e + sf.m.metallic * sf.m.color);
            tint *= (1 - sf.m.metallic) * mix(sf.m.color * (1 - e), float3(1), sf.m.transmission);
        }
        f.n = bare; f.near = 1 / far; f.own = tint;
        rise = mix(bare, sf.ns, evenness(sf.m));
        return f;
    }
}

// The light for that, from the pixels around that show the same.
// The reflection at a place between those the light was found for. Straight between them would make stairs of every slanted
// line in it, so this goes along such lines rather than across.
static float3 mirrored(BUF(uint4) light, BUF(uint4) shape, int2 size, float2 at, IN(Shape) here, float slope, float3 whole, float3 shine) {
    float2 f = at - floor(at);
    int2 q = int2(floor(at)), last = size - 1;
    float3 o[16];
    float l[16], k[16];
    for (int i = 0; i < 16; i++) {
        int2 u = int2(i & 3, i >> 2) - 1, p = clamp(q + u, int2(0), last);
        uint j = p.y * size.x + p.x;
        Shape there = shapeAt(shape, j);
        float3 dc = there.own - whole;
        o[i] = glowAt(light, size.x * size.y + j).c;
        float b = lum(o[i] * shine);
        k[i] = exp(-min((there.near == 0 ? 50.0f : 0.2f * unlike(here, there, slope, length(float2(u) - f))) + 10 * dot(dc, dc), 50.0f)) / (1 + b);
        l[i] = b / (1 + b);
    }
    // Which way it changes most, and whether that is the same all around.
    float xx = 0, xy = 0, yy = 0;
    for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) {
        int i = 4 * y + x;
        float w = min(min(k[i], k[i + 1]), min(k[i + 4], k[i + 5]));
        float dx = l[i + 1] + l[i + 5] - l[i] - l[i + 4], dy = l[i + 4] + l[i + 5] - l[i] - l[i + 1];
        xx += w * dx * dx; xy += w * dx * dy; yy += w * dy * dy;
    }
    float apart = sqrt((xx - yy) * (xx - yy) + 4 * xy * xy), sure = apart / (xx + yy + 1e-4f);
    float2 way = xx > yy ? float2(xx - yy + apart, 2 * xy) : float2(2 * xy, yy - xx + apart);
    way = dot(way, way) > 1e-12f ? normalize(way) : float2(1, 0);
    float3 sum = 0;
    float all = 0;
    for (int i = 0; i < 16; i++) {
        float2 off = float2(int2(i & 3, i >> 2) - 1) - f;
        float across = dot(off, way), along = dot(off, float2(-way.y, way.x));
        float w = k[i] * exp(-2.0f * across * across - mix(2.0f, 0.5f, sure) * along * along);
        sum += w * o[i]; all += w;
    }
    return sum / max(all, 1e-30f);
}

static float3 lightFor(BUF(uint4) light, BUF(uint4) shape, int2 size, float2 at, IN(Shape) here, float3 rise, float3 shine) {
    float2 f = at - floor(at);
    int2 q = int2(floor(at)), last = size - 1, c = clamp(int2(floor(at + 0.5f)), int2(0), last);
    float near = asfloat(shape[c.y * size.x + c.x].w);
    float x = min(abs(asfloat(shape[c.y * size.x + min(c.x + 1, last.x)].w) - near), abs(asfloat(shape[c.y * size.x + max(c.x - 1, 0)].w) - near));
    float y = min(abs(asfloat(shape[min(c.y + 1, last.y) * size.x + c.x].w) - near), abs(asfloat(shape[max(c.y - 1, 0) * size.x + c.x].w) - near));
    float slope = 1.5f * max(x, y), w = 0, lit = 0, wide = 0;
    float3 sum = 0, lean = 0, over = 0, whole = here.own + shine;
    // Then wider, for thin things that few pixels have found.
    for (int r = 1; r <= 3; r++) {
        for (int v = 1 - r; v <= r; v++) for (int u = 1 - r; u <= r; u++) {
            int2 p = clamp(q + int2(u, v), int2(0), last);
            uint j = p.y * size.x + p.x;
            Shape there = shapeAt(shape, j);
            float2 off = float2(u, v) - f;
            float3 dc = there.own - whole;
            float odd = there.near == 0 ? 50.0f : unlike(here, there, slope, length(off));
            float tone = 10 * dot(dc, dc), by = r == 1 ? (1 - abs(off.x)) * (1 - abs(off.y)) : exp(-dot(off, off)), k = by * exp(-min(odd + tone, 50.0f));
            // Reflections change along round things, and only show steps where they aren't mixed.
            float m = by * exp(-min(0.2f * odd + tone, 50.0f));
            Glow g = glowAt(light, j);
            sum += k * g.c;
            lean += k * lum(g.c) * g.lean;
            lit += k * lum(g.c);
            float3 o = glowAt(light, size.x * size.y + j).c;
            // What is brighter than white would leave no room for a soft edge.
            m /= 1 + lum(o * shine);
            over += m * o;
            w += k; wide += m;
        }
        if (w > 0.01f) break;
    }
    // Slopes towards the light get more of it. None gets less than nothing, and light never comes from one point only.
    float up = dot(rise, here.n + (lit > 0 ? lean / lit : float3(0)));
    if (lum(shine) > 0.2f && wide > 0.01f) { over = mirrored(light, shape, size, at, here, slope, whole, shine); wide = 1; }
    return (here.own + 0.02f) * sum * (min((up + sqrt(up * up + SOFT)) / (1 + sqrt(1 + SOFT)), 3.0f) / max(w, 1e-30f)) + (shine + 0.02f) * over / max(wide, 1e-30f);
}

// ---- The sun of these pictures. Its shadows have edges that light from few pixels can't show, so every pixel of the large
// picture looks at the sun by itself, and more often where not all around it see the same.

CONST uint ENDLESS = 0x7f800000u;
static float3 placeOf(uint4 v) { return float3(asfloat(v.x), asfloat(v.y), asfloat(v.z)); }
// How wide a pixel is at a place it shows.
static float pixelAt(UNIFORM(Params) P, float3 p, uint2 px) {
    float3 o, d;
    sight(P, float2(px) + 0.5f, o, d);
    return pixelSpread(P) * (P.flat != 0 ? 1.0f : length(p - o));
}
// Two numbers from 0 to 1 that differ evenly from those of the pixels around, and have nothing to do with each other: Jimenez's
// noise, and Roberts's sequence.
static float2 speckle(uint2 px) {
    float2 p = float2(px);
    float k = dot(p, float2(0.06711056f, 0.00583715f));
    float2 v = float2(52.9829189f * (k - floor(k)), dot(p, float2(0.7548776662f, 0.5698402910f)));
    return v - floor(v);
}
// One of `n` rays to the sun, from around the middle of a pixel if that isn't 0. Gives how far away something is that
// is in between, or 0.
static float eclipse(UNIFORM(Params) P, IN(Scene) s, float3 p, float3 n, uint2 px, uint i, uint many) {
    float2 v = speckle(px);
    Key key = keyFrom(P, p);
    // One ray by itself had better find where half-shadows begin, so that goes for the sun's rim.
    float u = many == 1 ? 0.5f + 0.5f * v.x : (i + v.x) / many, a = 2 * M_PI_F * (0.6180339887f * i + v.y);
    float c = 1 - u * (1 - key.cosMax), r = sqrt(max(1 - c * c, 0.0f));
    float3 t, b;
    basis(key.dir, t, b);
    Hit h;
    return trace<false>(s, P.root, offsetRay(p, n), t * (r * cos(a)) + b * (r * sin(a)) + key.dir * c, key.dist * 0.999f, 0u, h) ? max(h.t, 1e-6f) : 0.0f;
}

// The colour of a place in the picture, without the sun.
static float4 sketch(UNIFORM(Params) P, IN(Scene) s, BUF(uint4) shape, BUF(uint4) light, uint2 px, uint place, REF(Shape) f, REF(Sunlit) sun) {
    // The bridge says here how large the picture of the light is.
    int2 size = int2(P.across, P.batch);
    float cover;
    float3 rise, shine;
    f = glance(P, s, px, place, cover, rise, shine, sun);
    float3 c = f.near == 0 ? f.own : lightFor(light, shape, size, (float2(px) + PLACE[place]) * float2(size) / float2(P.width, P.height) - 0.5f, f, rise, shine);
    if (P.mistAmount > 0 && (f.near > 0 || P.clear == 0)) {
        float3 o, d;
        sight(P, float2(px) + PLACE[place], o, d);
        float part = fogged(P, o, d, f.near > 0 ? 1 / f.near : INFINITY);
        c = mix(c, float3(P.mist), part);
        sun.c *= 1 - part;
    }
    return float4(c, cover);
}
// `sunny` holds four numbers for each pixel, one after another for all of them: what the first look at the sun finds, what
// more of them do, and in two what the sun looks like there. A look tells how much of the sun is there, or -1 if it doesn't
// matter, and how far away whatever hides it is. The last number ends with whether the camera sees the spot itself.
CONST uint FIRST_LOOK = 0, ALL_LOOKS = 1, SUN = 2;
static uint sunAt(UNIFORM(Params) P, uint what, uint i) { return what * P.width * P.height + i; }
static uint2 packSun(float3 c, float straight) { return uint2(packHalves(min(c.xy, 60000.0f)), packHalves(float2(min(c.z, 60000.0f), straight))); }

// One look for each pixel. `spots` gets where its middle is and which way that faces, and is endless for the sky.
static void sharpen(UNIFORM(Params) P, IN(Scene) s, RWBUF(float4) film, BUF(uint4) shape, BUF(uint4) light, RWBUF(uint4) spots, RWBUF(uint) sunny, uint2 px) {
    uint i = px.y * P.width + px.x;
    Shape f;
    Sunlit sun;
    float4 c = sketch(P, s, shape, light, px, 0, f, sun);
    spots[i] = f.near == 0 ? uint4(ENDLESS, 0, 0, 0) : uint4(asuint(sun.p.x), asuint(sun.p.y), asuint(sun.p.z), packNormal(sun.n));
    if (P.sunPick > 0) {
        uint2 v = packSun(sun.c, sun.straight ? 1.0f : 0.0f);
        sunny[sunAt(P, FIRST_LOOK, i)] = packHalves(float2(lum(sun.c) > 0 ? 1.0f : -1.0f, 0));
        sunny[sunAt(P, SUN, i)] = v.x; sunny[sunAt(P, SUN + 1, i)] = v.y;
    }
    film[i] = c;
}

// Whether the sun reaches that. A kernel that only does this is twice as fast at it.
static void glimpse(UNIFORM(Params) P, IN(Scene) s, RWBUF(float4) film, BUF(uint4) spots, RWBUF(uint) sunny, uint2 px) {
    uint i = px.y * P.width + px.x;
    if (unpackHalves(sunny[sunAt(P, FIRST_LOOK, i)]).x < 0) return;
    float far = eclipse(P, s, placeOf(spots[i]), unpackNormal(spots[i].w), px, 0, 1);
    if (far > 0) sunny[sunAt(P, FIRST_LOOK, i)] = packHalves(float2(0, min(far, 60000.0f)));
    else film[i].xyz += float3(unpackHalves(sunny[sunAt(P, SUN, i)]), unpackHalves(sunny[sunAt(P, SUN + 1, i)]).x);
}

// Only one pixel in four looks at the sun at first. Those between four that saw the same on the same surface see that as well,
// and the others get a look of their own.
static void guess(UNIFORM(Params) P, RWBUF(float4) film, BUF(uint4) spots, RWBUF(uint) sunny, COUNTERS list, uint2 px) {
    uint i = px.y * P.width + px.x;
    if (((px.x | px.y) & 1) == 0 || unpackHalves(sunny[sunAt(P, FIRST_LOOK, i)]).x < 0) return;
    float3 p = placeOf(spots[i]), n = unpackNormal(spots[i].w);
    float wide = pixelAt(P, p, px), bright = 0, far = 0;
    for (uint k = 0; k < 4; k++) {
        uint2 q = uint2((px.x & ~1u) + 2 * (px.x & k & 1), (px.y & ~1u) + 2 * (px.y & (k >> 1) & 1));
        if (q.x >= P.width || q.y >= P.height) { enlist(list, 0, i); return; }
        uint j = q.y * P.width + q.x;
        float2 e = unpackHalves(sunny[sunAt(P, FIRST_LOOK, j)]);
        float3 way = placeOf(spots[j]) - p;
        if (e.x < 0 || (k > 0 && e.x != bright) || dot(unpackNormal(spots[j].w), n) < 0.9f || abs(dot(way, n)) > wide + 0.1f * length(way)) { enlist(list, 0, i); return; }
        bright = e.x; far += 0.25f * e.y;
    }
    if (bright > 0) film[i].xyz += float3(unpackHalves(sunny[sunAt(P, SUN, i)]), unpackHalves(sunny[sunAt(P, SUN + 1, i)]).x);
    else sunny[sunAt(P, FIRST_LOOK, i)] = packHalves(float2(0, far));
}

static uint secondList(UNIFORM(Params) P) { return LIST + P.width * P.height; }
// After them comes room for looks that are half evened out.
static uint afterLists(UNIFORM(Params) P) { return 2 * secondList(P); }

// Finds edges, and where the sun's may be.
static void corners(UNIFORM(Params) P, BUF(uint4) spots, RWBUF(uint) sunny, COUNTERS list, uint2 px) {
    uint i = px.y * P.width + px.x;
    uint4 here = spots[i];
    float3 p = placeOf(here), n = unpackNormal(here.w);
    float wide = here.x == ENDLESS ? 0.0f : pixelAt(P, p, px);
    const int2 beside[4] = { {1, 0}, {-1, 0}, {0, 1}, {0, -1} };
    bool edge = false;
    for (int k = 0; k < 4; k++) {
        int2 q = int2(px) + beside[k];
        if (any(q < 0) || q.x >= int(P.width) || q.y >= int(P.height)) continue;
        uint4 there = spots[q.y * P.width + q.x];
        if (here.x == ENDLESS || there.x == ENDLESS) { if (here.x != there.x) edge = true; continue; }
        float3 m = unpackNormal(there.w), way = placeOf(there) - p;
        if (dot(m, n) < 0.97f || max(abs(dot(way, n)), abs(dot(way, m))) > wide + 0.1f * length(way)) edge = true;
    }
    if (edge) enlist(list, 0, i);
    if (P.sunPick == 0) return;
    uint v = sunny[sunAt(P, FIRST_LOOK, i)];
    float some = 0, bright = 0, far = 0;
    if (unpackHalves(v).x >= 0) for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        int2 q = int2(px) + int2(x, y);
        if (any(q < 0) || q.x >= int(P.width) || q.y >= int(P.height)) continue;
        float2 e = unpackHalves(sunny[sunAt(P, FIRST_LOOK, q.y * P.width + q.x)]);
        if (e.x >= 0) { some += 1; bright += e.x; far += e.y; }
    }
    if (bright > 0 && bright < some) {
        enlist(list, secondList(P), i);
        v = packHalves(float2(0, far / (some - bright)));
    }
    sunny[sunAt(P, ALL_LOOKS, i)] = v;
    put(list, afterLists(P) + i, v);
}

// Three more looks there. Most find what this pixel or one beside it shows, and take its colour. Those that don't go on a list
// for `mend`. As the others are trimmed at the same time, what comes out waits in `trimmed` until all are done.
static uint thirdList(UNIFORM(Params) P) { return afterLists(P) + P.width * P.height; }
static void trim(UNIFORM(Params) P, IN(Scene) s, BUF(float4) film, BUF(uint4) spots, RWBUF(uint) sunny, COUNTERS list, RWBUF(uint2) trimmed, uint at) {
    uint i = readOf(list, LIST + at), left = 0;
    uint2 px = uint2(i % P.width, i / P.width);
    uint4 here = spots[i];
    float wide = here.x == ENDLESS ? 0.0f : pixelAt(P, placeOf(here), px), same = 1;
    float4 sum = film[i];
    // The nearest ones first.
    const int2 beside[12] = { {0, -1}, {1, 0}, {-1, 0}, {0, 1}, {-1, 0}, {0, 1}, {0, -1}, {1, 0}, {1, 0}, {0, 1}, {1, 1}, {0, -1} };
    for (uint k = 1; k < PLACES; k++) {
        uint from = NONE;
        float3 o, d, m = 0, q = 0;
        sight(P, float2(px) + PLACE[k], o, d);
        Hit h;
        bool met = look(P, s, k < P.drawn ? k * P.width * P.height + i : NONE, o, d, 0u, h);
        if (met) { m = bareNormal(s, h, -d); q = o + d * h.t; }
        for (int j = -1; j < 4 && from == NONE; j++) {
            int2 c = int2(px) + (j < 0 ? int2(0) : beside[4 * k - 4 + j]);
            if (any(c < 0) || c.x >= int(P.width) || c.y >= int(P.height)) continue;
            uint to = c.y * P.width + c.x;
            uint4 spot = spots[to];
            if (!met || spot.x == ENDLESS) { if (!met && spot.x == ENDLESS) from = to; continue; }
            float3 way = placeOf(spot) - q, n = unpackNormal(spot.w);
            if (dot(m, n) > 0.9f && abs(dot(way, n)) < 0.5f * wide + 0.2f * length(way)) from = to;
        }
        if (from == NONE) left |= 1u << k;
        else { sum += film[from]; if (from == i) same += 1; }
    }
    sum = min(0.25f * sum, 60000.0f);
    trimmed[at] = uint2(packHalves(sum.xy), packHalves(sum.zw));
    if (P.sunPick > 0) {
        // What belongs to the middle has its shadow.
        float2 b = unpackHalves(sunny[sunAt(P, SUN + 1, i)]);
        uint2 v = packSun(0.25f * same * float3(unpackHalves(sunny[sunAt(P, SUN, i)]), b.x), b.y);
        sunny[sunAt(P, SUN, i)] = v.x; sunny[sunAt(P, SUN + 1, i)] = v.y;
    }
    if (left == 0) return;
    // The list has no room for the last few pixels.
    if (i + 16 < P.width * P.height) enlist(list, thirdList(P), at << 3 | left >> 1);
}

// Looks for itself there.
static void mend(UNIFORM(Params) P, IN(Scene) s, BUF(uint4) shape, BUF(uint4) light, BUF(uint4) spots, RWBUF(uint) sunny, BUF(uint) list, RWBUF(uint2) trimmed, uint one) {
    uint at = one >> 3, i = list[LIST + at];
    uint2 px = uint2(i % P.width, i / P.width), v = trimmed[at];
    uint4 here = spots[i];
    float3 p = placeOf(here), n = unpackNormal(here.w), same = 0;
    float wide = here.x == ENDLESS ? 0.0f : pixelAt(P, p, px), bright = -1, straight = 0;
    float4 sum = float4(unpackHalves(v.x), unpackHalves(v.y));
    if (P.sunPick > 0) {
        float2 b = unpackHalves(sunny[sunAt(P, SUN + 1, i)]);
        bright = unpackHalves(sunny[sunAt(P, FIRST_LOOK, i)]).x;
        same = float3(unpackHalves(sunny[sunAt(P, SUN, i)]), b.x); straight = b.y;
    }
    // One look has to do for all that are left. What is this fine rarely has more than one thing in a pixel.
    Sunlit sun;
    Shape f;
    float part = 0.25f * popcount(one & 7);
    sum += part * sketch(P, s, shape, light, px, (one & 1) != 0 ? 1 : (one & 2) != 0 ? 2 : 3, f, sun);
    if (lum(sun.c) > 0) {
        if (bright >= 0 && dot(sun.n, n) > 0.9f && abs(dot(sun.p - p, n)) < 2 * wide + 0.2f * length(sun.p - p)) {
            same += part * sun.c;
            sum.xyz += part * bright * sun.c;
        } else if (eclipse(P, s, sun.p, sun.n, px, 1, 3) == 0) sum.xyz += part * sun.c;
    }
    sum = min(sum, 60000.0f);
    trimmed[at] = uint2(packHalves(sum.xy), packHalves(sum.zw));
    if (bright >= 0) { uint2 w = packSun(same, straight); sunny[sunAt(P, SUN, i)] = w.x; sunny[sunAt(P, SUN + 1, i)] = w.y; }
}

// Looks at the sun again where its edge may be.
CONST uint LOOKS = 3;
static void shade(UNIFORM(Params) P, IN(Scene) s, BUF(uint4) spots, RWBUF(uint) sunny, uint i) {
    uint2 px = uint2(i % P.width, i / P.width);
    bool straight = unpackHalves(sunny[sunAt(P, SUN + 1, i)]).y > 0;
    float3 p = placeOf(spots[i]), n = unpackNormal(spots[i].w), o, d;
    float bright = 0, met = 0, sum = 0, far = unpackHalves(sunny[sunAt(P, ALL_LOOKS, i)]).y;
    for (uint k = 0; k < LOOKS; k++) {
        float3 at = p;
        if (straight) {
            // Anywhere in the pixel, on the plane of its middle.
            float2 off = float2((k + 0.5f) / LOOKS, 0.5f * (k & 1) + 0.25f * (k >> 1) + 0.125f);
            sight(P, float2(px) + off, o, d);
            float down = dot(d, n), t = dot(p - o, n) / (abs(down) < 0.05f ? -0.05f : down);
            float3 there = o + d * t;
            float wide = pixelSpread(P) * (P.flat != 0 ? 1.0f : t);
            if (length(there - p) < 8 * wide) at = there + n * (0.1f * wide);
        }
        float t = eclipse(P, s, at, n, px, k, LOOKS);
        if (t > 0) { met += 1; sum += t; } else bright += 1;
    }
    sunny[sunAt(P, ALL_LOOKS, i)] = packHalves(float2(bright / LOOKS, min(met > 0 ? sum / met : far, 60000.0f)));
}

// Evens that out with `stride` pixels between those it asks. Half-shadows are as wide as the sun is behind what makes them,
// so that is how far it goes. `from` is where the looks start in `looks`.
static float2 evened(UNIFORM(Params) P, BUF(uint4) spots, BUF(uint) looks, uint from, bool close, uint i) {
    uint2 px = uint2(i % P.width, i / P.width);
    float3 p = placeOf(spots[i]), n = unpackNormal(spots[i].w);
    Key key = keyFrom(P, p);
    float3 d = key.dir;
    float2 here = unpackHalves(looks[from + i]);
    float pixel = pixelAt(P, p, px), reach = max(0.4f * here.y / (1 - min(here.y / key.dist, 0.8f)) * sqrt(max(1 - key.cosMax * key.cosMax, 0.0f)), 1.0f * pixel), stride = 1, sum = 0, w = 0;
    if (close) reach = min(reach, 2 * pixel);
    else { stride = min(0.75f * reach / pixel, 12.0f); if (stride < 1) return here; }
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        int2 q = int2(px) + int2(round(float2(x, y) * stride));
        if (any(q < 0) || q.x >= int(P.width) || q.y >= int(P.height)) continue;
        uint j = q.y * P.width + q.x;
        float there = unpackHalves(looks[from + j]).x;
        if (there < 0) continue;
        float3 way = placeOf(spots[j]) - p, m = unpackNormal(spots[j].w);
        float up = dot(way, n), along = dot(way, d), aside = max(dot(way, way) - along * along, 0.0f);
        float k = exp(-aside / (reach * reach) - abs(up) / (0.5f * reach + 0.02f * length(way))) * saturate(10 * dot(m, n) - 8);
        sum += k * there; w += k;
    }
    return float2(w > 0 ? sum / w : here.x, here.y);
}

// ---- Light without any rays, for quick films: shadows are looked up in pictures that lamps have of the scene, and what
// comes from everywhere else in one picture of all that is around. So there is nothing left to chance, and no grain.

// A lamp, and the camera that its shadows are drawn with. `side` is how wide that picture is, or 0 for no shadows.
struct Bulb {
    float3p at; uint kind;
    float3p right; float wide;           // which way it goes, and half its size
    float3p up; float tall;
    float3p face; float area;            // of a sun, 1 less the cosine of half its angle
    float3p light; uint side;
    float3p shadeRight; float soft;      // each divided by how far the picture reaches. `soft`: how many of its pixels edges are wide
    float3p shadeUp; float near;         // what is closer than this is a part of the lamp
    float3p shadeFwd; uint tile;         // which picture has it, where in there by `TILE`, and whether it is `ALL_WAYS` and `MELTS`: has edges as wide as they should be
    float edge, full;                    // see `sends`
    uint closer;                         // which one has a finer picture of its shadows in the middle of the view, if any. Those come after all lamps
};

#ifdef __METAL_VERSION__

// Lamps that shine all ways have six pictures, three in a row, each wider than its share so that edges are soft across.
CONST uint TILE = 64u, ALL_WAYS = 1u << 24, MELTS = 1u << 25;
CONST float SPARE = 1.25f;
CONST uint A_SUN = 0u, A_BALL = 1u, A_PANEL = 2u, A_SPOT = 3u;   // `A_SPOT` is a panel too small to see its shape

// The picture of what is around: as it is, then smaller, then as rougher and rougher surfaces have it, and last as dull ones do.
CONST uint AROUND_WIDE = 256u, AROUND_TALL = 128u, HAZY = 7u;
CONST float HAZE[7] = { 0.12f, 0.22f, 0.35f, 0.5f, 0.7f, 1.0f, 0.0f };
static uint hazyAt(uint k) { return AROUND_WIDE * AROUND_TALL + k * (AROUND_WIDE * AROUND_TALL / 4); }
// The bridge keeps it as textures: the first by itself, and the rest in layers.
struct Around { texture2d<float> sharp; texture2d_array<float> dull; };
static float2 whereAround(float3 d) { return float2(0.5f + atan2(d.x, d.y) / (2 * M_PI_F), acos(clamp(d.z, -1.0f, 1.0f)) / M_PI_F); }
static float3 hazy(IN(Around) around, float2 uv, uint k) {
    constexpr sampler even(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    return around.dull.sample(even, uv, k, level(0)).xyz;
}
static float3 mirroredAround(IN(Around) around, float3 d, float rough) {
    constexpr sampler even(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    float2 uv = whereAround(d);
    if (rough < HAZE[0]) return mix(around.sharp.sample(even, uv, level(0)).xyz, hazy(around, uv, 0), rough / HAZE[0]);
    uint k = 0;
    while (k < 4 && rough > HAZE[k + 1]) k++;
    return mix(hazy(around, uv, k), hazy(around, uv, k + 1), saturate((rough - HAZE[k]) / (HAZE[k + 1] - HAZE[k])));
}
static void surround(uint step, BUF(float4) film, RWBUF(half4) around, uint2 px) {
    uint w = AROUND_WIDE / 2, h = AROUND_TALL / 2;
    if (step == 0) { around[px.y * AROUND_WIDE + px.x] = half4(min(film[px.y * AROUND_WIDE + px.x], 6e4f)); return; }
    if (px.x >= w || px.y >= h) return;
    uint i = px.y * w + px.x;
    if (step == 1) {
        uint j = 2 * px.y * AROUND_WIDE + 2 * px.x;
        around[hazyAt(0) + i] = half4(min(0.25f * (film[j] + film[j + 1] + film[j + AROUND_WIDE] + film[j + AROUND_WIDE + 1]), 6e4f));
        return;
    }
    uint k = step - 2;
    float3 d = wayOf((float2(px) + 0.5f) / float2(w, h));
    float4 sum = 0;
    float a = max(HAZE[k] * HAZE[k], 0.01f);
    for (uint y = 0; y < h; y++) {
        float high = sin((y + 0.5f) / h * M_PI_F);
        for (uint x = 0; x < w; x++) {
            float c = dot(d, wayOf((float2(x, y) + 0.5f) / float2(w, h)));
            if (c <= 0) continue;
            float t = c * high * (k == HAZY - 1 ? 1.0f : D(float3(0, 0, sqrt(0.5f + 0.5f * c)), a));
            sum += t * float4(float3(around[hazyAt(0) + y * w + x].xyz), 1);
        }
    }
    around[hazyAt(k + 1) + i] = half4(sum / sum.w);
}

// Every other pixel, each way: the way it faces and how far it is. Corners are dark where these say that things are close.
static uint2 packGround(float3 n, float far) { return uint2(packNormal(n), asuint(far)); }
// How much of what is around reaches a place, from how high things rise there on both sides of two cuts through it
// (Jimenez's GTAO). Neighbours cut other ways, in a pattern of four by four that `soothe` evens out exactly.
static float crease(UNIFORM(Params) P, BUF(uint2) shape, uint2 px) {
    int2 size = int2((P.width + 1) / 2, (P.height + 1) / 2);
    uint2 v = shape[px.y * size.x + px.x];
    float far = asfloat(v.y);
    if (far <= 0) return 1;
    float3 n = unpackNormal(v.x), fwd = P.camFwd, right = P.camRight, up = P.camUp;
    float2 ndc = float2((2 * px.x + 0.5f) / P.width * 2 - 1, 1 - (2 * px.y + 0.5f) / P.height * 2);
    float3 to = fwd + right * ndc.x + up * ndc.y, p = to * far, V = -normalize(to);
    uint turn = (px.x & 3) + 4 * (px.y & 3);
    turn = (turn * 7) & 15;
    float reach = 0.11f * size.y, wide = reach * 2 * length(up) / size.y * far, open = 0;
    float3 ru = normalize(right), uu = normalize(up);
    for (int k = 0; k < 2; k++) {
        float a = (turn + 16 * k + 0.5f) * (M_PI_F / 32);
        float2 way = float2(cos(a), sin(a));
        float3 dir = ru * way.x - uu * way.y, side = normalize(cross(dir, V)), flat = n - side * dot(n, side);
        float len = length(flat);
        float3 along = cross(V, side);
        if (dot(along, dir) < 0) along = -along;
        float tilt = -sign(dot(flat, along)) * acos(clamp(dot(flat, V) / max(len, 1e-6f), -1.0f, 1.0f));
        float high[2];
        for (int e = 0; e < 2; e++) {
            // `tilt` counts from the eye towards the first side.
            float low = cos((e == 0 ? -1.0f : 1.0f) * tilt + 0.5f * M_PI_F), best = low;
            for (int i = 0; i < 5; i++) {
                float t = (i + ((turn * 5) & 15) / 16.0f + 0.3f) / 5;
                int2 q = int2(px) + int2(rint(way * (e == 0 ? 1.0f : -1.0f) * max(t * t * reach, i + 1.0f)));
                if (any(q < 0) || any(q >= size)) break;
                float there = asfloat(shape[q.y * size.x + q.x].y);
                if (there <= 0) continue;
                float2 at = float2((2 * q.x + 0.5f) / P.width * 2 - 1, 1 - (2 * q.y + 0.5f) / P.height * 2);
                float3 w = (fwd + right * at.x + up * at.y) * there - p;
                float l = length(w), c = dot(w, V) / max(l, 1e-9f);
                best = max(best, mix(c, low, saturate(l / wide * 2 - 1)));
            }
            high[e] = acos(clamp(best, -1.0f, 1.0f));
        }
        // From the eye: the first side counts down, the second up.
        float h0 = -high[0], h1 = high[1], t = tilt, st = sin(t), ct = cos(t);
        h0 = t + max(h0 - t, -0.5f * M_PI_F); h1 = t + min(h1 - t, 0.5f * M_PI_F);
        open += 0.5f * len * 0.25f * (-cos(2 * h0 - t) + ct + 2 * h0 * st - cos(2 * h1 - t) + ct + 2 * h1 * st);
    }
    return saturate(open);
}
// The same for what is large: a pit, or the ground under a body. Every `HOLLOW`th place of the small picture looks far across it, eight ways, and
// notes which parts of what is above it are taken (Therrien's bits), so that something thin leaves open what is behind it. What takes them gives light
// back, as `ground` knows: the wall of a pit little, and a floor in the sun as much as the sky does.
CONST int HOLLOW = 4;
CONST float GIVES = 4, UNSEEN = 0.35f;    // the most light that a surface can give back next to the sky's, and what a side that isn't seen does
static float hollow(UNIFORM(Params) P, BUF(uint2) shape, BUF(uint2) lamps, uint2 cell) {
    int2 size = int2((P.width + 1) / 2, (P.height + 1) / 2), px = min(int2(cell) * HOLLOW + HOLLOW / 2, size - 1);
    uint2 v = shape[px.y * size.x + px.x];
    float far = asfloat(v.y);
    if (far <= 0) return 1;
    float3 n = unpackNormal(v.x), fwd = P.camFwd, right = P.camRight, up = P.camUp;
    float2 ndc = float2((2 * px.x + 0.5f) / P.width * 2 - 1, 1 - (2 * px.y + 0.5f) / P.height * 2);
    float3 to = fwd + right * ndc.x + up * ndc.y, p = to * far, V = -normalize(to), ru = normalize(right), uu = normalize(up);
    float reach = 0.4f * max(size.x, size.y), deep = 0.16f * 2 * length(up) * far, got = 0, all = 0;
    for (int k = 0; k < 8; k++) {
        float a = (k + 0.25f + 0.5f * ((cell.x + cell.y) & 1)) * (M_PI_F / 8);
        float2 way = float2(cos(a), sin(a));
        float3 dir = ru * way.x - uu * way.y, side = normalize(cross(dir, V)), flat = n - side * dot(n, side), along = cross(V, side);
        float len = length(flat);
        if (len < 1e-4f) continue;
        if (dot(along, dir) < 0) along = -along;
        float tilt = atan2(dot(flat, along), dot(flat, V));
        uint taken = 0;
        for (int e = -1; e <= 1; e += 2) for (int i = 0; i < 12; i++) {
            float t = (i + 0.5f + 0.25f * (cell.y & 1)) / 12;
            int2 q = px + int2(rint(way * e * max(t * t * reach, i + 1.0f)));
            if (any(q < 0) || any(q >= size)) break;
            float there = asfloat(shape[q.y * size.x + q.x].y);
            if (there <= 0) continue;
            float2 at = float2((2 * q.x + 0.5f) / P.width * 2 - 1, 1 - (2 * q.y + 0.5f) / P.height * 2);
            float3 w = (fwd + right * at.x + up * at.y) * there - p, b = w - V * deep;
            float2 h = saturate((float2(atan2(dot(w, along), dot(w, V)), atan2(dot(b, along), dot(b, V))) - tilt) / M_PI_F + 0.5f) * 32;
            // The far end of what is behind the place itself comes out on the other side.
            if (dot(b, V) < 0 && dot(w, V) > 0 && (h.x - 16) * e > 0) h.y = e > 0 ? 32 : 0;
            uint from = uint(rint(min(h.x, h.y))), until = uint(rint(max(h.x, h.y)));
            if (until <= from) continue;
            uint now = (0xffffffffu >> (32 - (until - from))) << from & ~taken;
            if (now == 0) continue;
            taken |= now;
            // Of what turns away from here only the other side is known.
            uint j = q.y * size.x + q.x;
            float back = dot(unpackNormal(shape[j].x), w) < 0 ? min((lamps[j].y >> 24) * (GIVES / 255), 1.0f) : UNSEEN;
            for (; now != 0; now &= now - 1) {
                float x = ((ctz(now) + 0.5f) / 32 - 0.5f) * M_PI_F;
                got += back * len * cos(x) * abs(sin(x + tilt));
            }
        }
        for (int i = 0; i < 32; i++) {
            float x = ((i + 0.5f) / 32 - 0.5f) * M_PI_F, w = len * cos(x) * abs(sin(x + tilt));
            all += w;
            if ((taken >> i & 1) == 0) got += w;
        }
    }
    return all > 0 ? got / all : 1;
}
// What the places around it found, those that are of the same surface.
static float hollowAt(UNIFORM(Params) P, BUF(uint2) shape, BUF(float) hollows, uint2 px, float3 n, float far) {
    int2 size = int2((P.width + 1) / 2, (P.height + 1) / 2), cells = (size + HOLLOW - 1) / HOLLOW;
    float2 at = (float2(px) - HOLLOW / 2) / HOLLOW, b = floor(at);
    float sum = 0, all = 0;
    for (int y = -1; y <= 2; y++) for (int x = -1; x <= 2; x++) {
        int2 c = clamp(int2(b) + int2(x, y), int2(0), cells - 1), q = min(c * HOLLOW + HOLLOW / 2, size - 1);
        uint2 u = shape[q.y * size.x + q.x];
        float2 d = abs(float2(c) - at);
        float k = max(2 - d.x, 0.01f) * max(2 - d.y, 0.01f) * exp(-abs(asfloat(u.y) / far - 1) * 40) * (0.001f + pow(saturate(dot(n, unpackNormal(u.x))), 8.0f));
        sum += k * hollows[c.y * cells.x + c.x]; all += k;
    }
    return all > 1e-9f ? sum / all : 1;
}
// All that the large picture wants to know of the small one, in one place: every other look at memory takes about as long, however little it gets.
// Which way it faces, how far it is with what `agreed` says above that, and what `askLamps` says with how open it is as the last byte.
static uint4 packAbout(uint2 shape, uint known, uint2 told, float open) {
    return uint4(shape.x, packHalves(float2(min(asfloat(shape.y), 65000.0f), 0)) | known << 16, told.x, (told.y & 0xffffffu) | uint(open * 255 + 0.5f) << 24);
}
static float soothe(UNIFORM(Params) P, BUF(uint2) shape, BUF(float) rough, BUF(float) hollows, uint2 px) {
    int2 size = int2((P.width + 1) / 2, (P.height + 1) / 2);
    uint2 v = shape[px.y * size.x + px.x];
    float far = asfloat(v.y), sum = 0, w = 0;
    if (far <= 0) return 1;
    float3 n = unpackNormal(v.x);
    for (int y = -2; y <= 2; y++) for (int x = -2; x <= 2; x++) {
        int2 q = clamp(int2(px) + int2(x, y), int2(0), size - 1);
        uint2 u = shape[q.y * size.x + q.x];
        float k = (abs(x) == 2 ? 0.5f : 1.0f) * (abs(y) == 2 ? 0.5f : 1.0f) * exp(-abs(asfloat(u.y) / far - 1) * 40) * pow(saturate(dot(n, unpackNormal(u.x))), 8.0f);
        sum += k * rough[q.y * size.x + q.x]; w += k;
    }
    return min(w > 0 ? sum / w : rough[px.y * size.x + px.x], hollowAt(P, shape, hollows, px, n, far));
}

// How much of a lamp gets to a place, evened out over a few pixels of its picture.
static float reachesIn(depth2d_array<float> shades, AT(Bulb) l, float3 p, float3 n, REF(float) edge) {
    edge = 0;
    constexpr sampler near(filter::linear, compare_func::greater_equal, address::clamp_to_edge);
    float3 v = p - float3(l.at);
    bool ways = (l.tile & ALL_WAYS) != 0;
    float slant = 1 - saturate(-dot(n, normalize(v))), far = ways ? max3(abs(v.x), abs(v.y), abs(v.z)) : dot(v, float3(l.shadeFwd));
    if (far <= 0) return 1;
    float grain = 2 * far * (ways ? SPARE : 1 / length(float3(l.shadeRight))) / l.side;
    v += n * grain * (0.7f + 2.0f * slant) * l.soft;
    float2 at, tile = float2(l.tile >> 8 & 255u, l.tile >> 16 & 255u) * TILE;
    if (ways) {
        float3 a = abs(v);
        uint k = a.x >= a.y && a.x >= a.z ? 0 : a.y >= a.z ? 1 : 2;
        far = a[k];
        at = float2(v[(k + 1) % 3], v[(k + 2) % 3]) / (far * SPARE);
        tile += float2(k, v[k] < 0 ? 1 : 0) * l.side;
    } else {
        far = dot(v, float3(l.shadeFwd));
        at = float2(dot(v, float3(l.shadeRight)), dot(v, float3(l.shadeUp))) / far;
        if (any(abs(at) >= 1 - 6.0f / l.side)) return 1;
    }
    if (far <= l.near) return 1;
    uint which = l.tile & 255u;
    float all = shades.get_width(), middle = 0.5f * l.side;
    float2 c = tile + float2(0.5f + 0.5f * at.x, 0.5f - 0.5f * at.y) * l.side;
    // One over how far a flat surface is changes evenly across the picture, so it is known for all looks around this one.
    float3 across = l.shadeRight, down = l.shadeUp;
    if (ways) {
        float3 a = abs(v);
        uint k = a.x >= a.y && a.x >= a.z ? 0 : a.y >= a.z ? 1 : 2;
        across = 0; down = 0;
        across[(k + 1) % 3] = 1 / SPARE; down[(k + 2) % 3] = 1 / SPARE;
    }
    float here = l.near / far, flat = min(dot(n, v), -0.05f * length(v));
    float2 tilt = float2(dot(n, across) / dot(across, across), -dot(n, down) / dot(down, down)) * (l.near / (flat * middle));
    tilt = clamp(tilt, -0.1f * here, 0.1f * here);
    here *= 1 + 0.3f * grain / far;
    // How wide the lamp looks from here says how wide an edge is, next to how far what makes it is (Fernando).
    float r = l.kind == A_SUN ? sqrt(2 * l.area) * far : sqrt(l.area * M_1_PI_F), most = 0.12f * l.side;
    float least = l.kind == A_SUN ? 0.98f * far : max(0.15f * far, float(l.near)), wide = middle * length(across) * r / far;
    float search = min(wide * (far / least - 1), most), sure = 0, broad = 1;
    if (search > 2.5f && (l.tile & MELTS) != 0) {
        int asks = search > 12 ? 24 : 12;
        constexpr sampler bare(filter::nearest, address::clamp_to_edge);
        // No look may leave the lamp's own picture.
        float2 low = tile + 1.5f, high = low + l.side - 3;
        // Round things rise a little above what they would be if they were flat, which isn't in the way.
        float round = 0.3f * here / (middle * length(across)), sum = 0, found = 0;
        for (int i = 0; i < asks; i++) {
            float2 o = search * ((i + 0.5f) / asks) * float2(cos(i * 2.39996f), sin(i * 2.39996f)), q = clamp(c + o, low, high);
            float z = shades.sample(bare, q / all, which);
            // What is in the way of the lamp counts most. The surface itself, a little nearer some way off, isn't, and would say that edges are narrow.
            float off = length(q - c), over = max(z / (here + dot(tilt, q - c) + round * off) - 1, 0.0f), much = min(wide * over / (off + 0.5f), 1.0f);
            much *= much * much;
            sum += much * over; found += much;
        }
        // What is very close is found by the narrow look below.
        edge = found > 1e-6f ? min(wide * sum / found, most) : 0.0f;
        sure = min(found * 30, 1.0f) * saturate(edge - 2);
        if (sure > 0) {
            sum = 0;
            int looks = edge > 12 ? 64 : 32;
            for (int i = 0; i < looks; i++) {
                float2 o = edge * sqrt((i + 0.5f) / looks) * float2(cos(i * 2.39996f), sin(i * 2.39996f)), q = clamp(c + o, low, high);
                sum += shades.sample_compare(near, q / all, which, here + dot(tilt, q - c) + round * length(q - c));
            }
            broad = sum / looks;
            if (sure >= 1) return broad;
        }
    }
    float2 b = floor(c - 0.5f), f = c - 0.5f - b;
    // A tent five pixels wide, from nine looks that take four pixels each.
    float2 g0 = 4 - 3 * f, g1 = float2(7), g2 = 1 + 3 * f, u0 = (3 - 2 * f) / g0 - 2, u1 = (3 + f) / g1, u2 = f / g2 + 2;
    float2 g[3] = { g0, g1, g2 }, u[3] = { u0, u1, u2 };
    float sum = 0;
    for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) {
        float2 q = b + 0.5f + float2(u[x].x, u[y].y);
        sum += g[x].x * g[y].y * shades.sample_compare(near, q / all, which, here + dot(tilt, q - c));
    }
    return mix(sum / 144, broad, sure);
}
// The same by the finer picture where that has this place. Very wide edges are smoother in the other one, whose pixels are larger.
static float reaches(depth2d_array<float> shades, BUF(Bulb) bulbs, AT(Bulb) l, float3 p, float3 n) {
    // A lamp behind a surface doesn't light it, whatever its picture says about the edges of that. A wide one sets slowly.
    float sets = l.kind == A_SUN ? 1.0f : smoothstep(-0.3f, 0.05f, dot(normalize(float3(l.at) - p), n));
    if (sets <= 0) return 0;
    float fine = 0, much = 0, edge;
    if (l.closer != 0) {
        AT(Bulb) c = bulbs[l.closer];
        float3 v = p - float3(c.at);
        float far = dot(v, float3(c.shadeFwd));
        float2 at = abs(float2(dot(v, float3(c.shadeRight)), dot(v, float3(c.shadeUp))) / max(far, 1e-9f));
        much = far > 0 ? 1 - smoothstep(0.8f, 0.95f, max(at.x, at.y)) : 0.0f;
        if (much > 0) {
            fine = reachesIn(shades, c, p, n, edge);
            if ((l.tile & MELTS) != 0) much *= 1 - smoothstep(16.0f, 40.0f, edge);
            if (much >= 1) return sets * fine;
        }
    }
    return sets * mix(reachesIn(shades, l, p, n, edge), fine, much);
}

// How much of each of the first seven lamps gets to a place, in a byte each. 255 is where nothing is that could tell.
CONST uint TOLD = 7u;
static uint2 askLamps(UNIFORM(Params) P, BUF(Bulb) bulbs, depth2d_array<float> shades, float3 p, float3 n) {
    uint2 all = 0;
    for (uint i = 0; i < min(P.lightCount, TOLD); i++) {
        AT(Bulb) l = bulbs[i];
        if (l.side == 0) continue;
        uint v = l.kind == A_SUN && dot(float3(l.face), n) > 0.1f ? 0u : uint(reaches(shades, bulbs, l, p, n) * 254 + 0.5f);
        if (i < 4) all.x |= v << (8 * i); else all.y |= v << (8 * i - 32);
    }
    return all;
}
static float3 lampOn(AT(Bulb) l, float3 p, float3 n, float3 wo, float3 under, float3 over, float3 straight, float alpha, REF(float3) dull);
static void ground(UNIFORM(Params) P, IN(Scene) s, BUF(Bulb) bulbs, IN(Around) around, depth2d_array<float> shades, RWBUF(uint2) shape, RWBUF(uint2) lamps, uint2 px) {
    uint2 at = min(2 * px, uint2(P.width, P.height) - 1);
    float3 o, d;
    sight(P, float2(at) + 0.5f, o, d);
    Hit h;
    uint i = px.y * ((P.width + 1) / 2) + px.x;
    if (!look(P, s, at.y * P.width + at.x, o, d, 0u, h)) { shape[i] = uint2(0, 0); lamps[i] = NONE; return; }
    float3 ng, n = normalOf(s, h, ng), wo = -d;
    if (dot(ng, wo) <= 0) { ng = -ng; n = -n; }
    shape[i] = packGround(n, h.t * dot(d, float3(P.camFwd)));
    float3 p = rounded(s, h, o + d * h.t);
    uint2 all = askLamps(P, bulbs, shades, p, n);
    // The last byte is what it gives back of all light, next to what the sky sends.
    float3 sky = hazy(around, whereAround(n), HAZY - 1);
    float most = max(lum(sky), lum(hazy(around, whereAround(-n), HAZY - 1)));
    if (most > 0) {
        float3 color = s.mats[s.inst[h.inst].material].color, sum = color * sky * 0.7f;
        for (uint k = 0; k < min(P.lightCount, TOLD); k++) {
            float much = bulbs[k].side == 0 ? 1.0f : min(((k < 4 ? all.x >> (8 * k) : all.y >> (8 * k - 32)) & 255u) * (1 / 254.0f), 1.0f);
            if (much <= 0) continue;
            float3 dull;
            lampOn(bulbs[k], p, n, wo, color, 0, 0, 1, dull);
            sum += dull * much;
        }
        all.y |= uint(min(lum(sum) / (most * GIVES), 1.0f) * 255 + 0.5f) << 24;
    }
    lamps[i] = all;
}
// Where neighbours say much the same, what is between them is known without looking. Gives a bit for each lamp where they don't, and from
// bit 8 on one for each that none of them gets anything from.
static uint agreed(UNIFORM(Params) P, BUF(uint2) lamps, uint2 px) {
    int2 size = int2((P.width + 1) / 2, (P.height + 1) / 2);
    float4 a0 = 1, a1 = 1, b0 = 0, b1 = 0;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
        int2 q = clamp(int2(px) + int2(x, y), int2(0), size - 1);
        uint2 v = lamps[q.y * size.x + q.x];
        if (v.x == NONE) continue;
        float4 v0 = unorm4(v.x), v1 = unorm4(v.y);
        a0 = min(a0, v0); a1 = min(a1, v1); b0 = max(b0, v0); b1 = max(b1, v1);
    }
    uint all = 0;
    for (uint i = 0; i < 4; i++) {
        all |= (b0[i] - a0[i] > 0.12f ? 1u : 0u) << i | (b1[i] - a1[i] > 0.12f ? 1u : 0u) << (i + 4);
        all |= (b0[i] < 0.01f ? 1u : 0u) << (i + 8) | (b1[i] < 0.01f ? 1u : 0u) << (i + 12);
    }
    return all;
}
// How much of a bell curve around `at`, `wide` across, is between -r and r.
static float inBell(float at, float r, float wide) {
    float2 x = float2(r - at, r + at) / (1.41421356f * wide), a = abs(x), t = 1 + a * (0.278393f + a * (0.230389f + a * (0.000972f + a * 0.078108f)));
    t *= t; t *= t;
    float2 e = sign(x) * (1 - 1 / t);
    return 0.5f * (e.x + e.y);
}

// What a lamp does to a surface if nothing is in the way: light under its coat, and shine.
static float3 lampOn(AT(Bulb) l, float3 p, float3 n, float3 wo, float3 under, float3 over, float3 straight, float alpha, REF(float3) dull) {
    float3 to = float3(l.at) - p, face = l.face;
    dull = 0;
    if (l.kind != A_PANEL) {
        float d2 = max(dot(to, to), 1e-9f), disk = l.area;
        float3 d = l.kind == A_SUN ? -face : to / sqrt(d2);
        if (l.kind != A_SUN) disk = min(l.area * (l.kind == A_SPOT ? max(-dot(d, face), 0.0f) : 1.0f) / (2 * M_PI_F * d2), 0.5f);
        float i = dot(d, n), o = max(dot(wo, n), 1e-3f);
        if (i <= 0 || disk <= 0) return 0;
        float3 e = float3(l.light) * (2 * M_PI_F * disk);
        if (l.kind == A_SPOT) e *= smoothstep(l.edge, l.full, -dot(d, face));
        dull = under * e * (i * M_1_PI_F);
        float wide = sqrt(alpha * alpha + 0.5f * disk), c;
        float3 h = normalize(wo + d);
        c = 1 - saturate(dot(wo, h));
        float c5 = c * c; c5 *= c5 * c;
        float spec = D(float3(0, 0, dot(h, n)), wide) / (4 * o * (1 + lambda(float3(0, 0, o), wide) + lambda(float3(0, 0, i), wide)));
        float3 f0 = straight;
        return (f0 + (1 - f0) * c5) * spec * e;
    }
    float high = -dot(to, face);
    if (high >= 0) { } else return 0;
    // The light of a whole panel, by its corners (Lambert), less what is below the ground (Hill).
    float3 r = float3(l.right) * l.wide, u = float3(l.up) * l.tall, c[4] = { normalize(to - r - u), normalize(to + r - u), normalize(to + r + u), normalize(to - r + u) }, v = 0;
    for (int k = 0; k < 4; k++) {
        float3 a = c[k], b = c[(k + 1) & 3];
        // An angle over its sine, by Hill's fit.
        float x = dot(a, b), y = abs(x), g = (0.8543985f + (0.4965155f + 0.0145206f * y) * y) / (3.4175940f + (4.1616724f + y) * y);
        v += cross(a, b) * (x > 0 ? g : 0.5f / sqrt(max(1 - x * x, 1e-7f)) - g);
    }
    if (dot(v, to) < 0) v = -v;
    float len = length(v), z = dot(n, v);
    // Each part of it has a beam of its own, so all together have a rim that is as much softer as the lamp is wide from here.
    float away = length(to), soft = 0.8f * max(l.wide, l.tall) / away * sqrt(saturate(1 - l.edge * l.edge)), beam = l.edge < -1.5f ? 1.0f : smoothstep(l.edge - soft, l.full + soft, high / away);
    dull = under * float3(l.light) * (beam * max((len * len + z) / (len + 1), 0.0f));
    // And its reflection: how much of the panel is in what the surface mirrors.
    float3 R = reflect(-wo, n);
    float down = -dot(R, face), t = high / max(down, 1e-3f);
    if (down <= -0.2f) return 0;
    t = min(t, 20 * length(to));
    float3 hit = R * t - to;
    float wide = 1.41421356f * max(alpha, 1e-3f) * t / max(sqrt(max(down, 0.0f)), 0.3f);
    float in0 = inBell(dot(hit, float3(l.right)), l.wide, wide) * inBell(dot(hit, float3(l.up)), l.tall, wide);
    return over * float3(l.light) * in0 * smoothstep(-0.2f, 0.1f, down) * beam;
}

// All that lamps want to know of a surface, packed. A kernel that finds both the surface and what lamps do to it needs more registers than there
// are, and is slower than two.
// With them go the light it has without lamps and how far it is, so that the kernel for lamps reads nothing else and the film is written once.
// `NOTHING` in `alpha` is where the camera sees nothing at all. `tint` and `part` are for `pierce`: the colour with how rough it is, and how much
// goes through. Below 0 that is how much a ray has to find of what is mirrored. Those of `spare` have whose they are in `told`.
struct Left { uint side, bare, under, over, straight, dark, alpha, told, more, tint; float part, far; float3p c; float lift; };   // `lift`: how far above its triangle a smooth surface is, see `rounded`
CONST uint NOTHING = 0x80000000u;

// What a surface sends towards where `d` comes from without its lamps, and without what comes through it: `clear` has how much of that does. `ao` says
// how open the place is, and `bent` how much the surface turns within a pixel. `mirrored` is what a ray has found
// in it, and how much of the reflection that is. `told` is as in `packAbout`, but the last byte has the first bits of `agreed`.
static float3 shoneAround(UNIFORM(Params) P, IN(Around) around, IN(Surface) sf, float3 bare, float3 d, float ao, float bent, float4 mirrored, uint2 told, REF(float3) clear, REF(Left) left) {
    float3 wo = -d, under, over;
    float rough = max(sf.m.roughness, 0.03f), alpha = rough * rough, see = saturate(dot(sf.ns, wo)), through = (1 - sf.m.metallic) * sf.m.transmission;
    alpha = sqrt(saturate(alpha * alpha + min(bent * 2.0f, 0.1f)));
    Look solid = sf.m;
    solid.transmission = 0;
    givesBack(solid, see, under, over);
    clear = through * saturate(1 - over);
    under *= 1 - sf.m.transmission;
    // Colours of what is close come along where it is dark.
    float3 a = 2.0404f * under - 0.3324f, b = -4.7951f * under + 0.6417f, c = 2.7552f * under + 0.6903f, dark = max(float3(ao), ((ao * a + b) * ao + c) * ao);
    float shy = saturate(pow(see + ao, exp2(-16 * alpha - 1)) - 1 + ao);
    // What bumps mirror from below the ground is mirrored there once more.
    float3 R = reflect(d, sf.ns);
    R -= 2 * min(dot(R, bare), 0.0f) * bare;
    float3 sum = sf.m.emission + under * dark * hazy(around, whereAround(sf.ns), HAZY - 1) + over * mix(shy * mirroredAround(around, R, sqrt(alpha)), mirrored.xyz, mirrored.w);
    left.side = packNormal(sf.ns); left.bare = packNormal(bare);
    left.under = packRoot(under); left.over = packRoot(over); left.dark = packRoot(dark);
    left.straight = packRoot(mix(float3((sf.m.ior - 1) * (sf.m.ior - 1) / ((sf.m.ior + 1) * (sf.m.ior + 1))), sf.m.color, sf.m.metallic));
    left.alpha = packHalves(float2(alpha, shy)); left.told = told.x; left.more = told.y;
    return sum;
}
static float3 shoneLamps(UNIFORM(Params) P, BUF(Bulb) bulbs, depth2d_array<float> shades, Left left, float3 p, float3 d) {
    float3 n = unpackNormal(left.side), under = unpackRoot(left.under), over = unpackRoot(left.over), straight = unpackRoot(left.straight), sum = 0;
    float3 bare = unpackNormal(left.bare);
    float2 v = unpackHalves(left.alpha);
    for (uint i = 0; i < P.lightCount; i++) {
        uint is = i < TOLD && (left.more >> (24 + i) & 1) == 0 ? (i < 4 ? left.told >> (8 * i) : left.more >> (8 * i - 32)) & 255u : NONE;
        AT(Bulb) l = bulbs[i];
        if (is < 3 && l.side > 0) continue;
        float3 dull, shine = lampOn(l, p, n, -d, under, over, straight, v.x, dull);
        if (lum(dull + shine) <= 0) continue;
        if (l.side == 0) sum += dull * unpackRoot(left.dark) + shine * v.y;
        else sum += (dull + shine) * (is != NONE ? min(is * (1 / 254.0f), 1.0f) : reaches(shades, bulbs, l, p + bare * left.lift, bare));
    }
    return sum;
}
static float3 shone(UNIFORM(Params) P, BUF(Bulb) bulbs, IN(Around) around, depth2d_array<float> shades, IN(Surface) sf, float3 bare, float3 d, float ao, float bent, float4 mirrored, uint2 told, REF(float3) clear, REF(Left) left) {
    float3 sum = shoneAround(P, around, sf, bare, d, ao, bent, mirrored, told, clear, left);
    return sum + shoneLamps(P, bulbs, shades, left, sf.p, d);
}
static float3 behindAll(UNIFORM(Params) P, IN(Scene) s, float3 d) { return LAYERED && P.sky != NONE ? skyColor(s, P, skyAt(P, d)) : environment(P, d); }

// Relief that is finer than a pixel can't be seen, only that the surface is rougher. Smooths out that part of `sf.ns`, and gives how much
// it turns there. `foot` is how long a pixel is on the surface.
static float calm(IN(Scene) s, IN(Hit) h, float3 bare, float3 wo, float foot, REF(Surface) sf) {
    AT(Instance) it = s.inst[h.inst];
    AT(Material) m = s.mats[it.material];
    if (!LAYERED || (m.layers & RELIEF) == 0) return 0;
    float all = 0, seen = 0, lost = 0;
    for (uint k = 0; k < (m.layers & ~RELIEF); k++) {
        AT(Layer) y = s.layers[m.layer + k];
        if (y.kind != NOISE || y.height == 0) continue;
        float3 n = (y.flags & IN_WORLD) != 0 ? bare : normalize(xformDir(it.toObject, bare));
        n = float3(dot(float3(y.x), n), dot(float3(y.y), n), dot(float3(y.z), n));
        float3 fine = 1 / float3(y.size), flat = 1 - n * n;
        fine *= fine;
        // How steep noise is on average, as measured.
        float steep = y.height * y.amount * 1.05f * pow(max(float(y.soft), 0.1f), -0.6f), part = foot * sqrt(max3(flat.x * fine.x, flat.y * fine.y, flat.z * fine.z)), sum = 0, had = 0, gone = 0, is = steep * steep * 0.5f * dot(flat, fine), share = 1;
        for (uint i = 0; i < y.detail; i++) {
            float shown = i > 0 && foot / y.size.x * pow(2.03f, float(i)) > 0.7f ? 0 : 1 - smoothstep(0.12f, 0.6f, part);
            sum += share; had += is * shown; gone += is * (1 - shown * shown); all += is;
            share *= 0.3025f; is *= 1.2466f; part *= 2.03f;
        }
        seen += had / sum; lost += gone / sum;
    }
    if (lost <= 0 || all <= 0) return 0;
    sf.ns = normalize(mix(bare, sf.ns, saturate(seen / max(seen + lost, 1e-9f) + (lost < 1e-6f ? 1.0f : 0.0f))));
    // From low above it one sees more of the sides that face the eye.
    float c = max(dot(bare, wo), 0.0f);
    sf.ns = normalize(sf.ns + (wo - bare * c) / max(sqrt(1 - c * c), 1e-3f) * (0.5f * lost / (c + 1.2f * sqrt(lost))));
    return lost;
}

// What a pixel shows as one sees it through the fog. `far` is how far ahead of the camera it is, or 0 where nothing is.
static float3 inFog(UNIFORM(Params) P, float2 px, float far, float3 c) {
    if (P.mistAmount <= 0 || (far <= 0 && P.clear != 0)) return c;
    float3 o, d;
    sight(P, px, o, d);
    return mix(c, float3(P.mist), fogged(P, o, d, far > 0 ? far / dot(d, float3(P.camFwd)) : INFINITY));
}
// The same for a ray that goes on behind something: `tint` is what is left of it, and gives what the fog adds.
static float3 fogOn(UNIFORM(Params) P, float3 o, float3 d, float t, REF(float3) tint) {
    if (P.mistAmount <= 0) return 0;
    float part = fogged(P, o, d, t);
    float3 more = tint * part * float3(P.mist);
    tint *= 1 - part;
    return more;
}

// What comes through a glass surface, `d` being the way in. Its sides bend the ray where they are, and nothing about it is left to
// chance. Only what is mirrored on the way is looked up.
CONST int SIDES_OF_GLASS = 8;
static float3 through(UNIFORM(Params) P, IN(Scene) s, BUF(Bulb) bulbs, IN(Around) around, depth2d_array<float> shades, Surface sf, float3 d, float spread) {
    float3 tint = 1, sum = 0;
    float blur = 0, far = 0;
    for (int i = 0; i < SIDES_OF_GLASS; i++) {
        float eta = sf.front ? 1 / sf.m.ior : sf.m.ior;
        float3 on = refract(d, sf.ns, eta), side = sf.ng;
        blur = max(blur, sf.m.roughness);
        if (dot(on, on) < 0.5f) {
            on = reflect(d, sf.ns); if (dot(on, side) < 0) on -= 2 * dot(on, side) * side; }
        else { if (dot(on, side) > 0) on -= 2 * dot(on, side) * side; side = -side; tint *= sqrt(sf.m.color); }
        d = normalize(on);
        Hit h;
        float3 o = offsetRay(sf.p, side);
        if (!trace<false>(s, P.root, o, d, INFINITY, 0u, h)) { sum += fogOn(P, o, d, INFINITY, tint); return sum + tint * mix(behindAll(P, s, d), mirroredAround(around, d, blur), smoothstep(0.02f, 0.2f, blur)); }
        far += h.t;
        sum += fogOn(P, o, d, h.t, tint);
        if (s.mats[s.inst[h.inst].material].transmission > 0) {
            // Glass that stands on something ends where that starts, and which of them a ray meets is up to rounding.
            Hit solid;
            float near = 1e-4f * far, to = h.t;
            if (trace<false>(s, P.root, o + d * (to - near), d, 2 * near, SOLIDS, solid)) { h = solid; h.t = to; }
        }
        float3 bare = bareNormal(s, h, -d), clear;
        Left left;
        left.lift = 0;
        sf = surface(s, h, -d, min(spread * far / max(h.t, 1e-6f), BLURRED), 0, spread * far);
        // Bent, a pixel covers more of what is behind.
        float bent = calm(s, h, bare, -d, 4 * spread * far * pow(clamp(dot(bare, -d), 0.01f, 1.0f), -0.8f), sf);
        if (sf.m.transmission >= 0.5f) {
            // What the inside of glass mirrors has come through it. Lamps show on the outside, which is enough.
            float3 under, over, R = reflect(d, sf.ns);
            Look solid = sf.m;
            solid.transmission = 0;
            givesBack(solid, saturate(-dot(d, sf.ns)), under, over);
            sum += tint * sf.m.color * over * mirroredAround(around, R - 2 * min(dot(R, bare), 0.0f) * bare, sf.m.roughness);
            tint *= saturate(1 - over);
            continue;
        }
        sum += tint * shone(P, bulbs, around, shades, sf, bare, d, 1, bent, 0, uint2(0, NONE), clear, left);
        // Things behind rough glass melt into what is around.
        return mix(sum, tint * mirroredAround(around, d, blur), smoothstep(0.1f, 0.6f, blur));
    }
    return sum + tint * hazy(around, whereAround(d), HAZY - 1);
}

struct Lit { float3 c; uint who, n, round; float far; bool glass, mirror; float sharp; Left left; float3 tone; };
// `LATER` leaves out lamps, and says in `left` what they want to know.
template <bool GLASSY, bool LATER>
static Lit litAt(UNIFORM(Params) P, IN(Scene) s, BUF(Bulb) bulbs, IN(Around) around, BUF(uint4) about, depth2d_array<float> shades, uint2 px, uint place) {
    Lit r;
    float3 o, d;
    r.c = 0; r.who = NONE; r.n = 0; r.round = 0; r.far = 0; r.glass = false; r.mirror = false; r.tone = 0;
    Left none = { 0u, 0u, 0u, 0u, 0u, 0u, NOTHING, 0u, 0u, 0u, 0.0f, 0.0f, float3(0), 0.0f };
    r.left = none;
    sight(P, float2(px) + PLACE[place], o, d);
    Hit h;
    if (!look(P, s, place >= P.drawn ? NONE : (place * P.height + px.y) * P.width + px.x, o, d, 0u, h)) {
        r.c = P.hasBackdrop != 0 ? float3(P.backdrop) : behindAll(P, s, d);
        return r;
    }
    float3 wo = -d, bare = bareNormal(s, h, wo);
    float print = pixelSpread(P) * h.t, level = clamp(dot(bare, wo), 0.1f, 1.0f);
    Surface sf = surface(s, h, wo, min(pixelSpread(P) / level, BLURRED), 0, print / sqrt(level));
    r.tone = sf.m.color;
    // What lines want is the same normal: without relief, and towards the eye.
    r.who = h.inst; r.n = packNormal(bare); r.round = r.n; r.far = h.t * dot(d, float3(P.camFwd));

    // How open the place is, from the four around it that show the same. How much they turn says how much shine to spread, or
    // round things sparkle.
    int2 size = int2((P.width + 1) / 2, (P.height + 1) / 2);
    float2 at = (float2(px) + PLACE[place] - 0.5f) * 0.5f, f = at - floor(at);
    float w = 0, ao = 0, same = 0;
    float4 told0 = 0, told1 = 0;
    float3 mean = 0;
    uint known = 0xffu;
    for (int i = 0; i < 4; i++) {
        int2 q = clamp(int2(floor(at)) + int2(i & 1, i >> 1), int2(0), size - 1);
        uint4 v = about[q.y * size.x + q.x];
        if (i == 0) known = v.y >> 16;
        float3 m = unpackNormal(v.x);
        float a = max(dot(bare, m), 0.0f), near = exp(-abs(unpackHalves(v.y).x / r.far - 1) * 40);
        if (a > 0.7f) { mean += near * m; same += near; }
        // Where none of them shows the same, any will do.
        float k = (((i & 1) != 0 ? f.x : 1 - f.x) * ((i >> 1) != 0 ? f.y : 1 - f.y) + 0.05f) * (near * a * a * a * a + 1e-4f);
        told0 += k * unorm4(v.z); told1 += k * unorm4(v.w); w += k;
    }
    told0 /= w; told1 /= w; ao = told1.w;
    uint2 told = uint2(pack_float_to_unorm4x8(told0), (pack_float_to_unorm4x8(told1) & 0xffffffu) | known << 24);
    float bent = same > 0.01f ? max(1 - length(mean) / same, 0.0f) : 0.0f;
    bent += calm(s, h, bare, wo, print * pow(clamp(dot(bare, wo), 0.01f, 1.0f), -0.8f), sf);
    float3 clear, under, over;
    // What is around is as the camera sees it, which won't do for flat things that mirror what stands on them.
    float sharp = (s.inst[h.inst].flags & SMOOTH) == 0 ? 1 - smoothstep(0.1f, 0.3f, sf.m.roughness) : 0.0f;
    if (sharp > 0) {
        givesBack(sf.m, saturate(dot(sf.ns, wo)), under, over);
        if (lum(over) < 0.1f) sharp = 0;
    }
    // `pierce` adds that otherwise.
    float4 mirrored = float4(0, 0, 0, sharp);
    if (GLASSY && sharp > 0) {
        float3 R = reflect(d, sf.ns);
        R -= 2 * min(dot(R, bare), 0.0f) * bare;
        Hit m;
        float3 c = behindAll(P, s, R), clear;
        if (trace<false>(s, P.root, offsetRay(sf.p, sf.ng), R, INFINITY, 0u, m)) {
            float3 n = bareNormal(s, m, -R);
            Surface other = surface(s, m, -R, min(pixelSpread(P) * (h.t + m.t) / m.t, BLURRED), 0, pixelSpread(P) * (h.t + m.t));
            c = shone(P, bulbs, around, shades, other, n, R, 1, 0, 0, uint2(0, NONE), clear, r.left);
        }
        mirrored = float4(c, sharp);
    }
    r.left.lift = dot(rounded(s, h, sf.p) - sf.p, bare);
    if (LATER) r.c = shoneAround(P, around, sf, bare, d, ao, bent, mirrored, told, clear, r.left);
    else r.c = shone(P, bulbs, around, shades, sf, bare, d, ao, bent, mirrored, told, clear, r.left);
    r.mirror = sharp > 0;
    r.glass = lum(clear) > 0.001f;
    r.left.tint = asuint(packShine(sf.m.color, sf.m.roughness));
    r.left.part = r.glass ? (1 - sf.m.metallic) * sf.m.transmission : -sharp;
    r.sharp = sharp;
    if (GLASSY && r.glass) r.c += clear * through(P, s, bulbs, around, shades, sf, d, pixelSpread(P));
    if (!all(isfinite(r.c))) r.c = 0;
    return r;
}

// ---- Glass and mirrors, in small steps: `pierce` follows each ray until something solid, `doubt` asks for more places where neighbours see other
// things through it, `behind` finds what light that has, and `melt` puts it on the picture. Each ray has a place among the `Left`: that of its
// pixel, or after all of those one that `spare` gives out.

// Like `trace`, but where glass and something solid are in the same place, the solid one counts: which of them a ray meets is up to
// rounding. `far` is how far the ray has come before.
static bool traceSolid(IN(Scene) s, uint root, float3 wo, float3 wd, float far, REF(Hit) hit) {
    uint stack[64];
    int sp = 0;
    float3 o = wo, d = wd, winv = safeInv(wd), inv = winv;
    uint cur = root, inst = NONE;
    bool sheer = false, clear = false, had = false;
    float most = INFINITY;
    hit.t = INFINITY; hit.inst = NONE; hit.steps = 0;
    while (true) {
        if ((cur & LEAF) == 0) {
            Node n = s.nodes[cur];
            uint left = asuint(n.lmin.w), right = asuint(n.lmax.w);
            float2 a = slab(n.lmin.xyz, n.lmax.xyz, o, inv, most), b = slab(n.rmin.xyz, n.rmax.xyz, o, inv, most);
            bool l = a.x <= a.y, r = b.x <= b.y;
            if (l && r) {
                bool first = a.x <= b.x;
                stack[sp++] = first ? right : left;
                cur = first ? left : right;
                continue;
            }
            if (l || r) { cur = l ? left : right; continue; }
        } else if (inst == NONE) {
            inst = cur & 0x0fffffffu;
            AT(Instance) it = s.inst[inst];
            sheer = RICH && (it.flags & SHEER) != 0;
            if ((it.flags & LAMP) != 0) {
                inst = NONE;
                if (sp == 0) break;
                cur = stack[--sp];
                continue;
            }
            clear = s.mats[it.material].transmission > 0;
            o = xform(it.toObject, wo); d = xformDir(it.toObject, wd); inv = safeInv(d);
            stack[sp++] = EXIT;
            cur = it.root;
            continue;
        } else {
            uint first = cur & 0x0fffffffu, last = first + ((cur >> 28) & 7u);
            for (uint i = first; i <= last; i++) {
                AT(Tri) t = s.tris[i];
                float3 e1 = t.e1, e2 = t.e2, p = cross(d, e2);
                float k = 1.0f / dot(e1, p);
                float3 q = o - float3(t.v0);
                float u = dot(q, p) * k;
                float3 r = cross(q, e1);
                float v = dot(d, r) * k, dist = dot(e2, r) * k;
                if (u >= 0 && v >= 0 && u + v <= 1 && dist > 0 && dist < hit.t + (clear == had ? 0.0f : (had ? 1e-4f : -1e-4f) * (far + dist))) {
                    if (RICH && sheer && passes(s, s.inst[inst], i, float2(u, v), dist, 0u)) continue;
                    hit.t = dist; hit.uv = float2(u, v); hit.tri = i; hit.inst = inst;
                    had = clear; most = dist + 1e-4f * (far + dist);
                }
            }
        }
        if (sp == 0) break;
        cur = stack[--sp];
        if (cur == EXIT) {
            inst = NONE; o = wo; d = wd; inv = winv;
            if (sp == 0) break;
            cur = stack[--sp];
        }
    }
    return hit.inst != NONE;
}

// What `pierce` leaves in place of a `Left`: what the ray met last, with the way it came, how much of that is seen, what was mirrored before that with
// how rough the glass was, how far it is in all and from the last side, and the things it went through. `behind` then leaves a colour in the first three.
struct Found { uint who, tri; packed_float2 uv; uint way, tint, sum, more; float far, t; uint path, unused[3], is; uint spare; };
static_assert(sizeof(Found) == sizeof(Left), "they share their place");
CONST uint FOUND = 0xffffffffu;                             // `is`, where a `Left` has a colour, which is never that
CONST uint MIRRORED = 1u << 31, SEEN_THROUGH = 1u << 31;   // of `path`, and of the last number in `spots`
CONST float DOUBT = 0.001f, TELLS = 0.06f, SHOUTS = 0.15f;   // 1 less the cosine of how far neighbours may be bent apart, how far apart their colours have to be then, and in any case
CONST uint DOUBTS = 2u;                                     // how many more places that takes

static uint mostSpares(UNIFORM(Params) P) { return P.width * P.height / 8; }
static uint sparesAt(UNIFORM(Params) P) { return 2 * secondList(P) + LIST + P.width * P.height / 2 * 3; }
static uint doubtsAt(UNIFORM(Params) P) { return sparesAt(P) + LIST + mostSpares(P); }
static uint mostDoubts(UNIFORM(Params) P) { return P.width * P.height / 8 * 3; }
// `whom` is the pixel, or with the first bit set the number of an edge's place.
static uint spare(UNIFORM(Params) P, COUNTERS list, uint whom) {
    uint from = sparesAt(P), k = take(list, from + 3);
    if (k >= mostSpares(P)) return NONE;
    if (k % (RAYS_WIDE * TALL) == 0) take(list, from);
    put(list, from + LIST + k, whom);
    return P.width * P.height + k;
}
// The rays of one of three lists, that `batch` says: those of pixels, spare ones, and more places of pixels. Gives which `Left` that is.
static uint rayOf(UNIFORM(Params) P, BUF(uint) list, uint k) {
    uint from = P.batch == 0 ? secondList(P) : P.batch == 1 ? sparesAt(P) : doubtsAt(P), most = P.batch == 0 ? NONE : P.batch == 1 ? mostSpares(P) : mostDoubts(P);
    if (k >= min(list[from + 3], most)) return NONE;
    return P.batch == 0 ? list[from + LIST + k] : P.width * P.height + (P.batch == 2 ? mostSpares(P) : 0) + k;
}

// A side of glass that has neither patterns nor pictures needs little.
struct Side { float3 p, ng, ns; Look m; bool front; };
__attribute__((noinline)) static void sideOf(IN(Scene) s, IN(Hit) h, float3 d, float spread, float far, REF(Side) r) {
    Surface sf = surface(s, h, -d, min(spread * far / max(h.t, 1e-6f), BLURRED), 0, spread * far);
    float3 bare = bareNormal(s, h, -d);
    calm(s, h, bare, -d, 4 * spread * far * pow(clamp(dot(bare, -d), 0.01f, 1.0f), -0.8f), sf);
    r.p = sf.p; r.ng = sf.ng; r.ns = sf.ns; r.m = sf.m; r.front = sf.front;
}
// `COATED`: some of the glass has patterns or pictures. That takes so many registers that it is slower without any, too.
template <bool COATED>
static void pierce(UNIFORM(Params) P, IN(Scene) s, IN(Around) around, RWBUF(Left) lefts, uint at, uint what, float away) {
    Left from = lefts[at];
    if (from.part == 0) {
        Found none = { NONE, 0u, packed_float2(0), 0u, 0u, 0u, 0u, 0.0f, 0.0f, 0u, { 0u, 0u, 0u }, FOUND };
        *(device Found*)(lefts + at) = none;
        return;
    }
    uint i = what & 0x3fffffffu, place = what >> 30;
    float3 o, d;
    sight(P, float2(i % P.width, i / P.width) + PLACE[place], o, d);
    uint2 v = shownAt(P, s, place * P.width * P.height + i);
    Side x;
    Hit h;
    float spread = pixelSpread(P), t = away / dot(d, float3(P.camFwd)), far = 0, blur = 0;
    x.m = { float3(0), float3(0), 0.0f, 0.0f, 1.0f, 1.5f, false, 0u };
    x.p = o + d * t; x.ns = unpackNormal(from.side); x.ng = unpackNormal(from.bare); x.front = true;
    if (v.x != NONE) {
        // The same place, but as exact as the triangle.
        AT(Instance) it = s.inst[v.x];
        AT(Tri) c = s.tris[v.y];
        float3 on = xform(it.toObject, o), dn = xformDir(it.toObject, d), e1 = c.e1, e2 = c.e2, p = cross(dn, e2), q = on - float3(c.v0), r = cross(q, e1);
        float k = 1.0f / dot(e1, p), a = dot(q, p) * k, b = dot(dn, r) * k, dist = dot(e2, r) * k;
        if (abs(dist / t - 1) < 1e-3f) {
            x.p = xform(it.toWorld, float3(c.v0) + e1 * a + e2 * b);
            h.inst = v.x; h.tri = v.y; h.uv = 0;
            float3 ng;
            normalOf(s, h, ng);
            x.front = dot(ng, d) < 0;
        }
        x.m.ior = s.mats[it.material].ior;
    }
    float4 own = shineOf(asfloat(from.tint));
    x.m.color = own.xyz; x.m.roughness = own.w;
    float3 tint, sum = 0, over = unpackRoot(from.over);
    Found f;
    f.path = 0; f.is = FOUND;
    const float3 d0 = d;
    bool mirror = from.part < 0;
    if (mirror) {
        tint = over * -from.part; f.path = MIRRORED; far = t;
        d = reflect(d, x.ns);
        d -= 2 * min(dot(d, x.ng), 0.0f) * x.ng;
    } else tint = saturate(1 - over) * from.part;
    f.who = NONE; f.tri = 0; f.uv = float2(0); f.t = 0;
    if (P.mistAmount > 0) tint *= 1 - fogged(P, o, d0, t);
    for (int k = 0; k < SIDES_OF_GLASS; k++) {
        float3 side = x.ng;
        if (!mirror) {
            float3 on = refract(d, x.ns, x.front ? 1 / x.m.ior : x.m.ior);
            blur = max(blur, x.m.roughness);
            if (dot(on, on) < 0.5f) {
                on = reflect(d, x.ns); if (dot(on, side) < 0) on -= 2 * dot(on, side) * side; }
            else { if (dot(on, side) > 0) on -= 2 * dot(on, side) * side; side = -side; tint *= sqrt(x.m.color); }
            d = normalize(on);
        }
        const float3 at = offsetRay(x.p, side);
        const bool met = traceSolid(s, P.root, at, d, far, h);
        sum += fogOn(P, at, d, met ? h.t : INFINITY, tint);
        if (!met) break;
        far += h.t;
        f.path = (f.path & MIRRORED) | (hash(f.path ^ (h.inst + 1)) >> 1);
        AT(Material) m = s.mats[s.inst[h.inst].material];
        if (mirror || m.transmission < 0.5f) { f.who = h.inst; f.tri = h.tri; f.uv = h.uv; f.t = h.t; break; }
        if (COATED && ((LAYERED && m.layers != 0) || (RICH && (s.inst[h.inst].flags & PAINTED) != 0))) {
            sideOf(s, h, d, spread, far, x);
            if (x.m.transmission < 0.5f) { f.who = h.inst; f.tri = h.tri; f.uv = h.uv; f.t = h.t; break; }
        } else {
            x.ns = normalOf(s, h, x.ng);
            x.front = dot(x.ng, d) < 0;
            if (!x.front) { x.ng = -x.ng; x.ns = -x.ns; }
            float c = -dot(x.ns, d);
            if (c < 0.01f) x.ns = normalize(x.ns - d * (0.01f - c));
            AT(Tri) e = s.tris[h.tri];
            x.p = xform(s.inst[h.inst].toWorld, float3(e.v0) + float3(e.e1) * h.uv.x + float3(e.e2) * h.uv.y);
            x.m.color = m.color; x.m.roughness = m.roughness; x.m.metallic = m.metallic; x.m.ior = m.ior;
        }
        // What the inside of glass mirrors has come through it. Lamps show on the outside, which is enough.
        float3 under, shine, R = reflect(d, x.ns), bare = dot(x.ng, d) < 0 ? x.ng : -x.ng;
        Look solid = x.m;
        solid.transmission = 0;
        givesBack(solid, saturate(-dot(d, x.ns)), under, shine);
        sum += tint * x.m.color * shine * mirroredAround(around, R - 2 * min(dot(R, bare), 0.0f) * bare, x.m.roughness);
        tint *= saturate(1 - shine);
        if (k == SIDES_OF_GLASS - 1) { sum += tint * hazy(around, whereAround(d), HAZY - 1); tint = 0; }
    }
    f.way = packNormal(d); f.tint = packRoot(tint); f.sum = packHalves(min(sum.xy, 6e4f)); f.more = packHalves(float2(min(sum.z, 6e4f), blur));
    f.far = far;
    *(device Found*)(lefts + at) = f;
}

// About how bright a colour looks, from 0 to 1.
static float3 looks(UNIFORM(Params) P, float3 c) { return sqrt(max(c, 0.0f) * P.clampIndirect / (1 + lum(c) * P.clampIndirect)); }
static float3 answerOf(AT(Left) l) { return asfloat(int3(l.side, l.bare, l.under)); }
// Whether a neighbour sees something else through the glass, or the same bent another way, and one can tell.
static bool doubtful(UNIFORM(Params) P, BUF(uint4) spots, BUF(Left) lefts, uint i) {
    // Edges have more places already.
    if ((spots[i].w & 63u) != 0) return false;
    AT(Found) f = *(device const Found*)(lefts + i);
    if ((f.path & MIRRORED) != 0) return false;
    float3 d = unpackNormal(f.way), tint = sqrt(unpackRoot(f.tint)), c = looks(P, answerOf(lefts[i]));
    int2 px = int2(i % P.width, i / P.width);
    for (int k = 0; k < 4; k++) {
        int2 q = px + int2(k == 0 ? 1 : k == 1 ? -1 : 0, k == 2 ? 1 : k == 3 ? -1 : 0);
        if (q.x < 0 || q.y < 0 || q.x >= int(P.width) || q.y >= int(P.height)) continue;
        uint j = q.y * P.width + q.x;
        if (((device const Found*)(lefts + j))->is != FOUND) continue;
        float3 e = abs(looks(P, answerOf(lefts[j])) - c);
        float off = max3(e.x, e.y, e.z);
        if (off < TELLS) continue;
        AT(Found) g = *(device const Found*)(lefts + j);
        if (off > SHOUTS || g.path != f.path || dot(unpackNormal(g.way), d) < 1 - DOUBT || any(abs(sqrt(unpackRoot(g.tint)) - tint) > 0.08f)) return true;
    }
    return false;
}
static void askMore(UNIFORM(Params) P, IN(Scene) s, RWBUF(uint4) spots, COUNTERS list, RWBUF(Left) lefts, uint i) {
    uint from = doubtsAt(P), first = atomic_fetch_add_explicit(&list[from + 3], DOUBTS, memory_order_relaxed);
    if (first + DOUBTS > mostDoubts(P)) return;
    for (uint j = 0; j < DOUBTS; j++) {
        uint at = first + j, k = PLACES - 1 - j;
        if (at % (RAYS_WIDE * TALL) == 0) take(list, from);
        float3 o, d, under, shine;
        sight(P, float2(i % P.width, i / P.width) + PLACE[k], o, d);
        Hit h;
        Left x = { 0u, 0u, 0u, 0u, 0u, 0u, 0u, i | k << 30, 0u, 0u, 0.0f, 0.0f, float3(0), 0.0f };
        if (look(P, s, k * P.width * P.height + i, o, d, 0u, h)) {
            Side a;
            sideOf(s, h, d, pixelSpread(P), h.t, a);
            Look solid = a.m;
            solid.transmission = 0;
            givesBack(solid, saturate(-dot(a.ns, d)), under, shine);
            x.side = packNormal(a.ns); x.bare = packNormal(a.ng); x.over = packRoot(shine);
            x.tint = asuint(packShine(a.m.color, a.m.roughness)); x.part = (1 - a.m.metallic) * a.m.transmission;
            x.far = h.t * dot(d, float3(P.camFwd));
        }
        lefts[P.width * P.height + mostSpares(P) + at] = x;
    }
    spots[i].w |= (first + 1) << 6;
}

// The light of what `pierce` has met.
static float3 behind(UNIFORM(Params) P, IN(Scene) s, BUF(Bulb) bulbs, IN(Around) around, depth2d_array<float> shades, Found f) {
    float2 more = unpackHalves(f.more);
    float3 d = unpackNormal(f.way), tint = unpackRoot(f.tint), sum = float3(unpackHalves(f.sum), more.x);
    float blur = more.y, spread = pixelSpread(P);
    if (f.who == NONE) return sum + tint * mix(behindAll(P, s, d), mirroredAround(around, d, blur), smoothstep(0.02f, 0.2f, blur));
    Hit h;
    h.inst = f.who; h.tri = f.tri; h.uv = f.uv; h.t = f.t; h.steps = 0;
    float3 bare = bareNormal(s, h, -d), clear;
    Surface sf = surface(s, h, -d, min(spread * f.far / max(h.t, 1e-6f), BLURRED), 0, spread * f.far);
    // Bent, a pixel covers more of what is behind.
    float bent = (f.path & MIRRORED) != 0 ? 0.0f : calm(s, h, bare, -d, 4 * spread * f.far * pow(clamp(dot(bare, -d), 0.01f, 1.0f), -0.8f), sf);
    Left left;
    left.lift = 0;
    sum += tint * shone(P, bulbs, around, shades, sf, bare, d, 1, bent, 0, uint2(0, NONE), clear, left);
    // Things behind rough glass melt into what is around.
    return mix(sum, tint * mirroredAround(around, d, blur), smoothstep(0.1f, 0.6f, blur));
}

// Edges mix as they will look, not as bright as they are. `clampIndirect` has the picture's gain here.
static float4 heavy(UNIFORM(Params) P, float3 c) { return float4(c, 1) / (1 + lum(c) * P.clampIndirect); }

#endif

// A picture as small as that of the light, which only says how bright the large one has to be.
static void shrink(UNIFORM(Clean) C, BUF(float4) film, RWBUF(float4) little, uint2 px) {
    // The bridge says here how large the small one is.
    float2 k = float2(C.width, C.height) / float2(C.across, C.step);
    float4 sum = 0;
    for (int i = 0; i < 4; i++) {
        uint2 p = min(uint2((float2(px) + 0.25f + 0.5f * float2(i & 1, i >> 1)) * k), uint2(C.width, C.height) - 1);
        sum += 0.25f * film[p.y * C.width + p.x];
    }
    little[px.y * C.across + px.x] = sum;
}

// ---- From light to pixels.

// `how`: 1 for AgX, 2 to leave out what is behind everything, 4 for lines on top, 8 for pixels that are there or not, 16
// if the film says itself how much of each is something, and 32 for ACES. Above those are the numbers of the finish.
struct Developer { uint width, height, across; float gain; uint how, sums, counted; float glow; };   // `glow`: how much light spills from what is brighter than white

#ifdef __METAL_VERSION__
// Light that spills over, as in a lens or an eye. What is brighter than white goes on a small picture, that on one half as large and so on, and then
// each is laid over the next larger one. The first of them is half as large as the film. All lie one after another in `drops`.
struct Spill { uint width, height, from, to, wide, tall, toWide, toTall; float part, all; };   // How large the film is, where the two pictures start and how large they are, and how much there is of each
static float3 dropAt(BUF(half4) drops, uint from, uint wide, uint tall, float2 p) {
    int2 a = int2(floor(p - 0.5f)), last = int2(wide, tall) - 1, u = clamp(a, int2(0), last), v = clamp(a + 1, int2(0), last);
    float2 f = p - 0.5f - float2(a);
    drops += from;
    return mix(mix(float3(drops[u.y * wide + u.x].xyz), float3(drops[u.y * wide + v.x].xyz), f.x), mix(float3(drops[v.y * wide + u.x].xyz), float3(drops[v.y * wide + v.x].xyz), f.x), f.y);
}
static float3 dropsAround(BUF(half4) drops, uint from, uint wide, uint tall, float2 p, float off) {
    float3 sum = 0;
    for (int i = 0; i < 4; i++) sum += 0.25f * dropAt(drops, from, wide, tall, p + off * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1));
    return sum;
}
#endif

static float3 mat(TABLE(m), float3 v) { return float3(m[0] * v.x + m[1] * v.y + m[2] * v.z, m[3] * v.x + m[4] * v.y + m[5] * v.z, m[6] * v.x + m[7] * v.y + m[8] * v.z); }
CONST float TO_2020[9] = { 0.6274, 0.3293, 0.0433, 0.0691, 0.9195, 0.0113, 0.0164, 0.0880, 0.8956 };
CONST float FROM_2020[9] = { 1.6605, -0.5876, -0.0728, -0.1246, 1.1329, -0.0083, -0.0182, -0.1006, 1.1187 };
CONST float INSET[9] = { 0.856627153, 0.0951212405, 0.0482516061, 0.137318973, 0.761241991, 0.101439036, 0.111898213, 0.0767994186, 0.811302368 };
CONST float OUTSET[9] = { 1.12710058, -0.110606643, -0.0164939387, -0.141329763, 1.1578237, -0.0164939387, -0.141329763, -0.110606643, 1.25193641 };

// Troy Sobotka's AgX, in the polynomial form used by Filament and three.js.
static float3 agx(float3 c) {
    float3 x = saturate((log2(max(mat(INSET, mat(TO_2020, c)), 1e-10f)) + 12.47393f) / 16.5f), x2 = x * x, x4 = x2 * x2;
    float3 y = 15.5f * x4 * x2 - 40.14f * x4 * x + 31.96f * x4 - 6.868f * x2 * x + 0.4298f * x2 + 0.1191f * x - 0.00232f;
    return mat(FROM_2020, pow(max(mat(OUTSET, max(y, 0.0f)), 0.0f), 2.2f));
}

// The film look of games and of three.js: Stephen Hill's fit of ACES.
CONST float ACES_IN[9] = { 0.59719, 0.35458, 0.04823, 0.076, 0.90834, 0.01566, 0.0284, 0.13383, 0.83777 };
CONST float ACES_OUT[9] = { 1.60475, -0.53108, -0.07367, -0.10208, 1.10813, -0.00605, -0.00327, -0.07276, 1.07602 };
static float3 aces(float3 c) {
    float3 x = mat(ACES_IN, c * (1 / 0.6f));
    return mat(ACES_OUT, (x * (x + 0.0245786f) - 0.000090537f) / (x * (0.983729f * x + 0.4329510f) + 0.238081f));
}

static void develop(UNIFORM(Developer) D, BUF(float4) film, RWBUF(Bytes) pixels, BUF(uint) counts, BUF(float) cover, BUF(Bytes) lines, float3 spilt, uint2 px) {
    uint i = px.y * D.width + px.x;
    float n = D.sums != 0 ? countAt(counts, D.across, px) : 1, a = 1;
    float3 c = film[i].rgb * D.gain / n;
    if ((D.how & 2) != 0) {
        // The film of a smoothed picture is an average already, but this is still a sum.
        a = (D.how & 16) != 0 ? film[i].w : min(cover[i] / (D.counted != 0 ? countAt(counts, D.across, px) : 1), 1.0f);
        c = a > 0 ? c / a : float3(0);
        if ((D.how & 8) != 0) a = a >= 0.5f ? 1 : 0;
        // It also spills where there is nothing.
        float more = saturate(max3(spilt.x, spilt.y, spilt.z)), all = a + more - a * more;
        if (all > 0) c = (c * a + spilt) / all;
        a = all;
    } else c += spilt;
    if ((D.how & 1) != 0) c = agx(c);
    if ((D.how & 32) != 0) c = aces(c);
    c = encoded(saturate(c));
    if ((D.how & 4) != 0) {
        float4 l = unpackBytes(lines[i]);
        float all = a + l.w - a * l.w;
        c = all > 0 ? (c * a * (1 - l.w) + l.xyz * l.w) / all : float3(0);
        a = all;
    }
    // Contrast, colour and darker corners, in hundredths. 0 leaves things as they are.
    uint3 grade = uint3(D.how >> 8, D.how >> 16, D.how >> 24) & 255u;
    if (grade.x != 0) c = (c - 0.5f) * (grade.x * 0.01f) + 0.5f;
    if (grade.y != 0) c = mix(float3(lum(c)), c, grade.y * 0.01f);
    if (grade.z != 0) c *= 1 - grade.z * 0.01f * smoothstep(0.35f, 0.95f, 1.4f * length((float2(px) + 0.5f - 0.5f * float2(D.width, D.height)) / D.height));
    pixels[i] = packBytes(float4(saturate(c), a));
}

// ---- Entry points. Vulkan starts whole groups, so some of its pixels lie outside of the picture.

#define SCENE SLOT(1, BUF(Node) nodes), SLOT(2, BUF(Tri) tris), SLOT(3, BUF(Normals) normals), SLOT(4, BUF(Instance) inst), \
    SLOT(5, BUF(Material) mats), SLOT(6, BUF(LightTri) lights), SLOT(10, BUF(Paint) paints), SLOT(11, BUF(Sheet) sheets), SLOT(12, BUF(Bytes) texels), \
    SLOT(13, BUF(Layer) layers), SLOT(14, BUF(SkyCell) cells), SLOT(15, BUF(uint2) seen)
#ifdef __METAL_VERSION__
#define ITS_PARTS { nodes, tris, normals, inst, mats, lights, paints, sheets, texels, layers, cells, seen, 0 }
#else
#define ITS_PARTS { nodes, tris, normals, inst, mats, lights, paints, sheets, texels, layers, cells, seen }
#endif

ENTRY(RAYS_WIDE, TALL) integrateMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) slots), SLOT(8, COUNTERS rays),
        SLOT(9, BUF(Unit) units), GROUP(at, group)) {
    Scene s = ITS_PARTS;
    integrateUnit(P, s, slots, rays, units, at.xy, group.x);
}
#ifdef __METAL_VERSION__
// The lists: who goes on, who met layers, and who asks for light.
CONST uint GO = 0u, IN_LAYERS = 1u, ASKING = 2u;
// What `turns` has of each list: groups for whoever takes one path a thread, how many paths, groups for `crowd`, and how many it has taken.
CONST uint TURN = 8u;
// Enough groups to fill the largest of Apple's chips so far.
CONST uint CROWD = 1024u;
// As many threads as fit at once, which trace all rays on the list among them. Those that are done take the next ones, so that nobody waits
// long for a neighbour whose ray goes far. It is `trace` in short steps: up to 8 boxes, and then one leaf or a new instance.
// With `ONE`, there is a single tree with everything, and the normals of its triangles say whose they are.
template <bool ANY, bool ONE> static void crowd(IN(Scene) s, uint root, BUF(uint) list, device uint* turn, BUF(Ray) rays, BUF(Asked) asked, RWBUF(Walk) walks, RWBUF(Met) mets, COUNTERS tally, RWBUF(uint) layered) {
    const uint many = turn[3], ENOUGH = 8;
    uint stack[64];
    int sp = 0;
    float3 wo = 0, wd = 0, o = 0, d = 0, inv = 0;
    uint cur = NONE, inst = NONE, i = NONE, how = 0;
    bool cull = false, sheer = false, more = true;
    Hit hit;
    while (true) {
        bool idle = cur == NONE;
        uint idlers = simd_sum(idle ? 1u : 0u), all = simd_sum(1u);
        if (more ? idlers >= min(ENOUGH, all) : idlers == all) {
            bool deep = false;
            uint was = i;
            if (idle && i != NONE) {
                if (ANY) {
                    if (hit.inst == NONE) walks[i].L = float3(walks[i].L) + float3(asked[i].c);
                    walks[i].stepsToLights += hit.steps;
                } else {
                    if (ONE && hit.inst != NONE) { AT(Normals) whose = s.normals[hit.tri]; hit.inst = whose.n[0]; hit.tri = whose.n[1]; }
                    mets[i] = { hit.t, hit.uv, hit.tri, hit.inst };
                    walks[i].steps += hit.steps;
                    if (LAYERED && hit.inst != NONE) {
                        AT(Material) m = s.mats[s.inst[hit.inst].material];
                        deep = m.layers != 0 && !(hit.t * walks[i].blur * WIDER > m.widest);
                    }
                }
                i = NONE;
            }
            if (!ANY && LAYERED) goOn(tally, IN_LAYERS, layered, deep, was);
            if (!more) break;
            uint k = simd_prefix_exclusive_sum(idle ? 1u : 0u), first = 0;
            if (simd_is_first()) first = atomic_fetch_add_explicit((COUNTERS)turn + 7, idlers, memory_order_relaxed);
            first = simd_broadcast_first(first);
            more = first + idlers < many;
            if (idle && first + k < many) {
                i = list[first + k];
                hit.inst = NONE; hit.steps = 0;
                if (ANY) { wo = asked[i].o; wd = asked[i].d; hit.t = asked[i].far; how = 0; }
                else { wo = rays[i].o; wd = rays[i].d; hit.t = INFINITY; how = rays[i].how; }
                o = wo; d = wd; inv = safeInv(d);
                sp = 0; inst = NONE; cur = root;
            }
        }
        for (uint j = 0; j < 8 && (cur & LEAF) == 0; j++) {
            hit.steps++;
            Node n = s.nodes[cur];
            uint left = asuint(n.lmin.w), right = asuint(n.lmax.w);
            float2 a = slab(n.lmin.xyz, n.lmax.xyz, o, inv, hit.t), b = slab(n.rmin.xyz, n.rmax.xyz, o, inv, hit.t);
            bool l = a.x <= a.y, r = b.x <= b.y;
            if (l && r) {
                bool near = a.x <= b.x;
                stack[sp++] = near ? right : left;
                cur = near ? left : right;
            } else if (l || r) cur = l ? left : right;
            else {
                cur = sp == 0 ? NONE : stack[--sp];
                if (!ONE && cur == EXIT && inst != NONE) {
                    inst = NONE; o = wo; d = wd; inv = safeInv(d);
                    cur = sp == 0 ? NONE : stack[--sp];
                }
            }
        }
        if (cur == NONE || (cur & LEAF) == 0) continue;
        hit.steps++;
        if (!ONE && inst == NONE) {
            uint k = cur & 0x0fffffffu;
            AT(Instance) it = s.inst[k];
            cull = (it.flags & LAMP) != 0; sheer = RICH && (it.flags & SHEER) != 0;
            if (cull && (how & LAMPS) == 0) { cur = sp == 0 ? NONE : stack[--sp]; continue; }
            inst = k;
            o = xform(it.toObject, wo); d = xformDir(it.toObject, wd); inv = safeInv(d);
            stack[sp++] = EXIT;
            cur = it.root;
            continue;
        }
        bool stop = false;
        uint first = cur & 0x0fffffffu, last = first + ((cur >> 28) & 7u);
        for (uint k = first; k <= last && !stop; k++) {
            AT(Tri) t = s.tris[k];
            float3 e1 = t.e1, e2 = t.e2, p = cross(d, e2);
            float f = 1.0f / dot(e1, p);
            float3 q = o - float3(t.v0);
            float u = dot(q, p) * f;
            float3 r = cross(q, e1);
            float v = dot(d, r) * f, dist = dot(e2, r) * f;
            if (u >= 0 && v >= 0 && u + v <= 1 && dist > 0 && dist < hit.t && !(cull && f < 0)) {
                if (ONE) {
                    AT(Normals) whose = s.normals[k];
                    if ((whose.n[2] & LAMP) != 0 && (f < 0 || (how & LAMPS) == 0)) continue;
                    if (RICH && (whose.n[2] & SHEER) != 0 && passes(s, s.inst[whose.n[0]], whose.n[1], float2(u, v), dist, how)) continue;
                } else if (RICH && sheer && passes(s, s.inst[inst], k, float2(u, v), dist, how)) continue;
                hit.t = dist; hit.uv = float2(u, v); hit.tri = k; hit.inst = ONE ? 0u : inst;
                stop = ANY;
            }
        }
        if (stop) { cur = NONE; continue; }
        cur = ONE && sp == 0 ? NONE : stack[--sp];
        if (!ONE && cur == EXIT) {
            inst = NONE; o = wo; d = wd; inv = safeInv(d);
            cur = sp == 0 ? NONE : stack[--sp];
        }
    }
}
// Paths set off, and then for every bounce: `seek`, `stride`, and `block` beside the next `seek`. In between, `tally` turns how many are
// on each of the two lists of paths and the list of questions into groups for the GPU. `turns` has that in fours, with the number itself last.
kernel void setOffMain(SLOT(0, UNIFORM(Params) P), SLOT(7, RWBUF(Ray) rays), SLOT(8, RWBUF(Walk) walks), SLOT(9, BUF(Unit) units), SLOT(16, COUNTERS tally), SLOT(17, RWBUF(uint) list),
        uint at [[thread_position_in_grid]]) {
    Unit unit = units[at / 64];
    for (uint m = 0; m < unit.count; m++) {
        uint i = unit.room + at % 64 * unit.count + m, home = at << 4 | m;
        // Those beside the picture go along, and nobody looks at them in the end.
        uint2 px = pixelOf(P, unit, home);
        Rng rng;
        rng.index = unit.first + m; rng.seed = hash((px.y * P.width + px.x) ^ hash(P.seed)); rng.dim = 0;
        float2 j = rng.next2(), lens = 0;
        if (P.lensRadius > 0) lens = rng.next2();
        float3 o, d;
        cameraRay(P, float2(px) + (P.tent != 0 ? float2(tent(j.x), tent(j.y)) + 0.5f : j), lens, o, d);
        rays[i] = { o, INFINITY, d, 0 };
        walks[i] = { float3(1), float3(0), float3(1), float3(0), 0, pixelSpread(P), 0, 0, 0, rng.dim, P.guides == 0 ? SHOWN : 0u, 0, 0, 0, home };
        list[i] = i;
    }
    count(tally, 0, unit.count);
}
kernel void tallyMain(SLOT(0, constant uint2& which), SLOT(1, COUNTERS tally), SLOT(2, RWBUF(uint) turns), uint k [[thread_position_in_grid]]) {
    uint i = which.x + k * which.y, n = readOf(tally, i);
    device uint* t = turns + i * TURN;
    t[0] = (n + 63) / 64; t[1] = 1; t[2] = 1; t[3] = n;
    t[4] = min(t[0], CROWD); t[5] = 1; t[6] = 1; t[7] = 0;
    put(tally, i, 0);
}
#define SEEKS(name, ONE) kernel void name(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, BUF(Ray) rays), SLOT(8, RWBUF(Walk) walks), SLOT(9, RWBUF(Met) mets), SLOT(16, COUNTERS tally), SLOT(17, BUF(uint) go), \
        SLOT(18, RWBUF(uint) layered), SLOT(24, RWBUF(uint) turns), uint at [[thread_position_in_grid]]) { \
    Scene s = ITS_PARTS; \
    crowd<false, ONE>(s, P.root, go, turns + GO * TURN, rays, 0, walks, mets, tally, layered); \
}
SEEKS(seekMain, false)
SEEKS(seekOneMain, true)
// Paints layers. It needs so much room that nothing else should share it.
kernel void coatMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, BUF(Ray) rays), SLOT(8, RWBUF(Walk) walks), SLOT(9, BUF(Met) mets), SLOT(18, BUF(uint) layered), SLOT(23, RWBUF(Coat) coats), SLOT(24, BUF(uint) turns),
        uint at [[thread_position_in_grid]]) {
    if (at >= turns[IN_LAYERS * TURN + 3]) return;
    uint i = layered[at], bounce = walks[i].state & BOUNCE;
    Scene s = ITS_PARTS;
    Hit h = { mets[i].t, mets[i].uv, mets[i].tri, mets[i].inst, 0 };
    AT(Instance) it = inst[h.inst];
    Surface r;
    r.p = xform(it.toWorld, float3(tris[h.tri].v0) + float3(tris[h.tri].e1) * h.uv.x + float3(tris[h.tri].e2) * h.uv.y);
    r.ns = normalOf(s, h, r.ng);
    float spread = bounce == 0 && P.flat != 0 ? firstSpread(P, h.t) : walks[i].spread;
    soften(s, h, -float3(rays[i].d), h.t * spread, r);
    AT(Material) m = mats[it.material];
    Look look = { m.color, m.emission, m.roughness, m.metallic, m.transmission, m.ior, false, 0u };
    r.m = look;
    if (RICH && (it.flags & PAINTED) != 0) r = uncoated(s, h, -float3(rays[i].d), 0, 0, h.t * spread);
    coat(s, h, it, m, spread, walks[i].blur, r);
    coats[i] = { r.m.color, r.m.emission, r.ns, r.m.roughness, r.m.metallic, r.m.transmission };
    walks[i].state |= COATED;
}
kernel void strideMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(Ray) rays), SLOT(8, RWBUF(Walk) walks), SLOT(9, BUF(Met) mets), SLOT(16, COUNTERS tally), SLOT(17, BUF(uint) go), SLOT(19, RWBUF(uint) next),
        SLOT(20, RWBUF(Asked) asked), SLOT(21, RWBUF(uint) questions), SLOT(22, BUF(Unit) units), SLOT(23, BUF(Coat) coats), SLOT(24, BUF(uint) turns), uint at [[thread_position_in_grid]]) {
    bool on = at < turns[GO * TURN + 3], asks = false;
    uint i = 0;
    if (on) {
        i = go[at];
        Scene s = ITS_PARTS;
        Ray ray = rays[i];
        Walk w = walks[i];
        Unit unit = units[w.home >> 10];
        Asked ask;
        Met met = mets[i];
        on = stride<false>(P, s, pixelOf(P, unit, w.home), unit.first + (w.home & 15), ray, met, coats[i], w, ask, asks);
        w.traced += asks ? 2 : 1;
        if (asks) asked[i] = ask;
        if (on) rays[i] = ray;
        walks[i] = w;
    }
    goOn(tally, GO, next, on, i);
    goOn(tally, ASKING, questions, asks, i);
}
#define BLOCKS(name, ONE) kernel void name(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(8, RWBUF(Walk) walks), SLOT(20, BUF(Asked) asked), SLOT(21, BUF(uint) questions), SLOT(24, RWBUF(uint) turns), uint at [[thread_position_in_grid]]) { \
    Scene s = ITS_PARTS; \
    crowd<true, ONE>(s, P.root, questions, turns + ASKING * TURN, 0, asked, walks, 0, 0, 0); \
}
BLOCKS(blockMain, false)
BLOCKS(blockOneMain, true)
// All that is left of the paths that are still on their way after a few bounces. They are so few that starting all kernels for each of
// their bounces would take longer than this one, which is slow because it does everything.
kernel void restMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, BUF(Ray) rays), SLOT(8, RWBUF(Walk) walks), SLOT(17, BUF(uint) go), SLOT(22, BUF(Unit) units), SLOT(23, BUF(Coat) coats), SLOT(24, RWBUF(uint) turns),
        uint at [[thread_position_in_grid]]) {
    Scene s = ITS_PARTS;
    device uint* turn = turns + GO * TURN;
    uint i = NONE;
    Ray ray;
    Walk w;
    while (true) {
        if (i == NONE) {
            uint k = atomic_fetch_add_explicit((COUNTERS)turn + 7, 1, memory_order_relaxed);
            if (k >= turn[3]) return;
            i = go[k];
            ray = rays[i]; w = walks[i];
        }
        Hit h;
        trace<false>(s, P.root, ray.o, ray.d, INFINITY, ray.how, h);
        w.steps += h.steps; w.traced++;
        Met met = { h.t, h.uv, h.tri, h.inst };
        Asked ask;
        bool asks;
        Unit unit = units[w.home >> 10];
        bool on = stride<true>(P, s, pixelOf(P, unit, w.home), unit.first + (w.home & 15), ray, met, coats[0], w, ask, asks);
        if (asks) {
            w.traced++;
            if (!trace<true>(s, P.root, ask.o, ask.d, ask.far, 0u, h)) w.L = float3(w.L) + float3(ask.c);
            w.steps += h.steps;
        }
        if (!on) { walks[i] = w; i = NONE; }
    }
}
kernel void harvestMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(Walk) walks), SLOT(2, RWBUF(float4) slots), SLOT(3, COUNTERS rays), SLOT(4, BUF(Unit) units), uint at [[thread_position_in_grid]]) {
    harvest(P, walks, slots, rays, units[at / 64], at / 64, at % 64);
}
#endif
ENTRY(RAYS_WIDE, TALL) gatherMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(float4) slots), SLOT(2, BUF(Unit) units), SLOT(3, RWBUF(float4) film),
        SLOT(4, RWBUF(float4) guideA), SLOT(5, RWBUF(float4) guideB), SLOT(6, RWBUF(float) cover), GROUP(at, group)) {
    gather(P, slots, units, film, guideA, guideB, cover, at.xy, group.x, P.batch);
}
ENTRY(RAYS_WIDE, TALL) firstHitMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(First) found), PIXEL(px)) {
    if (px.x >= P.width || px.y + P.batch >= P.height) return;
    Scene s = ITS_PARTS;
    firstHit(P, s, found, px.xy, P.batch);
}
ENTRY(RAYS_WIDE, TALL) accountMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(Glint) shares), SLOT(8, BUF(Pick) picks), PIXEL(px)) {
    uint at = px.y * ACCOUNT_WIDE + px.x;
    if (px.x >= ACCOUNT_WIDE || at >= P.batch) return;
    Scene s = ITS_PARTS;
    account(P, s, picks, shares, at);
}
ENTRY(RAYS_WIDE, TALL) drawMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(Dab) dabs), SLOT(8, BUF(Drawing) how), PIXEL(px)) {
    if (px.x >= how[0].width * how[0].side || px.y >= how[0].traced * how[0].side) return;
    // `lightMain` has done all but what may be see-through, and with lines in the colour of things what is behind everything.
    if (P.guides != 0 && how[0].side == 1) {
        uint2 v = seen[(px.y + how[0].first) * P.width + px.x];
        if (v.x == NONE ? P.guides == 1 : (inst[v.x].flags & SHEER) == 0) return;
    }
    Scene s = ITS_PARTS;
    draw(P, s, how[0], dabs, px.xy);
}
ENTRY(BLUR_WIDE, TALL) voteMain(SLOT(0, UNIFORM(Drawing) D), SLOT(1, BUF(Dab) dabs), SLOT(2, RWBUF(Dab) few), PIXEL(px)) {
    if (px.x >= D.width || px.y >= D.traced) return;
    vote(D, dabs, few, px.xy);
}
ENTRY(BLUR_WIDE, TALL) edgesMain(SLOT(0, UNIFORM(Drawing) D), SLOT(1, BUF(Dab) dabs), SLOT(2, RWBUF(uint) bits), SLOT(3, COUNTERS masks), PIXEL(px)) {
    if (px.x >= D.width || px.y >= D.traced) return;
    edges(D, dabs, bits, masks, px.xy);
}
ENTRY(BLUR_WIDE, TALL) inkMain(SLOT(0, UNIFORM(Drawing) D), SLOT(1, BUF(Dab) dabs), SLOT(2, BUF(uint) bits), SLOT(3, RWBUF(float4) film), SLOT(4, RWBUF(float) cover),
        SLOT(5, RWBUF(Bytes) lines), SLOT(6, BUF(uint) masks), PIXEL(px)) {
    if (px.x >= D.width || px.y >= D.rows) return;
    ink(D, dabs, bits, masks, film, cover, lines, px.xy);
}
ENTRY(RAYS_WIDE, TALL) sharpenMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, BUF(uint4) shape), SLOT(9, BUF(uint4) light),
        SLOT(16, RWBUF(uint4) spots), SLOT(17, RWBUF(uint) sunny), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    Scene s = ITS_PARTS;
    sharpen(P, s, film, shape, light, spots, sunny, px.xy);
}
ENTRY(RAYS_WIDE, TALL) glimpseMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, BUF(uint4) spots), SLOT(9, RWBUF(uint) sunny), PIXEL(px)) {
    if (2 * px.x >= P.width || 2 * px.y >= P.height) return;
    Scene s = ITS_PARTS;
    glimpse(P, s, film, spots, sunny, 2 * px.xy);
}
ENTRY(BLUR_WIDE, TALL) guessMain(SLOT(0, UNIFORM(Params) P), SLOT(1, RWBUF(float4) film), SLOT(2, BUF(uint4) spots), SLOT(3, RWBUF(uint) sunny), SLOT(4, COUNTERS list), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    guess(P, film, spots, sunny, list, px.xy);
}
ENTRY(BLUR_WIDE, TALL) cornersMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint4) spots), SLOT(2, RWBUF(uint) sunny), SLOT(3, COUNTERS list), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    corners(P, spots, sunny, list, px.xy);
}
#define LISTED (group.x * RAYS_WIDE * TALL + at.y * RAYS_WIDE + at.x)
ENTRY(RAYS_WIDE, TALL) chooseMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, RWBUF(float4) guideA), SLOT(9, RWBUF(float4) guideB),
        SLOT(16, BUF(uint4) before), SLOT(17, BUF(Params) was), SLOT(18, BUF(float4) moved), SLOT(19, COUNTERS list), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    Scene s = ITS_PARTS;
    chooseWhere(P, s, film, guideA, guideB, before, was, moved, list, px.xy);
}
ENTRY(RAYS_WIDE, TALL) quickMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(uint4) later), SLOT(8, RWBUF(float4) guideA), SLOT(9, RWBUF(float4) guideB),
        SLOT(16, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    Scene s = ITS_PARTS;
    uint i = list[LIST + LISTED];
    Sums a;
    Later l;
    l.asks[0].dist = 0; l.asks[1].dist = 0; l.direct = false; l.lean = 0; l.again = false; l.sheltered = false;
    integrate<true>(P, s, uint2(i % P.width, i / P.width), 0, 1, a, l);
    guideA[i] = a.guideA; guideB[i] = a.guideB;
    keep(l, later, LATER * LISTED);
}
ENTRY(RAYS_WIDE, TALL) meetMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(uint4) later), SLOT(8, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    Scene s = ITS_PARTS;
    meet(P, s, later, LATER * LISTED);
}
ENTRY(RAYS_WIDE, TALL) answerMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(uint4) later), SLOT(8, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    Scene s = ITS_PARTS;
    answer(P, s, later, LATER * LISTED);
}
ENTRY(RAYS_WIDE, TALL) glowMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(uint4) later), SLOT(8, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    Scene s = ITS_PARTS;
    glow(P, s, later, LATER * LISTED);
}
ENTRY(RAYS_WIDE, TALL) onwardMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(uint4) later), SLOT(8, RWBUF(float4) guideA), SLOT(9, RWBUF(float4) guideB),
        SLOT(16, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3] || (later[LATER * LISTED + 8].w & GOING) == 0) return;
    Scene s = ITS_PARTS;
    uint i = list[LIST + LISTED];
    Sums a;
    Later l = kept(later, LATER * LISTED);
    bool guided = l.guided;
    integrate<true>(P, s, uint2(i % P.width, i / P.width), 0, 1, a, l);
    if (!guided) { guideA[i] = a.guideA; guideB[i] = a.guideB; }
    keep(l, later, LATER * LISTED);
}
ENTRY(RAYS_WIDE, TALL) reachMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, BUF(uint4) later), SLOT(9, BUF(uint4) same), SLOT(16, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    Scene s = ITS_PARTS;
    film[list[LIST + LISTED]] = reached(P, s, later, LATER * LISTED);
}
ENTRY(RAYS_WIDE, TALL) peekMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, BUF(uint4) spots), SLOT(9, RWBUF(uint) sunny), SLOT(16, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    Scene s = ITS_PARTS;
    uint i = list[LIST + LISTED];
    glimpse(P, s, film, spots, sunny, uint2(i % P.width, i / P.width));
}
ENTRY(RAYS_WIDE, TALL) trimMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, BUF(float4) film), SLOT(8, BUF(uint4) spots), SLOT(9, RWBUF(uint) sunny),
        SLOT(16, COUNTERS list), SLOT(17, RWBUF(uint2) trimmed), GROUP(at, group)) {
    if (LISTED >= readOf(list, 3)) return;
    Scene s = ITS_PARTS;
    trim(P, s, film, spots, sunny, list, trimmed, LISTED);
}
ENTRY(RAYS_WIDE, TALL) mendMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, BUF(uint4) shape), SLOT(8, BUF(uint4) light), SLOT(9, BUF(uint4) spots),
        SLOT(16, RWBUF(uint) sunny), SLOT(17, BUF(uint) list), SLOT(18, RWBUF(uint2) trimmed), GROUP(at, group)) {
    uint from = thirdList(P);
    if (LISTED >= list[from + 3]) return;
    Scene s = ITS_PARTS;
    mend(P, s, shape, light, spots, sunny, list, trimmed, list[from + LIST + LISTED]);
}
ENTRY(RAYS_WIDE, TALL) pasteMain(SLOT(0, UNIFORM(Params) P), SLOT(1, RWBUF(float4) film), SLOT(2, BUF(uint) list), SLOT(3, BUF(uint2) trimmed), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    uint2 v = trimmed[LISTED];
    film[list[LIST + LISTED]] = float4(unpackHalves(v.x), unpackHalves(v.y));
}
ENTRY(RAYS_WIDE, TALL) shadeMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, BUF(uint4) spots), SLOT(8, RWBUF(uint) sunny), SLOT(9, BUF(uint) list), GROUP(at, group)) {
    uint from = secondList(P);
    if (LISTED >= list[from + 3]) return;
    Scene s = ITS_PARTS;
    shade(P, s, spots, sunny, list[from + LIST + LISTED]);
}
#ifdef __METAL_VERSION__
#define SMALLER_PARTS { nodes, tris, normals, inst, mats, lights, paints, sheets, texels, layers, cells, seen, pictures }
ENTRY(RAYS_WIDE, TALL) groundMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(uint2) shape), SLOT(8, BUF(Bulb) bulbs), SLOT(9, RWBUF(uint2) lamps), depth2d_array<float> shades [[texture(0)]],
        texture2d<float> sharp [[texture(1)]], texture2d_array<float> dull [[texture(2)]], PIXEL(px)) {
    Around around = { sharp, dull };
    if (px.x >= (P.width + 1) / 2 || px.y >= (P.height + 1) / 2) return;
    Scene s = ITS_PARTS;
    ground(P, s, bulbs, around, shades, shape, lamps, px.xy);
}
ENTRY(BLUR_WIDE, TALL) agreeMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint2) lamps), SLOT(2, RWBUF(uint) known), PIXEL(px)) {
    if (px.x >= (P.width + 1) / 2 || px.y >= (P.height + 1) / 2) return;
    known[px.y * ((P.width + 1) / 2) + px.x] = agreed(P, lamps, px.xy);
}
ENTRY(RAYS_WIDE, TALL) lightMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, BUF(Bulb) bulbs),
        SLOT(16, BUF(uint4) about), SLOT(18, PICTURES pictures), SLOT(19, RWBUF(uint4) spots), SLOT(20, COUNTERS list), SLOT(22, RWBUF(Dab) dabs), SLOT(21, RWBUF(Left) left),
        depth2d_array<float> shades [[texture(0)]], texture2d<float> sharp [[texture(1)]], texture2d_array<float> dull [[texture(2)]], PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    Scene s = SMALLER_PARTS;
    Around around = { sharp, dull };
    Lit r = litAt<false, true>(P, s, bulbs, around, about, shades, px.xy, 0);
    uint i = px.y * P.width + px.x;
    r.left.c = r.c; r.left.far = r.far;
    left[i] = r.left;
    // For lines, the same as `draw` would find.
    if (P.guides != 0) {
        Dab b = { NONE, 0u, INFINITY, 0u };
        if (r.who != NONE) {
            b.id = ((inst[r.who].flags & UNLINED) != 0 ? QUIET : 0u) | (inst[r.who].object % 0x7fffu) << 16 | (inst[r.who].seat & 0xffffu);
            b.n = r.round; b.z = r.far;
            // Lines that take the colour of what they are on: 2 in `guides`. It is the one the light has, so nothing is looked up twice.
            if (P.guides > 1) b.c = packRoot(r.tone) | 3u << 30;
        }
        dabs[i] = b;
    }
    uint2 what = seen[i];
    bool edge = false;
    if (!allSame(what)) for (uint k = 1; k < P.drawn; k++) { uint2 v = seen[k * P.width * P.height + i]; edge = edge || v.x != what.x || v.y != what.y; }
    if (P.drawn < PLACES) {
        // Nothing says where edges are, so `glassMain` does it all.
        enlist(list, secondList(P), i);
        spots[i] = uint4(r.who, r.n, asuint(r.far), PLACES);
        return;
    }
    bool rays = r.glass || r.mirror;
    // Only of pixels on a list. Writing something for each of the others as well takes half a millisecond.
    if (rays || edge) spots[i] = uint4(r.who, r.n, asuint(r.far), rays ? SEEN_THROUGH : 0u);
    if (rays) {
        enlist(list, secondList(P), i);
        // A pane that mirrors as well needs a second ray.
        uint more = r.glass && r.mirror ? spare(P, list, i) : NONE;
        if (more != NONE) { r.left.part = -r.sharp; r.left.told = i; left[more] = r.left; }
    }
    if (edge) enlist(list, 0, i);
}
ENTRY(BLUR_WIDE, TALL) lampsMain(SLOT(0, UNIFORM(Params) P), SLOT(7, RWBUF(float4) film), SLOT(8, BUF(Bulb) bulbs), SLOT(21, BUF(Left) left),
        depth2d_array<float> shades [[texture(0)]], PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    uint i = px.y * P.width + px.x;
    Left l = left[i];
    float3 sum = l.c;
    if ((l.alpha & NOTHING) == 0) {
        float3 o, d;
        sight(P, float2(px.xy) + PLACE[0], o, d);
        float3 c = shoneLamps(P, bulbs, shades, l, o + d * (l.far / dot(d, float3(P.camFwd))), d);
        if (all(isfinite(c))) sum += c;
    }
    film[i] = float4(inFog(P, float2(px.xy) + PLACE[0], l.far, sum), l.far > 0 || P.clear == 0 ? 1.0f : 0.0f);
}
ENTRY(RAYS_WIDE, TALL) glassMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), SLOT(8, BUF(Bulb) bulbs),
        SLOT(16, BUF(uint4) about), SLOT(18, PICTURES pictures), SLOT(19, BUF(uint4) spots), SLOT(20, BUF(uint) list),
        depth2d_array<float> shades [[texture(0)]], texture2d<float> sharp [[texture(1)]], texture2d_array<float> dull [[texture(2)]], GROUP(at, group)) {
    uint from = secondList(P);
    if (LISTED >= list[from + 3]) return;
    Scene s = SMALLER_PARTS;
    Around around = { sharp, dull };
    uint i = list[from + LIST + LISTED];
    float4 sum = 0;
    float cover = 0;
    uint places = spots[i].w;
    for (uint k = 0; k < places; k++) {
        Lit r = litAt<true, false>(P, s, bulbs, around, about, shades, uint2(i % P.width, i / P.width), k);
        sum += heavy(P, inFog(P, float2(i % P.width, i / P.width) + PLACE[k], r.far, r.c));
        cover += r.far > 0 || P.clear == 0 ? 1.0f : 0.0f;
    }
    film[i] = float4(sum.xyz / sum.w, cover / places);
}
// Edges, in three steps, so that all who work have work: which places of a pixel need light of their own, those, and the mix. The list of them
// and what they get come after the other two lists.
static uint mostRims(UNIFORM(Params) P) { return P.width * P.height / 2; }
ENTRY(RAYS_WIDE, TALL) splitMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(19, RWBUF(uint4) spots), SLOT(20, COUNTERS list), GROUP(at, group)) {
    if (LISTED >= readOf(list, 3)) return;
    uint i = readOf(list, LIST + LISTED), n = 0, how = 0, from = afterLists(P), ks[3] = { 0, 0, 0 };
    uint2 px = uint2(i % P.width, i / P.width), at1 = NONE, at2 = NONE;
    uint4 spot = spots[i];
    float far = asfloat(spot.z);
    float3 bare = unpackNormal(spot.y);
    uint m1 = 0, m2 = 0;
    for (uint k = 1; k < PLACES; k++) {
        uint2 v = P.drawn < PLACES ? uint2(NONE, k) : seen[k * P.width * P.height + i];
        uint mine = 0;
        if (P.drawn == PLACES && v.x == spot.x) {
            // The next triangle of the same thing, if it goes on there.
            if (v.x == NONE) mine = 1;
            else {
                float3 o, d;
                sight(P, float2(px) + PLACE[k], o, d);
                AT(Instance) it = inst[v.x];
                AT(Tri) t = tris[v.y];
                float3 g = cross(xformDir(it.toWorld, t.e1), xformDir(it.toWorld, t.e2)), p = xform(it.toWorld, t.v0) - o;
                float away = dot(g, p) / dot(g, d) * dot(d, float3(P.camFwd));
                if (abs(dot(normalize(g), bare)) > 0.9f && abs(away / far - 1) < 0.02f) mine = 1;
            }
        }
        // One look at a triangle does for all places that show it.
        uint is = mine != 0 ? 0 : k > 1 && all(v == at1) && m1 != 0 ? m1 : k > 2 && all(v == at2) && m2 != 0 ? m2 : ++n;
        if (mine == 0 && is == n) { if (n == 1) ks[0] = k; else if (n == 2) ks[1] = k; else ks[2] = k; }
        if (k == 1) { at1 = v; m1 = is; } else if (k == 2) { at2 = v; m2 = is; }
        how |= is << (2 * k - 2);
    }
    uint first = 0;
    if (n > 0) {
        first = atomic_fetch_add_explicit(&list[from + 3], n, memory_order_relaxed);
        bool fits = first + n <= mostRims(P);
        for (uint j = 0; j < n && first + j < mostRims(P); j++) {
            if ((first + j) % (RAYS_WIDE * TALL) == 0) take(list, from);
            put(list, from + LIST + first + j, fits ? i | (j == 0 ? ks[0] : j == 1 ? ks[1] : ks[2]) << 30 : NONE);
        }
        if (!fits) how = first = 0;
    }
    spots[i].w = (spot.w & 1u << 31) | first << 6 | how;
}
// By itself, or Apple's compiler dies of it in scenes that have both textures and layers.
__attribute__((noinline)) static Lit litRim(UNIFORM(Params) P, IN(Scene) s, BUF(Bulb) bulbs, IN(Around) around, BUF(uint4) about, depth2d_array<float> shades, uint2 px, uint place) {
    return litAt<false, false>(P, s, bulbs, around, about, shades, px, place);
}
ENTRY(RAYS_WIDE, TALL) rimMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(8, BUF(Bulb) bulbs),
        SLOT(16, BUF(uint4) about), SLOT(18, PICTURES pictures), SLOT(20, COUNTERS list), SLOT(21, RWBUF(Left) left),
        depth2d_array<float> shades [[texture(0)]], texture2d<float> sharp [[texture(1)]], texture2d_array<float> dull [[texture(2)]], GROUP(at, group)) {
    uint from = afterLists(P), j = LISTED;
    if (j >= min(readOf(list, from + 3), mostRims(P))) return;
    uint v = readOf(list, from + LIST + j), i = v & 0x3fffffffu;
    if (v == NONE) return;
    Scene s = SMALLER_PARTS;
    Around around = { sharp, dull };
    Lit r = litRim(P, s, bulbs, around, about, shades, uint2(i % P.width, i / P.width), v >> 30);
    // Below 0 is where nothing is.
    float3 c = min(inFog(P, float2(i % P.width, i / P.width) + PLACE[v >> 30], r.far, r.c), 6e4f);
    uint to = from + LIST + mostRims(P) + 2 * j;
    put(list, to, packHalves(c.xy)); put(list, to + 1, packHalves(float2(c.z, r.far <= 0 && P.clear != 0 ? -1 : 1)));
    uint more = r.glass || r.mirror ? spare(P, list, 1u << 31 | j) : NONE;
    if (more != NONE) { r.left.told = v; r.left.far = r.far; left[more] = r.left; }
}
ENTRY(RAYS_WIDE, TALL) joinMain(SLOT(0, UNIFORM(Params) P), SLOT(7, RWBUF(float4) film), SLOT(19, BUF(uint4) spots), SLOT(20, BUF(uint) list), GROUP(at, group)) {
    if (LISTED >= list[3]) return;
    uint i = list[LIST + LISTED], how = spots[i].w, from = afterLists(P) + LIST + mostRims(P) + 2 * (how >> 6 & 0x1ffffffu);
    float4 mine = film[i], first = heavy(P, mine.xyz), sum = first;
    float cover = mine.w;
    for (uint k = 1; k < PLACES; k++) {
        uint is = how >> (2 * k - 2) & 3u;
        if (is == 0) { sum += first; cover += mine.w; continue; }
        uint to = from + 2 * (is - 1);
        float4 c = float4(unpackHalves(list[to]), unpackHalves(list[to + 1]));
        sum += heavy(P, c.xyz);
        cover += c.w > 0 ? 1.0f : 0.0f;
    }
    film[i] = float4(sum.xyz / sum.w, cover / PLACES);
}
#define PIERCES(name, COATED) \
ENTRY(RAYS_WIDE, TALL) name(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(18, PICTURES pictures), SLOT(19, BUF(uint4) spots), SLOT(20, BUF(uint) list), SLOT(21, RWBUF(Left) left), \
        texture2d<float> sharp [[texture(1)]], texture2d_array<float> dull [[texture(2)]], GROUP(at, group)) { \
    uint i = rayOf(P, list, LISTED); \
    if (i == NONE) return; \
    Scene s = SMALLER_PARTS; \
    Around around = { sharp, dull }; \
    if (P.batch == 0) pierce<COATED>(P, s, around, left, i, i, asfloat(spots[i].z)); \
    else pierce<COATED>(P, s, around, left, i, left[i].told, left[i].far); \
}
PIERCES(pierceMain, false)
PIERCES(pierceCoatedMain, true)
ENTRY(RAYS_WIDE, TALL) doubtMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(18, PICTURES pictures), SLOT(19, RWBUF(uint4) spots), SLOT(20, COUNTERS list), SLOT(21, RWBUF(Left) left), GROUP(at, group)) {
    if (LISTED >= readOf(list, secondList(P) + 3)) return;
    Scene s = SMALLER_PARTS;
    uint i = readOf(list, secondList(P) + LIST + LISTED);
    if (doubtful(P, spots, left, i)) askMore(P, s, spots, list, left, i);
}
ENTRY(RAYS_WIDE, TALL) behindMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(8, BUF(Bulb) bulbs), SLOT(18, PICTURES pictures), SLOT(20, BUF(uint) list), SLOT(21, RWBUF(Left) left),
        depth2d_array<float> shades [[texture(0)]], texture2d<float> sharp [[texture(1)]], texture2d_array<float> dull [[texture(2)]], GROUP(at, group)) {
    uint i = rayOf(P, list, LISTED);
    if (i == NONE) return;
    Scene s = SMALLER_PARTS;
    Around around = { sharp, dull };
    float3 c = behind(P, s, bulbs, around, shades, *(device Found*)(left + i));
    if (!all(isfinite(c))) c = 0;
    left[i].side = asuint(c.x); left[i].bare = asuint(c.y); left[i].under = asuint(c.z);
}
ENTRY(RAYS_WIDE, TALL) meltMain(SLOT(0, UNIFORM(Params) P), SLOT(7, RWBUF(float4) film), SLOT(19, BUF(uint4) spots), SLOT(20, RWBUF(uint) list), SLOT(21, RWBUF(Left) left), GROUP(at, group)) {
    uint i = rayOf(P, list, LISTED);
    if (i == NONE) return;
    float3 c = answerOf(left[i]);
    if (P.batch == 0) {
        uint w = spots[i].w, more = (w & 63u) != 0 ? 0u : w >> 6 & 0x1ffffffu;
        if (more == 0) { film[i].xyz += c; return; }
        float3 own = film[i].xyz;
        float4 sum = heavy(P, own + c);
        for (uint k = 0; k < DOUBTS; k++) {
            AT(Left) l = left[P.width * P.height + mostSpares(P) + more - 1 + k];
            sum += heavy(P, own + answerOf(l));
        }
        film[i].xyz = sum.xyz / sum.w;
        return;
    }
    uint whom = list[sparesAt(P) + LIST + LISTED];
    if ((whom >> 31) == 0) { film[whom].xyz += c; return; }
    uint to = afterLists(P) + LIST + mostRims(P) + 2 * (whom & 0x7fffffffu);
    float2 zw = unpackHalves(list[to + 1]);
    list[to] = packHalves(min(unpackHalves(list[to]) + c.xy, 6e4f)); list[to + 1] = packHalves(float2(min(zw.x + c.z, 6e4f), zw.y));
}
// ---- What a lens leaves out of focus, in pictures without rays. All of it is counted in pixels of half the size, by how wide a point
// gets there: below 0 in front of what is in focus and above 0 behind it, so that of two places the lower one is also the nearer one.
CONST float WIDEST = 96.0f;
CONST uint LENS_TILE = 8u, LENS_LOOKS = 48u;
static uint2 halfOf(UNIFORM(Params) P) { return (uint2(P.width, P.height) + 1) / 2; }
static uint2 lensTiles(UNIFORM(Params) P) { return (halfOf(P) + LENS_TILE - 1) / LENS_TILE; }
static float wideAt(UNIFORM(Params) P, float far) {
    float away = far > 0 ? 1 / far : 0.0f;
    return clamp(P.lensRadius * (1 / P.focus - away) * P.width / (4 * length(float3(P.camRight))), -WIDEST, WIDEST);
}
ENTRY(BLUR_WIDE, TALL) lensFarMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(Left) left), SLOT(2, RWBUF(float) wide), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    uint i = px.y * P.width + px.x;
    wide[i] = wideAt(P, left[i].far);
}
ENTRY(BLUR_WIDE, TALL) lensSmallMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(float4) film), SLOT(2, BUF(float) wide), SLOT(3, RWBUF(half4) little), SLOT(4, RWBUF(float) spread), PIXEL(px)) {
    uint2 size = halfOf(P);
    if (px.x >= size.x || px.y >= size.y) return;
    uint at[4];
    float near = WIDEST;
    for (uint k = 0; k < 4; k++) {
        uint2 q = min(px.xy * 2 + uint2(k & 1, k >> 1), uint2(P.width, P.height) - 1);
        at[k] = q.y * P.width + q.x;
        near = min(near, wide[at[k]]);
    }
    // Only what is as far away as the nearest of them, or the colours of an edge would run into both sides.
    float4 sum = 0;
    float all = 0;
    for (uint k = 0; k < 4; k++) { float w = saturate(1.5f - (wide[at[k]] - near)); sum += film[at[k]] * w; all += w; }
    uint i = px.y * size.x + px.x;
    little[i] = half4(min(sum / all, 6e4f));
    spread[i] = near;
}
// How far things in front reach into each tile, first by those that are in it and then by all around.
ENTRY(BLUR_WIDE, TALL) lensTileMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(float) spread), SLOT(2, RWBUF(float) tiles), PIXEL(px)) {
    uint2 size = halfOf(P), many = lensTiles(P);
    if (px.x >= many.x || px.y >= many.y) return;
    float most = 0;
    for (uint y = 0; y < LENS_TILE; y++) for (uint x = 0; x < LENS_TILE; x++) {
        uint2 q = min(px.xy * LENS_TILE + uint2(x, y), size - 1);
        most = max(most, -spread[q.y * size.x + q.x]);
    }
    tiles[px.y * many.x + px.x] = most;
}
ENTRY(BLUR_WIDE, TALL) lensReachMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(float) tiles), SLOT(2, RWBUF(float) reach), PIXEL(px)) {
    uint2 many = lensTiles(P);
    if (px.x >= many.x || px.y >= many.y) return;
    float most = 0;
    int far = int(WIDEST / LENS_TILE) + 1;
    for (int y = -far; y <= far; y++) for (int x = -far; x <= far; x++) {
        int2 q = int2(px.xy) + int2(x, y);
        if (any(q < 0) || any(q >= int2(many))) continue;
        float2 gap = float2(max(abs(int2(x, y)) - 1, 0)) * LENS_TILE;
        float is = tiles[uint(q.y) * many.x + uint(q.x)];
        if (is + 1 >= length(gap)) most = max(most, is);
    }
    reach[px.y * many.x + px.x] = most;
}
// Of two places, the one in front says how far apart they can be and still mix: its own light spreads that wide, and as seen from it so
// does the lens that looks past it. `front` is what covers a place, with how much of it, and `rest` all else.
ENTRY(BLUR_WIDE, TALL) lensBlurMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(half4) little), SLOT(2, BUF(float) spread), SLOT(3, BUF(float) reach), SLOT(4, RWBUF(half4) rest), SLOT(5, RWBUF(half4) front), SLOT(6, RWBUF(float) covers), PIXEL(px)) {
    uint2 size = halfOf(P);
    if (px.x >= size.x || px.y >= size.y) return;
    uint i = px.y * size.x + px.x;
    float own = spread[i], most = max(abs(own), reach[px.y / LENS_TILE * lensTiles(P).x + px.x / LENS_TILE]);
    float4 behind = float4(little[i]), over = 0;
    float cover = 0;
    if (most > 0.25f) {
        most += 0.5f;
        uint looks = most < 4 ? LENS_LOOKS / 2 : most < 12 ? LENS_LOOKS : 2 * LENS_LOOKS;
        // Sixteen pixels in a square look at different places, and `lensEndMain` mixes as many.
        uint turn = (px.x & 1) << 3 | ((px.x ^ px.y) & 1) << 2 | (px.x & 2) | ((px.x ^ px.y) & 2) >> 1;
        float start = (turn + 0.5f) / 16, all = 1.0f, each = most * most / looks;
        for (uint k = 0; k < looks; k++) {
            float d = most * sqrt((k + start) / looks), a = 2.39996323f * k + 6.2831853f * start;
            int2 to = clamp(int2(round(float2(px.xy) + d * float2(cos(a), sin(a)))), int2(0), int2(size) - 1);
            uint j = uint(to.y) * size.x + uint(to.x);
            // Pixels are coarse next to a small blur, so it is how far that one is that counts.
            d = length(float2(to) - float2(px.xy));
            float its = spread[j], nearer = saturate(own - its);
            float4 c = float4(little[j]);
            float w = (1 - nearer) * saturate(abs(own) - d + 0.5f);
            behind += c * w; all += w;
            float r = max(abs(its), 0.5f);
            float f = nearer * saturate(abs(its) - d + 0.5f) * min(each / (r * r), 4.0f);
            over += c * f; cover += f;
        }
        behind /= all;
        if (cover > 1) { over /= cover; cover = 1; }
    }
    rest[i] = half4(behind); front[i] = half4(over); covers[i] = cover;
}
ENTRY(BLUR_WIDE, TALL) lensEndMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(float4) film), SLOT(2, BUF(float) wide), SLOT(3, BUF(float) spread), SLOT(4, BUF(float) reach), SLOT(5, BUF(half4) rest), SLOT(6, BUF(half4) front), SLOT(7, BUF(float) covers), SLOT(8, RWBUF(half4) done), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    uint2 size = halfOf(P);
    uint i = px.y * P.width + px.x;
    float own = wide[i], most = max(abs(own), reach[px.y / 2 / LENS_TILE * lensTiles(P).x + px.x / 2 / LENS_TILE]);
    if (most <= 0.25f) { done[i] = half4(min(film[i], 6e4f)); return; }
    float2 at = (float2(px.xy) + 0.5f) / 2 - 0.5f;
    int2 from = int2(floor(at)) - 1;
    float across = clamp(most, 1.0f, 2.5f);
    float4 behind = 0, over = 0;
    float all = 0, cover = 0, soft = saturate((abs(own) - 0.25f) / 0.5f);
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        int2 q = from + int2(x, y);
        float2 t = saturate(across - abs(float2(q) - at));
        q = clamp(q, int2(0), int2(size) - 1);
        uint j = uint(q.y) * size.x + uint(q.x);
        // Where the nearer one is out of focus, one goes over into the other by itself.
        float alike = max(saturate(1.5f - abs(spread[j] - own)), saturate(2 * abs(min(spread[j], own)) - 1) * soft);
        float w = (t.x * t.y + 1e-5f) * max(alike, 1e-3f);
        behind += float4(rest[j]) * w; over += float4(front[j]) * w; cover += covers[j] * w; all += w;
    }
    // The rim of what is in front is in the pixels around it too. What is sharp there goes on as it does further out.
    int2 way = 0, here = int2(px.xy), last = int2(P.width, P.height) - 1;
    float near = own - 0.25f;
    for (int k = 0; k < 8; k++) {
        int2 to = k < 4 ? int2((k & 1) * (k - 2), (1 - (k & 1)) * (k - 1)) : int2((k & 1) * 2 - 1, (k & 2) - 1);
        int2 q = here + to;
        if (any(q < 0) || any(q > last)) continue;
        float its = wide[uint(q.y) * P.width + uint(q.x)];
        if (its < near - (k < 4 ? 0.0f : 0.1f)) { near = its; way = to; }
    }
    bool rim = any(way != 0);
    int2 out = clamp(here - way, int2(0), last);
    float4 past = film[uint(out.y) * P.width + uint(out.x)];
    float4 mine = mix(rim ? past : film[i], behind / all, soft);
    mine = mine * (1 - cover / all) + over / all;
    // And if that is sharp itself, it shouldn't go with the blur: there is as much of it as its colour says.
    if (rim && abs(near) < 1) {
        int2 in = clamp(here + 2 * way, int2(0), last);
        uint a = uint(in.y) * P.width + uint(in.x);
        if (abs(wide[a] - near) > 0.5f) a = uint(here.y + way.y) * P.width + uint(here.x + way.x);
        float4 there = film[a], apart = there - past;
        float is = dot(apart, apart);
        if (is > 1e-6f) mine = mix(mine, there, saturate(dot(film[i] - past, apart) / is) * saturate(2 - 2 * abs(near)));
    }
    done[i] = half4(min(mine, 6e4f));
}
ENTRY(BLUR_WIDE, TALL) lensBackMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(half4) done), SLOT(2, RWBUF(float4) film), PIXEL(px)) {
    if (px.x < P.width && px.y < P.height) film[px.y * P.width + px.x] = float4(done[px.y * P.width + px.x]);
}
ENTRY(BLUR_WIDE, TALL) surroundMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(float4) film), SLOT(2, RWBUF(half4) around), PIXEL(px)) { surround(P.batch, film, around, px.xy); }
ENTRY(BLUR_WIDE, TALL) creaseMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint2) shape), SLOT(2, RWBUF(float) open), PIXEL(px)) {
    if (px.x >= (P.width + 1) / 2 || px.y >= (P.height + 1) / 2) return;
    open[px.y * ((P.width + 1) / 2) + px.x] = crease(P, shape, px.xy);
}
ENTRY(BLUR_WIDE, TALL) hollowMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint2) shape), SLOT(2, BUF(uint2) lamps), SLOT(3, RWBUF(float) hollows), PIXEL(px)) {
    int2 cells = (int2((P.width + 1) / 2, (P.height + 1) / 2) + HOLLOW - 1) / HOLLOW;
    if (int(px.x) < cells.x && int(px.y) < cells.y) hollows[px.y * cells.x + px.x] = hollow(P, shape, lamps, px.xy);
}
ENTRY(BLUR_WIDE, TALL) sootheMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint2) shape), SLOT(2, BUF(float) rough), SLOT(3, BUF(uint) known), SLOT(4, BUF(uint2) lamps), SLOT(5, RWBUF(uint4) about), SLOT(6, BUF(float) hollows), PIXEL(px)) {
    if (px.x >= (P.width + 1) / 2 || px.y >= (P.height + 1) / 2) return;
    uint i = px.y * ((P.width + 1) / 2) + px.x;
    about[i] = packAbout(shape[i], known[i], lamps[i], soothe(P, shape, rough, hollows, px.xy));
}
#endif
ENTRY(RAYS_WIDE, TALL) trackMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) moved), SLOT(8, BUF(Placing) placed), SLOT(9, BUF(Tri) bent), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    Scene s = ITS_PARTS;
    track(P, s, moved, placed, bent, px.xy);
}
ENTRY(BLUR_WIDE, TALL) softStartMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) film), SLOT(2, BUF(float4) guideA), SLOT(3, BUF(float4) guideB),
        SLOT(4, RWBUF(uint4) light), SLOT(5, RWBUF(uint4) shape), PIXEL(px)) {
    if (px.x >= C.width || px.y >= C.height) return;
    softStart(C, film, guideA, guideB, light, shape, px.xy);
}
ENTRY(BLUR_WIDE, TALL) recallMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint4) light), SLOT(2, BUF(uint4) shape), SLOT(3, BUF(uint4) before),
        SLOT(4, RWBUF(uint4) after), SLOT(5, BUF(Params) was), SLOT(6, BUF(float4) moved), SLOT(7, RWBUF(uint4) out), PIXEL(px)) {
    if (px.x >= P.width || px.y >= 2 * P.height) return;
    recall(P, light, shape, before, after, was, moved, out, px.xy);
}
ENTRY(BLUR_WIDE, TALL) softBlurMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(uint4) light), SLOT(2, BUF(uint4) shape), SLOT(3, RWBUF(uint4) smooth), PIXEL(px)) {
    if (px.x >= C.width || px.y >= 2 * C.height) return;
    softBlur(C, light, shape, smooth, px.xy);
}
ENTRY(RAYS_WIDE, TALL) evenMain(SLOT(0, UNIFORM(Params) P), SLOT(1, BUF(uint4) spots), SLOT(2, BUF(uint) sunny), SLOT(3, BUF(uint) list), SLOT(4, RWBUF(uint) after), GROUP(at, group)) {
    uint from = secondList(P);
    if (LISTED >= list[from + 3]) return;
    uint i = list[from + LIST + LISTED];
    after[afterLists(P) + i] = packHalves(evened(P, spots, sunny, sunAt(P, ALL_LOOKS, 0), true, i));
}
ENTRY(RAYS_WIDE, TALL) shineMain(SLOT(0, UNIFORM(Params) P), SLOT(1, RWBUF(float4) film), SLOT(2, BUF(uint4) spots), SLOT(3, BUF(uint) sunny), SLOT(4, BUF(uint) list), GROUP(at, group)) {
    uint from = secondList(P);
    if (LISTED >= list[from + 3]) return;
    uint i = list[from + LIST + LISTED];
    // The first look is on the film already.
    float more = evened(P, spots, list, afterLists(P), false, i).x - unpackHalves(sunny[sunAt(P, FIRST_LOOK, i)]).x;
    film[i].xyz += more * float3(unpackHalves(sunny[sunAt(P, SUN, i)]), unpackHalves(sunny[sunAt(P, SUN + 1, i)]).x);
}
ENTRY(BLUR_WIDE, TALL) shrinkMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) film), SLOT(2, RWBUF(float4) little), PIXEL(px)) {
    if (px.x >= C.across || int(px.y) >= C.step) return;
    shrink(C, film, little, px.xy);
}
ENTRY(RAYS_WIDE, TALL) solidMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, RWBUF(float4) film), PIXEL(px)) {
    if (px.x >= P.width || px.y >= P.height) return;
    Scene s = ITS_PARTS;
    solid(P, s, film, px.xy);
}
ENTRY(BLUR_WIDE, TALL) cleanStartMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) film), SLOT(2, BUF(float4) guideA), SLOT(3, BUF(float4) guideB),
        SLOT(4, RWBUF(float4) light), SLOT(5, RWBUF(uint4) shape), SLOT(6, BUF(uint) counts), PIXEL(px)) {
    if (px.x >= C.width || px.y >= C.height) return;
    cleanStart(C, film, guideA, guideB, light, shape, counts, px.xy);
}
ENTRY(BLUR_WIDE, TALL) cleanSpikesMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) light), SLOT(2, BUF(uint4) shape), SLOT(3, RWBUF(float4) smooth),
        SLOT(4, BUF(uint) counts), PIXEL(px)) {
    if (px.x >= C.width || px.y >= C.height) return;
    cleanSpikes(C, light, shape, smooth, counts, px.xy);
}
ENTRY(BLUR_WIDE, TALL) cleanBlurMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) light), SLOT(2, BUF(uint4) shape), SLOT(3, RWBUF(float4) smooth),
        SLOT(4, BUF(uint) counts), PIXEL(px)) {
    if (px.x >= C.width || px.y >= C.height) return;
    cleanBlur(C, light, shape, smooth, counts, px.xy);
}
ENTRY(BLUR_WIDE, TALL) cleanEndMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) light), SLOT(2, BUF(float4) guideA), SLOT(3, RWBUF(float4) smooth),
        SLOT(4, BUF(uint) counts), PIXEL(px)) {
    if (px.x >= C.width || px.y >= C.height) return;
    cleanEnd(C, light, guideA, smooth, counts, px.xy);
}
ENTRY(BLUR_WIDE, TALL) handOutMain(SLOT(0, UNIFORM(Clean) C), SLOT(1, BUF(float4) film), SLOT(2, BUF(float4) guideA), SLOT(3, BUF(float4) guideB),
        SLOT(4, BUF(uint) counts), SLOT(5, RWBUF(float4) light), SLOT(6, RWBUF(float4) own), SLOT(7, RWBUF(float4) normal), PIXEL(px)) {
    if (px.x >= C.width || px.y >= C.height) return;
    handOut(C, film, guideA, guideB, counts, light, own, normal, px.xy);
}
#ifdef __METAL_VERSION__
ENTRY(BLUR_WIDE, TALL) spillTakeMain(SLOT(0, UNIFORM(Developer) D), SLOT(1, BUF(float4) film), SLOT(2, BUF(uint) counts), SLOT(3, RWBUF(half4) drops), PIXEL(px)) {
    float3 sum = 0;
    for (uint k = 0; k < 4; k++) {
        uint2 p = min(px.xy * 2 + uint2(k & 1, k >> 1), uint2(D.width, D.height) - 1);
        float3 c = max(film[p.y * D.width + p.x].rgb, 0.0f) * D.gain / (D.sums != 0 ? float(countAt(counts, D.across, p)) : 1.0f);
        float most = max3(c.x, c.y, c.z);
        // The sun is thousands of times as bright as white, and would drown everything.
        if (most > 1 && most < INFINITY) sum += c / most * min(most - 1, 24.0f);
    }
    drops[px.y * ((D.width + 1) / 2) + px.x] = half4(half3(sum * 0.25f), 0);
}
ENTRY(BLUR_WIDE, TALL) spillDownMain(SLOT(0, UNIFORM(Spill) S), SLOT(1, RWBUF(half4) drops), PIXEL(px)) {
    drops[S.to + px.y * S.toWide + px.x] = half4(half3(dropsAround(drops, S.from, S.wide, S.tall, (float2(px.xy) + 0.5f) * 2, 0.75f)), 0);
}
ENTRY(BLUR_WIDE, TALL) spillUpMain(SLOT(0, UNIFORM(Spill) S), SLOT(1, RWBUF(half4) drops), PIXEL(px)) {
    uint i = S.to + px.y * S.toWide + px.x;
    drops[i] = half4(half3(float3(drops[i].xyz) * S.part + S.all * dropsAround(drops, S.from, S.wide, S.tall, (float2(px.xy) + 0.5f) * 0.5f, 0.5f)), 0);
}
#endif
ENTRY(BLUR_WIDE, TALL) developMain(SLOT(0, UNIFORM(Developer) D), SLOT(1, BUF(float4) film), SLOT(2, RWBUF(Bytes) pixels), SLOT(3, BUF(uint) counts),
        SLOT(4, BUF(float) cover), SLOT(5, BUF(Bytes) lines),
#ifdef __METAL_VERSION__
        SLOT(6, BUF(half4) drops),
#endif
        PIXEL(px)) {
    if (px.x >= D.width || px.y >= D.height) return;
    float3 spilt = 0;
#ifdef __METAL_VERSION__
    if (D.glow > 0) spilt = 6 * D.glow * dropAt(drops, 0, (D.width + 1) / 2, (D.height + 1) / 2, (float2(px.xy) + 0.5f) * 0.5f);
#endif
    develop(D, film, pixels, counts, cover, lines, spilt, px.xy);
    // Slang only looks at these inside of something it needs.
#define X(name, bytes) static_assert(sizeof(name) == bytes, "a struct has another size in shared.h");
    STRUCTS(X)
#undef X
}

// ---- Drawing for `look`. `batch` says for which of `PLACE`. A corner's depth is one over how far it is, so that near and far
// things are told apart equally well.

#ifdef __METAL_VERSION__
#define FROM_STAGE [[stage_in]]
struct Corner { float4 at [[position]]; uint inst [[flat]]; uint tri [[flat]]; };
struct Seen { uint2 what [[color(0)]]; };
#else
#define FROM_STAGE
struct Corner { float4 at : SV_Position; nointerpolation uint inst : INSTANCE; nointerpolation uint tri : TRIANGLE; };
struct Seen { uint2 what : SV_Target0; };
#endif
// Nothing closer than `near` is there.
static Corner cornerOf(UNIFORM(Params) P, BUF(Tri) tris, BUF(Instance) inst, uint n, uint which, float near) {
    AT(Tri) t = tris[n / 3];
    float3 v = t.v0;
    if (n % 3 == 1) v += float3(t.e1);
    if (n % 3 == 2) v += float3(t.e2);
    v = xform(inst[which].toWorld, v) - float3(P.camPos);
    float3 right = P.camRight, up = P.camUp;
    float far = dot(v, float3(P.camFwd));
    float2 at = float2(dot(v, right) / dot(right, right), dot(v, up) / dot(up, up)), off = PLACE[P.batch] - 0.5f;
    at += (P.flat != 0 ? 1 : far) * float2(-2 * off.x / P.width, 2 * off.y / P.height);
#ifndef __METAL_VERSION__
    at.y = -at.y;                     // Vulkan counts downwards
#endif
    Corner c;
    c.at = float4(at, near, far);
#ifdef __METAL_VERSION__
    // See `leafOf`. What lamps see has none of this.
    if (P.flat != 0) c.at = float4(at, 1 - far * as_type<float>(P.memory), 1);
#endif
    c.inst = which;
    c.tri = n / 3;
    return c;
}
#ifdef __METAL_VERSION__
vertex Corner cornerMain(SLOT(0, UNIFORM(Params) P), SLOT(2, BUF(Tri) tris), SLOT(4, BUF(Instance) inst), uint n [[vertex_id]], uint which [[instance_id]]) { return cornerOf(P, tris, inst, n, which, 1e-6f); }
// All of `PLACE` at once: each is a sample of a pixel, and stays in the memory of a tile until this copies it out.
struct AllSeen { uint2 what [[color(0)]]; };
kernel void copySeenMain(imageblock<AllSeen, imageblock_layout_implicit> tile, SLOT(0, UNIFORM(Params) P), SLOT(1, RWBUF(uint2) seen),
        ushort2 at [[thread_position_in_threadgroup]], uint2 px [[thread_position_in_grid]]) {
    if (px.x >= P.width || px.y >= P.height) return;
    uint2 v[4];
    bool same = true;
    for (ushort k = 0; k < PLACES; k++) { v[k] = tile.read(at, k, imageblock_data_rate::sample).what; same = same && all(v[k] == v[0]); }
    uint i = px.y * P.width + px.x;
    if (same) { seen[i] = uint2(v[0].x, v[0].x == NONE ? ALL_SAME : v[0].y | ALL_SAME); return; }
    for (ushort k = 0; k < PLACES; k++) seen[k * P.width * P.height + i] = v[k];
}
// The same for what a lamp sees, where `focus` says how close that starts.
vertex Corner casterMain(SLOT(0, UNIFORM(Params) P), SLOT(2, BUF(Tri) tris), SLOT(4, BUF(Instance) inst), uint n [[vertex_id]], uint which [[instance_id]]) { return cornerOf(P, tris, inst, n, which, P.focus); }
#else
[shader("vertex")] Corner cornerMain(SLOT(0, UNIFORM(Params) P), SLOT(2, BUF(Tri) tris), SLOT(4, BUF(Instance) inst), uint n : SV_VulkanVertexID, uint which : SV_VulkanInstanceID) { return cornerOf(P, tris, inst, n, which, 1e-6f); }
#endif
#ifdef __METAL_VERSION__
fragment
#else
[shader("fragment")]
#endif
Seen seenMain(Corner c FROM_STAGE) {
    Seen r;
    r.what = uint2(c.inst, c.tri);
    return r;
}

#ifdef __METAL_VERSION__
// ---- Drawings in plain colours, which need no rays: triangles are drawn over each other like paper, from the back to the
// front. `batch` is how many cells a pixel has along a side, and each of those has four samples. `memory` and `moved` hold how far things go
// without perspective, as a float. Nothing but finished pixels leaves the memory of a tile.
struct Leaf { float4 at [[position]]; float2 uv; uint inst [[flat]]; uint tri [[flat]]; };
struct Laid { half4 c [[color(0)]]; };

static Leaf leafOf(constant Params& P, device const Tri* tris, device const Instance* inst, uint tri, uint n, uint which) {
    device const Tri& t = tris[tri];
    float3 v = t.v0;
    if (n == 1) v += float3(t.e1);
    if (n == 2) v += float3(t.e2);
    v = xform(inst[which].toWorld, v) - float3(P.camPos);
    float3 right = P.camRight, up = P.camUp;
    float far = dot(v, float3(P.camFwd));
    float2 at = float2(dot(v, right) / dot(right, right), dot(v, up) / dot(up, up));
    Leaf c;
    c.at = P.flat != 0 ? float4(at, 1 - far * as_type<float>(P.memory), 1) : float4(at, 1e-6f, far);
    c.uv = float2(n == 1, n == 2);
    c.inst = which;
    c.tri = tri;
    return c;
}
vertex Leaf leafMain(constant Params& P [[buffer(0)]], device const Tri* tris [[buffer(2)]], device const Instance* inst [[buffer(4)]], uint n [[vertex_id]], uint which [[instance_id]]) { return leafOf(P, tris, inst, n / 3, n % 3, which); }
// Those that were put in order: the triangle and whose it is.
vertex Leaf sheerLeafMain(constant Params& P [[buffer(0)]], device const Tri* tris [[buffer(2)]], device const Instance* inst [[buffer(4)]], device const uint2* order [[buffer(16)]], uint n [[vertex_id]]) {
    return leafOf(P, tris, inst, order[n / 3].x, n % 3, order[n / 3].y);
}

// What is there, as `painted` has it, and how much of it.
static float4 leafAt(constant Params& P, thread const Scene& s, Leaf c) {
    Hit h;
    float2 b = max(c.uv, 0.0f);          // the middle of a pixel can lie outside of what covers a part of it
    h.uv = b / max(b.x + b.y, 1.0f); h.inst = c.inst; h.tri = c.tri; h.steps = 0;
    device const Instance& it = s.inst[c.inst];
    device const Tri& t = s.tris[c.tri];
    float3 d = P.camFwd;
    h.t = 1;
    if (P.flat == 0) {
        d = xform(it.toWorld, float3(t.v0) + float3(t.e1) * h.uv.x + float3(t.e2) * h.uv.y) - float3(P.camPos);
        h.t = length(d);
        d /= h.t;
    }
    Look m = surface(s, h, -d, firstSpread(P, h.t), 0).m;
    float bright = max3(m.emission.x, m.emission.y, m.emission.z);
    return float4(bright > 0 ? m.emission / max(bright, 1.0f) : m.color, RICH && (it.flags & SHEER) != 0 ? solidAt(s, it, c.tri, h.uv) : 1);
}
#define LEAVES device const Node* nodes [[buffer(1)]], device const Tri* tris [[buffer(2)]], device const Normals* normals [[buffer(3)]], device const Instance* inst [[buffer(4)]], \
    device const Material* mats [[buffer(5)]], device const LightTri* lights [[buffer(6)]], device const Paint* paints [[buffer(10)]], device const Sheet* sheets [[buffer(11)]], \
    device const Bytes* texels [[buffer(12)]], device const Layer* layers [[buffer(13)]], device const SkyCell* cells [[buffer(14)]]
#define ITS_LEAVES { nodes, tris, normals, inst, mats, lights, paints, sheets, texels, layers, cells, 0, 0 }
fragment Laid solidLeafMain(Leaf c [[stage_in]], constant Params& P [[buffer(0)]], LEAVES) {
    Scene s = ITS_LEAVES;
    Laid r = { half4(half3(encoded(saturate(leafAt(P, s, c).xyz))), 1) };
    return r;
}
// What casts a shadow without being solid does so where it mostly is.
vertex Leaf sheerCasterMain(constant Params& P [[buffer(0)]], device const Tri* tris [[buffer(2)]], device const Instance* inst [[buffer(4)]], uint n [[vertex_id]], uint which [[instance_id]]) {
    Leaf c;
    c.at = cornerOf(P, tris, inst, n, which, P.focus).at;
    c.uv = float2(n % 3 == 1, n % 3 == 2);
    c.inst = which;
    c.tri = n / 3;
    return c;
}
fragment void sheerShadeMain(Leaf c [[stage_in]], LEAVES) {
    Scene s = ITS_LEAVES;
    device const Instance& it = s.inst[c.inst];
    float cutoff = s.mats[it.material].cutoff;
    if (solidAt(s, it, c.tri, c.uv) < (cutoff >= 0 ? cutoff : 0.5f)) discard_fragment();
}
fragment Laid holedLeafMain(Leaf c [[stage_in]], constant Params& P [[buffer(0)]], LEAVES) {
    Scene s = ITS_LEAVES;
    float4 v = leafAt(P, s, c);
    float cutoff = s.mats[s.inst[c.inst].material].cutoff;
    if (v.w < (cutoff >= 0 ? cutoff : 0.002f)) discard_fragment();
    if (cutoff >= 0) v.w = 1;
    Laid r = { half4(half3(encoded(saturate(v.xyz)) * v.w), half(v.w)) };
    return r;
}

// Makes pixels of the cells in a tile, with what is behind everything.
kernel void gatherLeavesMain(imageblock<Laid, imageblock_layout_implicit> tile, constant Params& P [[buffer(0)]], LEAVES,
        device float4* film [[buffer(7)]], device float* cover [[buffer(8)]], constant float& gain [[buffer(9)]],
        ushort2 at [[thread_position_in_threadgroup]], uint2 px [[thread_position_in_grid]]) {
    uint side = P.batch;
    if (any(px % side != 0) || px.x >= P.width * side || px.y >= P.height * side) return;
    Scene s = ITS_LEAVES;
    float3 sum = 0;
    float met = 0;
    for (uint i = 0; i < side * side; i++) {
        ushort2 q = at + ushort2(i % side, i / side);
        uint many = tile.get_num_colors(q);
        float3 back = 0;
        float share = many == 1 ? 1 : 0.25f;
        bool known = false;
        for (ushort k = 0; k < (many == 1 ? 1 : 4); k++) {
            float4 c = float4(tile.read(q, k, imageblock_data_rate::sample).c);
            if (c.w < 0.996f) {
                if (P.clear != 0) { sum += c.w > 0 ? decoded(c.xyz / c.w) * c.w * share : float3(0); met += c.w * share; continue; }
                if (!known) {
                    float3 o, d;
                    sight(P, (float2(px) + float2(i % side, i / side) + 0.5f) / side, o, d);
                    if (P.hasBackdrop != 0) back = P.backdrop;
                    else if (LAYERED && P.sky != NONE) { back = skyColor(s, P, skyAt(P, d)) * gain; back = back / (1 + lum(back)); }
                    else back = environment(P, d);
                    back = encoded(saturate(back));
                    known = true;
                }
                c.xyz += (1 - c.w) * back;
            }
            sum += decoded(min(c.xyz, 1.0f)) * share;
            met += share;
        }
    }
    uint id = px.y / side * P.width + px.x / side;
    film[id] = float4(sum / (side * side), 0);
    if (P.clear != 0) cover[id] = met / (side * side);
}
#endif
