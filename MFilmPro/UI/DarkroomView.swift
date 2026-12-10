import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct DarkroomView: View {
    @ObservedObject var vm: CameraViewModel
    let accent: Color

    @State private var pickerItem: PhotosPickerItem?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Import From Photos Into M-Film Lab") {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label(
                            "Develop Library Photo / DNG with \(vm.selectedStock?.name ?? "Film")",
                            systemImage: "wand.and.stars"
                        )
                        .foregroundColor(accent)
                    }
                }

                Section("35mm Film Rolls") {
                    Button {
                        if let stock = vm.selectedStock {
                            _ = vm.darkroomStore.startNewRoll(stock: stock, maxExposures: 36)
                        }
                    } label: {
                        Label("Load Fresh 36-Exp Roll (\(vm.selectedStock?.shortName ?? "Portra400"))", systemImage: "film.stack")
                            .foregroundColor(.white)
                    }

                    if vm.darkroomStore.rolls.isEmpty {
                        Text("Switch to ROLL 35MM mode in the top-left HUD to shoot a latent 14-bit RAW roll.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(vm.darkroomStore.rolls) { roll in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(roll.stockName)
                                        .font(.system(size: 14, weight: .semibold))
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
                                        .buttonStyle(.borderedProminent)
                                        .tint(accent)
                                        .foregroundColor(.black)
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
                    Text("All 4x stacked 14-bit Adobe DNG files are also saved to On My iPhone → M·Film Pro → RAW for direct transfer to Lightroom or Windows.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Darkroom Lab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundColor(accent)
                }
            }
            .onChange(of: pickerItem) { newItem in
                guard let item = newItem else { return }
                Task {
                    let isDng = item.supportedContentTypes.contains {
                        $0.identifier.lowercased().contains("dng") || $0.conforms(to: .rawImage)
                    }
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        vm.developImportedImageData(data, isDng: isDng)
                        dismiss()
                    }
                    pickerItem = nil
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
