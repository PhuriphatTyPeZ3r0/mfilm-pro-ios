import SwiftUI

struct ProInlineSliderPanel: View {
    let tab: ProParamTab
    @ObservedObject var vm: CameraViewModel
    let accent: Color

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(headerTitle)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(accent)
                Spacer()
                Button("AUTO / RESET") {
                    resetCurrentParam()
                    vm.triggerHaptic(.light)
                }
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))

                Button {
                    vm.updateState { $0.selectedParamTab = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.6))
                }
            }

            switch tab {
            case .iso:
                Slider(
                    value: Binding(
                        get: { Double(vm.cameraState.manualIso) },
                        set: { v in
                            vm.updateState {
                                $0.isManualExposure = true
                                $0.manualIso = Float(v)
                            }
                        }
                    ),
                    in: Double(vm.capabilities.minISO)...Double(max(vm.capabilities.maxISO, vm.capabilities.minISO + 1))
                )
                .tint(accent)

            case .shutter:
                let stops: [Double] = [1/4000, 1/2000, 1/1000, 1/500, 1/250, 1/125, 1/60, 1/30, 1/15, 1/8, 1/4]
                Slider(
                    value: Binding(
                        get: {
                            let cur = vm.cameraState.manualShutterSec
                            return Double(stops.enumerated().min(by: { abs($0.element - cur) < abs($1.element - cur) })?.offset ?? 5)
                        },
                        set: { idx in
                            let clamped = min(max(Int(round(idx)), 0), stops.count - 1)
                            vm.updateState {
                                $0.isManualExposure = true
                                $0.manualShutterSec = stops[clamped]
                            }
                        }
                    ),
                    in: 0...Double(stops.count - 1),
                    step: 1
                )
                .tint(accent)

            case .ev:
                Slider(
                    value: Binding(
                        get: { Double(vm.cameraState.evBias) },
                        set: { v in
                            vm.updateState {
                                $0.isManualExposure = false
                                $0.evBias = Float(v)
                            }
                        }
                    ),
                    in: Double(vm.capabilities.minEvBias)...Double(vm.capabilities.maxEvBias),
                    step: 0.1
                )
                .tint(accent)

            case .focus:
                HStack(spacing: 10) {
                    Slider(
                        value: Binding(
                            get: { Double(vm.cameraState.manualFocusPosition) },
                            set: { v in
                                vm.updateState {
                                    $0.isManualFocus = true
                                    $0.manualFocusPosition = Float(v)
                                }
                            }
                        ),
                        in: 0.0...1.0
                    )
                    .tint(accent)

                    Button(vm.cameraState.focusPeakingEnabled ? "PEAK ON" : "PEAK OFF") {
                        vm.updateState { $0.focusPeakingEnabled.toggle() }
                    }
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(vm.cameraState.focusPeakingEnabled ? .black : .white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(vm.cameraState.focusPeakingEnabled ? accent : Color.white.opacity(0.2))
                    .cornerRadius(4)
                }

            case .wb:
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { Double(vm.cameraState.wbKelvin) },
                            set: { v in
                                vm.updateState {
                                    $0.isManualWhiteBalance = true
                                    $0.wbKelvin = Float(v)
                                }
                            }
                        ),
                        in: 2400...8500,
                        step: 100
                    )
                    .tint(accent)

                    HStack {
                        Text("TINT \(Int(vm.cameraState.wbTint))")
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundColor(.white.opacity(0.7))
                        Slider(
                            value: Binding(
                                get: { Double(vm.cameraState.wbTint) },
                                set: { v in
                                    vm.updateState {
                                        $0.isManualWhiteBalance = true
                                        $0.wbTint = Float(v)
                                    }
                                }
                            ),
                            in: -50...50,
                            step: 2
                        )
                        .tint(accent)
                    }
                }

            case .dof:
                VStack(spacing: 6) {
                    HStack {
                        Button(vm.cameraState.portrait.enabled ? "PORTRAIT ON" : "PORTRAIT OFF") {
                            vm.updateState { $0.portrait.enabled.toggle() }
                        }
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(vm.cameraState.portrait.enabled ? .black : .white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(vm.cameraState.portrait.enabled ? accent : Color.white.opacity(0.2))
                        .cornerRadius(4)

                        Spacer()

                        ForEach(BokehStyle.allCases) { style in
                            let on = vm.cameraState.portrait.style == style
                            Button(style.shortLabel) {
                                vm.updateState {
                                    $0.portrait.enabled = true
                                    $0.portrait.style = style
                                }
                            }
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(on ? .black : .white.opacity(0.8))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(on ? accent : Color.white.opacity(0.16))
                            .cornerRadius(4)
                        }
                    }

                    Slider(
                        value: Binding(
                            get: { Double(vm.cameraState.portrait.fStop) },
                            set: { v in
                                vm.updateState {
                                    $0.portrait.enabled = true
                                    $0.portrait.fStop = Float(v)
                                }
                            }
                        ),
                        in: 1.4...8.0,
                        step: 0.2
                    )
                    .tint(accent)
                }
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.78))
        .cornerRadius(8)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.15), lineWidth: 1))
    }

    private var headerTitle: String {
        switch tab {
        case .iso: return "MANUAL ISO · \(Int(vm.cameraState.manualIso))"
        case .shutter:
            let d = max(1, Int(round(1.0 / max(vm.cameraState.manualShutterSec, 1e-6))))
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
            .navigationTitle("Recipe Lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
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
                    .font(.system(size: 13))
                Spacer()
                Text(String(format: format, value.wrappedValue * scale))
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(accent)
            }
            Slider(value: value, in: range).tint(accent)
        }
    }
}
