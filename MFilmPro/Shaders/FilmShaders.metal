#include <metal_stdlib>
#include "../Bridge/ShaderTypes.h"
using namespace metal;

constant bool kInputLinearHdr [[function_constant(0)]];

struct FullscreenVertexOut {
    float4 position [[position]];
    float2 uv;       // [0..1] top-left origin in output space
    float2 texCoord; // [0..1] cropped & aspect-fitted input texture coordinate
};

// ============================================================================
// Vertex Shader (fullscreen triangle strip: 4 vertices, zero vertex buffers)
// ============================================================================
vertex FullscreenVertexOut mfilmFullscreenVert(
    uint vid [[vertex_id]],
    constant MFilmTransformUniforms& xform [[buffer(0)]]
) {
    constexpr float2 positions[4] = {
        float2(-1.0,  1.0),
        float2( 1.0,  1.0),
        float2(-1.0, -1.0),
        float2( 1.0, -1.0)
    };
    constexpr float2 uvs[4] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 1.0)
    };

    FullscreenVertexOut out;
    out.position = float4(positions[vid], 0.0, 1.0);
    out.uv = uvs[vid];
    out.texCoord = uvs[vid] * xform.uvScale + xform.uvOffset;
    return out;
}

// ============================================================================
// Color Space & M-Film Cineon Helpers
// ============================================================================
static inline float3 srgbToLinear(float3 c) {
    float3 lo = c / 12.92;
    float3 hi = pow((max(c, float3(0.04045)) + 0.055) / 1.055, float3(2.4));
    return mix(lo, hi, step(float3(0.04045), c));
}

static inline float3 linearToSrgb(float3 lin) {
    float3 c = clamp(lin, 0.0, 1.0);
    float3 lo = c * 12.92;
    float3 hi = 1.055 * pow(max(c, float3(0.0031308)), float3(1.0 / 2.4)) - 0.055;
    return mix(lo, hi, step(float3(0.0031308), c));
}

// Exact M-Film DEVELOPING.md Step 8 Cineon log encoding
static inline float3 cineonEncode(float3 lin) {
    constexpr float INV_LN10 = 0.4342944819;
    float3 x = clamp(lin, float3(0.0), float3(16.0));
    float3 v = (685.0 + 300.0 * log(0.9892 * x + 0.0108) * INV_LN10) / 1023.0;
    return clamp(v, 0.0, 1.0);
}

// Exact tetrahedral interpolation matching M-Film fos_dev.c lut_apply()
static inline float3 sampleLutTetrahedral(texture3d<float, access::read> lutTex, float3 cin) {
    float3 scaled = clamp(cin, 0.0, 1.0) * 32.0;
    uint3 i0 = uint3(clamp(int3(floor(scaled)), int3(0), int3(31)));
    uint3 i1 = i0 + uint3(1);
    float3 f = clamp(scaled - float3(i0), 0.0, 1.0);

    float3 c000 = lutTex.read(i0).rgb;
    float3 c111 = lutTex.read(i1).rgb;

    if (f.r >= f.g) {
        if (f.g >= f.b) {
            float3 c100 = lutTex.read(uint3(i1.r, i0.g, i0.b)).rgb;
            float3 c110 = lutTex.read(uint3(i1.r, i1.g, i0.b)).rgb;
            return c000 + (c100 - c000) * f.r + (c110 - c100) * f.g + (c111 - c110) * f.b;
        } else if (f.r >= f.b) {
            float3 c100 = lutTex.read(uint3(i1.r, i0.g, i0.b)).rgb;
            float3 c101 = lutTex.read(uint3(i1.r, i0.g, i1.b)).rgb;
            return c000 + (c100 - c000) * f.r + (c111 - c101) * f.g + (c101 - c100) * f.b;
        } else {
            float3 c001 = lutTex.read(uint3(i0.r, i0.g, i1.b)).rgb;
            float3 c101 = lutTex.read(uint3(i1.r, i0.g, i1.b)).rgb;
            return c000 + (c101 - c001) * f.r + (c111 - c101) * f.g + (c001 - c000) * f.b;
        }
    } else {
        if (f.b >= f.g) {
            float3 c001 = lutTex.read(uint3(i0.r, i0.g, i1.b)).rgb;
            float3 c011 = lutTex.read(uint3(i0.r, i1.g, i1.b)).rgb;
            return c000 + (c111 - c011) * f.r + (c011 - c001) * f.g + (c001 - c000) * f.b;
        } else if (f.b >= f.r) {
            float3 c010 = lutTex.read(uint3(i0.r, i1.g, i0.b)).rgb;
            float3 c011 = lutTex.read(uint3(i0.r, i1.g, i1.b)).rgb;
            return c000 + (c111 - c011) * f.r + (c010 - c000) * f.g + (c011 - c010) * f.b;
        } else {
            float3 c010 = lutTex.read(uint3(i0.r, i1.g, i0.b)).rgb;
            float3 c110 = lutTex.read(uint3(i1.r, i1.g, i0.b)).rgb;
            return c000 + (c110 - c010) * f.r + (c010 - c000) * f.g + (c111 - c110) * f.b;
        }
    }
}

static inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

static inline float clumpedNoise(float2 cell) {
    float2 i = floor(cell);
    float2 f = fract(cell);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i + float2(0.0, 0.0));
    float b = hash12(i + float2(1.0, 0.0));
    float c = hash12(i + float2(0.0, 1.0));
    float d = hash12(i + float2(1.0, 1.0));
    float n = mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    return (n * 2.0 - 1.0) * 1.73205;
}

static inline float segBar(float2 p, float2 a, float2 b, float thick) {
    float2 pa = p - a;
    float2 ba = b - a;
    float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
    return smoothstep(thick, thick * 0.35, length(pa - ba * h));
}

static inline float drawSevenSeg(int digit, float2 p) {
    if (digit == -1) return 0.0;
    if (digit == -2) return segBar(p, float2(0.55, 0.92), float2(0.48, 0.72), 0.11);
    int mask = 0;
    if (digit == 0) mask = 63;
    else if (digit == 1) mask = 6;
    else if (digit == 2) mask = 91;
    else if (digit == 3) mask = 79;
    else if (digit == 4) mask = 102;
    else if (digit == 5) mask = 109;
    else if (digit == 6) mask = 125;
    else if (digit == 7) mask = 7;
    else if (digit == 8) mask = 127;
    else if (digit == 9) mask = 111;

    float v = 0.0;
    float th = 0.095;
    if ((mask & 1) != 0)  v = max(v, segBar(p, float2(0.22, 0.90), float2(0.78, 0.90), th));
    if ((mask & 2) != 0)  v = max(v, segBar(p, float2(0.82, 0.86), float2(0.82, 0.54), th));
    if ((mask & 4) != 0)  v = max(v, segBar(p, float2(0.82, 0.46), float2(0.82, 0.14), th));
    if ((mask & 8) != 0)  v = max(v, segBar(p, float2(0.22, 0.10), float2(0.78, 0.10), th));
    if ((mask & 16) != 0) v = max(v, segBar(p, float2(0.18, 0.46), float2(0.18, 0.14), th));
    if ((mask & 32) != 0) v = max(v, segBar(p, float2(0.18, 0.86), float2(0.18, 0.54), th));
    if ((mask & 64) != 0) v = max(v, segBar(p, float2(0.22, 0.50), float2(0.78, 0.50), th));
    return v;
}

static inline int getDateDigit(constant MFilmCompositeUniforms& u, int idx) {
    switch (idx) {
        case 0: return u.dateDigits0.x;
        case 1: return u.dateDigits0.y;
        case 2: return u.dateDigits0.z;
        case 3: return u.dateDigits0.w;
        case 4: return u.dateDigits1.x;
        case 5: return u.dateDigits1.y;
        case 6: return u.dateDigits1.z;
        default: return u.dateDigits1.w;
    }
}

// ============================================================================
// Pass 1: Pre-Emulsion Optical Portrait Bokeh (Golden-Angle Disc / Swirl)
// ============================================================================
static inline float sampleBlurAmount(
    float2 uv,
    texture2d<float> maskTex,
    sampler linSampler,
    constant MFilmBokehUniforms& u
) {
    if (u.useRadial > 0.5) {
        float2 d = (uv - u.focusPoint) / max(u.aspectScale, float2(0.01));
        return smoothstep(0.18, 0.58, length(d));
    }
    // Map viewport UV into uncropped sensor UV so Vision person matte stays aligned under 1.5x/2x crop!
    float2 maskUv = clamp(uv * u.uvScale + u.uvOffset, 0.0, 1.0);
    float fg = maskTex.sample(linSampler, maskUv).r;
    return 1.0 - fg;
}

fragment float4 mfilmBokehFrag(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> inputTex [[texture(0)]],
    texture2d<float> maskTex [[texture(1)]],
    constant MFilmBokehUniforms& u [[buffer(0)]]
) {
    constexpr sampler linSampler(address::clamp_to_edge, filter::linear);
    float3 center = inputTex.sample(linSampler, in.texCoord).rgb;
    center = kInputLinearHdr ? max(center, float3(0.0)) : clamp(center, 0.0, 1.0);

    if (u.bokehRadius <= 0.0005) {
        return float4(center, 1.0);
    }

    float centerBlur = sampleBlurAmount(in.uv, maskTex, linSampler, u);
    if (centerBlur <= 0.02) {
        return float4(center, 1.0);
    }

    float radius = u.bokehRadius * centerBlur;
    float2 fromCenter = in.uv - float2(0.5);
    float radialDist = length(fromCenter);
    float swirlAngle = atan2(fromCenter.y, fromCenter.x);
    float2 tangent = float2(-sin(swirlAngle), cos(swirlAngle));
    float2 radialDir = float2(cos(swirlAngle), sin(swirlAngle));

    float3 acc = center * 0.5;
    float weightSum = 0.5;
    constexpr float GOLDEN_ANGLE = 2.39996323;
    float totalTaps = float(max(u.tapCount, 12));
    float jitter = fract(sin(dot(floor(in.uv * 1200.0), float2(12.9898, 78.233))) * 43758.5453) * 6.2831853;

    for (int i = 1; i <= 48; ++i) {
        if (i > u.tapCount) break;
        float fi = float(i);
        float r = sqrt((fi - 0.5) / totalTaps);
        float theta = fi * GOLDEN_ANGLE + jitter;
        float2 disc = float2(cos(theta), sin(theta)) * r;

        if (u.bokehSwirl > 0.5) {
            float edgeFactor = smoothstep(0.15, 0.65, radialDist);
            float tComp = dot(disc, tangent);
            float rComp = dot(disc, radialDir);
            disc = tangent * (tComp * (1.0 + 0.45 * edgeFactor)) + radialDir * (rComp * (1.0 - 0.35 * edgeFactor));
        }

        float2 sampleUv = clamp(in.uv + disc * radius * u.aspectScale, 0.001, 0.999);
        float2 sampleTex = clamp(sampleUv * u.uvScale + u.uvOffset, 0.001, 0.999);

        float sampleBlur = sampleBlurAmount(sampleUv, maskTex, linSampler, u);
        float bgGuard = smoothstep(0.05, 0.35, sampleBlur);

        float3 sCol = inputTex.sample(linSampler, sampleTex).rgb;
        sCol = kInputLinearHdr ? max(sCol, float3(0.0)) : clamp(sCol, 0.0, 1.0);
        float luma = dot(sCol, float3(0.2126, 0.7152, 0.0722));
        float bokehBoost = 1.0 + 2.2 * smoothstep(0.68, 0.98, luma);

        float w = bgGuard * bokehBoost;
        acc += sCol * w;
        weightSum += w;
    }

    float3 blurred = acc / max(weightSum, 0.001);
    float3 outCol = mix(center, blurred, smoothstep(0.02, 0.25, centerBlur));
    return float4(outCol, 1.0);
}

// ============================================================================
// Pass 2: Halation Highlight Extract
// ============================================================================
fragment float4 mfilmHalationExtractFrag(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> inputTex [[texture(0)]],
    constant MFilmHalationExtractUniforms& u [[buffer(0)]]
) {
    constexpr sampler linSampler(address::clamp_to_edge, filter::linear);
    float3 raw = inputTex.sample(linSampler, in.texCoord).rgb;
    float3 lin = kInputLinearHdr
        ? max(raw, float3(0.0)) * exp2(u.totalEv)
        : srgbToLinear(clamp(raw, 0.0, 1.0)) * exp2(u.totalEv);
    lin = min(lin, float3(16.0));
    float luma = dot(lin, float3(0.2126, 0.7152, 0.0722));
    float exceed = max(luma - u.halThr, 0.0);
    return float4(exceed, 0.0, 0.0, 1.0);
}

// ============================================================================
// Pass 3: 9-Tap Separable Halation Halo Blur
// ============================================================================
fragment float4 mfilmBlurSepFrag(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> srcTex [[texture(0)]],
    constant MFilmBlurUniforms& u [[buffer(0)]]
) {
    constexpr sampler linSampler(address::clamp_to_edge, filter::linear);
    float sum = srcTex.sample(linSampler, in.uv).r * 0.227027;
    sum += srcTex.sample(linSampler, in.uv + u.texelStep * 1.0).r * 0.1945946;
    sum += srcTex.sample(linSampler, in.uv - u.texelStep * 1.0).r * 0.1945946;
    sum += srcTex.sample(linSampler, in.uv + u.texelStep * 2.0).r * 0.1216216;
    sum += srcTex.sample(linSampler, in.uv - u.texelStep * 2.0).r * 0.1216216;
    sum += srcTex.sample(linSampler, in.uv + u.texelStep * 3.0).r * 0.054054;
    sum += srcTex.sample(linSampler, in.uv - u.texelStep * 3.0).r * 0.054054;
    sum += srcTex.sample(linSampler, in.uv + u.texelStep * 4.0).r * 0.016216;
    sum += srcTex.sample(linSampler, in.uv - u.texelStep * 4.0).r * 0.016216;
    return float4(sum, 0.0, 0.0, 1.0);
}

// ============================================================================
// Pass 4: Final M-Film Composite (Halation + Cineon 3D LUT + Clumped Grain + Peaking + Quartz Stamp)
// ============================================================================
fragment float4 mfilmCompositeFrag(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> inputTex [[texture(0)]],
    texture2d<float> halationTex [[texture(1)]],
    texture3d<float, access::read> lutTex [[texture(2)]],
    constant MFilmCompositeUniforms& u [[buffer(0)]]
) {
    constexpr sampler linSampler(address::clamp_to_edge, filter::linear);
    float3 rawSample = inputTex.sample(linSampler, in.texCoord).rgb;

    const float totalEv = u.toneParams.x;
    const float vignette = u.toneParams.y;
    const float halThr = u.toneParams.z;
    const float lutIntensity = u.toneParams.w;
    const float3 halTint = u.halTintAndStrength.xyz;
    const float halationStrength = u.halTintAndStrength.w;
    const float grainStrength = u.grainParams.x;
    const float grainSize = u.grainParams.y;
    const float isMono = u.grainParams.z;
    const float timeSeed = u.grainParams.w;
    const float2 resolution = u.overlayParams.xy;
    const float focusPeaking = u.overlayParams.z;
    const float dateStampEnabled = u.overlayParams.w;

    float3 lin;
    float3 origSrgb;
    if (kInputLinearHdr) {
        lin = max(rawSample, float3(0.0)) * exp2(totalEv);
        origSrgb = linearToSrgb(lin);
    } else {
        origSrgb = clamp(rawSample, 0.0, 1.0);
        lin = srgbToLinear(origSrgb) * exp2(totalEv);
    }
    lin = min(lin, float3(16.0));

    // Step 6: Optical Vignette
    float2 centered = (in.uv - 0.5) * 2.0;
    float vig = max(1.0 - vignette * dot(centered, centered), 0.25);

    // Step 7: Non-self-blowing Halation
    if (halationStrength > 0.001) {
        float ownLuma = dot(lin, float3(0.2126, 0.7152, 0.0722));
        float ownExceed = max(ownLuma - halThr, 0.0);
        float blurredGlow = halationTex.sample(linSampler, in.uv).r;
        float spill = max(blurredGlow - ownExceed, 0.0);
        lin = lin * vig + spill * halationStrength * halTint;
    } else {
        lin = lin * vig;
    }

    // Step 8: Cineon + Exact Tetrahedral 33^3 3D LUT
    float3 cin = cineonEncode(lin);
    float3 graded = sampleLutTetrahedral(lutTex, cin);
    float3 col = mix(origSrgb, graded, lutIntensity);

    // Step 9: Physically-Weighted Clumped Film Grain
    if (grainStrength > 0.0005) {
        float shortSide = min(resolution.x, resolution.y);
        float clumpPx = max(0.85, grainSize * (shortSide / 1400.0));
        float2 grainCoord = (in.uv * resolution) / clumpPx + float2(timeSeed * 17.3, timeSeed * 29.1);

        float l = dot(col, float3(0.2126, 0.7152, 0.0722));
        float toneW = clamp(l * (1.0 - l) * 3.6 + 0.16 * (1.0 - l) + 0.06 * l, 0.0, 1.0);

        float nLuma = clumpedNoise(grainCoord);
        float3 grainDelta;
        if (isMono > 0.5) {
            grainDelta = float3(nLuma);
        } else {
            float nR = clumpedNoise(grainCoord + float2(11.7, 3.1));
            float nB = clumpedNoise(grainCoord + float2(5.3, 19.9));
            grainDelta = mix(float3(nLuma), float3(nR, nLuma, nB), 0.35);
        }
        col = clamp(col + grainDelta * grainStrength * toneW, 0.0, 1.0);
    }

    // Optional Live Focus Peaking Overlay
    if (focusPeaking > 0.5) {
        float2 stepUv = 1.5 / max(resolution, float2(1.0));
        float lL = dot(inputTex.sample(linSampler, in.texCoord - float2(stepUv.x, 0.0)).rgb, float3(0.299, 0.587, 0.114));
        float lR = dot(inputTex.sample(linSampler, in.texCoord + float2(stepUv.x, 0.0)).rgb, float3(0.299, 0.587, 0.114));
        float lD = dot(inputTex.sample(linSampler, in.texCoord - float2(0.0, stepUv.y)).rgb, float3(0.299, 0.587, 0.114));
        float lU = dot(inputTex.sample(linSampler, in.texCoord + float2(0.0, stepUv.y)).rgb, float3(0.299, 0.587, 0.114));
        float edge = length(float2(lR - lL, lU - lD));
        float peak = smoothstep(0.11, 0.22, edge);
        col = mix(col, float3(0.925, 0.659, 0.204), peak * 0.85);
    }

    // Step 10: Optional Retro 7-Segment Quartz Date Stamp ('26 12 10) in bottom-right
    if (dateStampEnabled > 0.5) {
        float2 uvBL = float2(in.uv.x, 1.0 - in.uv.y);
        float aspect = resolution.x / max(resolution.y, 1.0);
        float stampH = 0.046;
        float stampW = (stampH * 4.4) / max(aspect, 0.5);
        float2 boxMax = float2(0.955, 0.045 + stampH);
        float2 boxMin = float2(boxMax.x - stampW, 0.045);
        if (uvBL.x >= boxMin.x && uvBL.x <= boxMax.x && uvBL.y >= boxMin.y && uvBL.y <= boxMax.y) {
            float2 local = (uvBL - boxMin) / (boxMax - boxMin);
            float slot = local.x * 8.0;
            int idx = clamp(int(floor(slot)), 0, 7);
            float2 cellUv = float2(fract(slot), local.y);
            int digit = getDateDigit(u, idx);
            float core = drawSevenSeg(digit, cellUv);
            float halo = drawSevenSeg(digit, (cellUv - 0.5) * 0.88 + 0.5) * 0.45;
            float3 ledGlow = float3(1.0, 0.30, 0.06) * halo + float3(1.0, 0.58, 0.18) * core;
            col = clamp(col + ledGlow * 0.95, 0.0, 1.0);
        }
    }

    return float4(col, 1.0);
}
