import SwiftUI

struct FilmStockBrowserSheet: View {
    let stocks: [FilmStock]
    let selected: FilmStock?
    let onSelect: (FilmStock) -> Void

    @State private var searchText = ""
    @State private var selectedGroup = "ALL"
    @Environment(\.dismiss) private var dismiss

    private let groups = ["ALL", "COLOUR", "SLIDE", "CINE", "B&W", "CREATIVE"]
    private let accent = Color(red: 0.91, green: 0.66, blue: 0.22)

    private var filtered: [FilmStock] {
        stocks.filter { stock in
            let matchGroup = (selectedGroup == "ALL") || stock.group.uppercased().contains(selectedGroup)
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchSearch = q.isEmpty
                || stock.fullName.lowercased().contains(q)
                || stock.brand.lowercased().contains(q)
                || stock.description.lowercased().contains(q)
            return matchGroup && matchSearch
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(groups, id: \.self) { g in
                            let active = selectedGroup == g
                            Button(g) {
                                selectedGroup = g
                            }
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundColor(active ? .black : .white.opacity(0.75))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(active ? accent : Color.white.opacity(0.12))
                            .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }

                List(filtered) { stock in
                    let isSel = stock.key == selected?.key
                    Button {
                        onSelect(stock)
                    } label: {
                        HStack(spacing: 12) {
                            MiniCanisterBadge(stock: stock)
                                .frame(width: 30, height: 38)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(stock.fullName)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(isSel ? accent : .white)
                                    Spacer()
                                    Text("\(stock.process) · ISO \(stock.iso)")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(.white.opacity(0.55))
                                }
                                Text(stock.description)
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.7))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle("68 M-Film Stocks")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Portra, CineStill, Velvia, Tri-X...")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
