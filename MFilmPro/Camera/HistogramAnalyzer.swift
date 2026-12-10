import CoreVideo
import Foundation

/// Lightweight 64-bin real-time luma histogram analyzer (throttled to ~12 Hz off the main thread).
final class HistogramAnalyzer {
    private var lastRun: CFTimeInterval = 0
    private let minInterval: CFTimeInterval = 1.0 / 12.0

    func analyzeIfDue(_ pixelBuffer: CVPixelBuffer) -> [Float]? {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastRun >= minInterval else { return nil }
        lastRun = now

        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = base.assumingMemoryBound(to: UInt8.self)

        var bins = [Int](repeating: 0, count: 64)
        let stepX = max(w / 80, 1)
        let stepY = max(h / 60, 1)

        var y = 0
        while y < h {
            let row = ptr + y * stride
            var x = 0
            while x < w {
                let off = x * 4 // BGRA
                let b = Int(row[off])
                let g = Int(row[off + 1])
                let r = Int(row[off + 2])
                let luma = (77 * r + 150 * g + 29 * b) >> 8
                bins[min(luma >> 2, 63)] += 1
                x += stepX
            }
            y += stepY
        }

        let maxBin = max(bins.max() ?? 1, 1)
        return bins.map { Float($0) / Float(maxBin) }
    }
}
