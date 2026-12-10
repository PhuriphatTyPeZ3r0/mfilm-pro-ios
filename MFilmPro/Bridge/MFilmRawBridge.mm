#import "MFilmRawBridge.h"
#import "mfilm_raw_core.hpp"
#include <vector>

@implementation MFilmLinearHdrResult

- (instancetype)initWithWidth:(NSInteger)width
                       height:(NSInteger)height
                         data:(NSData *)data
                    scannerEv:(float)scannerEv {
    self = [super init];
    if (self) {
        _width = width;
        _height = height;
        _rgba16FloatData = data;
        _scannerEv = scannerEv;
    }
    return self;
}

@end

@implementation MFilmRawBridge

+ (nullable NSData *)unpackBayerPixelBuffer:(CVPixelBufferRef)pixelBuffer
                                      width:(NSInteger *)outWidth
                                     height:(NSInteger *)outHeight {
    if (!pixelBuffer) return nil;
    CVPixelBufferLockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
    const size_t w = CVPixelBufferGetWidth(pixelBuffer);
    const size_t h = CVPixelBufferGetHeight(pixelBuffer);
    const size_t stride = CVPixelBufferGetBytesPerRow(pixelBuffer);
    const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(pixelBuffer);

    NSMutableData *dst = nil;
    if (base && w > 0 && h > 0) {
        dst = [NSMutableData dataWithLength:w * h * sizeof(uint16_t)];
        mfilm::unpackBayerRowStride(
            base,
            static_cast<int>(stride),
            static_cast<int>(w),
            static_cast<int>(h),
            static_cast<uint16_t *>(dst.mutableBytes)
        );
        if (outWidth) *outWidth = static_cast<NSInteger>(w);
        if (outHeight) *outHeight = static_cast<NSInteger>(h);
    }
    CVPixelBufferUnlockBaseAddress(pixelBuffer, kCVPixelBufferLock_ReadOnly);
    return dst;
}

+ (nullable NSData *)stackBayerFrames:(NSArray<NSData *> *)frames
                                width:(NSInteger)width
                               height:(NSInteger)height
                           blackLevel:(float)blackLevel
                           whiteLevel:(float)whiteLevel {
    if (frames.count == 0 || width <= 0 || height <= 0) return nil;
    const size_t expectedBytes = static_cast<size_t>(width) * static_cast<size_t>(height) * sizeof(uint16_t);
    std::vector<const uint16_t *> ptrs;
    ptrs.reserve(frames.count);
    for (NSData *d in frames) {
        if (d.length >= expectedBytes) {
            ptrs.push_back(static_cast<const uint16_t *>(d.bytes));
        }
    }
    if (ptrs.empty()) return nil;

    NSMutableData *outData = [NSMutableData dataWithLength:expectedBytes];
    mfilm::stackBayerFrames(
        ptrs,
        static_cast<uint16_t *>(outData.mutableBytes),
        static_cast<int>(width),
        static_cast<int>(height),
        blackLevel,
        whiteLevel
    );
    return outData;
}

+ (nullable MFilmLinearHdrResult *)demosaicBayerData:(NSData *)bayerData
                                               width:(NSInteger)width
                                              height:(NSInteger)height
                                          cfaPattern:(NSInteger)cfaPattern
                                          blackLevel:(NSArray<NSNumber *> *)blackLevel
                                          whiteLevel:(float)whiteLevel
                                       wbMultipliers:(NSArray<NSNumber *> *)wbMultipliers
                                        camToLinSrgb:(NSArray<NSNumber *> *)camToLinSrgb
                                             gainMap:(nullable NSArray<NSNumber *> *)gainMap
                                             mapCols:(NSInteger)mapCols
                                             mapRows:(NSInteger)mapRows
                                     rotationDegrees:(NSInteger)rotationDegrees
                                           scaleDown:(NSInteger)scaleDown {
    const size_t expectedIn = static_cast<size_t>(width) * static_cast<size_t>(height) * sizeof(uint16_t);
    if (bayerData.length < expectedIn || blackLevel.count < 4 || wbMultipliers.count < 3 || camToLinSrgb.count < 9) {
        return nil;
    }

    float bl[4], wb[3], ccm[9];
    for (int i = 0; i < 4; ++i) bl[i] = blackLevel[i].floatValue;
    for (int i = 0; i < 3; ++i) wb[i] = wbMultipliers[i].floatValue;
    for (int i = 0; i < 9; ++i) ccm[i] = camToLinSrgb[i].floatValue;

    std::vector<float> gmVec;
    const float *gmPtr = nullptr;
    if (gainMap && mapCols > 0 && mapRows > 0 && gainMap.count >= (NSUInteger)(mapCols * mapRows * 4)) {
        gmVec.resize(static_cast<size_t>(mapCols) * static_cast<size_t>(mapRows) * 4);
        for (size_t i = 0; i < gmVec.size(); ++i) {
            gmVec[i] = gainMap[i].floatValue;
        }
        gmPtr = gmVec.data();
    }

    const int step = std::max(static_cast<int>(scaleDown), 1);
    const int dsW = static_cast<int>(width) / step;
    const int dsH = static_cast<int>(height) / step;
    if (dsW <= 0 || dsH <= 0) return nil;

    NSMutableData *outHalf = [NSMutableData dataWithLength:static_cast<size_t>(dsW) * static_cast<size_t>(dsH) * 8];
    int outW = 0, outH = 0;
    const float scannerEv = mfilm::demosaicToLinearHalfFloat(
        static_cast<const uint16_t *>(bayerData.bytes),
        static_cast<int>(width),
        static_cast<int>(height),
        static_cast<int>(cfaPattern),
        bl,
        whiteLevel,
        wb,
        ccm,
        gmPtr,
        static_cast<int>(mapCols),
        static_cast<int>(mapRows),
        static_cast<int>(rotationDegrees),
        step,
        static_cast<uint16_t *>(outHalf.mutableBytes),
        outW,
        outH
    );

    if (outW <= 0 || outH <= 0) return nil;
    return [[MFilmLinearHdrResult alloc] initWithWidth:outW height:outH data:outHalf scannerEv:scannerEv];
}

@end
