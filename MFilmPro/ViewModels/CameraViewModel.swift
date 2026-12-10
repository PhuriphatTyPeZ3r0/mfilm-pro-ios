import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Metal
import SwiftUI
import UIKit

@MainActor
final class CameraViewModel: ObservableObject {
    @Published private(set) var stocks: [FilmStock] = []
    @Published var selectedStock: FilmStock?
    @Published var cameraState = ProCameraState()
    @Published private(set) var telemetry = LiveTelemetry()
    @Published private(set) var capabilities = CameraCapabilities()
    @Published private(set) var histogramBins: [Float] = Array(repeating: 0, count: 64)
    @Published private(set) var isCapturing = false
    @Published private(set) var isDevelopingRoll = false
    @Published var statusBanner: String?
    @Published var errorMessage: String?
    @Published var cameraAuthorized = false
    @Published var lastSavedThumbnail: UIImage?

    let cameraController = ProAVCameraController()
    let metalPipeline: MetalFilmPipeline?
    let offscreenDeveloper: OffscreenMetalDeveloper?
    let portraitEngine: PortraitSegmentationEngine?
    let darkroomStore = DarkroomStore()

    private let histogramAnalyzer = HistogramAnalyzer()
    private var deviceProfile = Se2020DeviceProfile.iPhoneSE2020
    private var bannerClearTask: Task<Void, Never>?

    init() {
        let device = MTLCreateSystemDefaultDevice()
        self.metalPipeline = MetalFilmPipeline(device: device)
        self.offscreenDeveloper = OffscreenMetalDeveloper(device: device)
        self.portraitEngine = PortraitSegmentationEngine(device: device)

        loadCatalog()
        wireCallbacks()
    }

    private func loadCatalog() {
        do {
            let loaded = try FilmCatalog.loadBundled()
            stocks = loaded
            selectedStock = loaded.first(where: { $0.key == "portra400" }) ?? loaded.first
            syncPipelineState()
        } catch {
            errorMessage = "Catalog load error: \(error.localizedDescription)"
        }
    }

    private func wireCallbacks() {
        cameraController.onPreviewFrame = { [weak self] pb in
            guard let self else { return }
            self.metalPipeline?.pushCameraFrame(pb)

            if let bins = self.histogramAnalyzer.analyzeIfDue(pb) {
                Task { @MainActor [weak self] in
                    self?.histogramBins = bins
                }
            }

            // Lock-guarded preview segmentation directly on videoQueue (zero 60fps @MainActor Task spam!)
            self.portraitEngine?.estimatePreviewMaskIfEnabled(pixelBuffer: pb) { [weak self] tex, hasSub in
                self?.metalPipeline?.pushPortraitMask(tex, hasSubject: hasSub)
            }
        }

        cameraController.onTelemetry = { [weak self] t in
            Task { @MainActor in
                self?.telemetry = t
            }
        }

        cameraController.onCapabilities = { [weak self] caps in
            Task { @MainActor in
                self?.capabilities = caps
                if !caps.supportsRaw {
                    self?.cameraState.rawEnabled = false
                }
            }
        }

        cameraController.onError = { [weak self] msg in
            Task { @MainActor in
                self?.errorMessage = msg
            }
        }
    }

    func onAppear(viewportSize: CGSize) {
        deviceProfile = Se2020DeviceProfile.forViewport(widthPt: viewportSize.width, heightPt: viewportSize.height)
        syncPipelineState()
        requestCameraAndStart()
    }

    func onDisappear() {
        cameraController.stop()
    }

    func requestCameraAndStart() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAuthorized = true
            cameraController.start()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                Task { @MainActor [weak self] in
                    self?.cameraAuthorized = granted
                    if granted {
                        self?.cameraController.start()
                    } else {
                        self?.errorMessage = "Camera permission is required in iOS Settings."
                    }
                }
            }
        default:
            cameraAuthorized = false
            errorMessage = "Camera permission denied. Enable access in iOS Settings → M·Film Pro."
        }
    }

    func selectStock(_ stock: FilmStock) {
        selectedStock = stock
        triggerHaptic(.light)
        syncPipelineState()
    }

    func updateState(_ mutate: (inout ProCameraState) -> Void) {
        mutate(&cameraState)
        syncPipelineState()
        cameraController.updateControls(cameraState)
    }

    func tapToFocus(normalizedPoint: CGPoint) {
        updateState { s in
            s.isManualFocus = false
            s.portrait.focusX = Float(normalizedPoint.x)
            s.portrait.focusY = Float(normalizedPoint.y)
        }
        cameraController.triggerTapFocus(normalizedPoint: normalizedPoint)
        triggerHaptic(.light)
    }

    func syncPipelineState() {
        guard let stock = selectedStock else { return }
        portraitEngine?.setPreviewEnabled(cameraState.portrait.enabled, maxFPS: deviceProfile.portraitMaskPreviewFPS)
        metalPipeline?.update(stock: stock, state: cameraState, profile: deviceProfile)
    }

    // MARK: - Shutter Capture (Instant Linear HDR RAW + 35mm Roll Mode)

    func capturePhoto() {
        guard !isCapturing, let stock = selectedStock else { return }
        isCapturing = true
        triggerHaptic(.heavy)

        let stateSnap = cameraState
        let wantRaw = stateSnap.rawEnabled && capabilities.supportsRaw
        let stamp = PhotoLibrarySaver.makeTimestampString()
        let baseName = "MFilm_\(stock.shortName)_\(stamp)"

        Task {
            defer { isCapturing = false }
            do {
                if stateSnap.captureMode == .roll35mm {
                    let roll = darkroomStore.ensureActiveRoll(for: stock)
                    let rollDir = darkroomStore.rollDirectory(for: roll)
                    let rawURL = wantRaw ? rollDir.appendingPathComponent("\(baseName).dng") : nil
                    let captured = try await cameraController.captureStill(rawOutputURL: rawURL, wantMultiFrameRaw: true)

                    if let savedRaw = captured.rawDngURL {
                        darkroomStore.appendFrame(
                            to: roll.id,
                            fileName: savedRaw.lastPathComponent,
                            isDng: true,
                            portrait: stateSnap.portrait
                        )
                    } else if let jpg = captured.jpegData {
                        let jpgName = "\(baseName).jpg"
                        try jpg.write(to: rollDir.appendingPathComponent(jpgName), options: .atomic)
                        darkroomStore.appendFrame(
                            to: roll.id,
                            fileName: jpgName,
                            isDng: false,
                            portrait: stateSnap.portrait
                        )
                    }
                    let count = (darkroomStore.rolls.first(where: { $0.id == roll.id })?.frames.count) ?? (roll.frames.count + 1)
                    showBanner("Roll \(count)/\(roll.maxExposures) · \(stock.shortName)\(captured.stackedCount >= 2 ? " (\(captured.stackedCount)x RAW)" : "")")
                } else {
                    // Instant Mode: when RAW is ON, develop film JPEG straight from 4x stacked 14-bit Linear HDR DNG!
                    let rawURL = wantRaw ? PhotoLibrarySaver.documentsRawDirectory.appendingPathComponent("\(baseName).dng") : nil
                    let captured = try await cameraController.captureStill(rawOutputURL: rawURL, wantMultiFrameRaw: true)

                    let developed = try await developCapturedToJpeg(
                        captured: captured,
                        stock: stock,
                        state: stateSnap
                    )
                    try await PhotoLibrarySaver.saveToPhotosLibrary(
                        jpegData: developed.jpegData,
                        fileName: "\(baseName).jpg",
                        dngURL: captured.rawDngURL
                    )
                    if let uiImg = UIImage(data: developed.jpegData) {
                        lastSavedThumbnail = uiImg
                    }
                    let suffix = captured.rawDngURL != nil
                        ? (captured.stackedCount >= 2 ? " + \(captured.stackedCount)x DNG" : " + DNG")
                        : ""
                    showBanner("Saved \(stock.name)\(suffix)")
                }
            } catch {
                errorMessage = "Capture failed: \(error.localizedDescription)"
            }
        }
    }

    private func developCapturedToJpeg(
        captured: CapturedStillResult,
        stock: FilmStock,
        state: ProCameraState
    ) async throws -> (jpegData: Data, fromLinearRaw: Bool) {
        guard let dev = offscreenDeveloper else {
            throw NSError(domain: "MFilmDev", code: 10, userInfo: [NSLocalizedDescriptionKey: "Metal GPU developer unavailable"])
        }
        return try await Task.detached(priority: .userInitiated) { [portraitEngine] in
            var maskTex: MTLTexture? = nil
            if state.portrait.enabled,
               let jpg = captured.jpegData,
               let guideCg = Self.decodeUprightCGImage(data: jpg, maxLongEdge: 1024) {
                let (tex, hasSub) = portraitEngine?.estimateAccurateMask(for: guideCg) ?? (nil, false)
                if hasSub { maskTex = tex }
            }

            // Primary path: True 14-bit Linear HDR RAW -> RGBA16Float Metal -> Cineon 3D LUT!
            if let dngURL = captured.rawDngURL,
               let linearHdr = DngRawCodec.loadLinearHdr(from: dngURL, scaleDown: 1) {
                let cg = try dev.developLinearHdr(
                    rgba16FloatData: linearHdr.rgba16FloatData,
                    width: linearHdr.width,
                    height: linearHdr.height,
                    scannerEv: linearHdr.scannerEv,
                    stock: stock,
                    recipe: state.recipe,
                    portrait: state.portrait,
                    portraitMaskTexture: maskTex,
                    cropPreset: state.cropPreset
                )
                let jpeg = try PhotoLibrarySaver.encodeJpegWithExif(
                    cgImage: cg,
                    stock: stock,
                    portrait: state.portrait,
                    developedFromLinearRaw: true,
                    stackedCount: captured.stackedCount,
                    telemetry: captured.telemetry
                )
                return (jpeg, true)
            }

            // Standard sRGB JPEG fallback (EXIF orientation baked upright & capped at 4032px for SE 2020 RAM!)
            guard let jpgData = captured.jpegData,
                  let cgIn = Self.decodeUprightCGImage(data: jpgData, maxLongEdge: Se2020DeviceProfile.iPhoneSE2020.maxExportLongEdge) else {
                throw NSError(domain: "MFilmDev", code: 11, userInfo: [NSLocalizedDescriptionKey: "No captured image data"])
            }
            let cgOut = try dev.developSrgbImage(
                cgImage: cgIn,
                stock: stock,
                recipe: state.recipe,
                portrait: state.portrait,
                portraitMaskTexture: maskTex,
                cropPreset: state.cropPreset
            )
            let jpeg = try PhotoLibrarySaver.encodeJpegWithExif(
                cgImage: cgOut,
                stock: stock,
                portrait: state.portrait,
                developedFromLinearRaw: false,
                stackedCount: 1,
                telemetry: captured.telemetry
            )
            return (jpeg, false)
        }.value
    }

    // MARK: - Darkroom Batch Roll Development & External Import

    func developRoll(_ roll: FilmRoll) {
        guard !isDevelopingRoll,
              let dev = offscreenDeveloper,
              let stock = stocks.first(where: { $0.key == roll.stockKey }) ?? selectedStock else { return }
        isDevelopingRoll = true
        let recipe = cameraState.recipe

        Task {
            defer { isDevelopingRoll = false }
            var okCount = 0
            for frame in roll.frames {
                let url = darkroomStore.frameURL(for: frame, in: roll)
                do {
                    let jpegData: Data = try await Task.detached(priority: .userInitiated) { [portraitEngine] in
                        if frame.isDng, let hdr = DngRawCodec.loadLinearHdr(from: url, scaleDown: 1) {
                            let cg = try dev.developLinearHdr(
                                rgba16FloatData: hdr.rgba16FloatData,
                                width: hdr.width,
                                height: hdr.height,
                                scannerEv: hdr.scannerEv,
                                stock: stock,
                                recipe: recipe,
                                portrait: frame.portrait,
                                portraitMaskTexture: nil,
                                captureDate: frame.capturedAt
                            )
                            return try PhotoLibrarySaver.encodeJpegWithExif(
                                cgImage: cg,
                                stock: stock,
                                portrait: frame.portrait,
                                developedFromLinearRaw: true,
                                stackedCount: 4,
                                telemetry: nil
                            )
                        } else if let data = try? Data(contentsOf: url),
                                  let cgIn = Self.decodeUprightCGImage(data: data, maxLongEdge: Se2020DeviceProfile.iPhoneSE2020.maxExportLongEdge) {
                            let mask = frame.portrait.enabled ? portraitEngine?.estimateAccurateMask(for: cgIn).0 : nil
                            let cgOut = try dev.developSrgbImage(
                                cgImage: cgIn,
                                stock: stock,
                                recipe: recipe,
                                portrait: frame.portrait,
                                portraitMaskTexture: mask,
                                captureDate: frame.capturedAt
                            )
                            return try PhotoLibrarySaver.encodeJpegWithExif(
                                cgImage: cgOut,
                                stock: stock,
                                portrait: frame.portrait,
                                developedFromLinearRaw: false,
                                stackedCount: 1,
                                telemetry: nil
                            )
                        }
                        throw NSError(domain: "MFilmDarkroom", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unreadable roll frame \(frame.fileName)"])
                    }.value
                    let name = "MFilm_\(stock.shortName)_R\(frame.index)_\(PhotoLibrarySaver.makeTimestampString(frame.capturedAt)).jpg"
                    try await PhotoLibrarySaver.saveToPhotosLibrary(jpegData: jpegData, fileName: name)
                    okCount += 1
                } catch {
                    errorMessage = "Frame #\(frame.index) error: \(error.localizedDescription)"
                }
            }
            if okCount > 0 && okCount == roll.frames.count {
                darkroomStore.markDeveloped(roll.id)
                showBanner("Developed \(okCount)/\(roll.frames.count) frames · \(stock.name)")
            } else if okCount > 0 {
                showBanner("Developed \(okCount)/\(roll.frames.count) frames (partial)")
            }
        }
    }

    func developImportedImageData(_ data: Data, isDng: Bool) {
        Task {
            await developImportedImageDataAndWait(data, isDng: isDng)
        }
    }

    func developImportedImageDataAndWait(_ data: Data, isDng: Bool) async {
        guard let stock = selectedStock, let dev = offscreenDeveloper else { return }
        let recipe = cameraState.recipe
        let portrait = cameraState.portrait

        do {
            let jpegData: Data = try await Task.detached(priority: .userInitiated) { [portraitEngine] in
                if isDng {
                    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("import_\(UUID().uuidString).dng")
                    try data.write(to: tmp, options: .atomic)
                    defer { try? FileManager.default.removeItem(at: tmp) }
                    if let hdr = DngRawCodec.loadLinearHdr(from: tmp, scaleDown: 1) {
                        let cg = try dev.developLinearHdr(
                            rgba16FloatData: hdr.rgba16FloatData,
                            width: hdr.width,
                            height: hdr.height,
                            scannerEv: hdr.scannerEv,
                            stock: stock,
                            recipe: recipe,
                            portrait: portrait,
                            portraitMaskTexture: nil
                        )
                        return try PhotoLibrarySaver.encodeJpegWithExif(
                            cgImage: cg,
                            stock: stock,
                            portrait: portrait,
                            developedFromLinearRaw: true,
                            stackedCount: 1,
                            telemetry: nil
                        )
                    }
                }
                guard let cgIn = Self.decodeUprightCGImage(data: data, maxLongEdge: Se2020DeviceProfile.iPhoneSE2020.maxExportLongEdge) else {
                    throw NSError(domain: "MFilmImport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unsupported image format"])
                }
                let mask = portrait.enabled ? portraitEngine?.estimateAccurateMask(for: cgIn).0 : nil
                let cgOut = try dev.developSrgbImage(
                    cgImage: cgIn,
                    stock: stock,
                    recipe: recipe,
                    portrait: portrait,
                    portraitMaskTexture: mask
                )
                return try PhotoLibrarySaver.encodeJpegWithExif(
                    cgImage: cgOut,
                    stock: stock,
                    portrait: portrait,
                    developedFromLinearRaw: false,
                    stackedCount: 1,
                    telemetry: nil
                )
            }.value

            let fileName = "MFilm_\(stock.shortName)_Lab_\(PhotoLibrarySaver.makeTimestampString()).jpg"
            try await PhotoLibrarySaver.saveToPhotosLibrary(jpegData: jpegData, fileName: fileName)
            if let uiImg = UIImage(data: jpegData) {
                lastSavedThumbnail = uiImg
            }
            showBanner("Lab exported · \(stock.name)")
        } catch {
            errorMessage = "Lab import error: \(error.localizedDescription)"
        }
    }

    /// Decodes JPEG/HEIC/PNG with EXIF orientation baked upright and long edge capped (SE 2020 3 GB RAM guard).
    nonisolated private static func decodeUprightCGImage(data: Data, maxLongEdge: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxLongEdge,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    func triggerHaptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let gen = UIImpactFeedbackGenerator(style: style)
        gen.prepare()
        gen.impactOccurred()
    }

    private func showBanner(_ msg: String) {
        statusBanner = msg
        bannerClearTask?.cancel()
        bannerClearTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                statusBanner = nil
            }
        }
    }
}
