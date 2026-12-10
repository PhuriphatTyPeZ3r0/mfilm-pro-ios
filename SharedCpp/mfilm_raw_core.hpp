#pragma once

#include <cstdint>
#include <vector>

namespace mfilm {

// Converts IEEE-754 float32 to IEEE-754 binary16 (half-float) for Metal MTLPixelFormatRGBA16Float / GL_RGBA16F.
uint16_t floatToHalf(float value);

// Converts IEEE-754 binary16 (half-float) back to float32 (useful for verification & CPU inspection).
float halfToFloat(uint16_t h);

// Unpacks a 16-bit Bayer plane with arbitrary bytesPerRow stride (e.g. iOS CVPixelBuffer 14Bayer)
// into a tightly packed [width * height] uint16 buffer.
void unpackBayerRowStride(
    const uint8_t* src,
    int bytesPerRow,
    int width,
    int height,
    uint16_t* dst
);

// Aligns (even-step CFA-phase-preserving) & merges multiple 16-bit Bayer frames using
// shot-noise-adaptive Tukey biweight ghost rejection.
void stackBayerFrames(
    const std::vector<const uint16_t*>& frames,
    uint16_t* outBayer,
    int width,
    int height,
    float blackLevel,
    float whiteLevel
);

// Exact M-Film Steps 1-5 linear RAW demosaic:
// Black/White normalization -> 4-channel Lens Shading GainMap -> Camera WB -> Neutral Highlight Clip
// -> Malvar-He-Cutler 5x5 gradient-corrected demosaic -> Camera->Linear Rec.709 3x3 CCM
// -> Upright rotation (0/90/180/270 CW) -> RGBA16F output buffer.
// Returns M-Film Step 5 log-average linear luminance key EV.
float demosaicToLinearHalfFloat(
    const uint16_t* bayer,
    int srcW,
    int srcH,
    int cfaPattern,               // 0=RGGB, 1=GRBG, 2=GBRG, 3=BGGR
    const float blackLevel[4],    // [R, Gr, Gb, B]
    float whiteLevel,             // e.g. 4095 (12-bit) or 16383 (14-bit iOS)
    const float wbMultipliers[3], // [R, G, B]
    const float camToLinSrgb[9],  // 3x3 row-major sensor RGB -> linear Rec.709
    const float* gainMap,         // nullable [mapRows * mapCols * 4] (R, Gr, Gb, B)
    int mapCols,
    int mapRows,
    int rotationDegrees,          // 0, 90, 180, 270 clockwise
    int scaleDown,                // 1 = full res, 2 = half res
    uint16_t* outHalfRgba,        // [outW * outH * 4]
    int& outW,
    int& outH
);

} // namespace mfilm
