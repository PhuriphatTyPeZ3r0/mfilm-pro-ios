import Foundation
import CoreGraphics

enum CaptureMode: String, Codable, CaseIterable {
    case instant = "INSTANT"
    case roll35mm = "ROLL 35MM"
}

enum BokehStyle: String, Codable, CaseIterable, Identifiable {
    case classic = "CLASSIC"
    case vintageSwirl = "SWIRL"

    var id: String { rawValue }
    var shortLabel: String { rawValue }
    var swirlFactor: Float { self == .vintageSwirl ? 1.0 : 0.0 }
}

enum DigitalCropPreset: Float, CaseIterable, Identifiable {
    case wide28mm = 1.0
    case standard42mm = 1.5
    case portrait56mm = 2.0

    var id: Float { rawValue }
    var label: String {
        switch self {
        case .wide28mm: return "1x"
        case .standard42mm: return "1.5x"
        case .portrait56mm: return "2x"
        }
    }
    var focalLabel: String {
        switch self {
        case .wide28mm: return "28mm"
        case .standard42mm: return "42mm"
        case .portrait56mm: return "56mm"
        }
    }
}

enum ProParamTab: String, CaseIterable, Identifiable {
    case iso = "ISO"
    case shutter = "S"
    case ev = "EV"
    case focus = "MF"
    case wb = "WB"
    case dof = "DOF"

    var id: String { rawValue }
}

struct RecipeConfig: Codable, Equatable {
    var lutIntensity: Float = 1.0
    var exposureTrimEv: Float = 0.0
    var halationMultiplier: Float = 1.0
    var grainMultiplier: Float = 1.0
    var vignetteStrength: Float = 0.06
    var autoScannerKey: Bool = true
    var dateStampEnabled: Bool = false
}

struct PortraitRenderParams: Codable, Equatable {
    var enabled: Bool = false
    var fStop: Float = 2.0
    var style: BokehStyle = .classic
    var focusX: Float = 0.5
    var focusY: Float = 0.45

    /// Optical Circle-of-Confusion radius in UV short-side units calibrated for 28mm f/1.8 SE 2020 lens.
    var bokehRadiusUV: Float {
        guard enabled else { return 0.0 }
        let clamped = min(max(fStop, 1.4), 8.0)
        // Map f/1.4 -> 0.044, f/2.0 -> 0.031, f/2.8 -> 0.022, f/5.6 -> 0.011, f/8.0 -> 0.007
        return 0.0616 / clamped
    }
}

struct ProCameraState: Equatable {
    var captureMode: CaptureMode = .instant
    var rawEnabled: Bool = true
    var gridEnabled: Bool = true
    var histogramEnabled: Bool = true
    var cropPreset: DigitalCropPreset = .wide28mm

    var isManualExposure: Bool = false
    var manualIso: Float = 100
    var manualShutterSec: Double = 1.0 / 125.0
    var evBias: Float = 0.0

    var isManualFocus: Bool = false
    var manualFocusPosition: Float = 0.5 // 0.0 near .. 1.0 infinity
    var focusPeakingEnabled: Bool = true

    var isManualWhiteBalance: Bool = false
    var wbKelvin: Float = 5500
    var wbTint: Float = 0

    var portrait: PortraitRenderParams = PortraitRenderParams()
    var recipe: RecipeConfig = RecipeConfig()
    var selectedParamTab: ProParamTab? = nil
}

struct LiveTelemetry: Equatable {
    var iso: Int = 64
    var shutterSec: Double = 1.0 / 125.0
    var aperture: Float = 1.8
    var lensPosition: Float = 0.8
    var oisActive: Bool = true

    var shutterLabel: String {
        if shutterSec >= 0.5 {
            return String(format: "%.1fs", shutterSec)
        }
        let denom = max(1, Int(round(1.0 / max(shutterSec, 1e-6))))
        return "1/\(denom)"
    }
}

struct CameraCapabilities: Equatable {
    var minISO: Float = 23
    var maxISO: Float = 2112
    var minShutterSec: Double = 1.0 / 45000.0
    var maxShutterSec: Double = 1.0 / 3.0
    var minEvBias: Float = -4.0
    var maxEvBias: Float = 4.0
    var supportsRaw: Bool = true
    var maxRawBracketCount: Int = 4
    var aperture: Float = 1.8
}

struct RollFrameEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let index: Int
    let fileName: String
    let isDng: Bool
    let capturedAt: Date
    let portrait: PortraitRenderParams
}

struct FilmRoll: Codable, Identifiable, Equatable {
    let id: UUID
    let stockKey: String
    let stockName: String
    let maxExposures: Int
    let createdAt: Date
    var isDeveloped: Bool
    var frames: [RollFrameEntry]
}
