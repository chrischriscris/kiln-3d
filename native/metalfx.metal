// What MetalFX's denoiser wants to know, for `metal.m`, which puts this after `kernel.slang`. Only the Mac has it.

// What the centre of each pixel shows, free of noise, and where that was in the frame before.
kernel void followMain(SLOT(0, UNIFORM(Params) P), SCENE, SLOT(7, UNIFORM(Params) was), SLOT(8, BUF(Placing) placed), SLOT(9, BUF(Tri) bent),
        texture2d<float, access::write> depth [[texture(0)]], texture2d<float, access::write> motion [[texture(1)]],
        texture2d<float, access::write> diffuse [[texture(2)]], texture2d<float, access::write> specular [[texture(3)]],
        texture2d<float, access::write> normal [[texture(4)]], texture2d<float, access::write> rough [[texture(5)]],
        uint2 px [[thread_position_in_grid]]) {
    Scene s = ITS_PARTS;
    float2 size = float2(P.width, P.height), at = float2(px) + 0.5f, ndc = float2(at.x / size.x * 2 - 1, 1 - at.y / size.y * 2);
    float3 o = P.camPos, view = normalize(float3(P.camFwd) + float3(P.camRight) * ndc.x + float3(P.camUp) * ndc.y), d = view;
    float3 tint = 1, own = 1, shine = 0, n = -d, old = view;
    float far = 0, r = 1, near = 0;
    for (int bounce = 0;; bounce++) {
        Hit h;
        if (!trace<false>(s, P.root, o, d, INFINITY, bounce > 0, h)) { own = tint; break; }
        Surface sf = surface(s, h, -d, pixelSpread(P), 0);
        far += h.t;
        // Mirrors show what is in them.
        if (sf.m.metallic >= 0.5f && sf.m.roughness < 0.03f && bounce < 6) {
            tint *= sf.m.color;
            o = offsetRay(sf.p, sf.ng);
            d = reflect(d, sf.ns);
            continue;
        }
        float2 ab = ggxAlbedo(saturate(dot(sf.ns, -d)), max(sf.m.roughness * sf.m.roughness, 0.001f));
        float f0 = (sf.m.ior - 1) / (sf.m.ior + 1), e = sf.m.ior > 1.0001f ? saturate(f0 * f0 * ab.x + ab.y) : 0, glass = (1 - sf.m.metallic) * sf.m.transmission;
        bool glows = lum(sf.m.emission) > 0;
        own = tint * (glows ? float3(1) : sf.m.color * ((1 - sf.m.metallic) * (1 - sf.m.transmission) * (1 - e)));
        shine = tint * (glows ? float3(0) : sf.m.metallic * saturate(sf.m.color * ab.x + ab.y) + (1 - sf.m.metallic) * (1 - sf.m.transmission) * e + glass);
        n = sf.ns; r = sf.m.roughness;
        near = 1 / (far * dot(view, float3(P.camFwd)));
        if (bounce == 0) {
            AT(Tri) t = bent[h.tri];
            old = xform(placed[h.inst], float3(t.v0) + float3(t.e1) * h.uv.x + float3(t.e2) * h.uv.y);
        } else old = float3(P.camPos) + view * far;     // as if it stood behind the mirror
        break;
    }
    float3 v = near > 0 ? old - float3(was.camPos) : old;
    float z = dot(v, float3(was.camFwd));
    float2 p = float2(dot(v, float3(was.camRight)) / dot(float3(was.camRight), float3(was.camRight)), dot(v, float3(was.camUp)) / dot(float3(was.camUp), float3(was.camUp))) / max(z, 1e-6f);
    motion.write(float4(z > 1e-6f ? float2(p.x * 0.5f + 0.5f, 0.5f - p.y * 0.5f) * size - at : float2(0), 0, 0), px);
    depth.write(float4(0.01f * near), px);
    diffuse.write(float4(own, 1), px);
    specular.write(float4(shine, 1), px);
    normal.write(float4(n, 0), px);
    rough.write(float4(r), px);
}

kernel void handOverMain(constant Developer &D [[buffer(0)]], BUF(float4) film [[buffer(1)]], BUF(uint) counts [[buffer(2)]],
        texture2d<float, access::write> light [[texture(0)]], uint2 px [[thread_position_in_grid]]) {
    light.write(float4(min(film[px.y * D.width + px.x].rgb / countAt(counts, D.across, px) * D.gain, 60000.0f), 1), px);
}

// MetalFX takes far more noise away than Kiln's own denoiser, which only knows this frame. But it drags moving shadows,
// highlights and reflections along, as nothing tells it that they move. So where the two differ by more than the noise
// in Kiln's explains, Kiln's is right. These three kernels work that out, first for each pixel by itself.
kernel void compareMain(constant Developer &D [[buffer(0)]], BUF(float4) film [[buffer(1)]], BUF(uint) counts [[buffer(2)]], BUF(float4) guide [[buffer(3)]], BUF(float4) own [[buffer(4)]],
        texture2d<float, access::read> steady [[texture(0)]], texture2d<float, access::write> differ [[texture(1)]], uint2 px [[thread_position_in_grid]]) {
    uint i = px.y * D.width + px.x;
    float n = countAt(counts, D.across, px), l = lum(film[i].rgb / n);
    float3 d = max(steady.read(px).rgb, 0.0f) - own[i].rgb * D.gain;
    // What Kiln's denoiser says about its noise is too good where few samples find the light, so some of the noise
    // from before it counts too.
    float noise = own[i].w + 0.1f * max(guide[i].w / n - l * l, 0.0f) / max(n - 1, 1.0f);
    // Both as a share of the brightness, so that dark and bright neighbours can be compared. Halves hold squares badly,
    // so these are roots.
    float2 v = float2(sqrt(dot(d, d) / 3), sqrt(noise) * D.gain) / (max(lum(own[i].rgb), 0.0f) * D.gain + 0.02f);
    differ.write(float4(min(v, 60000.0f), 0, 0), px);
}

// Then over a wide neighbourhood, as noise evens out there and what lags behind doesn't. A narrow one leaves smudges
// where no sample found the light by chance, and all look sure.
static float2 spread(texture2d<float, access::read> from, int2 px, int2 way) {
    float2 sum = 0;
    float all = 0;
    for (int i = -12; i <= 12; i++) {
        float w = exp(-0.5f / 36 * i * i);
        float2 v = from.read(uint2(clamp(px + way * i, int2(0), int2(from.get_width(), from.get_height()) - 1))).rg;
        sum += w * v * v;
        all += w;
    }
    return sum / all;
}

kernel void spreadMain(texture2d<float, access::read> differ [[texture(1)]], texture2d<float, access::write> wide [[texture(2)]], uint2 px [[thread_position_in_grid]]) {
    wide.write(float4(sqrt(spread(differ, int2(px), int2(1, 0))), 0, 0), px);
}

kernel void takeBackMain(constant Developer &D [[buffer(0)]], RWBUF(float4) own [[buffer(1)]],
        texture2d<float, access::read> steady [[texture(0)]], texture2d<float, access::read> wide [[texture(2)]], uint2 px [[thread_position_in_grid]]) {
    float2 v = spread(wide, int2(px), int2(0, 1));
    uint i = px.y * D.width + px.x;
    float3 m = max(steady.read(px).rgb, 0.0f) / D.gain;
    own[i].rgb = m + (own[i].rgb - m) * saturate(1 - 1.2f * v.y / max(v.x, 1e-12f));
}
