import CryptoKit
import Foundation

typealias TinyASRModelStore = ModelStore<TinyASRModelBundle>
typealias TinyASRModelDownloader = ModelDownloader<TinyASRModelBundle>

/// A TinyASR model for transcribing saved recordings (Plan PX), in languages Apple's recording
/// transcriber lacks. One model can hold more than one of them. It comes compressed from its
/// publisher at a fixed version, and each file is checked against the digest here before it is
/// unpacked and installed.
struct TinyASRModelBundle: DownloadableModelBundle {

    struct File: Equatable, Sendable {
        /// The name once unpacked. The download is the same name with `.gz`.
        let name: String
        /// Of the download.
        let bytes: Int64
        let sha256: String
    }

    let id: String
    /// The languages offered, as codes the model knows. A model may know more: only those compared
    /// with Apple's own recogniser are here.
    let languages: [String]
    let model: File

    private static let revision = "0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239"

    /// Tells speech from silence. Every model needs it, and each keeps its own copy.
    static let voiceDetector = File(
        name: "silero_vad.onnx", bytes: 1_936_861,
        sha256: "4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13")

    static let all: [TinyASRModelBundle] = [
        TinyASRModelBundle(
            id: "ar", languages: ["ar"],
            model: File(name: "ar.tzf", bytes: 31_288_180,
                        sha256: "ab77dcb6a17fd2b4b0d0ecf1534f6b1147ab28dbabcd6e5a4c4340bdd5eeb4e3")),
        TinyASRModelBundle(
            id: "he", languages: ["he"],
            model: File(name: "he.tzf", bytes: 37_799_563,
                        sha256: "dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365")),
        TinyASRModelBundle(
            id: "hu-fi-et", languages: ["hu"],
            model: File(name: "hu-fi-et.tzf", bytes: 37_774_766,
                        sha256: "1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353")),
        TinyASRModelBundle(
            id: "nl-sv-no-da-is-af", languages: ["nl"],
            model: File(name: "nl-sv-no-da-is-af.tzf", bytes: 38_278_216,
                        sha256: "f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234")),
        TinyASRModelBundle(
            id: "pl-cs-sk", languages: ["cs", "pl"],
            model: File(name: "pl-cs-sk.tzf", bytes: 31_813_763,
                        sha256: "66ecf9a7b787e9dc77e8b1eb56357e38f309101ea8c531825b34961f8da891fd")),
        TinyASRModelBundle(
            id: "en-ru-uk", languages: ["ru", "uk"],
            model: File(name: "en-ru-uk.tzf", bytes: 33_400_935,
                        sha256: "5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53")),
    ]

    /// Required by `DownloadableModelBundle`; nothing chooses a model by it. See `bundle(for:)`.
    static let active = all[0]

    /// The model for a language, or nil when none has it.
    static func bundle(for locale: Locale) -> TinyASRModelBundle? {
        guard let code = languageCode(of: locale) else { return nil }
        return all.first { $0.languages.contains(code) }
    }

    /// The code the model knows the language by.
    static func languageCode(of locale: Locale) -> String? {
        locale.language.languageCode?.identifier(.alpha2)
    }

    var files: [File] { [model, Self.voiceDetector] }
    var requiredFiles: [String] { files.map(\.name) }
    var approxDownloadBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    var directoryName: String { "TinyASR-\(id)" }

    /// The languages, named in the phone's language.
    var displayName: String {
        languages.map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .formatted(.list(type: .and))
    }

    func url(for file: File) -> URL {
        // swiftlint:disable:next force_unwrapping — literals and a file name from the table above.
        URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/\(Self.revision)/models/\(file.name).gz")!
    }

    static let liveInstaller: TinyASRModelDownloader.Installer = installer(
        download: HuggingFaceModelInstaller.liveProgressingDownload(for: .asrModelDownload))

    /// Fetches each file with `download`, refuses one whose contents are not the pinned ones, and
    /// unpacks it.
    static func installer(download: @escaping HuggingFaceModelInstaller.ProgressingFileDownloader)
        -> TinyASRModelDownloader.Installer {
        { bundle, destination, progress in
            let reporter = HuggingFaceModelInstaller.PercentReporter(total: bundle.approxDownloadBytes,
                                                                     progress: progress)
            var before: Int64 = 0
            for file in bundle.files {
                let packed = destination.appendingPathComponent(file.name + ".gz")
                let start = before
                _ = try await download(bundle.url(for: file), packed) { reporter.report(start + $0) }
                guard try NeuTTSModelBundle.sha256(of: packed) == file.sha256 else {
                    throw ModelDownloadError.incompleteDownload(missing: file.name)
                }
                try unpack(packed, to: destination.appendingPathComponent(file.name))
                try FileManager.default.removeItem(at: packed)
                before += file.bytes
            }
        }
    }

    /// Unpacks a gzip file that holds one member, as these do.
    static func unpack(_ packed: URL, to destination: URL) throws {
        let data = try Data(contentsOf: packed, options: .mappedIfSafe)
        guard let body = gzipBody(of: data) else {
            throw ModelDownloadError.incompleteDownload(missing: destination.lastPathComponent)
        }
        let unpacked = try (body as NSData).decompressed(using: .zlib) as Data
        // The last four bytes are the length before packing.
        guard Data(data.suffix(4)) == withUnsafeBytes(of: UInt32(truncatingIfNeeded: unpacked.count).littleEndian, { Data($0) }) else {
            throw ModelDownloadError.incompleteDownload(missing: destination.lastPathComponent)
        }
        try unpacked.write(to: destination)
    }

    /// The compressed stream inside a gzip file, without the header and the eight bytes after it.
    /// Foundation unpacks the stream but not the file around it.
    static func gzipBody(of data: Data) -> Data? {
        let bytes = [UInt8](data.prefix(4_096))
        guard bytes.count >= 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { return nil }
        let flags = bytes[3]
        var at = 10
        if flags & 0x04 != 0 { at += 2 + Int(bytes[at]) + Int(bytes[at + 1]) << 8 }
        // The file's name, then a comment, each ending in a zero.
        for flag in [UInt8(0x08), 0x10] where flags & flag != 0 {
            guard at < bytes.count, let end = bytes[at...].firstIndex(of: 0) else { return nil }
            at = end + 1
        }
        if flags & 0x02 != 0 { at += 2 }
        guard at < data.count - 8 else { return nil }
        return data.dropFirst(at).dropLast(8)
    }
}

/// One downloader for each model, kept for the life of the app, so a download started on one screen
/// shows on another and carries on when its screen closes.
@MainActor
enum TinyASRDownloads {
    private static var downloaders: [String: TinyASRModelDownloader] = [:]

    static func downloader(for bundle: TinyASRModelBundle) -> TinyASRModelDownloader {
        if let downloader = downloaders[bundle.id] { return downloader }
        let downloader = TinyASRModelDownloader(bundle: bundle)
        downloaders[bundle.id] = downloader
        return downloader
    }
}
