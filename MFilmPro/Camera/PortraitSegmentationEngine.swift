import CoreGraphics
import CoreVideo
import Foundation
import Metal
import Vision

/// Thread-safe Apple Neural Engine subject segmentation for iPhone SE 2020's single rear lens.
/// Uses native VNGeneratePersonSegmentationRequest (0 MB third-party SDK footprint!).
final class PortraitSegmentationEngine {
    private let device: MTLDevice
    private let workQueue = DispatchQueue(label: "com.mfilm.pro.portrait.vision", qos: .userInitiated)
    private let stateLock = NSLock()
    private var isBusy = false
    private var lastPreviewTime: CFTimeInterval = 0
    private var isEnabledFlag = false
    private var targetFPS: Double = 24.0

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let dev = device else { return nil }
        self.device = dev
    }

    func setPreviewEnabled(_ enabled: Bool, maxFPS: Double) {
        stateLock.lock()
        isEnabledFlag = enabled
        targetFPS = max(maxFPS, 1.0)
        stateLock.unlock()
    }

    /// Runs throttled `.balanced` segmentation directly from videoQueue (zero @MainActor Task spam!).
    func estimatePreviewMaskIfEnabled(
        pixelBuffer: CVPixelBuffer,
        completion: @escaping (MTLTexture?, Bool) -> Void
    ) {
        let now = CFAbsoluteTimeGetCurrent()
        stateLock.lock()
        guard isEnabledFlag, !isBusy, (now - lastPreviewTime) >= (1.0 / targetFPS) else {
            stateLock.unlock()
            return
        }
        isBusy = true
        lastPreviewTime = now
        stateLock.unlock()

        workQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock()
                self.isBusy = false
                self.stateLock.unlock()
            }
            autoreleasepool {
                let req = VNGeneratePersonSegmentationRequest()
                req.qualityLevel = .balanced
                req.outputPixelFormat = kCVPixelFormatType_OneComponent8
                let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
                do {
                    try handler.perform([req])
                    if let obs = req.results?.first {
                        let (tex, hasSubject) = self.makeMaskTexture(from: obs.pixelBuffer)
                        completion(tex, hasSubject)
                    } else {
                        completion(nil, false)
                    }
                } catch {
                    completion(nil, false)
                }
            }
        }
    }

    /// Runs `.accurate` full-quality segmentation on an upright-oriented CGImage for final full-res development.
    func estimateAccurateMask(for uprightCgImage: CGImage) -> (MTLTexture?, Bool) {
        return autoreleasepool {
            let req = VNGeneratePersonSegmentationRequest()
            req.qualityLevel = .accurate
            req.outputPixelFormat = kCVPixelFormatType_OneComponent8
            let handler = VNImageRequestHandler(cgImage: uprightCgImage, orientation: .up, options: [:])
            do {
                try handler.perform([req])
                if let obs = req.results?.first {
                    return makeMaskTexture(from: obs.pixelBuffer)
                }
            } catch {
                return (nil, false)
            }
            return (nil, false)
        }
    }

    private func makeMaskTexture(from maskBuffer: CVPixelBuffer) -> (MTLTexture?, Bool) {
        CVPixelBufferLockBaseAddress(maskBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(maskBuffer, .readOnly) }

        let w = CVPixelBufferGetWidth(maskBuffer)
        let h = CVPixelBufferGetHeight(maskBuffer)
        let stride = CVPixelBufferGetBytesPerRow(maskBuffer)
        guard let base = CVPixelBufferGetBaseAddress(maskBuffer), w > 0, h > 0 else {
            return (nil, false)
        }

        let ptr = base.assumingMemoryBound(to: UInt8.self)
        var fgPixels = 0
        var totalSampled = 0
        let stepY = max(h / 32, 1)
        let stepX = max(w / 32, 1)
        var y = 0
        while y < h {
            let row = ptr + y * stride
            var x = 0
            while x < w {
                if row[x] > 90 { fgPixels += 1 }
                totalSampled += 1
                x += stepX
            }
            y += stepY
        }
        let fgRatio = Float(fgPixels) / Float(max(totalSampled, 1))
        let hasSubject = fgRatio >= 0.03 && fgRatio <= 0.92
        guard hasSubject else { return (nil, false) }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: w, height: h, mipmapped: false)
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return (nil, false) }
        tex.replace(
            region: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0,
            withBytes: base,
            bytesPerRow: stride
        )
        return (tex, true)
    }
}
