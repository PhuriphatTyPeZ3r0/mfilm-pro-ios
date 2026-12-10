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
            mainLayout(for: geo.size)
        }
        .preferredColorScheme(.dark)
    }

    private func mainLayout(for size: CGSize) -> some View {
        let profile = Se2020DeviceProfile.forViewport(widthPt: size.width, heightPt: size.height)
        let vfHeight = profile.viewfinderHeight(availableHeight: size.height)

        return ZStack {
            Color.black.ignoresSafeArea()

            HardwareShutterBridge {
                vm.capturePhoto()
            }
            .frame(width: 1, height: 1)

            VStack(spacing: 4) {
                topGlassHudBar
                    .frame(height: profile.topBarHeightPt)
                    .padding(.horizontal, 10)

                viewfinderStage(width: size.width - 6, height: vfHeight)
                    .padding(.horizontal, 3)

                proGlassParamStrip
                    .frame(height: profile.paramStripHeightPt)
                    .padding(.horizontal, 10)

                shutterGlassDeck
                    .frame(height: profile.shutterDeckHeightPt)
            }
        }
        .onAppear { vm.onAppear(viewportSize: size) }
        .onDisappear { vm.onDisappear() }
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
        .alert("M·Film Pro", isPresented: errorAlertBinding) {
            Button("OK", role: .cancel) { vm.errorMessage = nil }
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { vm.errorMessage != nil },
            set: { if !$0 { vm.errorMessage = nil } }
        )
    }

    // MARK: - 1. Floating Liquid Glass Top HUD

    private var topGlassHudBar: some View {
        HStack(spacing: 6) {
            modeGlassPill
            Spacer(minLength: 4)
            togglesGlassGroup
            recipeGlassButton
        }
    }

    private var modeGlassPill: some View {
        let isRoll = vm.cameraState.captureMode == .roll35mm
        let rollCount = vm.darkroomStore.activeRoll?.frames.count ?? 0
        let label = isRoll ? "ROLL \(rollCount)/36" : "INSTANT"
        let dotColor = isRoll ? MFilmTheme.halationRed : accentAmber

        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                vm.updateState { $0.captureMode = isRoll ? .instant : .roll35mm }
            }
            vm.triggerHaptic(.medium)
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .liquidGlassCapsule()
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassPressStyle())
    }

    private var togglesGlassGroup: some View {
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
    }

    private var recipeGlassButton: some View {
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

    private func glassHudPill(_ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { action() }
            vm.triggerHaptic(.light)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: isOn ? .bold : .medium, design: .rounded))
                .foregroundColor(isOn ? .black : .white.opacity(0.68))
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(isOn ? AnyShapeStyle(accentAmber) : AnyShapeStyle(Color.clear), in: Capsule())
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassPressStyle(scale: 0.92))
    }

    // MARK: - 2. Viewfinder Stage (Split into Small Subviews for Instant Swift Type-Checking)

    private func viewfinderStage(width: CGFloat, height: CGFloat) -> some View {
        ZStack {
            viewfinderCanvas(width: width, height: height)
            if vm.cameraState.gridEnabled {
                RuleOfThirdsGridOverlay()
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .allowsHitTesting(false)
            }
            focusReticleView
            VStack(spacing: 6) {
                viewfinderTopOverlay
                statusBannerView
                Spacer()
                viewfinderBottomOverlay
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.82), value: vm.cameraState.selectedParamTab)
        }
        .frame(width: width, height: height)
    }

    private func viewfinderCanvas(width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return MetalViewfinderRepresentable(pipeline: vm.metalPipeline)
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0).onEnded { val in
                    handleViewfinderTap(location: val.location, width: width, height: height)
                }
            )
    }

    private func handleViewfinderTap(location: CGPoint, width: CGFloat, height: CGFloat) {
        let nx = min(max(location.x / max(width, 1), 0), 1)
        let ny = min(max(location.y / max(height, 1), 0), 1)
        vm.tapToFocus(normalizedPoint: CGPoint(x: nx, y: ny))
        focusReticlePoint = location
        focusReticleOpacity = 1.0
        withAnimation(.easeOut(duration: 1.3).delay(0.55)) {
            focusReticleOpacity = 0.0
        }
    }

    @ViewBuilder
    private var focusReticleView: some View {
        if let pt = focusReticlePoint, focusReticleOpacity > 0.01 {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(accentAmber, lineWidth: 1.4)
                .frame(width: 54, height: 54)
                .position(pt)
                .opacity(focusReticleOpacity)
                .allowsHitTesting(false)
        }
    }

    private var viewfinderTopOverlay: some View {
        HStack(alignment: .top) {
            stockGlassBadge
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
    }

    @ViewBuilder
    private var stockGlassBadge: some View {
        if let stock = vm.selectedStock {
            let dofSuffix = vm.cameraState.portrait.enabled
                ? String(format: " · f/%.1f", vm.cameraState.portrait.fStop)
                : ""
            VStack(alignment: .leading, spacing: 1) {
                Text(stock.shortName.uppercased())
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Text("\(stock.process) · ISO \(stock.iso)\(dofSuffix)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.76))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .liquidGlassPanel(cornerRadius: 12, shadowRadius: 6)
        }
    }

    @ViewBuilder
    private var statusBannerView: some View {
        if let banner = vm.statusBanner {
            Text(banner)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundColor(.black)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .liquidGlassCapsule(tintedAmber: true, shadowRadius: 8)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var viewfinderBottomOverlay: some View {
        if let tab = vm.cameraState.selectedParamTab {
            ProInlineSliderPanel(tab: tab, vm: vm, accent: accentAmber)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
        } else {
            VStack(spacing: 6) {
                lensCropCapsule
                telemetryRow
                quickGlassFilmRail.padding(.horizontal, 8)
            }
            .padding(.bottom, 8)
        }
    }

    private var lensCropCapsule: some View {
        HStack(spacing: 3) {
            ForEach(DigitalCropPreset.allCases) { preset in
                lensCropButton(preset)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 34)
        .liquidGlassCapsule()
    }

    private func lensCropButton(_ preset: DigitalCropPreset) -> some View {
        let active = vm.cameraState.cropPreset == preset
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                vm.updateState { $0.cropPreset = preset }
            }
            vm.triggerHaptic(.light)
        } label: {
            Text(preset.label)
                .font(.system(size: 11, weight: active ? .bold : .semibold, design: .rounded))
                .foregroundColor(active ? .black : .white.opacity(0.88))
                .frame(width: 38, height: 28)
                .background(active ? AnyShapeStyle(accentAmber) : AnyShapeStyle(Color.clear), in: Capsule())
                .frame(minHeight: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassPressStyle(scale: 0.92))
    }

    private var telemetryRow: some View {
        let apertureStr = String(format: "f/%.1f", vm.telemetry.aperture)
        let oisPrefix = vm.telemetry.oisActive ? "OIS · " : ""
        let focusTag = vm.cameraState.isManualFocus ? "MF" : "AF"
        return HStack {
            Text("\(vm.telemetry.shutterLabel)  ·  \(apertureStr)  ·  ISO \(vm.telemetry.iso)")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundColor(.white.opacity(0.92))
            Spacer()
            Text("\(oisPrefix)\(focusTag)")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(vm.cameraState.isManualFocus ? accentAmber : .white.opacity(0.75))
        }
        .padding(.horizontal, 14)
    }

    private var quickGlassFilmRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(vm.stocks.prefix(16)) { stock in
                    quickFilmChip(stock)
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 34)
        .liquidGlassCapsule(shadowRadius: 6)
    }

    private func quickFilmChip(_ stock: FilmStock) -> some View {
        let isSelected = vm.selectedStock?.key == stock.key
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.8)) {
                vm.selectStock(stock)
            }
        } label: {
            HStack(spacing: 5) {
                Circle()
                    .fill(Color(hex: stock.canister.bandHex))
                    .frame(width: 7, height: 7)
                Text(stock.shortName)
                    .font(.system(size: 11, weight: isSelected ? .bold : .medium, design: .rounded))
                    .foregroundColor(isSelected ? .black : .white.opacity(0.84))
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(isSelected ? AnyShapeStyle(Color.white) : AnyShapeStyle(Color.clear), in: Capsule())
        }
        .buttonStyle(LiquidGlassPressStyle(scale: 0.94))
    }

    // MARK: - 3. Floating Liquid Glass Pro Parameter Dock

    private var proGlassParamStrip: some View {
        HStack(spacing: 2) {
            ForEach(ProParamTab.allCases) { tab in
                proTabButton(tab)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 38)
        .liquidGlassCapsule(shadowRadius: 8)
    }

    private func proTabButton(_ tab: ProParamTab) -> some View {
        let isSelected = vm.cameraState.selectedParamTab == tab
        let isManual = isParamActive(tab)
        let titleColor: Color = isSelected ? .black.opacity(0.75) : .white.opacity(0.55)
        let valueColor: Color = isSelected ? .black : (isManual ? accentAmber : .white)

        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                vm.updateState { $0.selectedParamTab = isSelected ? nil : tab }
            }
            vm.triggerHaptic(.light)
        } label: {
            VStack(spacing: 1) {
                Text(tab.rawValue)
                    .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                    .foregroundColor(titleColor)
                Text(paramSummary(tab))
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(isSelected ? AnyShapeStyle(accentAmber) : AnyShapeStyle(Color.clear), in: Capsule())
            .frame(minHeight: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidGlassPressStyle(scale: 0.94))
    }

    // MARK: - 4. Tactile Liquid Glass Shutter Deck

    private var shutterGlassDeck: some View {
        HStack {
            darkroomOrbButton
            Spacer()
            shutterCenterButton
            Spacer()
            stocksOrbButton
        }
        .padding(.horizontal, 18)
    }

    private var darkroomOrbButton: some View {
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
    }

    private var shutterCenterButton: some View {
        let dotColor = vm.cameraState.captureMode == .roll35mm ? MFilmTheme.halationRed : accentAmber
        let innerFill = vm.isCapturing ? accentAmber.opacity(0.75) : Color(white: 0.96)
        return Button {
            vm.capturePhoto()
        } label: {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 64, height: 64)
                    .overlay(Circle().strokeBorder(MFilmTheme.specularRimGradient, lineWidth: 2.2))
                Circle()
                    .fill(innerFill)
                    .frame(width: 52, height: 52)
                Circle()
                    .fill(dotColor)
                    .frame(width: 9, height: 9)
            }
        }
        .buttonStyle(LiquidGlassPressStyle(scale: 0.90))
        .disabled(vm.isCapturing || !vm.cameraAuthorized)
    }

    private var stocksOrbButton: some View {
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
