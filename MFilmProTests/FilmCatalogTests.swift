import XCTest
@testable import MFilmPro

final class FilmCatalogTests: XCTestCase {
    func testBundledCatalogContainsAll68VerifiedStocksAndLutFiles() throws {
        let stocks = try FilmCatalog.loadBundled(bundle: FilmCatalog.resourceBundle)
        XCTAssertEqual(stocks.count, FilmCatalog.expectedStockCount)

        for stock in stocks {
            let url = FilmCatalog.lutURL(for: stock, bundle: FilmCatalog.resourceBundle)
            XCTAssertNotNil(url, "Missing .lut3d resource for \(stock.key) (\(stock.lutAsset))")
            if let url {
                let data = try Data(contentsOf: url)
                XCTAssertEqual(
                    data.count,
                    FilmCatalog.expectedLutByteLength,
                    "Unexpected LUT byte length for \(stock.key)"
                )
            }
        }
    }
}
