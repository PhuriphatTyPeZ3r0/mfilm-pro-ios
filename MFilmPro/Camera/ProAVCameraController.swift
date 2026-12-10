import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import QuartzCore
import UIKit

struct CapturedStillResult {
    let jpegData: Data?
    let rawDngURL: URL?
    let stackedCount: Int
    let telemetry: LiveTelemetry
}

/// Native AVFoundation Pro Camera Controller calibrated for iPhone SE (2020) single 12MP f/1.8 OIS camera.
/// Supports manual ISO/Shutter/EV/MF/WB+Tint, tap AF/AE, OIS, and 4-frame Bayer RAW bracket stacking.
final class ProAVCameraController: NSObject {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.mfilm.pro.camera.session", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "com.mfilm.pro.camera.video", qos: .userInteractive)

    private var videoDevice: AVCaptureDevice?
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()

    var onPreviewFrame: ((CVPixelBuffer) -> Void)?
    var onTelemetry: ((LiveTelemetry) -> Void)?
    var onCapabilities: ((CameraCapabilities) -> Void)?
    var onError: ((String) -> Void)?

    private var latestState = ProCameraState()
    private var appliedHardwareState: ProCameraState?
    private var lastTelemetryTime: CFTimeInterval = 0
    private var activeDelegates: [UUID: StillCaptureDelegate] = [:]

    func start() {
        sessionQueue.async { [weak self] in
            self?.configureAndStartOnQueue()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureAndStartOnQueue() {
        if session.inputs.isEmpty {
            session.beginConfiguration()
            session.sessionPreset = .photo

            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                session.commitConfiguration()
                onError?("Rear Wide camera unavailable")
                return
            }
            self.videoDevice = device

            do {
                let input = try AVCaptureDeviceInput(device: device)
                if session.canAddInput(input) {
                    session.addInput(input)
                }
            } catch {
                session.commitConfiguration()
                onError?("Camera input error: \(error.localizedDescription)")
                return
            }

            videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
            ]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(videoOutput) {
                session.addOutput(videoOutput)
            }
            if let conn = videoOutput.connection(with: .video) {
                if conn.isVideoOrientationSupported {
                    conn.videoOrientation = .portrait
                }
                if conn.isVideoStabilizationSupported {
                    conn.preferredVideoStabilizationMode = .standard
                }
            }

            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
                if let maxDim = device.activeFormat.supportedMaxPhotoDimensions.max(by: {
                    Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height)
                }) {
                    photoOutput.maxPhotoDimensions = maxDim
                }
                photoOutput.maxPhotoQualityPrioritization = .quality
            }

            session.commitConfiguration()
            publishCapabilities(device)
            applyControlsOnQueue(latestState, forceAll: true)
        }

        if !session.isRunning {
            session.startRunning()
        }
    }

    private func publishCapabilities(_ device: AVCaptureDevice) {
        let fmt = device.activeFormat
        let rawSupported = photoOutput.availableRawPhotoPixelFormatTypes.contains {
            AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
        }
        let caps = CameraCapabilities(
            minISO: fmt.minISO,
            maxISO: fmt.maxISO,
            minShutterSec: CMTimeGetSeconds(fmt.minExposureDuration),
            maxShutterSec: min(CMTimeGetSeconds(fmt.maxExposureDuration), 1.0),
            minEvBias: device.minExposureTargetBias,
            maxEvBias: device.maxExposureTargetBias,
            supportsRaw: rawSupported,
            maxRawBracketCount: min(photoOutput.maxBracketedCapturePhotoCount, 4),
            aperture: device.lensAperture
        )
        onCapabilities?(caps)
    }

    func updateControls(_ state: ProCameraState) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.latestState = state
            self.applyControlsOnQueue(state, forceAll: false)
        }
    }

    /// Only touches AVCaptureDevice exposure/focus/WB when those specific fields actually changed,
    /// so toggling HUD buttons (3x3, HIST, RAW, DOF) never wipes out Tap-to-Focus/Expose lock!
    private func applyControlsOnQueue(_ state: ProCameraState, forceAll: Bool) {
        guard let device = videoDevice else { return }
        let prev = appliedHardwareState
        let expChanged = forceAll || prev == nil
            || prev?.isManualExposure != state.isManualExposure
            || prev?.manualIso != state.manualIso
            || prev?.manualShutterSec != state.manualShutterSec
            || prev?.evBias != state.evBias
        let focusChanged = forceAll || prev == nil
            || prev?.isManualFocus != state.isManualFocus
            || prev?.manualFocusPosition != state.manualFocusPosition
        let wbChanged = forceAll || prev == nil
            || prev?.isManualWhiteBalance != state.isManualWhiteBalance
            || prev?.wbKelvin != state.wbKelvin
            || prev?.wbTint != state.wbTint

        guard expChanged || focusChanged || wbChanged else { return }

        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }

            if expChanged {
                if state.isManualExposure && device.isExposureModeSupported(.custom) {
                    let iso = min(max(state.manualIso, device.activeFormat.minISO), device.activeFormat.maxISO)
                    let minS = CMTimeGetSeconds(device.activeFormat.minExposureDuration)
                    let maxS = min(CMTimeGetSeconds(device.activeFormat.maxExposureDuration), 1.0)
                    let clampedS = min(max(state.manualShutterSec, minS), maxS)
                    let dur = CMTimeMakeWithSeconds(clampedS, preferredTimescale: 1_000_000)
                    device.setExposureModeCustom(duration: dur, iso: iso)
                } else if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                    let bias = min(max(state.evBias, device.minExposureTargetBias), device.maxExposureTargetBias)
                    device.setExposureTargetBias(bias)
                }
            }

            if focusChanged {
                if state.isManualFocus && device.isFocusModeSupported(.locked) {
                    let pos = min(max(state.manualFocusPosition, 0.0), 1.0)
                    device.setFocusModeLocked(lensPosition: pos)
                } else if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
            }

            if wbChanged {
                if state.isManualWhiteBalance && device.isWhiteBalanceModeSupported(.locked) {
                    let tt = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(temperature: state.wbKelvin, tint: state.wbTint)
                    var gains = device.deviceWhiteBalanceGains(for: tt)
                    let maxG = device.maxWhiteBalanceGain
                    gains.redGain = min(max(gains.redGain, 1.0), maxG)
                    gains.greenGain = min(max(gains.greenGain, 1.0), maxG)
                    gains.blueGain = min(max(gains.blueGain, 1.0), maxG)
                    device.setWhiteBalanceModeLocked(with: gains)
                } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
            }
            appliedHardwareState = state
        } catch {
            onError?("Camera control error: \(error.localizedDescription)")
        }
    }

    func triggerTapFocus(normalizedPoint: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.videoDevice else { return }
            let devicePt = CGPoint(
                x: min(max(normalizedPoint.y, 0.0), 1.0),
                y: min(max(1.0 - normalizedPoint.x, 0.0), 1.0)
            )
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) {
                    device.focusPointOfInterest = devicePt
                    device.focusMode = .autoFocus
                }
                if !self.latestState.isManualExposure && device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose) {
                    device.exposurePointOfInterest = devicePt
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {
                self.onError?("Tap focus failed: \(error.localizedDescription)")
            }
        }
    }

    /// Fires a single high-quality still OR a 4-frame Bayer RAW bracket burst (stacked in Native C++17).
    func captureStill(
        rawOutputURL: URL?,
        wantMultiFrameRaw: Bool = true
    ) async throws -> CapturedStillResult {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.videoDevice else {
                    continuation.resume(throwing: NSError(domain: "MFilmCam", code: 1, userInfo: [NSLocalizedDescriptionKey: "Camera not ready"]))
                    return
                }

                let liveTelemetry = LiveTelemetry(
                    iso: Int(round(device.iso)),
                    shutterSec: CMTimeGetSeconds(device.exposureDuration),
                    aperture: device.lensAperture,
                    lensPosition: device.lensPosition,
                    oisActive: true
                )

                let bayerFormat = self.photoOutput.availableRawPhotoPixelFormatTypes.first {
                    AVCapturePhotoOutput.isBayerRAWPixelFormat($0)
                }
                let captureRaw = (rawOutputURL != nil && bayerFormat != nil)
                let isLongExposure = liveTelemetry.shutterSec > (1.0 / 15.0)
                let maxBracket = min(self.photoOutput.maxBracketedCapturePhotoCount, 4)
                let burstCount = (captureRaw && wantMultiFrameRaw && !isLongExposure && maxBracket >= 2) ? maxBracket : 1

                if let conn = self.photoOutput.connection(with: .video), conn.isVideoOrientationSupported {
                    conn.videoOrientation = .portrait
                }

                let captureID = UUID()
                let delegate = StillCaptureDelegate(
                    rawOutputURL: captureRaw ? rawOutputURL : nil,
                    telemetry: liveTelemetry,
                    orientationExif: 6
                ) { [weak self] result in
                    self?.sessionQueue.async {
                        self?.activeDelegates.removeValue(forKey: captureID)
                    }
                    continuation.resume(with: result)
                }
                self.activeDelegates[captureID] = delegate

                let maxDims = self.photoOutput.maxPhotoDimensions

                if captureRaw, let rawFmt = bayerFormat, burstCount > 1 {
                    let fmt = device.activeFormat
                    let clampedIso = min(max(device.iso, fmt.minISO), fmt.maxISO)
                    let durRange = CMTimeRange(start: fmt.minExposureDuration, end: fmt.maxExposureDuration)
                    let clampedDur = CMTimeClampToRange(device.exposureDuration, range: durRange)
                    let bracketSettings = (0..<burstCount).map { _ in
                        AVCaptureManualExposureBracketedStillImageSettings.manualExposureSettings(
                            exposureDuration: clampedDur,
                            iso: clampedIso
                        )
                    }
                    let settings = AVCapturePhotoBracketSettings(
                        rawPixelFormatType: rawFmt,
                        processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg],
                        bracketedSettings: bracketSettings
                    )
                    settings.maxPhotoDimensions = maxDims
                    if self.photoOutput.isLensStabilizationDuringBracketedCaptureSupported {
                        settings.isLensStabilizationEnabled = true
                    }
                    self.photoOutput.capturePhoto(with: settings, delegate: delegate)
                } else if captureRaw, let rawFmt = bayerFormat {
                    let settings = AVCapturePhotoSettings(
                        rawPixelFormatType: rawFmt,
                        processedFormat: [AVVideoCodecKey: AVVideoCodecType.jpeg]
                    )
                    settings.maxPhotoDimensions = maxDims
                    // Bayer RAW capture on iOS requires .speed prioritization (otherwise throws NSInvalidArgumentException!)
                    settings.photoQualityPrioritization = .speed
                    self.photoOutput.capturePhoto(with: settings, delegate: delegate)
                } else {
                    let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                    settings.maxPhotoDimensions = maxDims
                    settings.photoQualityPrioritization = .quality
                    self.photoOutput.capturePhoto(with: settings, delegate: delegate)
                }
            }
        }
    }
}

extension ProAVCameraController: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onPreviewFrame?(pb)

        let now = CACurrentMediaTime()
        if now - lastTelemetryTime >= 0.15, let dev = videoDevice {
            lastTelemetryTime = now
            let t = LiveTelemetry(
                iso: Int(round(dev.iso)),
                shutterSec: CMTimeGetSeconds(dev.exposureDuration),
                aperture: dev.lensAperture,
                lensPosition: dev.lensPosition,
                oisActive: true
            )
            onTelemetry?(t)
        }
    }
}

/// Thread-safe bracketed 14-bit Bayer capture delegate with strict autoreleasepool Jetsam safety on 3 GB RAM.
private final class StillCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let rawOutputURL: URL?
    private let telemetry: LiveTelemetry
    private let orientationExif: Int
    private let completion: (Result<CapturedStillResult, Error>) -> Void

    private let lock = NSLock()
    private var rawFrames: [Data] = []
    private var rawW: Int = 0
    private var rawH: Int = 0
    private var referenceDngMeta: ParsedDngMetadata?
    private var processedJpegData: Data?
    private var finished = false

    init(
        rawOutputURL: URL?,
        telemetry: LiveTelemetry,
        orientationExif: Int,
        completion: @escaping (Result<CapturedStillResult, Error>) -> Void
    ) {
        self.rawOutputURL = rawOutputURL
        self.telemetry = telemetry
        self.orientationExif = orientationExif
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        autoreleasepool {
            if photo.isRawPhoto {
                var unpacked: Data?
                var w = 0
                var h = 0
                if let pb = photo.pixelBuffer {
                    unpacked = MFilmRawBridge.unpackBayerPixelBuffer(pb, width: &w, height: &h)
                }
                lock.lock()
                let needMeta = (referenceDngMeta == nil)
                lock.unlock()

                let parsedMeta = needMeta ? photo.fileDataRepresentation().flatMap { try? DngRawCodec.parseDng(data: $0, includePixels: false) } : nil

                lock.lock()
                if let unpacked, w > 0, h > 0 {
                    rawW = w
                    rawH = h
                    rawFrames.append(unpacked)
                }
                if referenceDngMeta == nil, let parsedMeta {
                    referenceDngMeta = parsedMeta
                }
                lock.unlock()
            } else {
                let jpg = photo.fileDataRepresentation()
                lock.lock()
                if processedJpegData == nil, let jpg {
                    processedJpegData = jpg
                }
                lock.unlock()
            }
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            autoreleasepool {
                lock.lock()
                var frames = rawFrames
                rawFrames.removeAll(keepingCapacity: false)
                let w = rawW
                let h = rawH
                let metaSnap = referenceDngMeta
                let jpegSnap = processedJpegData
                lock.unlock()

                var savedDngURL: URL? = nil
                let stackedCount = frames.count

                if let dstURL = rawOutputURL, !frames.isEmpty, w > 0, h > 0 {
                    let meta = metaSnap ?? ParsedDngMetadata(
                        width: w,
                        height: h,
                        compression: 1,
                        bitsPerSample: 16,
                        cfaPattern: 0,
                        cfaBytes: [0, 1, 1, 2],
                        blackLevel: [512, 512, 512, 512],
                        whiteLevel: 16383,
                        asShotNeutral: [0.5, 1.0, 0.6],
                        colorMatrix1: [1, 0, 0, 0, 1, 0, 0, 0, 1],
                        colorMatrix2: nil,
                        illuminant1: 21,
                        illuminant2: 17,
                        baselineExposure: 0,
                        orientation: orientationExif,
                        rawOpcodeList2: nil,
                        gainMap: nil,
                        gainMapCols: 0,
                        gainMapRows: 0,
                        bayerData: nil
                    )

                    let finalBayer: Data
                    if frames.count >= 2,
                       let stacked = MFilmRawBridge.stackBayerFrames(
                           frames,
                           width: w,
                           height: h,
                           blackLevel: meta.blackLevel.first ?? 512,
                           whiteLevel: meta.whiteLevel
                       ) {
                        finalBayer = stacked
                    } else {
                        finalBayer = frames[0]
                    }

                    // Release raw burst buffers immediately before DNG serialization (3 GB Jetsam guard!)
                    frames.removeAll(keepingCapacity: false)

                    var thumb: (Int, Int, Data)? = nil
                    if let jpeg = jpegSnap,
                       let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
                       let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                        // Intentionally keep unrotated sensor orientation matching rawW x rawH (IFD0 Orientation=6 rotates both!)
                        thumb = DngRawCodec.makeThumbnailRGB(from: cg, rawW: w, rawH: h)
                    }

                    do {
                        try DngRawCodec.writeStackedUncompressedDng(
                            stackedBayer: finalBayer,
                            width: w,
                            height: h,
                            referenceMeta: meta,
                            thumbnailRGB: thumb,
                            orientation: orientationExif,
                            stackCount: stackedCount,
                            to: dstURL
                        )
                        savedDngURL = dstURL
                    } catch {
                        finish(.failure(error))
                        return
                    }
                }

                finish(.success(CapturedStillResult(
                    jpegData: jpegSnap,
                    rawDngURL: savedDngURL,
                    stackedCount: stackedCount,
                    telemetry: telemetry
                )))
            }
        }
    }

    private func finish(_ result: Result<CapturedStillResult, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        completion(result)
    }
}
