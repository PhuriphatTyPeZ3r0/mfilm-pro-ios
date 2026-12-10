import XCTest
@testable import MFilmPro

final class Se2020LayoutTests: XCTestCase {
    func testSE2020ViewportFitsViewfinderAndAllControlsWithin667Pt() {
        let profile = Se2020DeviceProfile.forViewport(widthPt: 375, heightPt: 667)
        XCTAssertTrue(profile.isCompact47Inch)
        XCTAssertLessThanOrEqual(profile.ramBudgetMB, 450)
        XCTAssertGreaterThanOrEqual(profile.minHitTargetPt, 44)

        let safeAvailableHeight: CGFloat = 667 - 20 // 20 pt SE 2020 status bar, 0 pt home indicator
        let vfHeight = profile.viewfinderHeight(availableHeight: safeAvailableHeight)
        let totalVertical = profile.topBarHeightPt + vfHeight + profile.paramStripHeightPt + profile.shutterDeckHeightPt

        XCTAssertGreaterThanOrEqual(vfHeight, 460, "Viewfinder should remain near 4:3 (~493 pt) on SE 2020")
        XCTAssertLessThanOrEqual(totalVertical, safeAvailableHeight, "SE 2020 layout must never overflow 647 pt safe height")
    }
}
