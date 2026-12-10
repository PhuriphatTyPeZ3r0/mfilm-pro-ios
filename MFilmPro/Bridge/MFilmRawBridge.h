#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

@interface MFilmLinearHdrResult : NSObject
@property (nonatomic, readonly) NSInteger width;
@property (nonatomic, readonly) NSInteger height;
@property (nonatomic, readonly) NSData *rgba16FloatData;
@property (nonatomic, readonly) float scannerEv;
@end

@interface MFilmRawBridge : NSObject

/// Unpacks a 14/16-bit Bayer CVPixelBuffer (handling arbitrary bytesPerRow padding) into tightly packed uint16 Data.
+ (nullable NSData *)unpackBayerPixelBuffer:(CVPixelBufferRef)pixelBuffer
                                      width:(NSInteger *)outWidth
                                     height:(NSInteger *)outHeight;

/// Aligns & merges multiple tightly packed uint16 Bayer frames with Tukey ghost rejection.
+ (nullable NSData *)stackBayerFrames:(NSArray<NSData *> *)frames
                                width:(NSInteger)width
                               height:(NSInteger)height
                           blackLevel:(float)blackLevel
                           whiteLevel:(float)whiteLevel;

/// Demosaics tightly packed uint16 Bayer into Linear Rec.709 RGBA16Float (rotated upright) + M-Film Step 5 scanner EV.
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
                                           scaleDown:(NSInteger)scaleDown;

@end

NS_ASSUME_NONNULL_END
