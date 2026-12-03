//
//  StickyPlayerShader.metal
//  Inès
//
//  The sticky player's artwork in one pass (see `StickyArtworkView`):
//
//  • The cover fills the card's width from the top: a square, or taller
//    for Apple's tall (3:4) cut, as Canapé's player has it. Below it the same
//    texture is sampled mirrored, so the art runs on down the card with no
//    seam: a reflection of its own bottom edge, frame for frame when the
//    cover is animated.
//  • A progressive blur builds from just above the cover's bottom edge to
//    the card's foot, sampled from the texture's mip chain with a 16-tap
//    golden-angle disc (the lock screen's blur, `ArtworkShader.metal`): its
//    taps are mirrored too, so the blur is as seamless as the art.
//  • The blurred part sinks into the cover's own floor colour, so the song,
//    the scrub bar and the transport always read, light cover or dark.
//  • `mixAmount` crossfades from the previous texture (the last song, or the
//    still under a new animated cover); a whisper of noise keeps the soft
//    gradients from banding; the rounded corners are antialiased here.
//

#include <metal_stdlib>
using namespace metal;

/// Must match `StickyArtworkView.Uniforms`.
struct StickyUniforms {
    float2 viewSize;      // drawable, pixels
    float coverSide;      // the cover's width (the card's), pixels
    float cornerRadius;   // pixels
    float blurRadius;     // at full strength, pixels
    float blurFrom;       // where the blur starts, pixels from the top
    float blurTo;         // where it's full, pixels from the top
    float tintFrom;       // where the floor colour starts rising, pixels from the top
    float tintAmount;     // how far into it the foot goes
    float mixAmount;      // 0: previous texture, 1: current
    float opacity;
    float lift;           // the pointer is over the card: a touch brighter
    float coverHeightCurrent;   // how tall the current picture is laid, pixels
    float coverHeightPrevious;
    float pad2, pad3;
    float4 tint;          // the floor colour, rgb
    float4 cropCurrent;   // the part of the current texture shown: origin xy, size zw (uv)
    float4 cropPrevious;
};

struct StickyVertexOut {
    float4 position [[position]];
};

vertex StickyVertexOut stickyVertex(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    StickyVertexOut out;
    out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
    return out;
}

constexpr sampler stickySampler(filter::linear, mip_filter::linear, address::clamp_to_edge);

/// The cover's uv at pixel `p`: the picture at the top, its mirror image
/// below it.
static float2 coverUV(float2 p, float2 size) {
    float2 uv = p / size;
    if (uv.y > 1.0) uv.y = 2.0 - uv.y;
    return clamp(uv, 0.0, 1.0);
}

static float4 sampleCover(texture2d<float> art, float4 crop, float height, float2 p, float radius,
                          constant StickyUniforms &u) {
    float2 laid = float2(u.coverSide, max(height, 1.0));
    float2 size = float2(art.get_width(), art.get_height());
    float texelsPerPixel = (size.x * crop.z) / max(u.coverSide, 1.0);
    float baseLevel = max(0.0, log2(texelsPerPixel));
    float r = radius * texelsPerPixel;
    if (r < 0.75) {
        return art.sample(stickySampler, crop.xy + coverUV(p, laid) * crop.zw, level(baseLevel));
    }
    float lod = max(baseLevel, log2(max(1.0, r * 0.45)) + 0.5);
    float4 sum = 0.0;
    for (int i = 0; i < 16; i++) {
        float t = (float(i) + 0.5) / 16.0;
        float angle = float(i) * 2.39996323;
        // Offsets in card pixels, mirrored like the art itself.
        float2 offset = float2(cos(angle), sin(angle)) * (sqrt(t) * radius);
        float2 uv = coverUV(p + offset, laid);
        sum += art.sample(stickySampler, crop.xy + uv * crop.zw, level(lod));
    }
    return sum / 16.0;
}

/// Antialiased coverage of the card's rounded rectangle.
static float roundedCoverage(float2 p, float2 size, float radius) {
    float2 halfSize = size * 0.5;
    float r = min(radius, min(halfSize.x, halfSize.y));
    float2 q = abs(p - halfSize) - halfSize + r;
    float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
    return saturate(0.5 - d);
}

fragment float4 stickyFragment(StickyVertexOut in [[stage_in]],
                               constant StickyUniforms &u [[buffer(0)]],
                               texture2d<float> current [[texture(0)]],
                               texture2d<float> previous [[texture(1)]]) {
    float2 p = in.position.xy;
    float alpha = roundedCoverage(p, u.viewSize, u.cornerRadius) * u.opacity;
    if (alpha <= 0.0) {
        return float4(0.0);
    }

    // Eased in, so the cover's face stays crisp until right above its edge.
    float w = smoothstep(u.blurFrom, u.blurTo, p.y);
    w = w * w * (1.6 - 0.6 * w);
    float radius = u.blurRadius * w;

    float4 color = sampleCover(current, u.cropCurrent, u.coverHeightCurrent, p, radius, u);
    if (u.mixAmount < 1.0) {
        color = mix(sampleCover(previous, u.cropPrevious, u.coverHeightPrevious, p, radius, u), color, u.mixAmount);
    }

    // Sinks into the floor colour towards the foot.
    float floorWeight = smoothstep(u.tintFrom, u.viewSize.y, p.y);
    color.rgb = mix(color.rgb, u.tint.rgb, u.tintAmount * floorWeight);
    color.rgb *= 1.0 - 0.08 * w;
    color.rgb += u.lift * 0.035;

    // ±½ step of noise against banding in the long soft gradients.
    float noise = fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
    color.rgb += (noise - 0.5) / 255.0;

    return float4(saturate(color.rgb) * alpha, alpha);
}
