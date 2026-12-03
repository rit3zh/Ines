//
//  ArtworkShader.metal
//  Inès
//
//  The lock screen artwork in one full-screen pass (see `ArtworkCanvasView`):
//
//  • The cover sits at `cover`. Everything left and right of it samples the
//    same texture with mirrored-repeat addressing, so the copies are
//    reflections that join the cover seamlessly, frame for frame.
//  • A progressive blur rises with distance from the middle (the weights in
//    `edgeWeight`, tuned in `EdgeBlur`). It samples the texture's mip chain
//    with a 16-tap disc whose mip level grows with the radius: smooth at any
//    strength, at a fixed cost per pixel.
//  • `veil` is a uniform blur over everything, on top of the progressive
//    one: the reveal comes in out of it and the conceal goes back into it.
//  • `mixAmount` crossfades from the previous texture to the current one.
//

#include <metal_stdlib>
using namespace metal;

/// Must match `ArtworkCanvasView.Uniforms`.
struct ArtworkUniforms {
    float2 viewSize;      // drawable, pixels
    float4 cover;         // x, y, width, height, pixels from the top-left
    float4 visible;       // minX, minY, maxX, maxY, pixels from the top-left
    float cornerRadius;   // of `visible`, pixels
    float feather;        // softness of the mirrors' leading edges, pixels
    float blurRadius;     // at full weight, pixels
    float opacity;
    float mixAmount;      // 0: previous texture, 1: current texture
    float blurStart;      // where the blur starts, as a fraction of the cover's half-width
    float blurRamp;       // how quickly it builds (< 1: fast near the cover)
    float topBottom;      // strength along the top and bottom edges
    float veil;           // extra blur everywhere, pixels (reveal / conceal)
};

struct ArtworkVertexOut {
    float4 position [[position]];
};

/// One triangle covering the whole drawable.
vertex ArtworkVertexOut artworkVertex(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    ArtworkVertexOut out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

/// Blur strength 0…1: none over most of the cover, rising into the mirrors,
/// full at the screen's left and right edges, and a touch along the top and
/// bottom.
static float edgeWeight(float2 p, constant ArtworkUniforms &u) {
    float halfWidth = max(u.cover.z * 0.5, 1.0);
    float x = abs(p.x - (u.cover.x + u.cover.z * 0.5)) / halfWidth;
    float reach = max(1.4, (u.viewSize.x * 0.5) / halfWidth);
    float across = pow(smoothstep(u.blurStart, reach, x), u.blurRamp);
    float y = abs(p.y - u.viewSize.y * 0.5) / (u.viewSize.y * 0.5);
    float down = u.topBottom * smoothstep(0.8, 1.0, y);
    return 1.0 - (1.0 - across) * (1.0 - down);
}

/// How much of pixel `p` is inside what's shown so far.
static float coverage(float2 p, constant ArtworkUniforms &u) {
    float2 lo = u.visible.xy, hi = u.visible.zw;
    float2 center = (lo + hi) * 0.5, halfSize = (hi - lo) * 0.5;
    float r = min(u.cornerRadius, min(halfSize.x, halfSize.y));
    float2 q = abs(p - center) - halfSize + r;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    float a = saturate(0.5 - d);
    if (u.feather > 1.0) {
        // Only the mirrors' leading edges, never the cover's own.
        float inset = min(p.x - lo.x, hi.x - p.x);
        bool outsideCover = p.x < u.cover.x || p.x > u.cover.x + u.cover.z;
        if (outsideCover) a *= smoothstep(0.0, u.feather, inset);
    }
    return a;
}

constexpr sampler artSampler(filter::linear, mip_filter::linear,
                             s_address::mirrored_repeat, t_address::clamp_to_edge);

/// The artwork at `p`, blurred over `radius` screen pixels.
static float4 sampleArt(texture2d<float> art, float2 p, float radius, constant ArtworkUniforms &u) {
    float2 size = float2(art.get_width(), art.get_height());
    float2 uv = (p - u.cover.xy) / u.cover.zw;
    float texelsPerPixel = size.x / max(u.cover.z, 1.0);
    // Shown smaller than the texture (while it grows out of the card): the
    // matching mip level, so it never shimmers.
    float baseLevel = max(0.0, log2(texelsPerPixel));
    float r = radius * texelsPerPixel;
    if (r < 0.75) {
        return art.sample(artSampler, uv, level(baseLevel));
    }
    // 16 taps on a golden-angle spiral, from a mip level about as coarse as
    // the gaps between them, so the disc reads as one smooth blur.
    float lod = max(baseLevel, log2(max(1.0, r * 0.45)) + 0.5);
    float4 sum = 0.0;
    for (int i = 0; i < 16; i++) {
        float t = (float(i) + 0.5) / 16.0;
        float angle = float(i) * 2.39996323;
        float2 offset = float2(cos(angle), sin(angle)) * (sqrt(t) * r);
        sum += art.sample(artSampler, uv + offset / size, level(lod));
    }
    return sum / 16.0;
}

fragment float4 artworkFragment(ArtworkVertexOut in [[stage_in]],
                                constant ArtworkUniforms &u [[buffer(0)]],
                                texture2d<float> current [[texture(0)]],
                                texture2d<float> previous [[texture(1)]]) {
    float2 p = in.position.xy;
    float alpha = coverage(p, u) * u.opacity;
    if (alpha <= 0.0) {
        return float4(0.0);
    }
    float radius = u.blurRadius * edgeWeight(p, u) + u.veil;
    float4 color = sampleArt(current, p, radius, u);
    if (u.mixAmount < 1.0) {
        color = mix(sampleArt(previous, p, radius, u), color, u.mixAmount);
    }
    return float4(color.rgb * alpha, alpha);
}
