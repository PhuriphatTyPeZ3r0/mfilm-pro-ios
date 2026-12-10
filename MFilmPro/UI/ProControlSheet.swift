import SwiftUI

struct ProInlineSliderPanel: View {
    let tab: ProParamTab
    @ObservedObject var vm: CameraViewModel
    let accent: Color

    private static let shutterStops: [Double] = [
        1/4000, 1/2000, 1/1000, 1/500, 1/250, 1/125, 1/60, 1/30, 1/15, 1/8, 1/4
    ]

    var body: some View {
        VStack(spacing: 8) {
            headerRow
            sliderContent
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .liquidGlassPanel(cornerRadius: 20, shadowRadius: 14)
    }

    private var headerRow: some View {
        HStack(spacing: 8) {
            Text(headerTitle)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .tracking(0.4)
                .foregroundColor(accent)
            Spacer()
            Button("RESET") {
                resetCurrentParam()
                vm.triggerHaptic(.light)
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundColor(.white.opacity(0.88))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .liquidGlassCapsule()
            .frame(minHeight: 36)
            .contentShape(Rectangle())
            .buttonStyle(LiquidGlassPressStyle())

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) {
                    vm.updateState { $0.selectedParamTab = nil }
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.82))
                    .frame(width: 26, height: 26)
                    .liquidGlassCapsule()
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(LiquidGlassPressStyle())
        }
    }

    @ViewBuilder
    private var sliderContent: some View {
        switch tab {
        case .iso:
            isoControl
        case .shutter:
            shutterControl
        case .ev:
            evControl
        case .focus:
            focusControl
        case .wb:
            wbControl
        case .dof:
            dofControl
        }
    }

    private var isoControl: some View {
        let minIso = Double(vm.capabilities.minISO)
        let maxIso = Double(max(vm.capabilities.maxISO, vm.capabilities.minISO + 1))
        let binding = Binding<Double>(
            get: { Double(vm.cameraState.manualIso) },
            set: { v in
                vm.updateState {
                    $0.isManualExposure = true
                    $0.manualIso = Float(v)
                }
            }
        )
        return Slider(value: binding, in: minIso...maxIso).tint(accent)
    }

    private var shutterControl: some View {
        let stops = Self.shutterStops
        let binding = Binding<Double>(
            get: {
                let cur = vm.cameraState.manualShutterSec
                let best = stops.enumerated().min { abs($0.element - cur) < abs($1.element - cur) }?.offset ?? 5
                return Double(best)
            },
            set: { idx in
                let clamped = min(max(Int(round(idx)), 0), stops.count - 1)
                vm.updateState {
                    $0.isManualExposure = true
                    $0.manualShutterSec = stops[clamped]
                }
            }
        )
        return Slider(value: binding, in: 0...Double(stops.count - 1), step: 1).tint(accent)
    }

    private var evControl: some View {
        let minEv = Double(vm.capabilities.minEvBias)
        let maxEv = Double(vm.capabilities.maxEvBias)
        let binding = Binding<Double>(
            get: { Double(vm.cameraState.evBias) },
            set: { v in
                vm.updateState {
                    $0.isManualExposure = false
                    $0.evBias = Float(v)
                }
            }
        )
        return Slider(value: binding, in: minEv...maxEv, step: 0.1).tint(accent)
    }

    private var focusControl: some View {
        let binding = Binding<Double>(
            get: { Double(vm.cameraState.manualFocusPosition) },
            set: { v in
                vm.updateState {
                    $0.isManualFocus = true
                    $0.manualFocusPosition = Float(v)
                }
            }
        )
        let peakOn = vm.cameraState.focusPeakingEnabled
        return HStack(spacing: 10) {
            Slider(value: binding, in: 0.0...1.0).tint(accent)
            Button(peakOn ? "PEAK ON" : "PEAK OFF") {
                vm.updateState { $0.focusPeakingEnabled.toggle() }
                vm.triggerHaptic(.light)
            }
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundColor(peakOn ? .black : .white)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .liquidGlassCapsule(tintedAmber: peakOn)
            .buttonStyle(LiquidGlassPressStyle())
        }
    }

    private var wbControl: some View {
        let kelvinBinding = Binding<Double>(
            get: { Double(vm.cameraState.wbKelvin) },
            set: { v in
                vm.updateState {
                    $0.isManualWhiteBalance = true
                    $0.wbKelvin = Float(v)
                }
            }
        )
        let tintBinding = Binding<Double>(
            get: { Double(vm.cameraState.wbTint) },
            set: { v in
                vm.updateState {
                    $0.isManualWhiteBalance = true
                    $0.wbTint = Float(v)
                }
            }
        )
        return VStack(spacing: 4) {
            Slider(value: kelvinBinding, in: 2400...8500, step: 100).tint(accent)
            HStack {
                Text("TINT \(Int(vm.cameraState.wbTint))")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
                Slider(value: tintBinding, in: -50...50, step: 2).tint(accent)
            }
        }
    }

    private var dofControl: some View {
        let fStopBinding = Binding<Double>(
            get: { Double(vm.cameraState.portrait.fStop) },
            set: { v in
                vm.updateState {
                    $0.portrait.enabled = true
                    $0.portrait.fStop = Float(v)
                }
            }
        )
        let enabled = vm.cameraState.portrait.enabled
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button(enabled ? "PORTRAIT ON" : "PORTRAIT OFF") {
                    vm.updateState { $0.portrait.enabled.toggle() }
                    vm.triggerHaptic(.light)
                }
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundColor(enabled ? .black : .white)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .liquidGlassCapsule(tintedAmber: enabled)
                .buttonStyle(LiquidGlassPressStyle())

                Spacer()

                ForEach(BokehStyle.allCases) { style in
                    let on = vm.cameraState.portrait.style == style
                    Button(style.shortLabel) {
                        vm.updateState {
                            $0.portrait.enabled = true
                            $0.portrait.style = style
                        }
                        vm.triggerHaptic(.light)
                    }
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(on ? .black : .white.opacity(0.85))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .liquidGlassCapsule(tintedAmber: on)
                    .buttonStyle(LiquidGlassPressStyle())
                }
            }
            Slider(value: fStopBinding, in: 1.4...8.0, step: 0.2).tint(accent)
        }
    }

    private var headerTitle: String {
        switch tab {
        case .iso: return "MANUAL ISO · \(Int(vm.cameraState.manualIso))"
        case .shutter:
            let sec = vm.cameraState.manualShutterSec
            if sec >= 0.5 { return String(format: "SHUTTER · %.1fs", sec) }
            let d = max(1, Int(round(1.0 / max(sec, 1e-6))))
            return "SHUTTER · 1/\(d)s"
        case .ev: return String(format: "EXPOSURE BIAS · %+.1f EV", vm.cameraState.evBias)
        case .focus: return String(format: "MANUAL FOCUS · %.2f", vm.cameraState.manualFocusPosition)
        case .wb: return "WHITE BALANCE · \(Int(vm.cameraState.wbKelvin))K"
        case .dof: return String(format: "OPTICAL PORTRAIT · f/%.1f %@", vm.cameraState.portrait.fStop, vm.cameraState.portrait.style.shortLabel)
        }
    }

    private func resetCurrentParam() {
        vm.updateState { s in
            switch tab {
            case .iso, .shutter: s.isManualExposure = false
            case .ev: s.evBias = 0
            case .focus: s.isManualFocus = false
            case .wb:
                s.isManualWhiteBalance = false
                s.wbTint = 0
            case .dof:
                s.portrait.enabled = false
                s.portrait.fStop = 2.0
            }
        }
    }
}

struct RecipeLabSheet: View {
    @ObservedObject var vm: CameraViewModel
    let accent: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Film Emulsion Recipe") {
                    labeledSlider("LUT Strength", value: Binding(
                        get: { Double(vm.cameraState.recipe.lutIntensity) },
                        set: { v in vm.updateState { $0.recipe.lutIntensity = Float(v) } }
                    ), range: 0...1, format: "%.0f%%", scale: 100)

                    labeledSlider("Push / Pull EV", value: Binding(
                        get: { Double(vm.cameraState.recipe.exposureTrimEv) },
                        set: { v in vm.updateState { $0.recipe.exposureTrimEv = Float(v) } }
                    ), range: -1.5...1.5, format: "%+.2f EV")

                    labeledSlider("Halation Glow", value: Binding(
                        get: { Double(vm.cameraState.recipe.halationMultiplier) },
                        set: { v in vm.updateState { $0.recipe.halationMultiplier = Float(v) } }
                    ), range: 0...2.0, format: "%.2fx")

                    labeledSlider("Silver Grain", value: Binding(
                        get: { Double(vm.cameraState.recipe.grainMultiplier) },
                        set: { v in vm.updateState { $0.recipe.grainMultiplier = Float(v) } }
                    ), range: 0...2.0, format: "%.2fx")

                    labeledSlider("Optical Vignette", value: Binding(
                        get: { Double(vm.cameraState.recipe.vignetteStrength) },
                        set: { v in vm.updateState { $0.recipe.vignetteStrength = Float(v) } }
                    ), range: 0...0.35, format: "%.2f")
                }

                Section("Scanner & Quartz Back") {
                    Toggle("Auto Scanner Key (M-Film Step 5)", isOn: Binding(
                        get: { vm.cameraState.recipe.autoScannerKey },
                        set: { v in vm.updateState { $0.recipe.autoScannerKey = v } }
                    ))
                    .tint(accent)

                    Toggle("Quartz Date Stamp ('26 12 10)", isOn: Binding(
                        get: { vm.cameraState.recipe.dateStampEnabled },
                        set: { v in vm.updateState { $0.recipe.dateStampEnabled = v } }
                    ))
                    .tint(accent)
                }

                Section {
                    Button("Reset Recipe to Authentic M-Film Defaults", role: .destructive) {
                        vm.updateState { $0.recipe = RecipeConfig() }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Recipe Lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundColor(accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func labeledSlider(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String,
        scale: Double = 1.0
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                Spacer()
                Text(String(format: format, value.wrappedValue * scale))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(accent)
            }
            Slider(value: value, in: range).tint(accent)
        }
    }
}
