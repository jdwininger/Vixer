/**
 * VICEShaders.metal
 *
 * Vertex + fragment shaders for the C64 screen quad.
 *
 * Two fragment shaders:
 *   viceFragmentShader  — pass-through (nearest or bilinear sampler)
 *   viceCRTFragmentShader — barrel distortion, scanlines, vignette,
 *                           chromatic aberration
 */

#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float2 position [[attribute(0)]];
    float2 texCoord [[attribute(1)]];
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
};

// CRT effect parameters passed from CPU (fragment buffer 0)
struct CRTParams {
    float2 frameSize;    // native C64 frame size, e.g. float2(384, 272)
    float2 drawableSize; // Metal drawable size in pixels
};

// -------------------------------------------------------------------------
// Vertex shader (shared by both pipelines)
// -------------------------------------------------------------------------

vertex VertexOut viceVertexShader(uint         vid      [[vertex_id]],
                                  device const packed_float4 *verts [[buffer(0)]])
{
    // packed_float4: xy = NDC position, zw = tex coord
    packed_float4 v = verts[vid];
    VertexOut out;
    out.position = float4(v.x, v.y, 0.0, 1.0);
    out.texCoord = float2(v.z, v.w);
    return out;
}

// -------------------------------------------------------------------------
// Pass-through fragment shader (Normal / Smooth style)
// -------------------------------------------------------------------------

fragment float4 viceFragmentShader(VertexOut        in    [[stage_in]],
                                   texture2d<float> tex   [[texture(0)]],
                                   sampler          samp  [[sampler(0)]])
{
    return tex.sample(samp, in.texCoord);
}

// -------------------------------------------------------------------------
// CRT fragment shader
// -------------------------------------------------------------------------

fragment float4 viceCRTFragmentShader(VertexOut          in     [[stage_in]],
                                      texture2d<float>   tex    [[texture(0)]],
                                      sampler            samp   [[sampler(0)]],
                                      constant CRTParams &params [[buffer(0)]])
{
    float2 uv = in.texCoord;

    // --- Barrel distortion ---
    const float curvature = 0.045;
    float2 centered = uv * 2.0 - 1.0;
    float2 barrel   = centered * (1.0 + curvature * dot(centered, centered));
    float2 distUV   = barrel * 0.5 + 0.5;

    // Black outside the curved screen area
    if (distUV.x < 0.0 || distUV.x > 1.0 ||
        distUV.y < 0.0 || distUV.y > 1.0) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    // --- Chromatic aberration ---
    // Shift R/B channels outward from centre proportional to distance
    const float maxAberration = 0.0025;
    float aberration = length(centered) * maxAberration;
    float r = tex.sample(samp, distUV + float2(-aberration,  0.0)).r;
    float g = tex.sample(samp, distUV).g;
    float b = tex.sample(samp, distUV + float2( aberration,  0.0)).b;
    float4 color = float4(r, g, b, 1.0);

    // --- Scanlines ---
    // Map distorted UV back to frame-pixel rows to line up with C64 scanlines
    float scanRow   = distUV.y * params.frameSize.y;
    float scanPhase = fract(scanRow); // 0→1 within each scanline
    // Dark gap at the top of each scanline (~20% dimming)
    float scanline  = 1.0 - 0.20 * pow(1.0 - sin(scanPhase * M_PI_F), 2.0);
    color.rgb *= scanline;

    // --- Vignette ---
    // Darken toward edges with a smooth radial falloff
    float vignette = 1.0 - 0.28 * dot(centered, centered);
    color.rgb     *= saturate(vignette);

    // --- Slight phosphor brightness boost to compensate for scanline dimming ---
    color.rgb = min(color.rgb * 1.1, float3(1.0));

    return color;
}
