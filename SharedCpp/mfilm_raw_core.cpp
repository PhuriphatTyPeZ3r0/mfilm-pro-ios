#include "mfilm_raw_core.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>

namespace mfilm {

namespace {

inline int clampi(int v, int lo, int hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

inline float clampf(float v, float lo, float hi) {
    return v < lo ? lo : (v > hi ? hi : v);
}

// 0 = RGGB, 1 = GRBG, 2 = GBRG, 3 = BGGR
// Returns subChannel: 0 = R, 1 = Gr, 2 = Gb, 3 = B
inline int cfaSubChannel(int x, int y, int cfaPattern) {
    const int p = ((y & 1) << 1) | (x & 1);
    switch (cfaPattern) {
        case 0: // RGGB
            return p;
        case 1: // GRBG
            { static const int lut[4] = {1, 0, 3, 2}; return lut[p]; }
        case 2: // GBRG
            { static const int lut[4] = {2, 3, 0, 1}; return lut[p]; }
        case 3: // BGGR
        default:
            { static const int lut[4] = {3, 2, 1, 0}; return lut[p]; }
    }
}

inline float sampleGainMap(
    const float* gainMap,
    int mapCols,
    int mapRows,
    int subChan,
    float u,
    float v
) {
    if (!gainMap || mapCols <= 0 || mapRows <= 0) return 1.0f;
    const float fx = clampf(u, 0.0f, 1.0f) * static_cast<float>(mapCols - 1);
    const float fy = clampf(v, 0.0f, 1.0f) * static_cast<float>(mapRows - 1);
    const int x0 = clampi(static_cast<int>(fx), 0, mapCols - 1);
    const int y0 = clampi(static_cast<int>(fy), 0, mapRows - 1);
    const int x1 = std::min(x0 + 1, mapCols - 1);
    const int y1 = std::min(y0 + 1, mapRows - 1);
    const float tx = fx - x0;
    const float ty = fy - y0;

    auto at = [&](int cx, int cy) {
        return gainMap[(cy * mapCols + cx) * 4 + subChan];
    };
    const float g0 = at(x0, y0) * (1.0f - tx) + at(x1, y0) * tx;
    const float g1 = at(x0, y1) * (1.0f - tx) + at(x1, y1) * tx;
    return clampf(g0 * (1.0f - ty) + g1 * ty, 0.25f, 8.0f);
}

} // namespace

uint16_t floatToHalf(float value) {
    if (!(value == value)) return 0; // NaN -> 0
    if (value <= 0.0f) return 0;
    if (value > 65504.0f) value = 65504.0f;

    uint32_t bits = 0;
    std::memcpy(&bits, &value, sizeof(bits));
    const uint32_t sign = (bits >> 16) & 0x8000u;
    const int32_t exp = static_cast<int32_t>((bits >> 23) & 0xFFu) - 127 + 15;
    uint32_t mant = bits & 0x7FFFFFu;

    if (exp <= 0) {
        if (exp < -10) return static_cast<uint16_t>(sign);
        mant |= 0x800000u;
        const uint32_t shift = static_cast<uint32_t>(14 - exp);
        return static_cast<uint16_t>(sign | (mant >> shift));
    } else if (exp >= 31) {
        return static_cast<uint16_t>(sign | 0x7BFFu);
    }
    return static_cast<uint16_t>(sign | (static_cast<uint32_t>(exp) << 10) | (mant >> 13));
}

float halfToFloat(uint16_t h) {
    const uint32_t sign = static_cast<uint32_t>(h & 0x8000u) << 16;
    const uint32_t exp = (h >> 10) & 0x1Fu;
    const uint32_t mant = h & 0x03FFu;
    uint32_t bits = 0;
    if (exp == 0) {
        if (mant == 0) {
            bits = sign;
        } else {
            // Subnormal half-float
            float f = static_cast<float>(mant) / 1024.0f * std::ldexp(1.0f, -14);
            return sign ? -f : f;
        }
    } else if (exp == 31) {
        bits = sign | 0x7F800000u | (mant << 13);
    } else {
        bits = sign | ((exp + 112u) << 23) | (mant << 13);
    }
    float out = 0.0f;
    std::memcpy(&out, &bits, sizeof(out));
    return out;
}

void unpackBayerRowStride(
    const uint8_t* src,
    int bytesPerRow,
    int width,
    int height,
    uint16_t* dst
) {
    if (!src || !dst || width <= 0 || height <= 0) return;
    const int rowBytes = width * 2;
    if (bytesPerRow == rowBytes) {
        std::memcpy(dst, src, static_cast<size_t>(rowBytes) * height);
        return;
    }
    for (int y = 0; y < height; ++y) {
        std::memcpy(dst + static_cast<size_t>(y) * width, src + static_cast<size_t>(y) * bytesPerRow, rowBytes);
    }
}

void stackBayerFrames(
    const std::vector<const uint16_t*>& frames,
    uint16_t* outBayer,
    int width,
    int height,
    float blackLevel,
    float whiteLevel
) {
    const int nFrames = static_cast<int>(frames.size());
    if (nFrames <= 0 || !outBayer || width <= 0 || height <= 0) return;
    const uint16_t* ref = frames[0];
    if (nFrames == 1) {
        std::memcpy(outBayer, ref, static_cast<size_t>(width) * height * sizeof(uint16_t));
        return;
    }

    const float range = std::max(whiteLevel - blackLevel, 256.0f);
    const int maxVal = static_cast<int>(whiteLevel);

    std::vector<int> shiftX(nFrames, 0);
    std::vector<int> shiftY(nFrames, 0);

    const int margin = std::min({64, width / 4, height / 4});
    const int xStart = std::max(margin, 20);
    const int xEnd = std::max(width - xStart, xStart + 2);
    const int yStart = std::max(margin, 20);
    const int yEnd = std::max(height - yStart, yStart + 2);

    if (width > 64 && height > 64) {
        for (int f = 1; f < nFrames; ++f) {
            const uint16_t* alt = frames[f];
            int bestDx = 0, bestDy = 0;
            int64_t bestCost = std::numeric_limits<int64_t>::max();

            // Coarse search [-16..+16] step 4 (even steps preserve 2x2 Bayer CFA phase!)
            for (int dy = -16; dy <= 16; dy += 4) {
                for (int dx = -16; dx <= 16; dx += 4) {
                    int64_t cost = 0;
                    for (int y = yStart; y < yEnd; y += 16) {
                        const uint16_t* rRow = ref + static_cast<size_t>(y) * width;
                        const uint16_t* aRow = alt + static_cast<size_t>(y + dy) * width;
                        for (int x = xStart; x < xEnd; x += 16) {
                            int d = static_cast<int>(rRow[x]) - static_cast<int>(aRow[x + dx]);
                            cost += d < 0 ? -d : d;
                        }
                    }
                    if (cost < bestCost) {
                        bestCost = cost;
                        bestDx = dx;
                        bestDy = dy;
                    }
                }
            }

            // Fine search [-2, 0, +2] around coarse optimum
            int refineDx = bestDx, refineDy = bestDy;
            bestCost = std::numeric_limits<int64_t>::max();
            for (int dy = bestDy - 2; dy <= bestDy + 2; dy += 2) {
                for (int dx = bestDx - 2; dx <= bestDx + 2; dx += 2) {
                    int64_t cost = 0;
                    for (int y = yStart; y < yEnd; y += 8) {
                        const uint16_t* rRow = ref + static_cast<size_t>(y) * width;
                        const uint16_t* aRow = alt + static_cast<size_t>(y + dy) * width;
                        for (int x = xStart; x < xEnd; x += 8) {
                            int d = static_cast<int>(rRow[x]) - static_cast<int>(aRow[x + dx]);
                            cost += d < 0 ? -d : d;
                        }
                    }
                    if (cost < bestCost) {
                        bestCost = cost;
                        refineDx = dx;
                        refineDy = dy;
                    }
                }
            }
            shiftX[f] = refineDx;
            shiftY[f] = refineDy;
        }
    }

    const float readNoise = range * 0.014f;

    for (int y = 0; y < height; ++y) {
        const size_t rowOff = static_cast<size_t>(y) * width;
        const uint16_t* refRow = ref + rowOff;
        uint16_t* outRow = outBayer + rowOff;

        for (int x = 0; x < width; ++x) {
            const float rVal = static_cast<float>(refRow[x]);
            const float sig = std::max(rVal - blackLevel, 0.0f);
            const float thr = readNoise + 0.085f * std::sqrt(sig * range);
            const float invThr = 1.0f / std::max(thr, 8.0f);

            float sum = rVal;
            float wSum = 1.0f;

            for (int f = 1; f < nFrames; ++f) {
                const int sx = x + shiftX[f];
                const int sy = y + shiftY[f];
                if (sx < 0 || sx >= width || sy < 0 || sy >= height) continue;
                const float aVal = static_cast<float>(frames[f][static_cast<size_t>(sy) * width + sx]);
                const float diff = std::fabs(aVal - rVal);
                const float u = diff * invThr;
                if (u < 1.0f) {
                    const float t = 1.0f - u * u;
                    const float weight = t * t;
                    sum += aVal * weight;
                    wSum += weight;
                }
            }

            const int merged = static_cast<int>(sum / wSum + 0.5f);
            outRow[x] = static_cast<uint16_t>(clampi(merged, 0, maxVal));
        }
    }
}

float demosaicToLinearHalfFloat(
    const uint16_t* bayer,
    int srcW,
    int srcH,
    int cfaPattern,
    const float blackLevel[4],
    float whiteLevel,
    const float wbMultipliers[3],
    const float camToLinSrgb[9],
    const float* gainMap,
    int mapCols,
    int mapRows,
    int rotationDegrees,
    int scaleDown,
    uint16_t* outHalfRgba,
    int& outW,
    int& outH
) {
    const size_t count = static_cast<size_t>(srcW) * srcH;
    std::vector<float> norm(count);

    const float minWb = std::min({wbMultipliers[0], wbMultipliers[1], wbMultipliers[2]});
    const float clipLevel = (minWb > 0.05f && minWb < 1.0f) ? minWb : 1.0f;

    const float invW = 1.0f / static_cast<float>(std::max(srcW - 1, 1));
    const float invH = 1.0f / static_cast<float>(std::max(srcH - 1, 1));

    for (int y = 0; y < srcH; ++y) {
        const float v = static_cast<float>(y) * invH;
        const size_t row = static_cast<size_t>(y) * srcW;
        for (int x = 0; x < srcW; ++x) {
            const int sc = cfaSubChannel(x, y, cfaPattern);
            const float bl = blackLevel[sc];
            const float denom = std::max(whiteLevel - bl, 1.0f);
            float val = (static_cast<float>(bayer[row + x]) - bl) / denom;
            if (val < 0.0f) val = 0.0f;
            if (gainMap) {
                val *= sampleGainMap(gainMap, mapCols, mapRows, sc, static_cast<float>(x) * invW, v);
            }
            const int rgbIdx = (sc == 0) ? 0 : (sc == 3 ? 2 : 1);
            val *= wbMultipliers[rgbIdx];
            // M-Film Step 3 neutral highlight clip: saturated channels stay pure white (zero magenta!)
            if (val > clipLevel) val = clipLevel;
            norm[row + x] = val;
        }
    }

    auto px = [&](int x, int y) -> float {
        return norm[static_cast<size_t>(clampi(y, 0, srcH - 1)) * srcW + clampi(x, 0, srcW - 1)];
    };

    const int step = std::max(scaleDown, 1);
    const int dsW = srcW / step;
    const int dsH = srcH / step;
    const bool swapWH = (rotationDegrees == 90 || rotationDegrees == 270);
    outW = swapWH ? dsH : dsW;
    outH = swapWH ? dsW : dsH;

    double logLumaSum = 0.0;
    int64_t logLumaCount = 0;

    for (int dy = 0; dy < dsH; ++dy) {
        const int y = dy * step;
        for (int dx = 0; dx < dsW; ++dx) {
            const int x = dx * step;
            const int sc = cfaSubChannel(x, y, cfaPattern);
            const float c = px(x, y);

            float r, g, b;
            if (sc == 0 || sc == 3) {
                const float gEst = (
                    4.0f * c
                    + 2.0f * (px(x - 1, y) + px(x + 1, y) + px(x, y - 1) + px(x, y + 1))
                    - (px(x - 2, y) + px(x + 2, y) + px(x, y - 2) + px(x, y + 2))
                ) * 0.125f;

                const float oppEst = (
                    6.0f * c
                    + 2.0f * (px(x - 1, y - 1) + px(x + 1, y - 1) + px(x - 1, y + 1) + px(x + 1, y + 1))
                    - 1.5f * (px(x - 2, y) + px(x + 2, y) + px(x, y - 2) + px(x, y + 2))
                ) * 0.125f;

                if (sc == 0) {
                    r = c;
                    g = std::max(gEst, 0.0f);
                    b = std::max(oppEst, 0.0f);
                } else {
                    r = std::max(oppEst, 0.0f);
                    g = std::max(gEst, 0.0f);
                    b = c;
                }
            } else {
                const float horiz = (
                    5.0f * c
                    + 4.0f * (px(x - 1, y) + px(x + 1, y))
                    - (px(x - 2, y) + px(x + 2, y) + px(x - 1, y - 1) + px(x + 1, y - 1) + px(x - 1, y + 1) + px(x + 1, y + 1))
                    + 0.5f * (px(x, y - 2) + px(x, y + 2))
                ) * 0.125f;

                const float vert = (
                    5.0f * c
                    + 4.0f * (px(x, y - 1) + px(x, y + 1))
                    - (px(x, y - 2) + px(x, y + 2) + px(x - 1, y - 1) + px(x + 1, y - 1) + px(x - 1, y + 1) + px(x + 1, y + 1))
                    + 0.5f * (px(x - 2, y) + px(x + 2, y))
                ) * 0.125f;

                g = c;
                if (sc == 1) {
                    r = std::max(horiz, 0.0f);
                    b = std::max(vert, 0.0f);
                } else {
                    r = std::max(vert, 0.0f);
                    b = std::max(horiz, 0.0f);
                }
            }

            float lr = camToLinSrgb[0] * r + camToLinSrgb[1] * g + camToLinSrgb[2] * b;
            float lg = camToLinSrgb[3] * r + camToLinSrgb[4] * g + camToLinSrgb[5] * b;
            float lb = camToLinSrgb[6] * r + camToLinSrgb[7] * g + camToLinSrgb[8] * b;

            lr = clampf(lr, 0.0f, 16.0f);
            lg = clampf(lg, 0.0f, 16.0f);
            lb = clampf(lb, 0.0f, 16.0f);

            if (((dx & 15) == 0) && ((dy & 15) == 0)) {
                double luma = 0.2126 * lr + 0.7152 * lg + 0.0722 * lb;
                if (luma > 1.0) luma = 1.0;
                logLumaSum += std::log(luma + 0.0001);
                ++logLumaCount;
            }

            int ox, oy;
            switch (rotationDegrees) {
                case 90:
                    ox = dsH - 1 - dy;
                    oy = dx;
                    break;
                case 180:
                    ox = dsW - 1 - dx;
                    oy = dsH - 1 - dy;
                    break;
                case 270:
                    ox = dy;
                    oy = dsW - 1 - dx;
                    break;
                default:
                    ox = dx;
                    oy = dy;
                    break;
            }

            const size_t outIdx = (static_cast<size_t>(oy) * outW + ox) * 4;
            outHalfRgba[outIdx + 0] = floatToHalf(lr);
            outHalfRgba[outIdx + 1] = floatToHalf(lg);
            outHalfRgba[outIdx + 2] = floatToHalf(lb);
            outHalfRgba[outIdx + 3] = 0x3C00u; // 1.0 half-float
        }
    }

    if (logLumaCount <= 0) return 0.0f;
    const double key = std::exp(logLumaSum / static_cast<double>(logLumaCount));
    const double ev = std::log2(0.11 / key);
    return clampf(static_cast<float>(ev), -2.0f, 3.5f);
}

} // namespace mfilm
