import CoreGraphics
import CoreImage
import Foundation

struct ParsedDngMetadata {
    let width: Int
    let height: Int
    let compression: Int
    let bitsPerSample: Int
    let cfaPattern: Int        // 0=RGGB, 1=GRBG, 2=GBRG, 3=BGGR
    let cfaBytes: [UInt8]      // 4 bytes
    let blackLevel: [Float]    // 4 values
    let whiteLevel: Float
    let asShotNeutral: [Float] // 3 values
    let colorMatrix1: [Float]  // 9 values
    let colorMatrix2: [Float]? // optional 9 values
    let illuminant1: Int
    let illuminant2: Int
    let baselineExposure: Float
    let orientation: Int       // EXIF 1..8
    let rawOpcodeList2: Data?  // Verbatim big-endian OpcodeList2 for preservation when writing stacked DNG
    let gainMap: [Float]?
    let gainMapCols: Int
    let gainMapRows: Int
    let bayerData: Data?       // Present when compression == 1

    var preferredColorMatrix: [Float] {
        if illuminant2 == 21, let cm2 = colorMatrix2 { return cm2 }
        return colorMatrix1
    }

    var rotationDegrees: Int {
        switch orientation {
        case 6: return 90
        case 3: return 180
        case 8: return 270
        default: return 0
        }
    }
}

struct LinearHdrBuffer {
    let width: Int
    let height: Int
    let rgba16FloatData: Data
    let scannerEv: Float
    let usedNativeCppEngine: Bool
}

/// Pure-Swift Adobe DNG 1.4 TIFF/SubIFD reader & writer with:
/// - Fast Native C++17 Malvar-He-Cutler 5x5 demosaic for uncompressed 16-bit DNGs (including our 4x stacked DNGs)
/// - Embedded 256px RGB IFD0 preview thumbnail + verbatim Apple OpcodeList2 GainMap & ColorMatrix preservation
/// - Automatic Apple CIRAWFilter linear RGBAh fallback for external Lossless-JPEG DNGs imported into Darkroom
enum DngRawCodec {

    private struct IfdEntry {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        let valueOrOffset: UInt32
        let rawFieldOffset: Int
    }

    // MARK: - Load & Demosaic to Linear Rec.709 RGBA16Float

    static func loadLinearHdr(from url: URL, scaleDown: Int = 1) -> LinearHdrBuffer? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let parsed = try? parseDng(data: data, includePixels: true),
           parsed.compression == 1,
           parsed.bitsPerSample == 16,
           let bayer = parsed.bayerData {
            let camToLin = DngColorMath.computeCameraToLinearSrgb(xyzD50ToCam: parsed.preferredColorMatrix)
            let wb = DngColorMath.neutralToWbMultipliers(asShotNeutral: parsed.asShotNeutral)
            let result = MFilmRawBridge.demosaicBayerData(
                bayer,
                width: parsed.width,
                height: parsed.height,
                cfaPattern: parsed.cfaPattern,
                blackLevel: parsed.blackLevel.map { NSNumber(value: $0) },
                whiteLevel: parsed.whiteLevel,
                wbMultipliers: wb.map { NSNumber(value: $0) },
                camToLinSrgb: camToLin.map { NSNumber(value: $0) },
                gainMap: parsed.gainMap?.map { NSNumber(value: $0) },
                mapCols: parsed.gainMapCols,
                mapRows: parsed.gainMapRows,
                rotationDegrees: parsed.rotationDegrees,
                scaleDown: max(scaleDown, 1)
            )
            if let result {
                return LinearHdrBuffer(
                    width: result.width,
                    height: result.height,
                    rgba16FloatData: result.rgba16FloatData,
                    scannerEv: result.scannerEv,
                    usedNativeCppEngine: true
                )
            }
        }

        // Fallback for Apple Lossless-JPEG DNG (compression=7) or external camera RAWs imported into Darkroom
        return loadViaCIRAWFilterFallback(url: url, scaleDown: scaleDown)
    }

    private static func loadViaCIRAWFilterFallback(url: URL, scaleDown: Int) -> LinearHdrBuffer? {
        guard let rawFilter = CIRAWFilter(imageURL: url) else { return nil }
        rawFilter.isDraftModeEnabled = false
        rawFilter.boostAmount = 0.0
        rawFilter.boostShadowAmount = 0.0
        rawFilter.sharpnessAmount = 0.0
        rawFilter.luminanceNoiseReductionAmount = 0.0
        rawFilter.colorNoiseReductionAmount = 0.0
        rawFilter.scaleFactor = 1.0 / Float(max(scaleDown, 1))

        guard let output = rawFilter.outputImage else { return nil }
        let extent = output.extent.integral
        let w = Int(extent.width)
        let h = Int(extent.height)
        guard w > 0, h > 0 else { return nil }

        let linearCs = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ciContext = CIContext(options: [
            .workingColorSpace: linearCs,
            .outputColorSpace: linearCs,
            .cacheIntermediates: false,
        ])
        var halfData = Data(count: w * h * 8)
        halfData.withUnsafeMutableBytes { ptr in
            ciContext.render(
                output,
                toBitmap: ptr.baseAddress!,
                rowBytes: w * 8,
                bounds: extent,
                format: .RGBAh,
                colorSpace: linearCs
            )
        }
        return LinearHdrBuffer(
            width: w,
            height: h,
            rgba16FloatData: halfData,
            scannerEv: 0.0,
            usedNativeCppEngine: false
        )
    }

    // MARK: - Parse TIFF/DNG Metadata (+ Optional Uncompressed 16-bit Bayer Strip)

    static func parseDng(data: Data, includePixels: Bool = true) throws -> ParsedDngMetadata {
        guard data.count > 64 else {
            throw NSError(domain: "MFilmDng", code: 1, userInfo: [NSLocalizedDescriptionKey: "DNG too small"])
        }
        let littleEndian = data[0] == 0x49 && data[1] == 0x49
        let ifd0Off = Int(readUInt32(data, at: 4, le: littleEndian))
        let ifd0 = readIfd(data, at: ifd0Off, le: littleEndian)

        var rawIfd = ifd0
        if ifd0[262]?.valueOrOffset != 32803, let subEntry = ifd0[330] {
            let subOffsets: [Int]
            if subEntry.count == 1 {
                subOffsets = [Int(subEntry.valueOrOffset)]
            } else {
                subOffsets = (0..<Int(subEntry.count)).map { k in
                    Int(readUInt32(data, at: Int(subEntry.valueOrOffset) + k * 4, le: littleEndian))
                }
            }
            for so in subOffsets {
                let sub = readIfd(data, at: so, le: littleEndian)
                if sub[262]?.valueOrOffset == 32803 {
                    rawIfd = sub
                    break
                }
            }
        }

        let width = Int(rawIfd[256]?.valueOrOffset ?? 0)
        let height = Int(rawIfd[257]?.valueOrOffset ?? 0)
        guard width > 0, height > 0 else {
            throw NSError(domain: "MFilmDng", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing DNG dimensions"])
        }
        let bits = Int(rawIfd[258]?.valueOrOffset ?? 16)
        let comp = Int(rawIfd[259]?.valueOrOffset ?? 1)
        let orientation = Int(ifd0[274]?.valueOrOffset ?? rawIfd[274]?.valueOrOffset ?? 1)

        let (cfaPattern, cfaBytes) = parseCfaPattern(data, entry: rawIfd[33422])
        let blackLevel = parseBlackLevel(data, entry: rawIfd[50714] ?? ifd0[50714], le: littleEndian)
        let whiteLevel = parseWhiteLevel(data, entry: rawIfd[50717] ?? ifd0[50717], le: littleEndian)
        let asShotNeutral = parseRationals(data, entry: ifd0[50728] ?? rawIfd[50728], count: 3, signed: false, le: littleEndian)
            ?? [0.5, 1.0, 0.6]
        let illum1 = Int(ifd0[50778]?.valueOrOffset ?? 21)
        let illum2 = Int(ifd0[50779]?.valueOrOffset ?? 17)
        let cm1 = parseRationals(data, entry: ifd0[50721], count: 9, signed: true, le: littleEndian)
            ?? [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let cm2 = parseRationals(data, entry: ifd0[50722], count: 9, signed: true, le: littleEndian)
        let baseExp = parseRationals(data, entry: ifd0[50730], count: 1, signed: true, le: littleEndian)?.first ?? 0.0

        let op2Entry = rawIfd[51009] ?? ifd0[51009]
        var rawOp2: Data? = nil
        if let e = op2Entry, Int(e.valueOrOffset) + Int(e.count) <= data.count, e.count >= 20 {
            rawOp2 = data.subdata(in: Int(e.valueOrOffset)..<(Int(e.valueOrOffset) + Int(e.count)))
        }
        let (gainMap, mapCols, mapRows) = parseGainMaps(op2Data: rawOp2, cfaPattern: cfaPattern)

        var bayerOut: Data? = nil
        if includePixels && comp == 1 && bits == 16, let stripOff = rawIfd[273] {
            let expectedBytes = width * height * 2
            var buf = Data()
            buf.reserveCapacity(expectedBytes)
            let stripCnt = rawIfd[279]
            if stripOff.count == 1 {
                let off = Int(stripOff.valueOrOffset)
                if off + expectedBytes <= data.count {
                    buf.append(data.subdata(in: off..<(off + expectedBytes)))
                }
            } else {
                let nStrips = Int(stripOff.count)
                for i in 0..<nStrips {
                    let off = readIntFromEntry(data, entry: stripOff, idx: i, le: littleEndian)
                    let cnt: Int
                    if let sc = stripCnt {
                        cnt = readIntFromEntry(data, entry: sc, idx: i, le: littleEndian)
                    } else {
                        cnt = expectedBytes / nStrips
                    }
                    let take = min(cnt, expectedBytes - buf.count, max(data.count - off, 0))
                    if take > 0 {
                        buf.append(data.subdata(in: off..<(off + take)))
                    }
                }
            }
            if buf.count == expectedBytes {
                bayerOut = buf
            }
        }

        return ParsedDngMetadata(
            width: width,
            height: height,
            compression: comp,
            bitsPerSample: bits,
            cfaPattern: cfaPattern,
            cfaBytes: cfaBytes,
            blackLevel: blackLevel,
            whiteLevel: whiteLevel,
            asShotNeutral: asShotNeutral,
            colorMatrix1: cm1,
            colorMatrix2: cm2,
            illuminant1: illum1,
            illuminant2: illum2,
            baselineExposure: baseExp,
            orientation: orientation,
            rawOpcodeList2: rawOp2,
            gainMap: gainMap,
            gainMapCols: mapCols,
            gainMapRows: mapRows,
            bayerData: bayerOut
        )
    }

    // MARK: - Write Standard Adobe DNG 1.4 (Uncompressed 16-bit Bayer + Embedded 256px RGB Thumbnail)

    static func writeStackedUncompressedDng(
        stackedBayer: Data,
        width: Int,
        height: Int,
        referenceMeta: ParsedDngMetadata,
        thumbnailRGB: (width: Int, height: Int, rgbBytes: Data)?,
        orientation: Int,
        stackCount: Int,
        to url: URL
    ) throws {
        var out = Data()
        out.reserveCapacity(stackedBayer.count + 262_144)

        func appendU16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        func appendU32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        func appendI32(_ v: Int32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        func pad4() {
            while out.count % 4 != 0 { out.append(0) }
        }

        // TIFF Header: "II", 42, IFD0 offset (8)
        out.append(contentsOf: [0x49, 0x49])
        appendU16(42)
        appendU32(8)

        let hasThumb = (thumbnailRGB != nil && thumbnailRGB!.rgbBytes.count == thumbnailRGB!.width * thumbnailRGB!.height * 3)
        let makeStr = "Apple\0".data(using: .ascii)!
        let modelStr = "iPhone SE (2nd generation)\0".data(using: .ascii)!
        let softStr = "M-Film Pro iOS\0".data(using: .ascii)!
        let descStr = "M-Film Pro 14-bit Multi-Frame Linear RAW (\(stackCount)x)\0".data(using: .ascii)!

        // Build IFD0 (thumbnail + global DNG camera calibration tags) and SubIFD0 (full-res 16-bit Bayer RAW)
        struct TagRecord {
            let tag: UInt16
            let type: UInt16
            let count: UInt32
            let inlineBytes: [UInt8]? // <= 4 bytes
            let externalData: Data?   // > 4 bytes
        }

        func makeU32Tag(_ tag: UInt16, _ v: UInt32) -> TagRecord {
            var le = v.littleEndian
            let b = withUnsafeBytes(of: &le) { Array($0) }
            return TagRecord(tag: tag, type: 4, count: 1, inlineBytes: b, externalData: nil)
        }
        func makeU16Tag(_ tag: UInt16, _ v: UInt16) -> TagRecord {
            var le = v.littleEndian
            var b = withUnsafeBytes(of: &le) { Array($0) }
            b.append(contentsOf: [0, 0])
            return TagRecord(tag: tag, type: 3, count: 1, inlineBytes: b, externalData: nil)
        }
        func makeU16PairTag(_ tag: UInt16, _ a: UInt16, _ b: UInt16) -> TagRecord {
            var al = a.littleEndian, bl = b.littleEndian
            var bytes = withUnsafeBytes(of: &al) { Array($0) }
            bytes.append(contentsOf: withUnsafeBytes(of: &bl) { Array($0) })
            return TagRecord(tag: tag, type: 3, count: 2, inlineBytes: bytes, externalData: nil)
        }
        func makeAsciiTag(_ tag: UInt16, _ d: Data) -> TagRecord {
            if d.count <= 4 {
                var b = Array(d)
                while b.count < 4 { b.append(0) }
                return TagRecord(tag: tag, type: 2, count: UInt32(d.count), inlineBytes: b, externalData: nil)
            }
            return TagRecord(tag: tag, type: 2, count: UInt32(d.count), inlineBytes: nil, externalData: d)
        }
        func makeRationals(_ tag: UInt16, _ vals: [Float], signed: Bool) -> TagRecord {
            var d = Data()
            let scale: Double = 10000.0
            for v in vals {
                if signed {
                    var num = Int32(round(Double(v) * scale)).littleEndian
                    var den = Int32(scale).littleEndian
                    withUnsafeBytes(of: &num) { d.append(contentsOf: $0) }
                    withUnsafeBytes(of: &den) { d.append(contentsOf: $0) }
                } else {
                    var num = UInt32(max(0, round(Double(v) * scale))).littleEndian
                    var den = UInt32(scale).littleEndian
                    withUnsafeBytes(of: &num) { d.append(contentsOf: $0) }
                    withUnsafeBytes(of: &den) { d.append(contentsOf: $0) }
                }
            }
            return TagRecord(tag: tag, type: signed ? 10 : 5, count: UInt32(vals.count), inlineBytes: nil, externalData: d)
        }

        // Write SubIFD0 tags (sorted strictly by ascending tag ID per TIFF spec!)
        var subTags: [TagRecord] = [
            makeU32Tag(254, 0),                                   // NewSubfileType = 0 (Full-resolution image)
            makeU32Tag(256, UInt32(width)),                       // ImageWidth
            makeU32Tag(257, UInt32(height)),                      // ImageLength
            makeU16Tag(258, 16),                                  // BitsPerSample = 16
            makeU16Tag(259, 1),                                   // Compression = Uncompressed
            makeU16Tag(262, 32803),                               // Photometric = CFA
            makeU32Tag(273, 0),                                   // StripOffsets (patched after payload append!)
            makeU16Tag(277, 1),                                   // SamplesPerPixel = 1
            makeU32Tag(278, UInt32(height)),                      // RowsPerStrip
            makeU32Tag(279, UInt32(stackedBayer.count)),          // StripByteCounts
            makeU16Tag(284, 1),                                   // PlanarConfiguration = Chunky
            makeU16PairTag(33421, 2, 2),                          // CFARepeatPatternDim = [2, 2]
            TagRecord(tag: 33422, type: 1, count: 4, inlineBytes: referenceMeta.cfaBytes, externalData: nil),
            makeU16PairTag(50713, 2, 2),                          // BlackLevelRepeatDim = [2, 2]
            makeRationals(50714, referenceMeta.blackLevel, signed: false),
            makeU32Tag(50717, UInt32(round(referenceMeta.whiteLevel))),
        ]
        if let op2 = referenceMeta.rawOpcodeList2, !op2.isEmpty {
            subTags.append(TagRecord(tag: 51009, type: 7, count: UInt32(op2.count), inlineBytes: nil, externalData: op2))
        }
        subTags.sort { $0.tag < $1.tag }

        // IFD0 tags (sorted strictly by ascending tag ID per TIFF spec!)
        var ifd0Tags: [TagRecord] = [
            makeAsciiTag(270, descStr),                           // ImageDescription
            makeAsciiTag(271, makeStr),                           // Make
            makeAsciiTag(272, modelStr),                          // Model
            makeU16Tag(274, UInt16(orientation)),                 // Orientation
            makeAsciiTag(305, softStr),                           // Software
            makeU32Tag(330, 0),                                   // SubIFDs offset (patched!)
            TagRecord(tag: 50706, type: 1, count: 4, inlineBytes: [1, 4, 0, 0], externalData: nil), // DNGVersion 1.4
            TagRecord(tag: 50707, type: 1, count: 4, inlineBytes: [1, 1, 0, 0], externalData: nil), // DNGBackwardVersion
            makeRationals(50721, referenceMeta.colorMatrix1, signed: true),
            makeRationals(50728, referenceMeta.asShotNeutral, signed: false),
            makeRationals(50730, [referenceMeta.baselineExposure], signed: true),
            makeU16Tag(50778, UInt16(referenceMeta.illuminant1)),
        ]
        if let cm2 = referenceMeta.colorMatrix2 {
            ifd0Tags.append(makeRationals(50722, cm2, signed: true))
            ifd0Tags.append(makeU16Tag(50779, UInt16(referenceMeta.illuminant2)))
        }
        if hasThumb, let thumb = thumbnailRGB {
            var bps = Data()
            var eight = UInt16(8).littleEndian
            for _ in 0..<3 { withUnsafeBytes(of: &eight) { bps.append(contentsOf: $0) } }
            ifd0Tags.append(contentsOf: [
                makeU32Tag(254, 1),                               // NewSubfileType = 1 (only when RGB thumbnail is present!)
                makeU32Tag(256, UInt32(thumb.width)),
                makeU32Tag(257, UInt32(thumb.height)),
                TagRecord(tag: 258, type: 3, count: 3, inlineBytes: nil, externalData: bps),
                makeU16Tag(259, 1),
                makeU16Tag(262, 2),                               // RGB thumbnail
                makeU32Tag(273, 0),                               // Thumb StripOffsets (patched!)
                makeU16Tag(277, 3),                               // SamplesPerPixel = 3
                makeU32Tag(278, UInt32(thumb.height)),
                makeU32Tag(279, UInt32(thumb.rgbBytes.count)),
                makeU16Tag(284, 1),
            ])
        }
        ifd0Tags.sort { $0.tag < $1.tag }

        func writeIfd(_ tags: [TagRecord]) -> [UInt16: Int] {
            var patchPositions: [UInt16: Int] = [:]
            appendU16(UInt16(tags.count))
            var deferred: [(patchPos: Int, data: Data)] = []
            for t in tags {
                appendU16(t.tag)
                appendU16(t.type)
                appendU32(t.count)
                let valPos = out.count
                patchPositions[t.tag] = valPos
                if let inline = t.inlineBytes {
                    out.append(contentsOf: inline)
                } else {
                    appendU32(0) // Placeholder offset
                    if let ext = t.externalData {
                        deferred.append((valPos, ext))
                    }
                }
            }
            appendU32(0) // next IFD = 0
            for item in deferred {
                pad4()
                var off = UInt32(out.count).littleEndian
                withUnsafeBytes(of: &off) { bytes in
                    out.replaceSubrange(item.patchPos..<(item.patchPos + 4), with: bytes)
                }
                out.append(item.data)
            }
            pad4()
            return patchPositions
        }

        // Write IFD0
        let ifd0Patches = writeIfd(ifd0Tags)

        // Append thumbnail RGB strip and patch IFD0 tag 273
        if hasThumb, let thumb = thumbnailRGB, let thumbStripPatch = ifd0Patches[273] {
            pad4()
            var thumbOff = UInt32(out.count).littleEndian
            withUnsafeBytes(of: &thumbOff) { bytes in
                out.replaceSubrange(thumbStripPatch..<(thumbStripPatch + 4), with: bytes)
            }
            out.append(thumb.rgbBytes)
            pad4()
        }

        // Write SubIFD0 and patch IFD0 tag 330
        let subIfdStart = UInt32(out.count)
        if let subPatch = ifd0Patches[330] {
            var off = subIfdStart.littleEndian
            withUnsafeBytes(of: &off) { bytes in
                out.replaceSubrange(subPatch..<(subPatch + 4), with: bytes)
            }
        }
        let subPatches = writeIfd(subTags)

        // Append 16-bit stacked Bayer payload and patch SubIFD0 tag 273
        pad4()
        let bayerOff = UInt32(out.count)
        if let bayerPatch = subPatches[273] {
            var off = bayerOff.littleEndian
            withUnsafeBytes(of: &off) { bytes in
                out.replaceSubrange(bayerPatch..<(bayerPatch + 4), with: bytes)
            }
        }
        out.append(stackedBayer)

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try out.write(to: url, options: .atomic)
    }

    /// Creates a sensor-aligned RGB8 thumbnail <= 256px on the long edge matching raw sensor aspect ratio.
    static func makeThumbnailRGB(from cgImage: CGImage, rawW: Int, rawH: Int) -> (width: Int, height: Int, rgbBytes: Data)? {
        let maxDim = 256
        let aspect = Double(rawW) / Double(max(rawH, 1))
        let tw: Int
        let th: Int
        if rawW >= rawH {
            tw = maxDim
            th = max(1, min(maxDim, Int(round(Double(maxDim) / aspect))))
        } else {
            th = maxDim
            tw = max(1, min(maxDim, Int(round(Double(maxDim) * aspect))))
        }

        var rgba = [UInt8](repeating: 0, count: tw * th * 4)
        guard let ctx = CGContext(
            data: &rgba,
            width: tw,
            height: th,
            bitsPerComponent: 8,
            bytesPerRow: tw * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: tw, height: th))

        var rgb = Data(count: tw * th * 3)
        rgb.withUnsafeMutableBytes { ptr in
            guard let dst = ptr.bindMemory(to: UInt8.self).baseAddress else { return }
            var s = 0
            var d = 0
            for _ in 0..<(tw * th) {
                dst[d] = rgba[s]
                dst[d + 1] = rgba[s + 1]
                dst[d + 2] = rgba[s + 2]
                s += 4
                d += 3
            }
        }
        return (tw, th, rgb)
    }

    // MARK: - Low-Level TIFF Helpers

    private static let nullOrNil: IfdEntry? = nil

    private static func readUInt16(_ d: Data, at off: Int, le: Bool) -> UInt16 {
        guard off >= 0, off + 2 <= d.count else { return 0 }
        let b0 = UInt16(d[off]), b1 = UInt16(d[off + 1])
        return le ? (b0 | (b1 << 8)) : ((b0 << 8) | b1)
    }

    private static func readUInt32(_ d: Data, at off: Int, le: Bool) -> UInt32 {
        guard off >= 0, off + 4 <= d.count else { return 0 }
        let b0 = UInt32(d[off]), b1 = UInt32(d[off + 1]), b2 = UInt32(d[off + 2]), b3 = UInt32(d[off + 3])
        return le ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }

    private static func readInt32(_ d: Data, at off: Int, le: Bool) -> Int32 {
        Int32(bitPattern: readUInt32(d, at: off, le: le))
    }

    private static func readFloatBE(_ d: Data, at off: Int) -> Float {
        Float(bitPattern: readUInt32(d, at: off, le: false))
    }

    private static func readIfd(_ d: Data, at off: Int, le: Bool) -> [UInt16: IfdEntry] {
        guard off >= 0, off + 2 <= d.count else { return [:] }
        let count = Int(readUInt16(d, at: off, le: le))
        var map: [UInt16: IfdEntry] = [:]
        map.reserveCapacity(count)
        for i in 0..<count {
            let base = off + 2 + i * 12
            guard base + 12 <= d.count else { break }
            let tag = readUInt16(d, at: base, le: le)
            let type = readUInt16(d, at: base + 2, le: le)
            let cnt = readUInt32(d, at: base + 4, le: le)
            let valOff: UInt32 = (cnt == 1 && type == 3)
                ? UInt32(readUInt16(d, at: base + 8, le: le))
                : readUInt32(d, at: base + 8, le: le)
            map[tag] = IfdEntry(tag: tag, type: type, count: cnt, valueOrOffset: valOff, rawFieldOffset: base + 8)
        }
        return map
    }

    private static func readIntFromEntry(_ d: Data, entry: IfdEntry, idx: Int, le: Bool) -> Int {
        switch entry.type {
        case 3: return Int(readUInt16(d, at: Int(entry.valueOrOffset) + idx * 2, le: le))
        default: return Int(readUInt32(d, at: Int(entry.valueOrOffset) + idx * 4, le: le))
        }
    }

    private static func parseCfaPattern(_ d: Data, entry: IfdEntry?) -> (Int, [UInt8]) {
        guard let e = entry else { return (0, [0, 1, 1, 2]) }
        let off = e.count <= 4 ? e.rawFieldOffset : Int(e.valueOrOffset)
        guard off + 4 <= d.count else { return (0, [0, 1, 1, 2]) }
        let b = [d[off], d[off + 1], d[off + 2], d[off + 3]]
        let code: Int
        switch (b[0], b[1], b[2], b[3]) {
        case (0, 1, 1, 2): code = 0 // RGGB
        case (1, 0, 2, 1): code = 1 // GRBG
        case (1, 2, 0, 1): code = 2 // GBRG
        case (2, 1, 1, 0): code = 3 // BGGR
        default: code = 0
        }
        return (code, b)
    }

    private static func parseBlackLevel(_ d: Data, entry: IfdEntry?, le: Bool) -> [Float] {
        guard let e = entry else { return [0, 0, 0, 0] }
        if e.type == 5, let r = parseRationals(d, entry: e, count: min(Int(e.count), 4), signed: false, le: le) {
            return (0..<4).map { r[min($0, r.count - 1)] }
        }
        if e.count >= 2 && (e.type == 3 || e.type == 4) {
            let n = min(Int(e.count), 4)
            let vals: [Float]
            if e.type == 3 && e.count == 2 {
                // Two uint16 values fit inline inside the 4-byte valueOrOffset field
                vals = [
                    Float(readUInt16(d, at: e.rawFieldOffset, le: le)),
                    Float(readUInt16(d, at: e.rawFieldOffset + 2, le: le)),
                ]
            } else {
                vals = (0..<n).map { Float(readIntFromEntry(d, entry: e, idx: $0, le: le)) }
            }
            return (0..<4).map { vals[min($0, vals.count - 1)] }
        }
        let v = Float(e.valueOrOffset)
        return [v, v, v, v]
    }

    private static func parseWhiteLevel(_ d: Data, entry: IfdEntry?, le: Bool) -> Float {
        guard let e = entry else { return 16383.0 }
        return e.count == 1 ? Float(e.valueOrOffset) : Float(readIntFromEntry(d, entry: e, idx: 0, le: le))
    }

    private static func parseRationals(_ d: Data, entry: IfdEntry?, count: Int, signed: Bool, le: Bool) -> [Float]? {
        guard let e = entry, Int(e.count) >= count else { return nil }
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let off = Int(e.valueOrOffset) + i * 8
            guard off + 8 <= d.count else { return nil }
            if signed {
                let num = readInt32(d, at: off, le: le)
                let den = readInt32(d, at: off + 4, le: le)
                out[i] = den != 0 ? Float(num) / Float(den) : 0
            } else {
                let num = readUInt32(d, at: off, le: le)
                let den = readUInt32(d, at: off + 4, le: le)
                out[i] = den != 0 ? Float(num) / Float(den) : 0
            }
        }
        return out
    }

    private static func parseGainMaps(op2Data: Data?, cfaPattern: Int) -> ([Float]?, Int, Int) {
        guard let data = op2Data, data.count >= 20 else { return (nil, 0, 0) }
        let opCount = Int(readUInt32(data, at: 0, le: false))
        guard opCount > 0, opCount <= 16 else { return (nil, 0, 0) }

        var pos = 4
        var mapCols = 0
        var mapRows = 0
        var combined: [Float]? = nil

        for _ in 0..<opCount {
            guard pos + 16 <= data.count else { break }
            let opId = readUInt32(data, at: pos, le: false)
            let dataSize = Int(readUInt32(data, at: pos + 12, le: false))
            pos += 16
            let nextPos = pos + dataSize
            guard nextPos <= data.count else { break }

            if opId == 9 && dataSize >= 76 {
                let top = Int(readUInt32(data, at: pos, le: false))
                let left = Int(readUInt32(data, at: pos + 4, le: false))
                let mPointsV = Int(readUInt32(data, at: pos + 32, le: false))
                let mPointsH = Int(readUInt32(data, at: pos + 36, le: false))
                let mapPlanes = Int(readUInt32(data, at: pos + 72, le: false))
                let floatsOff = pos + 76

                if (2...64).contains(mPointsV), (2...64).contains(mPointsH), mapPlanes == 1,
                   floatsOff + mPointsV * mPointsH * 4 <= nextPos {
                    if combined == nil {
                        mapCols = mPointsH
                        mapRows = mPointsV
                        combined = [Float](repeating: 1.0, count: mapRows * mapCols * 4)
                    }
                    if mPointsH == mapCols && mPointsV == mapRows {
                        let subChan = subChannelForOrigin(x: left & 1, y: top & 1, cfa: cfaPattern)
                        for idx in 0..<(mapRows * mapCols) {
                            combined![idx * 4 + subChan] = readFloatBE(data, at: floatsOff + idx * 4)
                        }
                    }
                }
            }
            pos = nextPos
        }
        return (combined, mapCols, mapRows)
    }

    private static func subChannelForOrigin(x: Int, y: Int, cfa: Int) -> Int {
        let p = ((y & 1) << 1) | (x & 1)
        switch cfa {
        case 0: return p
        case 1: return [1, 0, 3, 2][p]
        case 2: return [2, 3, 0, 1][p]
        default: return [3, 2, 1, 0][p]
        }
    }
}
