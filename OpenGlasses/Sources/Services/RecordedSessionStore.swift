import AVFoundation
import Combine
import Foundation

enum TranscriptionState: String, Codable, Sendable {
    case pending
    case transcribing
    case done
    case failed
    case unavailable
}

struct RecordedSession: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var startedAt: Date
    var duration: TimeInterval
    var audioFileName: String
    var transcript: String
    var state: TranscriptionState
    var failureReason: String?
    /// The transcript with the time of each line. Nil for one made before lines were kept, until it
    /// is transcribed again.
    var lines: [RecordedLine]? = nil
    /// Nil for one made before the source was kept, which can only have been the microphone.
    var source: RecordingSource? = nil

    /// What a recording is called until it has a better name.
    static func defaultTitle(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return "Recording — \(formatter.string(from: date))"
    }

    /// Applies a post-recording result without letting an empty recognizer result erase
    /// useful live captions collected while the recording was in progress.
    func applyingTranscription(
        _ postHocTranscript: String,
        state newState: TranscriptionState,
        failureReason newFailureReason: String? = nil,
        lines newLines: [RecordedLine]? = nil
    ) -> RecordedSession {
        var updated = self
        let cleanedTranscript = postHocTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedTranscript.isEmpty {
            updated.transcript = cleanedTranscript
            // Lines kept from an earlier transcript don't belong to this one.
            updated.lines = newLines?.isEmpty == false ? newLines : nil
        }
        updated.state = newState
        updated.failureReason = newFailureReason
        return updated
    }
}

/// Persists meeting recordings' metadata + transcript as JSON in Documents, alongside the audio
/// files that `AudioRecordingService` already saves under Documents/Recordings/.
@MainActor
final class RecordedSessionStore: ObservableObject {
    @Published private(set) var sessions: [RecordedSession] = []
    /// Told of every recording saved or removed, as it happens. Recall keeps up through it.
    var onChange: ((RecordedSessionChange) -> Void)?
    /// Recordings still arriving from the watch, not listed until they are whole.
    let watchInbox: WatchRecordingInbox

    static let storageFileName = "recorded_sessions.json"
    static let recordingsDirectoryName = "Recordings"
    static let watchInboxDirectoryName = "WatchRecordings"

    private let documentsDirectory: URL
    private let fileManager: FileManager
    /// Whether Medical Compliance mode is on at the moment of a write. A seam for tests.
    private let complianceMode: () -> Bool

    private enum ListOnDisk {
        /// Read, or there was none yet.
        case read
        /// There, but it couldn't be opened: in Medical Compliance mode it can't be while the phone
        /// is locked. Nothing is written over it until it has been read.
        case unread
        /// Opened, but it isn't a list this build understands.
        case damaged
    }
    private var listOnDisk: ListOnDisk = .read

    /// Where the production store keeps its list: `Documents/recorded_sessions.json`.
    static var defaultStorageURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(storageFileName, isDirectory: false)
    }

    init(
        documentsDirectory: URL? = nil,
        fileManager: FileManager = .default,
        loadImmediately: Bool = true,
        complianceMode: @escaping () -> Bool = { Config.hipaaMode }
    ) {
        self.fileManager = fileManager
        self.complianceMode = complianceMode
        self.documentsDirectory = documentsDirectory
            ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        self.watchInbox = WatchRecordingInbox(
            directory: self.documentsDirectory.appendingPathComponent(Self.watchInboxDirectoryName, isDirectory: true),
            fileManager: fileManager, complianceMode: complianceMode)

        if loadImmediately {
            load()
        }
    }

    func load() {
        sessions = readList() ?? []
        sortNewestFirst()
    }

    /// The list as it is on disk, or nil when there is none to be had; `listOnDisk` says why.
    private func readList() -> [RecordedSession]? {
        guard fileManager.fileExists(atPath: storageURL.path) else {
            listOnDisk = .read
            return []
        }
        guard let data = try? Data(contentsOf: storageURL) else {
            listOnDisk = .unread
            return nil
        }
        guard let decoded = try? JSONDecoder().decode([RecordedSession].self, from: data) else {
            listOnDisk = .damaged
            return nil
        }
        listOnDisk = .read
        // Each recording once: `add` replaces by id, but a file written before that (or merged
        // by hand) may repeat one, and the recordings `List` is keyed by id.
        var seen = Set<UUID>()
        return decoded
            .filter { seen.insert($0.id).inserted }
            .map { session in
                var session = Self.normalized(session)
                // Nothing is transcribing it any more: the app ended while it was. Left as it was,
                // it could never be transcribed again.
                if session.state == .transcribing { session.state = .pending }
                return session
            }
    }

    /// The phone was unlocked: read a list that a launch with the phone locked could not.
    func protectedDataDidBecomeAvailable() {
        _ = catchUpWithDisk()
    }

    /// Read a list that couldn't be opened at launch, keeping what was added since. False while it
    /// still can't be.
    private func catchUpWithDisk() -> Bool {
        guard listOnDisk == .unread else { return true }
        guard let earlier = readList() else { return listOnDisk != .unread }
        let known = Set(sessions.map(\.id))
        let missing = earlier.filter { !known.contains($0.id) }
        sessions.append(contentsOf: missing)
        sortNewestFirst()
        missing.forEach { onChange?(.saved($0)) }
        return true
    }

    /// Add each recording in Recordings that no entry names, left untranscribed until asked. Before
    /// every stop came through one place, a recording stopped by voice was saved and never listed.
    ///
    /// Only files named as `AudioRecordingService` names them, dated from the name. One with no
    /// audio in it is left out, as a new one would be. Safe to run any number of times.
    @discardableResult
    func addUnlistedRecordings(
        duration: (URL) -> TimeInterval = RecordedSessionStore.audioDuration(of:)
    ) -> Int {
        // Without the list there is no telling which files it names.
        guard catchUpWithDisk(), listOnDisk == .read else { return 0 }
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard let files = try? fileManager.contentsOfDirectory(
            at: recordingsDirectoryURL, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]) else { return 0 }

        let named = Set(sessions.map(\.audioFileName))
        let recovered = files.compactMap { url -> RecordedSession? in
            let name = url.lastPathComponent
            guard !named.contains(name),
                  let startedAt = AudioRecordingService.recordingDate(fromFileName: name),
                  let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                  (values.fileSize ?? 0) > AudioRecordingService.emptyCaptureByteCeiling else { return nil }
            return RecordedSession(id: UUID(), title: RecordedSession.defaultTitle(at: startedAt),
                                   startedAt: startedAt, duration: duration(url), audioFileName: name,
                                   transcript: "", state: .pending, failureReason: nil, source: .microphone)
        }
        guard !recovered.isEmpty else { return 0 }
        sessions.append(contentsOf: recovered)
        sortNewestFirst()
        persist()
        recovered.forEach { onChange?(.saved($0)) }
        PrivacyLog.store(.recordedSessions, .recovered, count: recovered.count)
        return recovered.count
    }

    /// How long an audio file plays, or 0 when it can't be read.
    nonisolated static func audioDuration(of url: URL) -> TimeInterval {
        guard let file = try? AVAudioFile(forReading: url), file.processingFormat.sampleRate > 0 else { return 0 }
        return Double(file.length) / file.processingFormat.sampleRate
    }

    func add(_ session: RecordedSession) {
        let normalized = Self.normalized(session)
        sessions.removeAll { $0.id == normalized.id }
        sessions.append(normalized)
        sortNewestFirst()
        persist()
        onChange?(.saved(normalized))
    }

    func update(_ session: RecordedSession) {
        guard let index = sessions.firstIndex(where: { $0.id == session.id }) else { return }
        let normalized = Self.normalized(session)
        sessions[index] = normalized
        sortNewestFirst()
        persist()
        onChange?(.saved(normalized))
    }

    /// Remove every recorded session and the audio each one names, and anything still arriving from
    /// the watch. What a coordinated erasure
    /// reaches: a recording is not indexed by who is audible in it, so per-subject removal is not
    /// something this store can honestly offer, and the whole-store delete is.
    @discardableResult
    func deleteAll() -> Int {
        _ = catchUpWithDisk()
        let doomed = sessions
        doomed.forEach { delete($0) }
        return doomed.count + watchInbox.eraseAll()
    }

    func delete(_ session: RecordedSession) {
        let storedSession = sessions.first(where: { $0.id == session.id }) ?? session
        sessions.removeAll { $0.id == session.id }
        onChange?(.removed(session.id))

        let fileName = Self.bareFileName(storedSession.audioFileName)
        if !fileName.isEmpty {
            let fileURL = recordingsDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
            do {
                if fileManager.fileExists(atPath: fileURL.path) {
                    try fileManager.removeItem(at: fileURL)
                }
            } catch {
                PrivacyLog.store(.recordedSessions, .deleteFailed, error: SafeErrorSummary(error))
            }
        }

        persist()
    }

    /// What a recording is called, or nil when there is no such recording.
    func title(of id: UUID) -> String? {
        sessions.first { $0.id == id }?.title
    }

    /// Rebuilds the audio location from this launch's Documents container. Only the bare
    /// filename is persisted because an iOS sandbox's absolute container path is not stable.
    func audioURL(for session: RecordedSession) -> URL {
        recordingsDirectoryURL
            .appendingPathComponent(Self.bareFileName(session.audioFileName), isDirectory: false)
    }

    /// This store's `recorded_sessions.json`. Internal so the compliance sweep reads the real path.
    var storageURL: URL {
        documentsDirectory.appendingPathComponent(Self.storageFileName, isDirectory: false)
    }

    /// The folder the audio this store names lives in.
    var recordingsDirectoryURL: URL {
        documentsDirectory.appendingPathComponent(Self.recordingsDirectoryName, isDirectory: true)
    }

    private func sortNewestFirst() {
        sessions.sort {
            if $0.startedAt == $1.startedAt {
                return $0.id.uuidString > $1.id.uuidString
            }
            return $0.startedAt > $1.startedAt
        }
    }

    private func persist() {
        guard catchUpWithDisk() else {
            // Kept in memory. The audio is on disk, so a recording added now is found again at the
            // next launch if the app ends first.
            PrivacyLog.store(.recordedSessions, .saveSkipped)
            return
        }
        do {
            try fileManager.createDirectory(at: documentsDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(sessions)
            // The list names every recording and carries its transcript, so in compliance mode it
            // is protected like the recordings are. `completeUnlessOpen` rather than `complete`:
            // this write follows a recording's stop and its transcription, either of which can
            // finish while the phone is locked.
            let inCompliance = complianceMode()
            let options: Data.WritingOptions = inCompliance
                ? [.atomic, .completeFileProtectionUnlessOpen]
                : .atomic
            try data.write(to: storageURL, options: options)
            // An atomic write replaces the file, so the backup exclusion is set again every time.
            ComplianceFileProtection.protect(storageURL, as: .recordingArtefact,
                                             complianceMode: inCompliance, fileManager: fileManager)
            listOnDisk = .read
        } catch {
            PrivacyLog.store(.recordedSessions, .saveFailed, error: SafeErrorSummary(error))
        }
    }

    private static func normalized(_ session: RecordedSession) -> RecordedSession {
        var session = session
        session.audioFileName = bareFileName(session.audioFileName)
        return session
    }

    private static func bareFileName(_ value: String) -> String {
        let fileName = (value as NSString).lastPathComponent
        return fileName == "." || fileName == ".." ? "" : fileName
    }
}
