import CoreVideo
import Foundation
import Metal
import MetalKit
import simd

/// Shared Metal 3 shader pipelines for both live 60fps viewfinder & offscreen full-res HDR development.
final class MetalShaderBundle {
    let device: MTLDevice
    let commandQueue: MTLCommandQueue
    let bokehSrgbPipeline: MTLRenderPipelineState
    let bokehHdrPipeline: MTLRenderPipelineState
    let halExtractSrgbPipeline: MTLRenderPipelineState
    let halExtractHdrPipeline: MTLRenderPipelineState
    let blurSepPipeline: MTLRenderPipelineState
    let compositeSrgbPipeline: MTLRenderPipelineState
    let compositeHdrPipeline: MTLRenderPipelineState
    let fallbackMaskTexture: MTLTexture
    let fallbackBlackTexture: MTLTexture

    init(device: MTLDevice, pixelFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        guard let queue = device.makeCommandQueue() else {
            throw NSError(domain: "MFilmMetal", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot create MTLCommandQueue"])
        }
        self.commandQueue = queue

        guard let library = device.makeDefaultLibrary() else {
            throw NSError(domain: "MFilmMetal", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot load default Metal library"])
        }
        guard let vertFn = library.makeFunction(name: "mfilmFullscreenVert") else {
            throw NSError(domain: "MFilmMetal", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing mfilmFullscreenVert"])
        }

        func makePipe(_ fragName: String, linearHdr: Bool?, colorFormat: MTLPixelFormat) throws -> MTLRenderPipelineState {
            let fragFn: MTLFunction?
            if let hdr = linearHdr {
                var val = hdr
                let constants = MTLFunctionConstantValues()
                constants.setConstantValue(&val, type: .bool, index: 0)
                fragFn = try library.makeFunction(name: fragName, constantValues: constants)
            } else {
                fragFn = library.makeFunction(name: fragName)
            }
            guard let fn = fragFn else {
                throw NSError(domain: "MFilmMetal", code: 4, userInfo: [NSLocalizedDescriptionKey: "Missing shader \(fragName)"])
            }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vertFn
            desc.fragmentFunction = fn
            desc.colorAttachments[0].pixelFormat = colorFormat
            return try device.makeRenderPipelineState(descriptor: desc)
        }

        self.bokehSrgbPipeline = try makePipe("mfilmBokehFrag", linearHdr: false, colorFormat: .rgba8Unorm)
        self.bokehHdrPipeline = try makePipe("mfilmBokehFrag", linearHdr: true, colorFormat: .rgba16Float)
        self.halExtractSrgbPipeline = try makePipe("mfilmHalationExtractFrag", linearHdr: false, colorFormat: .r16Float)
        self.halExtractHdrPipeline = try makePipe("mfilmHalationExtractFrag", linearHdr: true, colorFormat: .r16Float)
        self.blurSepPipeline = try makePipe("mfilmBlurSepFrag", linearHdr: nil, colorFormat: .r16Float)
        self.compositeSrgbPipeline = try makePipe("mfilmCompositeFrag", linearHdr: false, colorFormat: pixelFormat)
        self.compositeHdrPipeline = try makePipe("mfilmCompositeFrag", linearHdr: true, colorFormat: pixelFormat)

        let oneR8 = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1, height: 1, mipmapped: false)
        oneR8.usage = [.shaderRead]
        guard let maskTex = device.makeTexture(descriptor: oneR8),
              let blackTex = device.makeTexture(descriptor: oneR8) else {
            throw NSError(domain: "MFilmMetal", code: 5, userInfo: [NSLocalizedDescriptionKey: "Failed to create fallback textures"])
        }
        var whiteByte: UInt8 = 255
        var zeroByte: UInt8 = 0
        maskTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &whiteByte, bytesPerRow: 1)
        blackTex.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zeroByte, bytesPerRow: 1)
        self.fallbackMaskTexture = maskTex
        self.fallbackBlackTexture = blackTex
    }
}

/// Live 60fps MTKView renderer using zero-copy CVMetalTextureCache + pooled FBO textures (SE 2020 3 GB RAM safe).
final class MetalFilmPipeline: NSObject, MTKViewDelegate {
    let device: MTLDevice
    let shaders: MetalShaderBundle
    let lutLoader: Lut3DLoader

    private var textureCache: CVMetalTextureCache?
    private let frameLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?
    private var latestMaskTexture: MTLTexture?
    private var latestMaskHasSubject: Bool = false

    private var currentStock: FilmStock?
    private var currentLutTex: MTLTexture?
    private var currentState = ProCameraState()
    private var deviceProfile = Se2020DeviceProfile.iPhoneSE2020

    private var bokehTex: MTLTexture?
    private var halA: MTLTexture?
    private var halB: MTLTexture?
    private var frameCounter: Float = 0

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let dev = device else { return nil }
        self.device = dev
        guard let bundle = try? MetalShaderBundle(device: dev, pixelFormat: .bgra8Unorm) else { return nil }
        self.shaders = bundle
        self.lutLoader = Lut3DLoader(device: dev)
        super.init()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, dev, nil, &textureCache)
    }

    func update(stock: FilmStock, state: ProCameraState, profile: Se2020DeviceProfile) {
        let lut = try? lutLoader.texture(for: stock)
        frameLock.lock()
        self.currentStock = stock
        if let lut { self.currentLutTex = lut }
        self.currentState = state
        self.deviceProfile = profile
        frameLock.unlock()
    }

    func pushCameraFrame(_ pixelBuffer: CVPixelBuffer) {
        frameLock.lock()
        latestPixelBuffer = pixelBuffer
        frameLock.unlock()
    }

    func pushPortraitMask(_ maskTex: MTLTexture?, hasSubject: Bool) {
        frameLock.lock()
        latestMaskTexture = maskTex
        latestMaskHasSubject = hasSubject
        frameLock.unlock()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        autoreleasepool {
            guard let drawable = view.currentDrawable,
                  let rpd = view.currentRenderPassDescriptor else { return }

            frameLock.lock()
            let pixelBuf = latestPixelBuffer
            let stock = currentStock
            let lutTex = currentLutTex
            let state = currentState
            let maskTex = latestMaskTexture
            let hasSubject = latestMaskHasSubject
            let profile = deviceProfile
            frameLock.unlock()

            guard let pixelBuf, let stock, let lutTex, let cache = textureCache else { return }
            CVMetalTextureCacheFlush(cache, 0)

            let srcW = CVPixelBufferGetWidth(pixelBuf)
            let srcH = CVPixelBufferGetHeight(pixelBuf)
            var cvTex: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault,
                cache,
                pixelBuf,
                nil,
                .bgra8Unorm,
                srcW,
                srcH,
                0,
                &cvTex
            )
            guard status == kCVReturnSuccess, let cvTex, let inputTex = CVMetalTextureGetTexture(cvTex) else { return }

            let outW = max(Int(view.drawableSize.width), 1)
            let outH = max(Int(view.drawableSize.height), 1)
            ensurePools(outW: outW, outH: outH)

            guard let cmdBuf = shaders.commandQueue.makeCommandBuffer() else { return }

            let srcAspect = Float(srcW) / Float(max(srcH, 1))
            let dstAspect = Float(outW) / Float(max(outH, 1))
            var baseScale = SIMD2<Float>(1, 1)
            if srcAspect > dstAspect {
                baseScale.x = dstAspect / srcAspect
            } else {
                baseScale.y = srcAspect / dstAspect
            }
            let crop = max(state.cropPreset.rawValue, 1.0)
            let uvScale = baseScale / crop
            let uvOffset = (SIMD2<Float>(1, 1) - uvScale) * 0.5
            var srcTransform = MFilmTransformUniforms(uvScale: uvScale, uvOffset: uvOffset)
            var identityTransform = MFilmTransformUniforms(uvScale: SIMD2<Float>(1, 1), uvOffset: SIMD2<Float>(0, 0))

            var activeInputTex: MTLTexture = inputTex
            var activeTransform = srcTransform
            if state.portrait.enabled, let bTex = bokehTex {
                let shortSide = Float(min(outW, outH))
                var bUni = MFilmBokehUniforms(
                    bokehRadius: state.portrait.bokehRadiusUV,
                    bokehSwirl: state.portrait.style.swirlFactor,
                    useRadial: (hasSubject && maskTex != nil) ? 0.0 : 1.0,
                    tapCount: Int32(profile.liveBokehTapCount),
                    focusPoint: SIMD2<Float>(state.portrait.focusX, state.portrait.focusY),
                    aspectScale: SIMD2<Float>(shortSide / Float(outW), shortSide / Float(outH)),
                    uvScale: uvScale,
                    uvOffset: uvOffset
                )
                encodePass(
                    cmdBuf: cmdBuf,
                    target: bTex,
                    pipeline: shaders.bokehSrgbPipeline,
                    xform: &srcTransform,
                    fragUniforms: &bUni,
                    fragUniformSize: MemoryLayout<MFilmBokehUniforms>.stride,
                    textures: [inputTex, maskTex ?? shaders.fallbackMaskTexture]
                )
                activeInputTex = bTex
                activeTransform = identityTransform
            }

            let totalEv = stock.ev + state.recipe.exposureTrimEv
            let halStrength = stock.halation * state.recipe.halationMultiplier

            var halResultTex: MTLTexture = shaders.fallbackBlackTexture
            if halStrength > 0.001, let hA = halA, let hB = halB {
                var extUni = MFilmHalationExtractUniforms(totalEv: totalEv, halThr: stock.halThreshold)
                encodePass(
                    cmdBuf: cmdBuf,
                    target: hA,
                    pipeline: shaders.halExtractSrgbPipeline,
                    xform: &activeTransform,
                    fragUniforms: &extUni,
                    fragUniformSize: MemoryLayout<MFilmHalationExtractUniforms>.stride,
                    textures: [activeInputTex]
                )

                let shortSide = Float(min(outW, outH))
                let scale = max(shortSide / 1080.0, 0.5)
                let stepX = (1.5 * scale) / Float(max(hA.width, 1))
                let stepY = (1.5 * scale) / Float(max(hA.height, 1))

                var blurH = MFilmBlurUniforms(texelStep: SIMD2<Float>(stepX, 0))
                encodePass(
                    cmdBuf: cmdBuf,
                    target: hB,
                    pipeline: shaders.blurSepPipeline,
                    xform: &identityTransform,
                    fragUniforms: &blurH,
                    fragUniformSize: MemoryLayout<MFilmBlurUniforms>.stride,
                    textures: [hA]
                )

                var blurV = MFilmBlurUniforms(texelStep: SIMD2<Float>(0, stepY))
                encodePass(
                    cmdBuf: cmdBuf,
                    target: hA,
                    pipeline: shaders.blurSepPipeline,
                    xform: &identityTransform,
                    fragUniforms: &blurV,
                    fragUniformSize: MemoryLayout<MFilmBlurUniforms>.stride,
                    textures: [hB]
                )
                halResultTex = hA
            }

            frameCounter += 1
            let digits = QuartzDateDigits.encode()
            let tint = stock.halationTintSIMD
            var compUni = MFilmCompositeUniforms(
                halTintAndStrength: SIMD4<Float>(tint.x, tint.y, tint.z, halStrength),
                toneParams: SIMD4<Float>(totalEv, state.recipe.vignetteStrength, stock.halThreshold, state.recipe.lutIntensity),
                grainParams: SIMD4<Float>(
                    stock.grain * state.recipe.grainMultiplier,
                    stock.grainSize,
                    stock.isMono ? 1.0 : 0.0,
                    frameCounter.truncatingRemainder(dividingBy: 997.0)
                ),
                overlayParams: SIMD4<Float>(
                    Float(outW),
                    Float(outH),
                    (state.isManualFocus && state.focusPeakingEnabled) ? 1.0 : 0.0,
                    state.recipe.dateStampEnabled ? 1.0 : 0.0
                ),
                dateDigits0: digits.0,
                dateDigits1: digits.1
            )

            if let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) {
                enc.setRenderPipelineState(shaders.compositeSrgbPipeline)
                enc.setVertexBytes(&activeTransform, length: MemoryLayout<MFilmTransformUniforms>.stride, index: 0)
                enc.setFragmentBytes(&compUni, length: MemoryLayout<MFilmCompositeUniforms>.stride, index: 0)
                enc.setFragmentTexture(activeInputTex, index: 0)
                enc.setFragmentTexture(halResultTex, index: 1)
                enc.setFragmentTexture(lutTex, index: 2)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                enc.endEncoding()
            }

            cmdBuf.present(drawable)
            cmdBuf.commit()
        }
    }

    private func ensurePools(outW: Int, outH: Int) {
        if bokehTex == nil || bokehTex?.width != outW || bokehTex?.height != outH {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: outW, height: outH, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            bokehTex = device.makeTexture(descriptor: desc)
        }
        let hw = max(outW / 4, 1)
        let hh = max(outH / 4, 1)
        if halA == nil || halA?.width != hw || halA?.height != hh {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: hw, height: hh, mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            halA = device.makeTexture(descriptor: desc)
            halB = device.makeTexture(descriptor: desc)
        }
    }

    private func encodePass<T>(
        cmdBuf: MTLCommandBuffer,
        target: MTLTexture,
        pipeline: MTLRenderPipelineState,
        xform: inout MFilmTransformUniforms,
        fragUniforms: inout T,
        fragUniformSize: Int,
        textures: [MTLTexture]
    ) {
        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = target
        rpd.colorAttachments[0].loadAction = .dontCare
        rpd.colorAttachments[0].storeAction = .store
        guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) else { return }
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&xform, length: MemoryLayout<MFilmTransformUniforms>.stride, index: 0)
        enc.setFragmentBytes(&fragUniforms, length: fragUniformSize, index: 0)
        for (idx, tex) in textures.enumerated() {
            enc.setFragmentTexture(tex, index: idx)
        }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        enc.endEncoding()
    }
}
