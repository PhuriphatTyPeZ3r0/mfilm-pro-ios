import XCTest
@testable import MFilmPro

final class DngColorMathTests: XCTestCase {
    func testNeutralCameraWhiteMapsToLinearSrgbWhite() {
        let appleD65Matrix: [Float] = [
            0.842, -0.214, -0.098,
            -0.482, 1.318, 0.142,
            -0.088, 0.212, 0.562,
        ]
        let camToLin = DngColorMath.computeCameraToLinearSrgb(xyzD50ToCam: appleD65Matrix)
        XCTAssertEqual(camToLin[0] + camToLin[1] + camToLin[2], 1.0, accuracy: 0.005)
        XCTAssertEqual(camToLin[3] + camToLin[4] + camToLin[5], 1.0, accuracy: 0.005)
        XCTAssertEqual(camToLin[6] + camToLin[7] + camToLin[8], 1.0, accuracy: 0.005)
    }

    func testAsShotNeutralProducesPositiveWbMultipliers() {
        let wb = DngColorMath.neutralToWbMultipliers(asShotNeutral: [0.48, 1.0, 0.62])
        XCTAssertEqual(wb[1], 1.0, accuracy: 1e-5)
        XCTAssertGreaterThan(wb[0], 2.0)
        XCTAssertGreaterThan(wb[2], 1.5)
    }
}
