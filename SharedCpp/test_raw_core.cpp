#include "mfilm_raw_core.hpp"

#include <cassert>
#include <cmath>
#include <cstdio>
#include <random>
#include <vector>

static void testUnpackBayerRowStride() {
    const int w = 6;
    const int h = 4;
    const int paddedStride = 16; // 12 bytes pixel data + 4 bytes iOS CVPixelBuffer padding
    std::vector<uint8_t> src(paddedStride * h, 0xEE);
    for (int y = 0; y < h; ++y) {
        auto* row = reinterpret_cast<uint16_t*>(src.data() + y * paddedStride);
        for (int x = 0; x < w; ++x) {
            row[x] = static_cast<uint16_t>(1000 + y * 100 + x);
        }
    }
    std::vector<uint16_t> dst(w * h, 0);
    mfilm::unpackBayerRowStride(src.data(), paddedStride, w, h, dst.data());
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            uint16_t expected = static_cast<uint16_t>(1000 + y * 100 + x);
            assert(dst[y * w + x] == expected);
        }
    }
    std::printf("[PASS] testUnpackBayerRowStride\n");
}

static void testStackBayerNoiseReductionAndGhostRejection() {
    const int w = 160;
    const int h = 160;
    const float black = 512.0f;
    const float white = 16383.0f; // 14-bit iOS Bayer RAW
    const uint16_t trueShadow = 1000;

    std::mt19937 rng(42);
    std::normal_distribution<float> noise(0.0f, 35.0f);

    std::vector<std::vector<uint16_t>> frames(4, std::vector<uint16_t>(w * h));
    for (int f = 0; f < 4; ++f) {
        for (int i = 0; i < w * h; ++i) {
            int v = static_cast<int>(std::round(trueShadow + noise(rng)));
            frames[f][i] = static_cast<uint16_t>(std::max(0, std::min(16383, v)));
        }
    }
    // Inject a bright moving ghost object into frame 2 ONLY (center 20x20 block)
    for (int y = 70; y < 90; ++y) {
        for (int x = 70; x < 90; ++x) {
            frames[2][y * w + x] = 14000;
        }
    }

    std::vector<const uint16_t*> ptrs = {
        frames[0].data(), frames[1].data(), frames[2].data(), frames[3].data()
    };
    std::vector<uint16_t> stacked(w * h, 0);
    mfilm::stackBayerFrames(ptrs, stacked.data(), w, h, black, white);

    // Compute variance outside ghost region: single frame vs 4x stacked
    auto variance = [&](const std::vector<uint16_t>& buf) {
        double sumSq = 0.0;
        int n = 0;
        for (int y = 10; y < 60; ++y) {
            for (int x = 10; x < 60; ++x) {
                double d = static_cast<double>(buf[y * w + x]) - trueShadow;
                sumSq += d * d;
                ++n;
            }
        }
        return sumSq / n;
    };

    double varSingle = variance(frames[0]);
    double varStacked = variance(stacked);
    assert(varStacked < varSingle * 0.55); // >45% variance reduction!

    // Ghost center must stay near trueShadow (1000), NOT averaged up to (1000*3 + 14000)/4 = 4250!
    double ghostMean = 0.0;
    for (int y = 72; y < 88; ++y) {
        for (int x = 72; x < 88; ++x) {
            ghostMean += stacked[y * w + x];
        }
    }
    ghostMean /= (16 * 16);
    assert(std::fabs(ghostMean - trueShadow) < 60.0);
    std::printf("[PASS] testStackBayerNoiseReductionAndGhostRejection (var %.1f -> %.1f, ghostMean=%.1f)\n",
                varSingle, varStacked, ghostMean);
}

static void testDemosaic14BitNeutralHighlightClipAndRotation() {
    const int w = 16;
    const int h = 12;
    const float black[4] = {512.0f, 512.0f, 512.0f, 512.0f};
    const float white = 16383.0f; // 14-bit iOS Bayer
    const float wb[3] = {2.1f, 1.0f, 1.7f};
    const float identityCcm[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};

    // Saturated sensor highlight across entire frame -> must clip to neutral white (R == G == B == 1.0, NO magenta!)
    std::vector<uint16_t> bayer(w * h, 16383);
    std::vector<uint16_t> outHalf(w * h * 4, 0);
    int outW = 0, outH = 0;

    mfilm::demosaicToLinearHalfFloat(
        bayer.data(), w, h, 0 /* RGGB */,
        black, white, wb, identityCcm,
        nullptr, 0, 0,
        90 /* CW rotation */, 1,
        outHalf.data(), outW, outH
    );

    assert(outW == h); // 12
    assert(outH == w); // 16

    // Center pixel must be neutral white (1.0, 1.0, 1.0)
    int idx = (outH / 2 * outW + outW / 2) * 4;
    float r = mfilm::halfToFloat(outHalf[idx + 0]);
    float g = mfilm::halfToFloat(outHalf[idx + 1]);
    float b = mfilm::halfToFloat(outHalf[idx + 2]);
    assert(std::fabs(r - 1.0f) < 0.02f);
    assert(std::fabs(g - 1.0f) < 0.02f);
    assert(std::fabs(b - 1.0f) < 0.02f);
    std::printf("[PASS] testDemosaic14BitNeutralHighlightClipAndRotation (RGB=%.3f,%.3f,%.3f, %dx%d)\n",
                r, g, b, outW, outH);
}

int main() {
    testUnpackBayerRowStride();
    testStackBayerNoiseReductionAndGhostRejection();
    testDemosaic14BitNeutralHighlightClipAndRotation();
    std::printf("ALL C++17 RAW CORE TESTS PASSED!\n");
    return 0;
}
