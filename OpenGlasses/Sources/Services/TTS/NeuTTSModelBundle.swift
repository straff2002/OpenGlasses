import CryptoKit
import Foundation

typealias NeuTTSModelStore = ModelStore<NeuTTSModelBundle>
typealias NeuTTSModelDownloader = ModelDownloader<NeuTTSModelBundle>

extension ModelStore where Bundle == NeuTTSModelBundle {
    /// App-wide store rooted at `Application Support/NeuTTS`.
    static var shared: NeuTTSModelStore { NeuTTSModelStore() }
}

/// The NeuTTS model's download (Plan PP): two model files and their licence, from this app's own
/// GitHub release. Upstream asks for a signed-in account, so it cannot be fetched from there. Each
/// file is checked against the digest here before it is installed.
struct NeuTTSModelBundle: DownloadableModelBundle {

    struct File: Equatable, Sendable {
        let name: String
        let bytes: Int64
        let sha256: String
    }

    let id: String
    let displayName: String
    let directoryName: String
    let releaseURL: URL
    let files: [File]

    var requiredFiles: [String] { files.map(\.name) }
    var approxDownloadBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    func url(for file: File) -> URL { releaseURL.appendingPathComponent(file.name) }

    static let backboneFile = "neutts-backbone-q8_0.gguf"
    static let decoderFile = "neutts-decoder-q8_0.gguf"

    static let mini1 = NeuTTSModelBundle(
        id: "neutts-mini-1",
        displayName: "NeuTTS Mini 1",
        directoryName: "NeuTTS",
        // swiftlint:disable:next force_unwrapping — a literal.
        releaseURL: URL(string: "https://github.com/straff2002/OpenGlasses/releases/download/neutts-mini-1/")!,
        files: [
            File(name: backboneFile, bytes: 54_083_840, sha256: "03385d49ed39ff33cb560cb996b4d687c2bd504d9f9cc4bc1e829ee6deb7c119"),
            File(name: decoderFile, bytes: 24_452_704, sha256: "3d08dd4dc9ba827b15aa14dc6e3f84bf5fee78d72f4e70ceb204090025bdc72d"),
            File(name: "LICENSE", bytes: 11_078, sha256: "bd94b97b12bd2f5f70a2d54b51e74a4a9cc057f18684f51492b51f2a8fef2fe9"),
        ])

    static let active = mini1

    static let liveInstaller: NeuTTSModelDownloader.Installer = installer(
        download: HuggingFaceModelInstaller.liveProgressingDownload(for: .ttsVoiceModelDownload))

    /// Fetches each file with `download` and refuses one whose contents are not the pinned ones.
    static func installer(download: @escaping HuggingFaceModelInstaller.ProgressingFileDownloader)
        -> NeuTTSModelDownloader.Installer {
        { bundle, destination, progress in
            let reporter = HuggingFaceModelInstaller.PercentReporter(total: bundle.approxDownloadBytes,
                                                                     progress: progress)
            var before: Int64 = 0
            for file in bundle.files {
                let saved = destination.appendingPathComponent(file.name)
                let start = before
                _ = try await download(bundle.url(for: file), saved) { reporter.report(start + $0) }
                guard try sha256(of: saved) == file.sha256 else {
                    throw ModelDownloadError.incompleteDownload(missing: file.name)
                }
                before += file.bytes
            }
        }
    }

    /// The file's SHA-256 in lower-case hex, read a megabyte at a time.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
