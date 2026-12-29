import Foundation

/// The watch's recordings until the phone has them: each finished piece, and how many pieces the
/// recording came to. A piece is deleted only when the phone's receipt for it arrives.
///
/// Used by the watch app alone. It is here, Foundation only, because the watch targets have no test
/// bundle of their own. One owner, on the main actor.
final class WatchRecordingOutbox {
    struct Entry: Codable, Equatable {
        let id: UUID
        let startedAt: Date
        var pieceCount = 0
        /// Nothing more will be recorded in it.
        var isFinished = false
        /// The phone knows how many pieces there are.
        var phoneKnowsCount = false
    }

    private let directory: URL
    private let fileManager: FileManager
    private(set) var entries: [Entry] = []

    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        entries = fileNames()
            .filter { $0.hasSuffix(Self.entrySuffix) }
            .compactMap { try? Data(contentsOf: directory.appendingPathComponent($0)) }
            .compactMap { try? JSONDecoder().decode(Entry.self, from: $0) }
            .sorted { $0.startedAt < $1.startedAt }
    }

    // MARK: - While recording

    func begin(id: UUID = UUID(), at startedAt: Date) throws -> UUID {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // Kept until the phone has them, and never copied into a backup of the watch.
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        let entry = Entry(id: id, startedAt: startedAt)
        try save(entry)
        entries.append(entry)
        return id
    }

    /// Where a piece is written. It counts once `closePiece` has renamed it: one cut off by a crash
    /// can't be played.
    func openPieceURL(_ id: UUID, number: Int) -> URL {
        directory.appendingPathComponent("\(id.uuidString)-\(number)\(Self.openSuffix)")
    }

    func pieceURL(_ id: UUID, number: Int) -> URL {
        directory.appendingPathComponent("\(id.uuidString)-\(number)\(Self.pieceSuffix)")
    }

    /// The piece just written is whole. False when it couldn't be kept.
    func closePiece(_ id: UUID, number: Int) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        do {
            try fileManager.moveItem(at: openPieceURL(id, number: number), to: pieceURL(id, number: number))
        } catch {
            return false
        }
        entries[index].pieceCount = max(entries[index].pieceCount, number + 1)
        // Were this write to fail, `recover` counts the piece from its file.
        try? save(entries[index])
        return true
    }

    /// The recording is over. False when nothing of it was kept, and then it is forgotten.
    @discardableResult
    func finish(_ id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        removeOpenPieces(of: id)
        guard entries[index].pieceCount > 0 else {
            forget(id)
            return false
        }
        entries[index].isFinished = true
        try? save(entries[index])
        return true
    }

    /// End what the app was still recording when it last stopped running, keeping the whole pieces.
    /// Returns how many recordings that was. Call once, before anything is recorded.
    @discardableResult
    func recover() -> Int {
        var recovered = 0
        for entry in entries where !entry.isFinished {
            if let last = pieceNumbers(of: entry.id).max(), last + 1 > entry.pieceCount,
               let index = entries.firstIndex(where: { $0.id == entry.id }) {
                entries[index].pieceCount = last + 1
            }
            if finish(entry.id) { recovered += 1 }
        }
        return recovered
    }

    // MARK: - Sending

    /// Every piece the phone hasn't said it has, oldest first.
    func unconfirmedPieces() -> [(piece: WatchRecordingWire.Piece, file: URL)] {
        entries.flatMap { entry in
            pieceNumbers(of: entry.id).sorted().map { number in
                (WatchRecordingWire.Piece(recording: entry.id, startedAt: entry.startedAt, number: number),
                 pieceURL(entry.id, number: number))
            }
        }
    }

    /// The finished recordings whose number of pieces the phone hasn't said it has.
    func unconfirmedFinishes() -> [WatchRecordingWire.Finish] {
        entries.filter { $0.isFinished && !$0.phoneKnowsCount }.map {
            WatchRecordingWire.Finish(recording: $0.id, startedAt: $0.startedAt, pieceCount: $0.pieceCount)
        }
    }

    func confirm(_ receipt: WatchRecordingWire.Receipt) {
        let recording: UUID
        switch receipt {
        case .piece(let id, let number):
            recording = id
            guard entries.contains(where: { $0.id == id }) else { return }
            try? fileManager.removeItem(at: pieceURL(id, number: number))
        case .finish(let id):
            recording = id
            guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[index].phoneKnowsCount = true
            try? save(entries[index])
        }
        if let entry = entries.first(where: { $0.id == recording }), entry.phoneKnowsCount,
           pieceNumbers(of: recording).isEmpty {
            forget(recording)
        }
    }

    /// Finished recordings the phone doesn't have all of yet.
    var waitingCount: Int { entries.filter(\.isFinished).count }

    // MARK: - Files

    private static let entrySuffix = ".json"
    private static let pieceSuffix = ".m4a"
    private static let openSuffix = ".open.m4a"

    private func fileNames() -> [String] {
        (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    private func pieceNumbers(of id: UUID) -> [Int] {
        let prefix = id.uuidString + "-"
        return fileNames().compactMap { name in
            guard name.hasPrefix(prefix), name.hasSuffix(Self.pieceSuffix), !name.hasSuffix(Self.openSuffix) else { return nil }
            return Int(name.dropFirst(prefix.count).dropLast(Self.pieceSuffix.count))
        }
    }

    private func removeOpenPieces(of id: UUID) {
        for name in fileNames() where name.hasPrefix(id.uuidString) && name.hasSuffix(Self.openSuffix) {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func forget(_ id: UUID) {
        entries.removeAll { $0.id == id }
        try? fileManager.removeItem(at: entryURL(id))
    }

    private func entryURL(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + Self.entrySuffix)
    }

    private func save(_ entry: Entry) throws {
        try JSONEncoder().encode(entry).write(to: entryURL(entry.id), options: .atomic)
    }
}
