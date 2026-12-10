import CoreGraphics
import Foundation

/// Exact display, thermal, memory, and camera profile calibrated for iPhone SE (2nd gen, 2020, iPhone12,8)
/// while remaining gracefully adaptive on newer iPhones (SE 3, 13 mini, 14/15/16 series).
struct Se2020DeviceProfile: Equatable {
    let modelName: String
    let screenWidthPt: CGFloat
    let screenHeightPt: CGFloat
    let isCompact47Inch: Bool
    let ramBudgetMB: Int
    let maxExportLongEdge: Int
    let liveBokehTapCount: Int
    let exportBokehTapCount: Int
    let portraitMaskPreviewFPS: Double
    let topBarHeightPt: CGFloat
    let shutterDeckHeightPt: CGFloat
    let filmRailHeightPt: CGFloat
    let paramStripHeightPt: CGFloat
    let minHitTargetPt: CGFloat

    static let iPhoneSE2020 = Se2020DeviceProfile(
        modelName: "iPhone SE (2020)",
        screenWidthPt: 375,
        screenHeightPt: 667,
        isCompact47Inch: true,
        ramBudgetMB: 450,
        maxExportLongEdge: 4032,
        liveBokehTapCount: 24,
        exportBokehTapCount: 40,
        portraitMaskPreviewFPS: 24.0,
        topBarHeightPt: 36,
        shutterDeckHeightPt: 72,
        filmRailHeightPt: 30,
        paramStripHeightPt: 38,
        minHitTargetPt: 44
    )

    static func forViewport(widthPt: CGFloat, heightPt: CGFloat) -> Se2020DeviceProfile {
        let compact = heightPt <= 700
        if compact {
            return Se2020DeviceProfile(
                modelName: "iPhone SE (4.7\" Compact)",
                screenWidthPt: widthPt,
                screenHeightPt: heightPt,
                isCompact47Inch: true,
                ramBudgetMB: 450,
                maxExportLongEdge: 4032,
                liveBokehTapCount: 24,
                exportBokehTapCount: 40,
                portraitMaskPreviewFPS: 24.0,
                topBarHeightPt: 36,
                shutterDeckHeightPt: 72,
                filmRailHeightPt: 30,
                paramStripHeightPt: 38,
                minHitTargetPt: 44
            )
        }
        return Se2020DeviceProfile(
            modelName: "iPhone (Adaptive)",
            screenWidthPt: widthPt,
            screenHeightPt: heightPt,
            isCompact47Inch: false,
            ramBudgetMB: 650,
            maxExportLongEdge: 4032,
            liveBokehTapCount: 32,
            exportBokehTapCount: 44,
            portraitMaskPreviewFPS: 30.0,
            topBarHeightPt: 42,
            shutterDeckHeightPt: 88,
            filmRailHeightPt: 36,
            paramStripHeightPt: 44,
            minHitTargetPt: 44
        )
    }

    /// Computes exact 4:3 viewfinder rect height & ensures bottom controls never clip on 375x667 pt!
    func viewfinderHeight(availableHeight: CGFloat) -> CGFloat {
        let ideal43 = screenWidthPt * (4.0 / 3.0) // 500 pt on 375 pt width
        let requiredChrome = topBarHeightPt + shutterDeckHeightPt + paramStripHeightPt + 8
        let maxFit = max(availableHeight - requiredChrome, 240)
        // On 375x667 (available ~647 pt), ideal43 = 500 pt and maxFit = 493 pt:
        // Film stock rail floats translucently over bottom edge of viewfinder on 4.7" SE 2020!
        return min(ideal43, maxFit)
    }
}
