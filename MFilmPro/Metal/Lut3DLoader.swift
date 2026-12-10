import Foundation
import Metal

/// Loads M-Film 33x33x33 RGB uint8 .lut3d files into Metal 3D textures (.rgba8Unorm)
/// with a strict 3-entry LRU cache to stay safely inside iPhone SE 2020's 3 GB RAM budget.
final class Lut3DLoader {
    static let gridSize = 33
    static let expectedRgbBytes = gridSize * gridSize * gridSize * 3 // 107,811

    private let device: MTLDevice
    private let lock = NSLock()
    private var cache: [String: MTLTexture] = [:]
    private var lruKeys: [String] = []
    private let maxCached = 3

    init(device: MTLDevice) {
        self.device = device
    }

    func texture(for stock: FilmStock, bundle: Bundle = .main) throws -> MTLTexture {
        lock.lock()
        if let existing = cache[stock.key] {
            if let idx = lruKeys.firstIndex(of: stock.key) {
                lruKeys.remove(at: idx)
                lruKeys.append(stock.key)
            }
            lock.unlock()
            return existing
        }
        lock.unlock()

        guard let url = FilmCatalog.lutURL(for: stock, bundle: bundle) else {
            throw NSError(
                domain: "MFilmLut",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "LUT asset not found: \(stock.lutAsset)"]
            )
        }
        let rgbData = try Data(contentsOf: url)
        let tex = try makeTexture(fromRgbData: rgbData)

        lock.lock()
        cache[stock.key] = tex
        lruKeys.append(stock.key)
        while lruKeys.count > maxCached {
            let evicted = lruKeys.removeFirst()
            cache.removeValue(forKey: evicted)
        }
        lock.unlock()
        return tex
    }

    func makeTexture(fromRgbData rgbData: Data) throws -> MTLTexture {
        guard rgbData.count == Self.expectedRgbBytes else {
            throw NSError(
                domain: "MFilmLut",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Expected \(Self.expectedRgbBytes) LUT bytes, got \(rgbData.count)"]
            )
        }

        let g = Self.gridSize
        let voxelCount = g * g * g
        var rgba = [UInt8](repeating: 255, count: voxelCount * 4)
        rgbData.withUnsafeBytes { rawBuf in
            guard let src = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            var s = 0
            var d = 0
            for _ in 0..<voxelCount {
                rgba[d] = src[s]
                rgba[d + 1] = src[s + 1]
                rgba[d + 2] = src[s + 2]
                rgba[d + 3] = 255
                s += 3
                d += 4
            }
        }

        let desc = MTLTextureDescriptor()
        desc.textureType = .type3D
        desc.pixelFormat = .rgba8Unorm
        desc.width = g
        desc.height = g
        desc.depth = g
        desc.usage = [.shaderRead]
        desc.storageMode = .shared

        guard let tex = device.makeTexture(descriptor: desc) else {
            throw NSError(domain: "MFilmLut", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate 3D LUT texture"])
        }
        rgba.withUnsafeBytes { ptr in
            tex.replace(
                region: MTLRegionMake3D(0, 0, 0, g, g, g),
                mipmapLevel: 0,
                slice: 0,
                withBytes: ptr.baseAddress!,
                bytesPerRow: g * 4,
                bytesPerImage: g * g * 4
            )
        }
        return tex
    }
}

enum QuartzDateDigits {
    /// Encodes YY MM DD (e.g. "'26 12 10") into 8 shader digits (-2 = apostrophe, -1 = space, 0..9 = digit).
    static func encode(_ date: Date = Date()) -> (SIMD4<Int32>, SIMD4<Int32>) {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let yy = (comps.year ?? 2026) % 100
        let mm = comps.month ?? 1
        let dd = comps.day ?? 1
        let d0 = SIMD4<Int32>(-2, Int32(yy / 10), Int32(yy % 10), -1)
        let d1 = SIMD4<Int32>(Int32(mm / 10), Int32(mm % 10), Int32(dd / 10), Int32(dd % 10))
        return (d0, d1)
    }
}
