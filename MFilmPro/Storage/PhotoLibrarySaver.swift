import CoreGraphics
import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Saves developed M-Film JPEGs (with EXIF film recipe metadata) and 4x stacked Adobe DNGs
/// to both iOS Photos Library and the app's Files-accessible Documents/RAW/ folder.
enum PhotoLibrarySaver {
    static var documentsRawDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("RAW", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func makeTimestampString(_ date: Date = Date()) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return fmt.string(from: date)
    }

    /// Encodes CGImage as 95% JPEG with M-Film EXIF metadata (UserComment, Software, Make, Model).
    static func encodeJpegWithExif(
        cgImage: CGImage,
        stock: FilmStock,
        portrait: PortraitRenderParams,
        developedFromLinearRaw: Bool,
        stackedCount: Int,
        telemetry: LiveTelemetry?
    ) throws -> Data {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw NSError(domain: "MFilmSave", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create JPEG destination"])
        }

        let sourceTag = developedFromLinearRaw
            ? "14-bit Linear RAW (\(max(stackedCount, 1))x)"
            : "8-bit sRGB"
        let portraitTag = portrait.enabled
            ? " | Portrait f/\(String(format: "%.1f", portrait.fStop)) \(portrait.style.shortLabel)"
            : ""
        let comment = "M-Film Pro iOS | \(stock.fullName) (\(stock.process)) | \(sourceTag)\(portraitTag)"

        var exif: [String: Any] = [
            kCGImagePropertyExifUserComment as String: comment,
            kCGImagePropertyExifLensModel as String: "iPhone SE (2020) 28mm f/1.8",
        ]
        if let t = telemetry {
            exif[kCGImagePropertyExifISOSpeedRatings as String] = [t.iso]
            exif[kCGImagePropertyExifExposureTime as String] = t.shutterSec
            exif[kCGImagePropertyExifFNumber as String] = t.aperture
        }

        let props: [String: Any] = [
            kCGImageDestinationLossyCompressionQuality as String: 0.95,
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Apple",
                kCGImagePropertyTIFFModel as String: "iPhone SE (2nd generation)",
                kCGImagePropertyTIFFSoftware as String: "M-Film Pro iOS 0.3",
            ],
            kCGImagePropertyExifDictionary as String: exif,
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw NSError(domain: "MFilmSave", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize JPEG"])
        }
        return mutableData as Data
    }

    static func saveToPhotosLibrary(jpegData: Data, fileName: String, dngURL: URL? = nil) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(domain: "MFilmSave", code: 3, userInfo: [NSLocalizedDescriptionKey: "Photo Library permission denied"])
        }

        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let jpgOpts = PHAssetResourceCreationOptions()
            jpgOpts.originalFilename = fileName
            req.addResource(with: .photo, data: jpegData, options: jpgOpts)
        }

        if let dngURL, FileManager.default.fileExists(atPath: dngURL.path) {
            try await PHPhotoLibrary.shared().performChanges {
                let dngReq = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = dngURL.lastPathComponent
                dngReq.addResource(with: .photo, fileURL: dngURL, options: opts)
            }
        }
    }
}
