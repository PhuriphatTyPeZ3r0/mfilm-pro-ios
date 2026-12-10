import Foundation

/// Persists 35mm film rolls (24/36 exp latent RAW DNGs) inside Application Support/MFilmRolls/.
@MainActor
final class DarkroomStore: ObservableObject {
    @Published private(set) var rolls: [FilmRoll] = []
    @Published private(set) var activeRollID: UUID?

    private let rootURL: URL
    private let indexURL: URL

    var activeRoll: FilmRoll? {
        guard let id = activeRollID else { return rolls.first(where: { !$0.isDeveloped }) }
        return rolls.first(where: { $0.id == id })
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.rootURL = appSupport.appendingPathComponent("MFilmRolls", isDirectory: true)
        self.indexURL = rootURL.appendingPathComponent("rolls_index.json")
        try? FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        load()
    }

    func rollDirectory(for roll: FilmRoll) -> URL {
        let dir = rootURL.appendingPathComponent(roll.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func frameURL(for frame: RollFrameEntry, in roll: FilmRoll) -> URL {
        rollDirectory(for: roll).appendingPathComponent(frame.fileName)
    }

    func startNewRoll(stock: FilmStock, maxExposures: Int = 36) -> FilmRoll {
        let roll = FilmRoll(
            id: UUID(),
            stockKey: stock.key,
            stockName: stock.fullName,
            maxExposures: maxExposures,
            createdAt: Date(),
            isDeveloped: false,
            frames: []
        )
        rolls.insert(roll, at: 0)
        activeRollID = roll.id
        save()
        return roll
    }

    func ensureActiveRoll(for stock: FilmStock) -> FilmRoll {
        if let active = activeRoll, !active.isDeveloped, active.frames.count < active.maxExposures {
            return active
        }
        return startNewRoll(stock: stock)
    }

    func appendFrame(
        to rollID: UUID,
        fileName: String,
        isDng: Bool,
        portrait: PortraitRenderParams
    ) {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return }
        let entry = RollFrameEntry(
            id: UUID(),
            index: rolls[idx].frames.count + 1,
            fileName: fileName,
            isDng: isDng,
            capturedAt: Date(),
            portrait: portrait
        )
        rolls[idx].frames.append(entry)
        save()
    }

    func markDeveloped(_ rollID: UUID) {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return }
        rolls[idx].isDeveloped = true
        if activeRollID == rollID {
            activeRollID = nil
        }
        save()
    }

    func deleteRoll(_ roll: FilmRoll) {
        try? FileManager.default.removeItem(at: rollDirectory(for: roll))
        rolls.removeAll { $0.id == roll.id }
        if activeRollID == roll.id { activeRollID = nil }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([FilmRoll].self, from: data) else {
            return
        }
        rolls = decoded
        activeRollID = decoded.first(where: { !$0.isDeveloped })?.id
    }

    private func save() {
        if let data = try? JSONEncoder().encode(rolls) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
