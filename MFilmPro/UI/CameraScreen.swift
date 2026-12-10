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
        view.clearColor = MTLClearColor(red: 0.04, green: 0.04, blue: 0.04, alpha: 1.0)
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

    private let accentAmber = Color(red: 0.91, green: 0.66, blue: 0.22)

    var body: some View {
        GeometryReader { geo in
            let profile = Se2020DeviceProfile.forViewport(widthPt: geo.size.width, heightPt: geo.size.height)
            let vfHeight = profile.viewfinderHeight(availableHeight: geo.size.height)

            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 0) {
                    // 1. Minimalist Swiss-Analog Top HUD (36 pt on SE 2020)
                    topHudBar(profile: profile)
                        .frame(height: profile.topBarHeightPt)
                        .padding(.horizontal, 12)

                    // 2. Center 4:3 Live Metal Viewfinder (~493 pt on SE 2020)
                    ZStack {
                        MetalViewfinderRepresentable(pipeline: vm.metalPipeline)
                            .frame(width: geo.size.width, height: vfHeight)
                            .clipped()
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onEnded { val in
                                        let nx = min(max(val.location.x / max(geo.size.width, 1), 0), 1)
                                        let ny = min(max(val.location.y / max(vfHeight, 1), 0), 1)
                                        vm.tapToFocus(normalizedPoint: CGPoint(x: nx, y: ny))
                                        focusReticlePoint = val.location
                                        focusReticleOpacity = 1.0
                                        withAnimation(.easeOut(duration: 1.4).delay(0.6)) {
                                            focusReticleOpacity = 0.0
                                        }
                                    }
                            )

                        if vm.cameraState.gridEnabled {
                            RuleOfThirdsGridOverlay()
                                .allowsHitTesting(false)
                        }

                        if let pt = focusReticlePoint, focusReticleOpacity > 0.01 {
                            RoundedRectangle(cornerRadius: 2)
                                .stroke(accentAmber, lineWidth: 1.2)
                                .frame(width: 52, height: 52)
                                .position(pt)
                                .opacity(focusReticleOpacity)
                                .allowsHitTesting(false)
                        }

                        // Top-left Stock Badge + Top-right Live Histogram
                        VStack {
                            HStack(alignment: .top) {
                                if let stock = vm.selectedStock {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(stock.shortName.uppercased())
                                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            .foregroundColor(.white)
                                        Text("\(stock.process) · ISO \(stock.iso)\(vm.cameraState.portrait.enabled ? " · f/\(String(format: "%.1f", vm.cameraState.portrait.fStop))" : "")")
                                            .font(.system(size: 10, weight: .regular, design: .monospaced))
                                            .foregroundColor(.white.opacity(0.75))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.42))
                                    .cornerRadius(4)
                                }

                                Spacer()

                                if vm.cameraState.histogramEnabled {
                                    LiveHistogramView(bins: vm.histogramBins)
                                        .frame(width: 72, height: 28)
                                        .padding(4)
                                        .background(Color.black.opacity(0.45))
                                        .cornerRadius(4)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.top, 8)

                            if let banner = vm.statusBanner {
                                Text(banner)
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(accentAmber)
                                    .cornerRadius(12)
                                    .transition(.opacity)
                            }

                            Spacer()

                            // Bottom viewfinder overlay: either active Pro Slider OR (Crop Pill + Telemetry + Stock Strip)
                            if let tab = vm.cameraState.selectedParamTab {
                                ProInlineSliderPanel(tab: tab, vm: vm, accent: accentAmber)
                                    .padding(.horizontal, 10)
                                    .padding(.bottom, 6)
                            } else {
                                VStack(spacing: 6) {
                                    // Digital framing crop selector for SE 2020 single 28mm lens (RAW stays full 12MP)
                                    HStack(spacing: 4) {
                                        ForEach(DigitalCropPreset.allCases) { preset in
                                            let active = vm.cameraState.cropPreset == preset
                                            Button {
                                                vm.updateState { $0.cropPreset = preset }
                                                vm.triggerHaptic(.light)
                                            } label: {
                                                Text(preset.label)
                                                    .font(.system(size: 11, weight: active ? .bold : .medium, design: .monospaced))
                                                    .foregroundColor(active ? .black : .white.opacity(0.85))
                                                    .frame(width: 34, height: 24)
                                                    .background(active ? accentAmber : Color.black.opacity(0.45))
                                                    .clipShape(Capsule())
                                            }
                                        }
                                    }
                                    .padding(3)
                                    .background(Color.black.opacity(0.35))
                                    .clipShape(Capsule())

                                    // Compact SLR Telemetry Row (auto-hides when Pro slider opens -> zero text ghosting!)
                                    HStack {
                                        Text("\(vm.telemetry.shutterLabel)  f/\(String(format: "%.1f", vm.telemetry.aperture))  ISO \(vm.telemetry.iso)")
                                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                                            .foregroundColor(.white.opacity(0.9))
                                        Spacer()
                                        Text("\(vm.telemetry.oisActive ? "OIS " : "")\(vm.cameraState.isManualFocus ? "MF" : "AF")")
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundColor(vm.cameraState.isManualFocus ? accentAmber : .white.opacity(0.7))
                                    }
                                    .padding(.horizontal, 12)

                                    // Compact translucent Film Stock quick strip (saves 30 pt chrome on 4.7" SE 2020!)
                                    quickFilmRail
                                }
                                .padding(.bottom, 4)
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: vfHeight)

                    // 3. Compact Pro Parameter Tabs (38 pt on SE 2020)
                    proParamTabRow
                        .frame(height: profile.paramStripHeightPt)

                    // 4. Tactile Shutter Deck (72 pt on SE 2020, >= 44 pt hit targets)
                    shutterDeck(profile: profile)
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
            }
            .sheet(isPresented: $showRecipeLab) {
                RecipeLabSheet(vm: vm, accent: accentAmber)
            }
            .sheet(isPresented: $showDarkroom) {
                DarkroomView(vm: vm, accent: accentAmber)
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

    private func topHudBar(profile: Se2020DeviceProfile) -> some View {
        HStack(spacing: 10) {
            Button {
                vm.updateState {
                    $0.captureMode = ($0.captureMode == .instant) ? .roll35mm : .instant
                }
                vm.triggerHaptic(.medium)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(accentAmber)
                        .frame(width: 6, height: 6)
                    Text(vm.cameraState.captureMode == .instant ? "INSTANT" : "ROLL \(vm.darkroomStore.activeRoll?.frames.count ?? 0)/36")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                }
                .frame(minHeight: 32)
            }

            Spacer()

            hudToggle("DOF", isOn: vm.cameraState.portrait.enabled) {
                vm.updateState { $0.portrait.enabled.toggle() }
            }
            hudToggle("RAW", isOn: vm.cameraState.rawEnabled && vm.capabilities.supportsRaw) {
                vm.updateState { $0.rawEnabled.toggle() }
            }
            hudToggle("3×3", isOn: vm.cameraState.gridEnabled) {
                vm.updateState { $0.gridEnabled.toggle() }
            }
            hudToggle("HIST", isOn: vm.cameraState.histogramEnabled) {
                vm.updateState { $0.histogramEnabled.toggle() }
            }

            Button {
                showRecipeLab = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(accentAmber)
                    .frame(width: 30, height: 32)
            }
        }
    }

    private func hudToggle(_ label: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            vm.triggerHaptic(.light)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(isOn ? accentAmber : .white.opacity(0.45))
                .frame(minWidth: 28, minHeight: 32)
        }
    }

    private var quickFilmRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(vm.stocks.prefix(14)) { stock in
                    let isSelected = vm.selectedStock?.key == stock.key
                    Button {
                        vm.selectStock(stock)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color(hex: stock.canister.bandHex))
                                .frame(width: 6, height: 6)
                            Text(stock.shortName)
                                .font(.system(size: 11, weight: isSelected ? .bold : .regular, design: .monospaced))
                                .foregroundColor(isSelected ? .white : .white.opacity(0.55))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .background(Color.black.opacity(0.52))
    }

    private var proParamTabRow: some View {
        HStack(spacing: 0) {
            ForEach(ProParamTab.allCases) { tab in
                let isSelected = vm.cameraState.selectedParamTab == tab
                let isManual = isParamActive(tab)
                Button {
                    vm.updateState {
                        $0.selectedParamTab = ($0.selectedParamTab == tab) ? nil : tab
                    }
                    vm.triggerHaptic(.light)
                } label: {
                    VStack(spacing: 1) {
                        Text(tab.rawValue)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(isSelected ? accentAmber : .white.opacity(0.5))
                        Text(paramSummary(tab))
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(isSelected || isManual ? accentAmber : .white)
                    }
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
            }
        }
        .background(Color.black)
        .overlay(Divider().background(Color.white.opacity(0.14)), alignment: .top)
    }

    private func shutterDeck(profile: Se2020DeviceProfile) -> some View {
        HStack {
            // Left: Darkroom / Lab button (44+ pt target)
            Button {
                showDarkroom = true
            } label: {
                VStack(spacing: 2) {
                    if let thumb = vm.lastSavedThumbnail {
                        Image(uiImage: thumb)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.35), lineWidth: 1))
                    } else {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                    }
                    Text("LAB")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.65))
                }
                .frame(width: 56, height: 52)
            }

            Spacer()

            // Center: Tactile physical-feel rangefinder shutter button
            Button {
                vm.capturePhoto()
            } label: {
                ZStack {
                    Circle()
                        .stroke(Color.white, lineWidth: 2.5)
                        .frame(width: 60, height: 60)
                    Circle()
                        .fill(vm.isCapturing ? accentAmber.opacity(0.6) : Color(white: 0.94))
                        .frame(width: 50, height: 50)
                    Circle()
                        .fill(accentAmber)
                        .frame(width: 8, height: 8)
                }
            }
            .disabled(vm.isCapturing || !vm.cameraAuthorized)

            Spacer()

            // Right: All 68 Film Stocks Canister Drawer
            Button {
                showStockBrowser = true
            } label: {
                VStack(spacing: 2) {
                    MiniCanisterBadge(stock: vm.selectedStock)
                        .frame(width: 28, height: 32)
                    Text("\(vm.stocks.count)")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.7))
                }
                .frame(width: 56, height: 52)
            }
        }
        .padding(.horizontal, 20)
        .background(Color.black)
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
            let d = max(1, Int(round(1.0 / max(vm.cameraState.manualShutterSec, 1e-6))))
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
            .stroke(Color.white.opacity(0.18), lineWidth: 0.75)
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
            ctx.fill(path, with: .color(.white.opacity(0.75)))
        }
    }
}

struct MiniCanisterBadge: View {
    let stock: FilmStock?

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color(white: 0.2))
                .frame(width: 14, height: 3)
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(hex: stock?.canister.bgHex ?? "#333333"))
                VStack(spacing: 1) {
                    Rectangle()
                        .fill(Color(hex: stock?.canister.bandHex ?? "#BE941F"))
                        .frame(height: 6)
                    Text(stock?.canister.num ?? "400")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundColor(Color(hex: stock?.canister.numHex ?? "#FFFFFF"))
                }
            }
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
