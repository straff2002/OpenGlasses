import Foundation

/// The pieces of a watch recording that have arrived, until all of them have and the recording is
/// filed. Part of `RecordedSessionStore`, which erases it with the rest.
///
/// Everything it knows is in the file names, because a piece can arrive while the phone is locked:
/// in Medical Compliance mode nothing stored here can be opened then, but a folder can still be
/// listed. WatchConnectivity hands files over on its own queue and removes any not moved by the time
/// the call returns, so this is called from there, behind a lock.
final class WatchRecordingInbox: @unchecked Sendable {

    /// A recording that is still arriving.
    struct Arrival: Identifiable, Equatable, Sendable {
        let id: UUID
        let startedAt: Date
        /// How many pieces there are in all; nil until the watch has said the recording is over.
        var pieceCount: Int?
        /// Which are here.
        var numbers: Set<Int> = []
        var lastArrival: Date = .distantPast

        var isComplete: Bool {
            guard let pieceCount else { return false }
            return (0..<pieceCount).allSatisfy(numbers.contains)
        }

        /// Long enough without a new piece that the rest may not be coming.
        func hasStalled(at now: Date) -> Bool {
            !numbers.isEmpty && now.timeIntervalSince(lastArrival) > Self.stalledAfter
        }

        static let stalledAfter: TimeInterval = 60 * 60
    }

    let directory: URL
    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let complianceMode: () -> Bool
    private let lock = NSLock()

    /// The recordings already filed or deleted, newest last. A piece sent twice is told it has been
    /// received instead of starting the recording again. Identifiers only.
    static let closedKey = "watchRecordingsClosed"
    private static let mostClosed = 500

    init(directory: URL, defaults: UserDefaults = .standard, fileManager: FileManager = .default,
         complianceMode: @escaping () -> Bool = { Config.hipaaMode }) {
        self.directory = directory
        self.defaults = defaults
        self.fileManager = fileManager
        self.complianceMode = complianceMode
    }

    // MARK: - Arriving

    /// Keep a piece. True when the watch can let go of its copy: it is stored here, or belongs to a
    /// recording that is finished with.
    func take(_ file: URL, as piece: WatchRecordingWire.Piece, now: Date = Date()) -> Bool {
        lock.withLock {
            guard !isClosed(piece.recording) else { return true }
            let kept = directory.appendingPathComponent(
                Self.stem(piece.recording, piece.startedAt) + "_\(piece.number)" + Self.pieceSuffix)
            guard !fileManager.fileExists(atPath: kept.path) else { return true }
            do {
                try prepareDirectory()
                try fileManager.moveItem(at: file, to: kept)
            } catch {
                PrivacyLog.store(.recordedSessions, .writeFailed, detail: PrivacyToken("watchPiece"),
                                 error: SafeErrorSummary(error))
                return false
            }
            protect(kept)
            try? fileManager.setAttributes([.modificationDate: now], ofItemAtPath: kept.path)
            return true
        }
    }

    /// Note how many pieces a recording came to. True when that is stored.
    func take(_ finish: WatchRecordingWire.Finish) -> Bool {
        lock.withLock {
            guard !isClosed(finish.recording) else { return true }
            let marker = directory.appendingPathComponent(
                Self.stem(finish.recording, finish.startedAt) + "_\(finish.pieceCount)" + Self.countSuffix)
            guard !fileManager.fileExists(atPath: marker.path) else { return true }
            do {
                try prepareDirectory()
                try Data().write(to: marker)
            } catch {
                PrivacyLog.store(.recordedSessions, .writeFailed, detail: PrivacyToken("watchCount"),
                                 error: SafeErrorSummary(error))
                return false
            }
            protect(marker)
            return true
        }
    }

    // MARK: - Arrived

    /// What is still arriving, newest first.
    func arrivals() -> [Arrival] {
        lock.withLock {
            var found: [UUID: Arrival] = [:]
            for name in fileNames() {
                guard let read = Self.read(name) else { continue }
                var arrival = found[read.recording] ?? Arrival(id: read.recording, startedAt: read.startedAt)
                if read.isPiece {
                    arrival.numbers.insert(read.number)
                    let path = directory.appendingPathComponent(name).path
                    let arrived = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
                    arrival.lastArrival = max(arrival.lastArrival, arrived ?? .distantPast)
                } else {
                    arrival.pieceCount = read.number
                }
                found[read.recording] = arrival
            }
            return found.values.sorted { $0.startedAt > $1.startedAt }
        }
    }

    /// The pieces that are here, in order.
    func pieces(of recording: UUID) -> [URL] {
        lock.withLock {
            fileNames().compactMap { name in Self.read(name).map { (name, $0) } }
                .filter { $0.1.recording == recording && $0.1.isPiece }
                .sorted { $0.1.number < $1.1.number }
                .map { directory.appendingPathComponent($0.0) }
        }
    }

    /// Finished with: filed, or deleted by the wearer. Its pieces go, and any still to come are
    /// received and dropped.
    func close(_ recording: UUID) {
        lock.withLock { closeLocked([recording]) }
    }

    /// Everything here. Returns how many recordings that was.
    @discardableResult
    func eraseAll() -> Int {
        let arriving = arrivals().map(\.id)
        lock.withLock { closeLocked(arriving) }
        return arriving.count
    }

    private func closeLocked(_ recordings: [UUID]) {
        guard !recordings.isEmpty else { return }
        // First, so a piece sent again can't bring back what is about to go.
        let known = defaults.stringArray(forKey: Self.closedKey) ?? []
        let added = recordings.map(\.uuidString).filter { !known.contains($0) }
        defaults.set(Array((known + added).suffix(Self.mostClosed)), forKey: Self.closedKey)
        for name in fileNames() {
            guard let read = Self.read(name), recordings.contains(read.recording) else { continue }
            do {
                try fileManager.removeItem(at: directory.appendingPathComponent(name))
            } catch {
                PrivacyLog.store(.recordedSessions, .deleteFailed, detail: PrivacyToken("watchPiece"),
                                 error: SafeErrorSummary(error))
            }
        }
    }

    private func isClosed(_ recording: UUID) -> Bool {
        defaults.stringArray(forKey: Self.closedKey)?.contains(recording.uuidString) == true
    }

    // MARK: - Files

    private static let pieceSuffix = ".m4a"
    private static let countSuffix = ".count"

    private static func stem(_ recording: UUID, _ startedAt: Date) -> String {
        "\(recording.uuidString)_\(Int(startedAt.timeIntervalSince1970))"
    }

    /// `<recording>_<started>_<number>.m4a` is a piece; `<recording>_<started>_<how many>.count` says
    /// how many there are.
    private static func read(_ name: String) -> (recording: UUID, startedAt: Date, number: Int, isPiece: Bool)? {
        let isPiece = name.hasSuffix(pieceSuffix)
        guard isPiece || name.hasSuffix(countSuffix) else { return nil }
        let parts = name.dropLast((isPiece ? pieceSuffix : countSuffix).count).split(separator: "_")
        guard parts.count == 3, let recording = UUID(uuidString: String(parts[0])),
              let seconds = TimeInterval(parts[1]), let number = Int(parts[2]) else { return nil }
        return (recording, Date(timeIntervalSince1970: seconds), number, isPiece)
    }

    private func fileNames() -> [String] {
        (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    private func prepareDirectory() throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        protect(directory)
    }

    private func protect(_ url: URL) {
        ComplianceFileProtection.protect(url, as: .recordingArtefact, complianceMode: complianceMode(),
                                         fileManager: fileManager)
    }
}
