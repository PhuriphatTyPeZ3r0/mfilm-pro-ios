import Foundation

struct FilmCanisterStyle: Codable, Hashable {
    let style: String
    let bgHex: String
    let bandHex: String
    let accentHex: String
    let textHex: String
    let numHex: String
    let top: String
    let word: String
    let num: String
    let sub: String
}

struct FilmStock: Codable, Identifiable, Hashable {
    var id: String { key }
    let index: Int
    let key: String
    let brand: String
    let name: String
    let fullName: String
    let shortName: String
    let process: String
    let group: String
    let kind: String
    let description: String
    let iso: Int
    let balanceKelvin: Int
    let isSlide: Bool
    let ev: Float
    let halation: Float
    let halThreshold: Float
    let halTint: [Float]
    let grain: Float
    let grainSize: Float
    let isMono: Bool
    let monoMix: [Float]
    let lutAsset: String
    let source: String
    let sha256: String
    let canister: FilmCanisterStyle

    var halationTintSIMD: SIMD3<Float> {
        guard halTint.count >= 3 else { return SIMD3<Float>(1.0, 0.28, 0.06) }
        return SIMD3<Float>(halTint[0], halTint[1], halTint[2])
    }
}

enum FilmCatalog {
    private final class BundleToken {}
    static let resourceBundle: Bundle = Bundle(for: BundleToken.self)
    static let expectedStockCount = 68
    static let expectedLutByteLength = 33 * 33 * 33 * 3 // 107,811 bytes

    static func loadBundled(bundle: Bundle = FilmCatalog.resourceBundle) throws -> [FilmStock] {
        guard let url = bundle.url(forResource: "film_catalog", withExtension: "json") else {
            throw NSError(
                domain: "MFilmCatalog",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Missing film_catalog.json in app bundle"]
            )
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([FilmStock].self, from: data)
    }

    static func lutURL(for stock: FilmStock, bundle: Bundle = .main) -> URL? {
        let filename = (stock.lutAsset as NSString).lastPathComponent
        let name = (filename as NSString).deletingPathExtension
        let ext = (filename as NSString).pathExtension
        if let direct = bundle.url(forResource: name, withExtension: ext, subdirectory: "luts") {
            return direct
        }
        return bundle.url(forResource: name, withExtension: ext)
    }
}
