import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// Copies an audio file from outside the app into Recordings. The original is only ever read.
enum RecordingImporter {

    enum Refusal: LocalizedError, Equatable {
        case notAudio, unreadable, notCopied

        var errorDescription: String? {
            switch self {
            case .notAudio: return String(localized: "That isn't an audio file. Only audio can be added to Recordings.")
            case .unreadable: return String(localized: "That audio file can't be played, so it wasn't added.")
            case .notCopied: return String(localized: "That file couldn't be copied into Recordings. Check that the phone has space, then try again.")
            }
        }
    }

    struct Imported: Equatable, Sendable {
        let fileName: String
        let title: String
        let startedAt: Date
        let duration: TimeInterval
    }

    static func isAudioFile(_ url: URL) -> Bool {
        url.isFileURL && audioType(of: url) != nil
    }

    private static func audioType(of url: URL) -> UTType? {
        let type = UTType(filenameExtension: url.pathExtension)
            ?? (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        guard let type, type.conforms(to: .audio) else { return nil }
        return type
    }

    /// Copies `url` in, checks that the copy plays, and says what it is. Nothing is left behind when
    /// it is refused. The copy is protected as a recording is.
    static func copy(_ url: URL, into recordings: URL, complianceMode: Bool, now: Date = Date(),
                     fileManager: FileManager = .default) async throws -> Imported {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, let type = audioType(of: url) else { throw Refusal.notAudio }
        let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate

        // A name of its own: two files brought in may share theirs, and one called like the app's
        // own recordings must not be taken for one at the next launch.
        let fileExtension = url.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "m4a" : url.pathExtension
        let staged = ComplianceFileProtection.inProgressDirectory(complianceMode: complianceMode)
            .appendingPathComponent("Import_\(UUID().uuidString).\(fileExtension)")
        guard copyItem(at: url, to: staged, fileManager: fileManager) else { throw Refusal.notCopied }

        let duration = RecordedSessionStore.audioDuration(of: staged)
        guard duration > 0 else {
            try? fileManager.removeItem(at: staged)
            throw Refusal.unreadable
        }
        ComplianceFileProtection.protect(staged, as: .recordingArtefact, complianceMode: complianceMode)
        let recordedAt = await recordingDate(of: staged)
        let filed = AudioRecordingService.fileRecording(staged, into: recordings, complianceMode: complianceMode,
                                                        fileManager: fileManager)
        guard filed != staged else {
            try? fileManager.removeItem(at: staged)
            throw Refusal.notCopied
        }
        let startedAt = date(recordedAt: recordedAt, created: created, now: now)
        let name = url.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        return Imported(fileName: filed.lastPathComponent,
                        title: name.isEmpty ? RecordedSession.defaultTitle(at: startedAt) : name,
                        startedAt: startedAt, duration: duration)
    }

    /// When it was recorded: what the audio says, else when the file was made, else now. A date in
    /// the future, or from before phones recorded sound, is a blank field read as a date.
    static func date(recordedAt: Date?, created: Date?, now: Date) -> Date {
        let earliest = Date(timeIntervalSince1970: 631_152_000)   // 1990
        return [recordedAt, created].compactMap { $0 }.first { $0 > earliest && $0 <= now } ?? now
    }

    /// Through a coordinator, so a file still in the cloud is fetched before it is read.
    private static func copyItem(at source: URL, to destination: URL, fileManager: FileManager) -> Bool {
        var coordinationError: NSError?
        var copied = false
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            do {
                try fileManager.copyItem(at: readable, to: destination)
                copied = true
            } catch {
                // The error can name the file, so only its kind is kept.
                PrivacyLog.audio(.recording, .sessionConfigureFailed, error: SafeErrorSummary(error))
            }
        }
        return copied && coordinationError == nil
    }

    private static func recordingDate(of url: URL) async -> Date? {
        guard let item = try? await AVURLAsset(url: url).load(.creationDate) else { return nil }
        return try? await item.load(.dateValue)
    }
}
