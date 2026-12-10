import XCTest
@testable import MFilmPro

final class DngRawCodecTests: XCTestCase {
    func testRoundTripWriteAndParseStacked14BitDngWithThumbnail() throws {
        let w = 8
        let h = 6
        var bayer = Data(capacity: w * h * 2)
        for i in 0..<(w * h) {
            var v = UInt16(600 + i * 25).littleEndian
            withUnsafeBytes(of: &v) { bayer.append(contentsOf: $0) }
        }

        let refMeta = ParsedDngMetadata(
            width: w,
            height: h,
            compression: 1,
            bitsPerSample: 16,
            cfaPattern: 0,
            cfaBytes: [0, 1, 1, 2],
            blackLevel: [512, 512, 512, 512],
            whiteLevel: 16383,
            asShotNeutral: [0.5, 1.0, 0.6],
            colorMatrix1: [0.85, -0.2, -0.1, -0.45, 1.3, 0.12, -0.09, 0.2, 0.58],
            colorMatrix2: nil,
            illuminant1: 21,
            illuminant2: 17,
            baselineExposure: 0.25,
            orientation: 6,
            rawOpcodeList2: nil,
            gainMap: nil,
            gainMapCols: 0,
            gainMapRows: 0,
            bayerData: nil
        )

        let thumbRgb = Data(repeating: 128, count: 16 * 12 * 3)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("mfilm_roundtrip_\(UUID().uuidString).dng")
        defer { try? FileManager.default.removeItem(at: tmp) }

        try DngRawCodec.writeStackedUncompressedDng(
            stackedBayer: bayer,
            width: w,
            height: h,
            referenceMeta: refMeta,
            thumbnailRGB: (16, 12, thumbRgb),
            orientation: 6,
            stackCount: 4,
            to: tmp
        )

        let parsed = try DngRawCodec.parseDng(data: Data(contentsOf: tmp), includePixels: true)
        XCTAssertEqual(parsed.width, w)
        XCTAssertEqual(parsed.height, h)
        XCTAssertEqual(parsed.compression, 1)
        XCTAssertEqual(parsed.bitsPerSample, 16)
        XCTAssertEqual(parsed.cfaPattern, 0)
        XCTAssertEqual(parsed.rotationDegrees, 90)
        XCTAssertEqual(parsed.blackLevel[0], 512, accuracy: 0.1)
        XCTAssertEqual(parsed.whiteLevel, 16383, accuracy: 0.1)
        XCTAssertEqual(parsed.bayerData?.count, w * h * 2)
    }
}
