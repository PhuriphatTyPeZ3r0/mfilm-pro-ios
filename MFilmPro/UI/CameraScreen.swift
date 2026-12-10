import MetalKit
import SwiftUI

struct MetalViewfinderRepresentable: UIViewRepresentable {
    let pipeline: MetalFilmPipeline?

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = pipeline?.device ?? MTLCreateSystemDefaultDevice()
        view.colorPixelFormat = .bgra8Unorm
        view.framebufferOnly = true
        view.preferredFramesPerSecond = 60
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.clearColor = MTLClearColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1.0)
        view.delegate = pipeline
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        uiView.delegate = pipeline
    }
}

struct CameraScreen: View {
    @StateObject private var vm = CameraViewModel()
    @State private var showStockBrowser = false
    @State private var showRecipeLab = false
    @State private var showDarkroom = false
    @State private var focusReticlePoint: CGPoint?
    @State private var focusReticleOpacity: Double = 0
    @Namespace private var glassNamespace

    private let accentAmber = MFilmTheme.amber

    var body: some View {
        GeometryReader { geo in
            let profile = Se2020DeviceProfile.forViewport(widthPt: geo.size.width, heightPt: geo.size.height)
            let vfHeight = profile.viewfinderHeight(availableHeight: geo.size.height)

            ZStack {
                Color.black.ignoresSafeArea()

                // Native iOS 17.2+ Hardware Volume Up/Down Shutter listener
                HardwareShutterBridge {
                    vm.capturePhoto()
                }
                .frame(width: 1, height: 1)

                VStack(spacing: 4) {
                    // 1. iOS 27 Floating Liquid Glass Top HUD (concentric specular capsules, >= 44pt tap reach)
                    topGlassHudBar
                        .frame(height: profile.topBarHeightPt)
                        .padding(.horizontal, 10)

                    // 2. Clean Unobstructed 4:3 Live Viewfinder framed with concentric iOS 27 corners
                    viewfinderStage(width: geo.size.width - 6, height: vfHeight)
                        .padding(.horizontal, 3)

                    // 3. Floating Liquid Glass Pro Parameter Dock (6 tactile tabs)
                    proGlassParamStrip
                        .frame(height: profile.paramStripHeightPt)
                        .padding(.horizontal, 10)

                    // 4. Tactile Liquid Glass Shutter Deck
                    shutterGlassDeck
                        .frame(height: profile.shutterDeckHeightPt)
                }
            }
            .onAppear {
                vm.onAppear(viewportSize: geo.size)
            }
            .onDisappear {
                vm.onDisappear()
            }
            .sheet(isPresented: $showStockBrowser) {
                FilmStockBrowserSheet(stocks: vm.stocks, selected: vm.selectedStock) { stock in
                    vm.selectStock(stock)
                    showStockBrowser = false
                }
                .liquidGlassSheetChrome()
            }
            .sheet(isPresented: $showRecipeLab) {
                RecipeLabSheet(vm: vm, accent: accentAmber)
                    .liquidGlassSheetChrome()
            }
            .sheet(isPresented: $showDarkroom) {
                DarkroomView(vm: vm, accent: accentAmber)
                    .liquidGlassSheetChrome()
            }
            .alert("M·Film Pro", isPresented: Binding(
                get: { vm.errorMessage != nil },
                set: { if !$0 { vm.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { vm.errorMessage = nil }
            } message: {
                Text(vm.errorMessage ?? "")
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 1. Floating Liquid Glass Top HUD

    private var topGlassHudBar: some View {
        HStack(spacing: 6) {
            // Left floating mode capsule (INSTANT <-> ROLL 35MM)
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                    vm.updateState {
                        $0.captureMode = ($0.captureMode == .instant) ? .roll35mm : .instant
                    }
                }
                vm.triggerHaptic(.medium)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(vm.cameraState.captureMode == .roll35mm ? MFilmTheme.halationRed : accentAmber)
                        .frame(width: 6, height: 6)
                        .shadow(color: accentAmber.opacity(0.8), radius: 3)
                    Text(vm.cameraState.captureMode == .instant ? "INSTANT" : "ROLL \(vm.darkroomStore.activeRoll?.frames.count ?? 0)/36")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .tracking(0.4)
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 11)
                .frame(height: 32)
                .liquidGlassCapsule()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidGlassPressStyle())

            Spacer(minLength: 4)

            // Center-right grouped Liquid Glass toggle capsule
            HStack(spacing: 2) {
                glassHudPill("DOF", isOn: vm.cameraState.portrait.enabled) {
                    vm.updateState { $0.portrait.enabled.toggle() }
                }
                glassHudPill("RAW", isOn: vm.cameraState.rawEnabled && vm.capabilities.supportsRaw) {
                    vm.updateState { $0.rawEnabled.toggle() }
                }
                glassHudPill("3×3", isOn: vm.cameraState.gridEnabled) {
                    vm.updateState { $0.gridEnabled.toggle() }
                }
                glassHudPill("HIST", isOn: vm.cameraState.histogramEnabled) {
                    vm.updateState { $0.histogramEnabled.toggle() }
                }
            }
            .padding(.horizontal, 4)
            .frame(height: 32)
            .liquidGlassCapsule()

            // Far-right circular Liquid Glass Recipe Lab trigger
            Button {
                showRecipeLab = true
                vm.triggerHaptic(.light)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(accentAmber)
                    .frame(width: 32, height: 32)
                    .liquidGlassCapsule()
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LiquidGlassPressStyle())
        }
    }

    private func glassHudPill(_ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                action()
            }
            vm.triggerHaptic(.light)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: isOn ? .bold : .medium, design: .rounded))
                .foregroundColor(isOn ? .black : .white.opacity(0.68))
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background {
                    if isOn {
                        Capsule(style: .continuous)
                            .fill(accentAmber)
                    }
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassPressStyle(scale: 0.92))
    }

    // MARK: - 2. Viewfinder Stage + Floating Liquid Glass Overlays

    private func viewfinderStage(width: CGFloat, height: CGFloat) -> some View {
        let cornerRadius: CGFloat = 22
        return ZStack {
            MetalViewfinderRepresentable(pipeline: vm.metalPipeline)
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { val in
                            let nx = min(max(val.location.x / max(width, 1), 0), 1)
                            let ny = min(max(val.location.y / max(height, 1), 0), 1)
                            vm.tapToFocus(normalizedPoint: CGPoint(x: nx, y: ny))
                            focusReticlePoint = val.location
                            focusReticleOpacity = 1.0
                            withAnimation(.easeOut(duration: 1.3).delay(0.55)) {
                                focusReticleOpacity = 0.0
                            }
                        }
                )

            if vm.cameraState.gridEnabled {
                RuleOfThirdsGridOverlay()
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .allowsHitTesting(false)
            }

            if let pt = focusReticlePoint, focusReticleOpacity > 0.01 {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(accentAmber, lineWidth: 1.4)
                    .frame(width: 54, height: 54)
                    .shadow(color: accentAmber.opacity(0.55), radius: 5)
                    .position(pt)
                    .opacity(focusReticleOpacity)
                    .allowsHitTesting(false)
            }

            // Floating HUD overlays inside viewfinder perimeter (concentric padding)
            VStack(spacing: 6) {
                // Top-left Stock Glass Badge + Top-right Live Histogram Glass Capsule
                HStack(alignment: .top) {
                    if let stock = vm.selectedStock {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(stock.shortName.uppercased())
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .tracking(0.5)
                                .foregroundColor(.white)
                            Text("\(stock.process) · ISO \(stock.iso)\(vm.cameraState.portrait.enabled ? " · f/\(String(format: "%.1f", vm.cameraState.portrait.fStop))" : "")")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundColor(.white.opacity(0.76))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .liquidGlassPanel(cornerRadius: 12, shadowRadius: 6)
                    }

                    Spacer()

                    if vm.cameraState.histogramEnabled {
                        LiveHistogramView(bins: vm.histogramBins)
                            .frame(width: 68, height: 26)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 5)
                            .liquidGlassPanel(cornerRadius: 12, shadowRadius: 6)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)

                if let banner = vm.statusBanner {
                    Text(banner)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(.black)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5)
                        .liquidGlassCapsule(tintedAmber: true, shadowRadius: 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Spacer()

                // Bottom viewfinder overlay: morphs smoothly between Pro Liquid Glass Slider and Lens+Film Deck
                if let tab = vm.cameraState.selectedParamTab {
                    ProInlineSliderPanel(tab: tab, vm: vm, accent: accentAmber)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    VStack(spacing: 6) {
                        // iOS 27 Specular Lens Crop Capsule (1x · 1.5x · 2x) with matched morph highlight
                        HStack(spacing: 3) {
                            ForEach(DigitalCropPreset.allCases) { preset in
                                let active = vm.cameraState.cropPreset == preset
                                Button {
                                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                        vm.updateState { $0.cropPreset = preset }
                                    }
                                    vm.triggerHaptic(.light)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 11, weight: active ? .bold : .semibold, design: .rounded))
                                        .foregroundColor(active ? .black : .white.opacity(0.88))
                                        .frame(width: 38, height: 28)
                                        .background {
                                            if active {
                                                Capsule(style: .continuous)
                                                    .fill(accentAmber)
                                                    .matchedGeometryEffect(id: "cropPill", in: glassNamespace)
                                            }
                                        }
                                        .frame(minHeight: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(LiquidGlassPressStyle(scale: 0.92))
                            }
                        }
                        .padding(.horizontal, 4)
                        .frame(height: 34)
                        .liquidGlassCapsule()

                        // Floating telemetry hairline
                        HStack {
                            Text("\(vm.telemetry.shutterLabel)  ·  f/\(String(format: "%.1f", vm.telemetry.aperture))  ·  ISO \(vm.telemetry.iso)")
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundColor(.white.opacity(0.92))
                                .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                            Spacer()
                            Text("\(vm.telemetry.oisActive ? "OIS · " : "")\(vm.cameraState.isManualFocus ? "MF" : "AF")")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundColor(vm.cameraState.isManualFocus ? accentAmber : .white.opacity(0.75))
                                .shadow(color: .black.opacity(0.65), radius: 2, y: 1)
                        }
                        .padding(.horizontal, 14)

                        // Floating Liquid Glass Quick Film Stock Rail
                        quickGlassFilmRail
                            .padding(.horizontal, 8)
                    }
                    .padding(.bottom, 8)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: vm.cameraState.selectedParamTab)
        }
        .frame(width: width, height: height)
    }

    private var quickGlassFilmRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(vm.stocks.prefix(16)) { stock in
                    let isSelected = vm.selectedStock?.key == stock.key
                    Button {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                            vm.selectStock(stock)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Color(hex: stock.canister.bandHex))
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 0.6))
                            Text(stock.shortName)
                                .font(.system(size: 11, weight: isSelected ? .bold : .medium, design: .rounded))
                                .foregroundColor(isSelected ? .black : .white.opacity(0.84))
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous).fill(Color.white)
                            }
                        }
                    }
                    .buttonStyle(LiquidGlassPressStyle(scale: 0.94))
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 34)
        .liquidGlassCapsule(shadowRadius: 6)
    }

    // MARK: - 3. Floating Liquid Glass Pro Parameter Dock

    private var proGlassParamStrip: some View {
        HStack(spacing: 2) {
            ForEach(ProParamTab.allCases) { tab in
                let isSelected = vm.cameraState.selectedParamTab == tab
                let isManual = isParamActive(tab)
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                        vm.updateState {
                            $0.selectedParamTab = ($0.selectedParamTab == tab) ? nil : tab
                        }
                    }
                    vm.triggerHaptic(.light)
                } label: {
                    VStack(spacing: 1) {
                        Text(tab.rawValue)
                            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                            .foregroundColor(isSelected ? .black.opacity(0.75) : .white.opacity(0.55))
                        Text(paramSummary(tab))
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(isSelected ? .black : (isManual ? accentAmber : .white))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                    .background {
                        if isSelected {
                            Capsule(style: .continuous)
                                .fill(accentAmber)
                                .matchedGeometryEffect(id: "proTabPill", in: glassNamespace)
                        }
                    }
                    .frame(minHeight: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(LiquidGlassPressStyle(scale: 0.94))
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 38)
        .liquidGlassCapsule(shadowRadius: 8)
    }

    // MARK: - 4. Tactile Liquid Glass Shutter Deck

    private var shutterGlassDeck: some View {
        HStack {
            // Left: Darkroom / Lab Liquid Glass Orb (48x48 pt)
            Button {
                showDarkroom = true
                vm.triggerHaptic(.light)
            } label: {
                ZStack {
                    if let thumb = vm.lastSavedThumbnail {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(MFilmTheme.specularRimGradient, lineWidth: 1.2))
                    } else {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 46, height: 46)
                            .liquidGlassCapsule()
                    }
                }
                .frame(width: 54, height: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidGlassPressStyle())

            Spacer()

            // Center: iOS 27 Concentric Liquid Glass Tactile Shutter Button (64x64 pt)
            Button {
                vm.capturePhoto()
            } label: {
                ZStack {
                    Circle()
                        .fill(.ultraThinMaterial)
                        .frame(width: 64, height: 64)
                        .overlay {
                            Circle()
                                .strokeBorder(MFilmTheme.specularRimGradient, lineWidth: 2.2)
                        }
                        .shadow(color: Color.black.opacity(0.5), radius: 10, y: 4)

                    Circle()
                        .fill(vm.isCapturing ? accentAmber.opacity(0.75) : Color(white: 0.96))
                        .frame(width: 52, height: 52)
                        .overlay {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.65), lineWidth: 0.8)
                        }

                    Circle()
                        .fill(vm.cameraState.captureMode == .roll35mm ? MFilmTheme.halationRed : accentAmber)
                        .frame(width: 9, height: 9)
                        .shadow(color: accentAmber.opacity(0.6), radius: 3)
                }
            }
            .buttonStyle(LiquidGlassPressStyle(scale: 0.90))
            .disabled(vm.isCapturing || !vm.cameraAuthorized)

            Spacer()

            // Right: All 68 Stocks Liquid Glass Canister Orb (48x48 pt)
            Button {
                showStockBrowser = true
                vm.triggerHaptic(.light)
            } label: {
                HStack(spacing: 4) {
                    MiniCanisterBadge(stock: vm.selectedStock)
                        .frame(width: 22, height: 28)
                    Text("\(vm.stocks.count)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.88))
                }
                .padding(.horizontal, 10)
                .frame(height: 46)
                .liquidGlassCapsule()
                .frame(minWidth: 54, minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(LiquidGlassPressStyle())
        }
        .padding(.horizontal, 18)
    }

    private func isParamActive(_ tab: ProParamTab) -> Bool {
        switch tab {
        case .iso, .shutter: return vm.cameraState.isManualExposure
        case .ev: return abs(vm.cameraState.evBias) > 0.05
        case .focus: return vm.cameraState.isManualFocus
        case .wb: return vm.cameraState.isManualWhiteBalance
        case .dof: return vm.cameraState.portrait.enabled
        }
    }

    private func paramSummary(_ tab: ProParamTab) -> String {
        switch tab {
        case .iso: return vm.cameraState.isManualExposure ? "\(Int(vm.cameraState.manualIso))" : "AUTO"
        case .shutter:
            if !vm.cameraState.isManualExposure { return "AUTO" }
            let sec = vm.cameraState.manualShutterSec
            if sec >= 0.5 { return String(format: "%.1fs", sec) }
            let d = max(1, Int(round(1.0 / max(sec, 1e-6))))
            return "1/\(d)"
        case .ev: return String(format: "%+.1f", vm.cameraState.evBias)
        case .focus: return vm.cameraState.isManualFocus ? String(format: "%.2f", vm.cameraState.manualFocusPosition) : "AF"
        case .wb: return vm.cameraState.isManualWhiteBalance ? "\(Int(vm.cameraState.wbKelvin))K" : "AWB"
        case .dof: return vm.cameraState.portrait.enabled ? String(format: "f/%.1f", vm.cameraState.portrait.fStop) : "OFF"
        }
    }
}

struct RuleOfThirdsGridOverlay: View {
    var body: some View {
        GeometryReader { geo in
            Path { path in
                let w = geo.size.width
                let h = geo.size.height
                path.move(to: CGPoint(x: w / 3, y: 0))
                path.addLine(to: CGPoint(x: w / 3, y: h))
                path.move(to: CGPoint(x: 2 * w / 3, y: 0))
                path.addLine(to: CGPoint(x: 2 * w / 3, y: h))
                path.move(to: CGPoint(x: 0, y: h / 3))
                path.addLine(to: CGPoint(x: w, y: h / 3))
                path.move(to: CGPoint(x: 0, y: 2 * h / 3))
                path.addLine(to: CGPoint(x: w, y: 2 * h / 3))
            }
            .stroke(Color.white.opacity(0.18), lineWidth: 0.65)
        }
    }
}

struct LiveHistogramView: View {
    let bins: [Float]

    var body: some View {
        Canvas { ctx, size in
            guard !bins.isEmpty else { return }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            let step = size.width / CGFloat(max(bins.count - 1, 1))
            for (i, val) in bins.enumerated() {
                let x = CGFloat(i) * step
                let y = size.height * (1.0 - CGFloat(min(max(val, 0), 1)))
                path.addLine(to: CGPoint(x: x, y: y))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()
            ctx.fill(path, with: .color(.white.opacity(0.82)))
        }
    }
}

struct MiniCanisterBadge: View {
    let stock: FilmStock?

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(Color(white: 0.25))
                .frame(width: 11, height: 3)
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(hex: stock?.canister.bgHex ?? "#333333"))
                VStack(spacing: 1) {
                    Rectangle()
                        .fill(Color(hex: stock?.canister.bandHex ?? "#BE941F"))
                        .frame(height: 5)
                    Text(stock?.canister.num ?? "400")
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: stock?.canister.numHex ?? "#FFFFFF"))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(Color.white.opacity(0.28), lineWidth: 0.5)
            )
        }
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
