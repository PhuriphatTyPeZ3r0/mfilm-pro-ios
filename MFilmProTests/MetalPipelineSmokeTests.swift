import Metal
import XCTest
@testable import MFilmPro

final class MetalPipelineSmokeTests: XCTestCase {
    func testQuartzDateDigitsEncodeYearMonthDay() {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 12
        comps.day = 9
        let date = Calendar(identifier: .gregorian).date(from: comps)!
        let (d0, d1) = QuartzDateDigits.encode(date)
        XCTAssertEqual(d0, SIMD4<Int32>(-2, 2, 6, -1))
        XCTAssertEqual(d1, SIMD4<Int32>(1, 2, 0, 9))
    }

    func testMetalShadersAnd3DLutLoadWhenGpuAvailable() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU on headless runner")
        }
        let bundle = try MetalShaderBundle(device: device, pixelFormat: .rgba8Unorm)
        XCTAssertNotNil(bundle.compositeHdrPipeline)

        let loader = Lut3DLoader(device: device)
        let stocks = try FilmCatalog.loadBundled(bundle: FilmCatalog.resourceBundle)
        let tex = try loader.texture(for: stocks[0], bundle: FilmCatalog.resourceBundle)
        XCTAssertEqual(tex.textureType, .type3D)
        XCTAssertEqual(tex.width, 33)
        XCTAssertEqual(tex.height, 33)
        XCTAssertEqual(tex.depth, 33)
    }
}
