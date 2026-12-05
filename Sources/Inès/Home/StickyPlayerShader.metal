//
//  StickyPlayerShader.metal
//  Inès
//

#include <metal_stdlib>
using namespace metal;

struct StickyUniforms {
    float2 viewSize;
    float coverSide;
    float cornerRadius;
    float blurRadius;
    float blurFrom;
    float blurTo;
    float tintFrom;
    float tintAmount;
    float mixAmount;
    float opacity;
    float lift;
    float coverHeightCurrent;
    float coverHeightPrevious;
    float pad2, pad3;
    float4 tint;
    float4 cropCurrent;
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

    float w = smoothstep(u.blurFrom, u.blurTo, p.y);
    w = w * w * (1.6 - 0.6 * w);
    float radius = u.blurRadius * w;

    float4 color = sampleCover(current, u.cropCurrent, u.coverHeightCurrent, p, radius, u);
    if (u.mixAmount < 1.0) {
        color = mix(sampleCover(previous, u.cropPrevious, u.coverHeightPrevious, p, radius, u), color, u.mixAmount);
    }

    float floorWeight = smoothstep(u.tintFrom, u.viewSize.y, p.y);
    color.rgb = mix(color.rgb, u.tint.rgb, u.tintAmount * floorWeight);
    color.rgb *= 1.0 - 0.08 * w;
    color.rgb += u.lift * 0.035;

    float noise = fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453);
    color.rgb += (noise - 0.5) / 255.0;

    return float4(saturate(color.rgb) * alpha, alpha);
}
