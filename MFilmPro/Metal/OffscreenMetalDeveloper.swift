import CoreGraphics
import Foundation
import Metal
import UIKit

/// Headless full-resolution Metal 3 film developer supporting BOTH:
/// 1) True 14-bit/16-bit Linear HDR RAW (MTLTexture .rgba16Float -> Halation -> Cineon 3D LUT -> Grain)
/// 2) Standard 8-bit sRGB JPEG/HEIC gallery imports
/// Strictly scoped in autoreleasepool with zero duplicate readback copies for 3 GB RAM Jetsam safety.
final class OffscreenMetalDeveloper {
    let device: MTLDevice
    private let shaders: MetalShaderBundle
    private let lutLoader: Lut3DLoader

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let dev = device else { return nil }
        self.device = dev
        guard let bundle = try? MetalShaderBundle(device: dev, pixelFormat: .rgba8Unorm) else { return nil }
        self.shaders = bundle
        self.lutLoader = Lut3DLoader(device: dev)
    }

    func developLinearHdr(
        rgba16FloatData: Data,
        width: Int,
        height: Int,
        scannerEv: Float,
        stock: FilmStock,
        recipe: RecipeConfig,
        portrait: PortraitRenderParams,
        portraitMaskTexture: MTLTexture?,
        cropPreset: DigitalCropPreset = .wide28mm,
        captureDate: Date = Date()
    ) throws -> CGImage {
        return try autoreleasepool {
            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: width,
                height: height,
                mipmapped: false
            )
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            guard let hdrTex = device.makeTexture(descriptor: desc) else {
                throw NSError(domain: "MFilmDev", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate RGBA16Float texture"])
            }
            rgba16FloatData.withUnsafeBytes { ptr in
                hdrTex.replace(
                    region: MTLRegionMake2D(0, 0, width, height),
                    mipmapLevel: 0,
                    withBytes: ptr.baseAddress!,
                    bytesPerRow: width * 8
                )
            }

            let effectiveScannerEv: Float
            if recipe.autoScannerKey && !stock.isSlide {
                effectiveScannerEv = scannerEv
            } else if stock.isSlide {
                effectiveScannerEv = scannerEv * 0.85
            } else {
                effectiveScannerEv = scannerEv * 0.92
            }

            return try renderTexture(
                inputTex: hdrTex,
                isLinearHdr: true,
                scannerEv: effectiveScannerEv,
                stock: stock,
                recipe: recipe,
                portrait: portrait,
                portraitMaskTexture: portraitMaskTexture,
                cropPreset: cropPreset,
                captureDate: captureDate
            )
        }
    }

    func developSrgbImage(
        cgImage: CGImage,
        stock: FilmStock,
        recipe: RecipeConfig,
        portrait: PortraitRenderParams,
        portraitMaskTexture: MTLTexture?,
        cropPreset: DigitalCropPreset = .wide28mm,
        captureDate: Date = Date()
    ) throws -> CGImage {
        return try autoreleasepool {
            let w = cgImage.width
            let h = cgImage.height
            let srgbCs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            var rgba = Data(count: w * h * 4)
            let drew: Bool = rgba.withUnsafeMutableBytes { ptr in
                guard let ctx = CGContext(
                    data: ptr.baseAddress,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: srgbCs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ) else { return false }
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drew else {
                throw NSError(domain: "MFilmDev", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot create CGContext"])
            }

            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
            desc.usage = [.shaderRead]
            desc.storageMode = .shared
            guard let srgbTex = device.makeTexture(descriptor: desc) else {
                throw NSError(domain: "MFilmDev", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate sRGB texture"])
            }
            rgba.withUnsafeBytes { ptr in
                srgbTex.replace(
                    region: MTLRegionMake2D(0, 0, w, h),
                    mipmapLevel: 0,
                    withBytes: ptr.baseAddress!,
                    bytesPerRow: w * 4
                )
            }

            return try renderTexture(
                inputTex: srgbTex,
                isLinearHdr: false,
                scannerEv: 0.0,
                stock: stock,
                recipe: recipe,
                portrait: portrait,
                portraitMaskTexture: portraitMaskTexture,
                cropPreset: cropPreset,
                captureDate: captureDate
            )
        }
    }

    private func renderTexture(
        inputTex: MTLTexture,
        isLinearHdr: Bool,
        scannerEv: Float,
        stock: FilmStock,
        recipe: RecipeConfig,
        portrait: PortraitRenderParams,
        portraitMaskTexture: MTLTexture?,
        cropPreset: DigitalCropPreset,
        captureDate: Date
    ) throws -> CGImage {
        let outW = inputTex.width
        let outH = inputTex.height
        let lutTex = try lutLoader.texture(for: stock)

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: outW, height: outH, mipmapped: false)
        outDesc.usage = [.renderTarget, .shaderRead]
        outDesc.storageMode = .shared
        guard let outTex = device.makeTexture(descriptor: outDesc),
              let cmdBuf = shaders.commandQueue.makeCommandBuffer() else {
            throw NSError(domain: "MFilmDev", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to create offscreen render resources"])
        }

        let crop = max(cropPreset.rawValue, 1.0)
        let uvScale = SIMD2<Float>(1.0 / crop, 1.0 / crop)
        let uvOffset = (SIMD2<Float>(1, 1) - uvScale) * 0.5
        var srcXform = MFilmTransformUniforms(uvScale: uvScale, uvOffset: uvOffset)
        var identityXform = MFilmTransformUniforms(uvScale: SIMD2<Float>(1, 1), uvOffset: SIMD2<Float>(0, 0))

        var activeInput = inputTex
        var activeXform = srcXform

        if portrait.enabled {
            let bFmt: MTLPixelFormat = isLinearHdr ? .rgba16Float : .rgba8Unorm
            let bDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: bFmt, width: outW, height: outH, mipmapped: false)
            bDesc.usage = [.renderTarget, .shaderRead]
            bDesc.storageMode = .private
            if let bokehOut = device.makeTexture(descriptor: bDesc) {
                let shortSide = Float(min(outW, outH))
                var bUni = MFilmBokehUniforms(
                    bokehRadius: portrait.bokehRadiusUV,
                    bokehSwirl: portrait.style.swirlFactor,
                    useRadial: portraitMaskTexture == nil ? 1.0 : 0.0,
                    tapCount: Int32(Se2020DeviceProfile.iPhoneSE2020.exportBokehTapCount),
                    focusPoint: SIMD2<Float>(portrait.focusX, portrait.focusY),
                    aspectScale: SIMD2<Float>(shortSide / Float(outW), shortSide / Float(outH)),
                    uvScale: uvScale,
                    uvOffset: uvOffset
                )
                encode(
                    cmdBuf: cmdBuf,
                    target: bokehOut,
                    pipeline: isLinearHdr ? shaders.bokehHdrPipeline : shaders.bokehSrgbPipeline,
                    xform: &srcXform,
                    fragUniforms: &bUni,
                    fragSize: MemoryLayout<MFilmBokehUniforms>.stride,
                    textures: [inputTex, portraitMaskTexture ?? shaders.fallbackMaskTexture]
                )
                activeInput = bokehOut
                activeXform = identityXform
            }
        }

        let totalEv = stock.ev + recipe.exposureTrimEv + scannerEv
        let halStrength = stock.halation * recipe.halationMultiplier
        var halResultTex = shaders.fallbackBlackTexture

        if halStrength > 0.001 {
            let hw = max(outW / 4, 1)
            let hh = max(outH / 4, 1)
            let hDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: hw, height: hh, mipmapped: false)
            hDesc.usage = [.renderTarget, .shaderRead]
            hDesc.storageMode = .private
            if let hA = device.makeTexture(descriptor: hDesc),
               let hB = device.makeTexture(descriptor: hDesc) {
                var extUni = MFilmHalationExtractUniforms(totalEv: totalEv, halThr: stock.halThreshold)
                encode(
                    cmdBuf: cmdBuf,
                    target: hA,
                    pipeline: isLinearHdr ? shaders.halExtractHdrPipeline : shaders.halExtractSrgbPipeline,
                    xform: &activeXform,
                    fragUniforms: &extUni,
                    fragSize: MemoryLayout<MFilmHalationExtractUniforms>.stride,
                    textures: [activeInput]
                )

                let shortSide = Float(min(outW, outH))
                let scale = max(shortSide / 1080.0, 0.5)
                let stepX = (1.5 * scale) / Float(hw)
                let stepY = (1.5 * scale) / Float(hh)

                var blurH = MFilmBlurUniforms(texelStep: SIMD2<Float>(stepX, 0))
                encode(cmdBuf: cmdBuf, target: hB, pipeline: shaders.blurSepPipeline, xform: &identityXform, fragUniforms: &blurH, fragSize: MemoryLayout<MFilmBlurUniforms>.stride, textures: [hA])
                var blurV = MFilmBlurUniforms(texelStep: SIMD2<Float>(0, stepY))
                encode(cmdBuf: cmdBuf, target: hA, pipeline: shaders.blurSepPipeline, xform: &identityXform, fragUniforms: &blurV, fragSize: MemoryLayout<MFilmBlurUniforms>.stride, textures: [hB])
                halResultTex = hA
            }
        }

        let digits = QuartzDateDigits.encode(captureDate)
        let tint = stock.halationTintSIMD
        var compUni = MFilmCompositeUniforms(
            halTintAndStrength: SIMD4<Float>(tint.x, tint.y, tint.z, halStrength),
            toneParams: SIMD4<Float>(totalEv, recipe.vignetteStrength, stock.halThreshold, recipe.lutIntensity),
            grainParams: SIMD4<Float>(
                stock.grain * recipe.grainMultiplier,
                stock.grainSize,
                stock.isMono ? 1.0 : 0.0,
                Float(captureDate.timeIntervalSince1970.truncatingRemainder(dividingBy: 997.0))
            ),
            overlayParams: SIMD4<Float>(
                Float(outW),
                Float(outH),
                0.0,
                recipe.dateStampEnabled ? 1.0 : 0.0
            ),
            dateDigits0: digits.0,
            dateDigits1: digits.1
        )
        encode(
            cmdBuf: cmdBuf,
            target: outTex,
            pipeline: isLinearHdr ? shaders.compositeHdrPipeline : shaders.compositeSrgbPipeline,
            xform: &activeXform,
            fragUniforms: &compUni,
            fragSize: MemoryLayout<MFilmCompositeUniforms>.stride,
            textures: [activeInput, halResultTex, lutTex]
        )

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()

        if let err = cmdBuf.error {
            throw err
        }

        // Single zero-duplicate Data allocation for readback (saves 48.8 MB peak RAM on SE 2020!)
        var outData = Data(count: outW * outH * 4)
        outData.withUnsafeMutableBytes { ptr in
            outTex.getBytes(ptr.baseAddress!, bytesPerRow: outW * 4, from: MTLRegionMake2D(0, 0, outW, outH), mipmapLevel: 0)
        }
        guard let dataProvider = CGDataProvider(data: outData as CFData) else {
            throw NSError(domain: "MFilmDev", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGDataProvider"])
        }
        let srgbCs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let cg = CGImage(
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: outW * 4,
            space: srgbCs,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: dataProvider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        ) else {
            throw NSError(domain: "MFilmDev", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to build output CGImage"])
        }
        return cg
    }

    private func encode<T>(
        cmdBuf: MTLCommandBuffer,
        target: MTLTexture,
        pipeline: MTLRenderPipelineState,
        xform: inout MFilmTransformUniforms,
        fragUniforms: inout T,
        fragSize: Int,
        textures: [MTLTexture]
    ) {
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = target
        rpd.colorAttachments[0].loadAction = .dontCare
        rpd.colorAttachments[0].storeAction = .store
        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) else { return }
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&xform, length: MemoryLayout<MFilmTransformUniforms>.stride, index: 0)
        enc.setFragmentBytes(&fragUniforms, length: fragSize, index: 0)
        for (idx, tex) in textures.enumerated() {
            enc.setFragmentTexture(tex, index: idx)
        }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
    }
}
