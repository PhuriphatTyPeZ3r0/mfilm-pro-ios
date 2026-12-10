import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct DarkroomView: View {
    @ObservedObject var vm: CameraViewModel
    let accent: Color

    @State private var pickerItem: PhotosPickerItem?
    @State private var isImporting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                List {
                    Section("Import From Photos Into M-Film Lab") {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            HStack {
                                Label(
                                    "Develop Library Photo / DNG with \(vm.selectedStock?.name ?? "Film")",
                                    systemImage: "wand.and.stars"
                                )
                                .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                                .foregroundColor(accent)
                                Spacer()
                                if isImporting {
                                    ProgressView().tint(accent)
                                }
                            }
                        }
                        .disabled(isImporting)
                    }

                    Section("35mm Film Rolls") {
                        Button {
                            if let stock = vm.selectedStock {
                                _ = vm.darkroomStore.startNewRoll(stock: stock, maxExposures: 36)
                            }
                        } label: {
                            Label("Load Fresh 36-Exp Roll (\(vm.selectedStock?.shortName ?? "Portra400"))", systemImage: "film.stack")
                                .font(.system(size: 13.5, weight: .medium, design: .rounded))
                                .foregroundColor(.white)
                        }

                        if vm.darkroomStore.rolls.isEmpty {
                            Text("Switch to ROLL 35MM mode in the top-left glass pill to shoot a latent 14-bit RAW roll.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            ForEach(vm.darkroomStore.rolls) { roll in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(roll.stockName)
                                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                                        Spacer()
                                        Text("\(roll.frames.count)/\(roll.maxExposures) exp")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(accent)
                                    }
                                    HStack {
                                        Text(roll.isDeveloped ? "DEVELOPED" : "UNDEVELOPED LATENT ROLL")
                                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                                            .foregroundColor(roll.isDeveloped ? .green : .secondary)
                                        Spacer()
                                        if !roll.frames.isEmpty {
                                            Button(vm.isDevelopingRoll ? "Developing..." : "Develop Roll") {
                                                vm.developRoll(roll)
                                            }
                                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 12)
                                            .frame(height: 30)
                                            .liquidGlassCapsule(tintedAmber: true, shadowRadius: 4)
                                            .buttonStyle(LiquidGlassPressStyle())
                                            .disabled(vm.isDevelopingRoll)
                                        }
                                    }
                                }
                                .padding(.vertical, 4)
                                .swipeActions {
                                    Button(role: .destructive) {
                                        vm.darkroomStore.deleteRoll(roll)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }

                    Section("RAW DNG Access (Windows / Files App)") {
                        Text("All 4x stacked 14-bit Adobe DNG files are saved to On My iPhone → M·Film Pro → RAW for direct transfer to Lightroom or Windows.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Darkroom Lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundColor(accent)
                }
            }
            .onChange(of: pickerItem) { newItem in
                guard let item = newItem else { return }
                isImporting = true
                Task {
                    defer {
                        isImporting = false
                        pickerItem = nil
                    }
                    let isDng = item.supportedContentTypes.contains {
                        $0.identifier.lowercased().contains("dng") || $0.conforms(to: .rawImage)
                    }
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else {
                            vm.errorMessage = "Could not load selected photo from Photos Library."
                            return
                        }
                        await vm.developImportedImageDataAndWait(data, isDng: isDng)
                        dismiss()
                    } catch {
                        vm.errorMessage = "Photo import error: \(error.localizedDescription)"
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
