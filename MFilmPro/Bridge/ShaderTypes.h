#pragma once

#include <simd/simd.h>

typedef struct {
    simd_float2 uvScale;
    simd_float2 uvOffset;
} MFilmTransformUniforms;

typedef struct {
    float bokehRadius;
    float bokehSwirl;
    float useRadial;
    int32_t tapCount;
    simd_float2 focusPoint;
    simd_float2 aspectScale;
    simd_float2 uvScale;
    simd_float2 uvOffset;
} MFilmBokehUniforms;

typedef struct {
    float totalEv;
    float halThr;
} MFilmHalationExtractUniforms;

typedef struct {
    simd_float2 texelStep;
} MFilmBlurUniforms;

typedef struct {
    simd_float4 halTintAndStrength; // xyz = halTint, w = halationStrength
    simd_float4 toneParams;         // x = totalEv, y = vignette, z = halThr, w = lutIntensity
    simd_float4 grainParams;        // x = grainStrength, y = grainSize, z = isMono, w = timeSeed
    simd_float4 overlayParams;      // x = resX, y = resY, z = focusPeaking, w = dateStampEnabled
    simd_int4 dateDigits0;          // digits 0..3
    simd_int4 dateDigits1;          // digits 4..7
} MFilmCompositeUniforms;
