import Foundation
import XCTest

/// The app's Swift sources, read from disk once per test process and shared by every test that
/// scans them.
///
/// Around fifty guard tests walk `OpenGlasses/Sources` and read its ~2,400 files, several of them
/// more than once per test. On a hosted CI runner that walk and the line-by-line work on it was
/// half of the unit-test phase. This reads the tree once, lazily, and keeps each file's text, its
/// lines and its code without comments or string literals, each made the first time it's asked for.
///
/// It adds nothing a test asserts: a test filters these files by its own rules exactly as it
/// filtered the enumerator's, and the files arrive in the enumerator's order.
enum SourceTree {

    /// `<repo>`, from this file's compile-time path, so it resolves the same locally and on CI.
    static let repoRoot: URL = URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/SourceTree.swift
        .deletingLastPathComponent()                              // <repo>/OpenGlassesTests
        .deletingLastPathComponent()                              // <repo>

    /// `<repo>/OpenGlasses/Sources`.
    static let appSourcesRoot: URL = repoRoot.appendingPathComponent("OpenGlasses/Sources")

    /// Every `.swift` file under `OpenGlasses/Sources`, in the order `FileManager.enumerator(at:)`
    /// walks them. Read on first use; Swift runs a static's initialiser once, whatever the thread.
    static var appFiles: [SourceFile] { appScan.files }

    /// The walk, and any file under the root that could not be read as UTF-8 (expected: none).
    private static let appScan: (files: [SourceFile], unreadable: [String]) = read(appSourcesRoot)

    /// `appFiles`, after checking the walk found the app: more than 100 files, every one readable.
    static func appSources(file: StaticString = #filePath, line: UInt = #line) -> [SourceFile] {
        let files = appFiles
        XCTAssertGreaterThan(files.count, 100, "the scan found the sources", file: file, line: line)
        XCTAssertEqual(appScan.unreadable, [], "source files that are not UTF-8", file: file, line: line)
        return files
    }

    /// The `.swift` files under `relative`, a folder under `OpenGlasses/Sources` (`"Services/Assisting"`).
    /// An empty string is the whole tree.
    static func appSources(under relative: String) -> [SourceFile] {
        guard !relative.isEmpty else { return appFiles }
        let prefix = relative.hasSuffix("/") ? relative : relative + "/"
        return appFiles.filter { $0.path.hasPrefix(prefix) }
    }

    /// One file, by its path under `OpenGlasses/Sources` (`"App/OpenGlassesApp.swift"`).
    static func appSource(_ path: String) -> SourceFile? {
        appFilesByPath[path]
    }

    /// One file, by its path from the repository root (`"OpenGlasses/Sources/App/OpenGlassesApp.swift"`).
    static func appSource(repoPath: String) -> SourceFile? {
        let prefix = "OpenGlasses/Sources/"
        guard repoPath.hasPrefix(prefix) else { return nil }
        return appFilesByPath[String(repoPath.dropFirst(prefix.count))]
    }

    private static let appFilesByPath: [String: SourceFile] =
        Dictionary(appFiles.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })

    private static func read(_ root: URL) -> (files: [SourceFile], unreadable: [String]) {
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return ([], [root.path])
        }
        let repoPrefix = repoRoot.path.count + 1
        let rootPrefix = root.path.count + 1
        var files: [SourceFile] = []
        var failed: [String] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                failed.append(url.path)
                continue
            }
            files.append(SourceFile(url: url,
                                    repoPath: String(url.path.dropFirst(repoPrefix)),
                                    path: String(url.path.dropFirst(rootPrefix)),
                                    text: text))
        }
        return (files, failed)
    }
}

/// One source file: its text, and what tests make from it, each made once.
final class SourceFile: @unchecked Sendable {

    let url: URL
    /// From the repository root: `OpenGlasses/Sources/App/OpenGlassesApp.swift`.
    let repoPath: String
    /// From the tree's root: `App/OpenGlassesApp.swift`.
    let path: String
    /// `OpenGlassesApp.swift`.
    let name: String
    let text: String

    init(url: URL, repoPath: String, path: String, text: String) {
        self.url = url
        self.repoPath = repoPath
        self.path = path
        self.name = url.lastPathComponent
        // Native UTF-8 storage once, so `mentions` and every search after it reads it in place.
        var native = text
        native.makeContiguousUTF8()
        self.text = native
    }

    /// Whether the file's UTF-8 bytes hold `needle`'s, found with `memmem`.
    ///
    /// A cheap prefilter, not a replacement for `text.contains`: `String.contains` compares by
    /// Unicode canonical equivalence and walks a 27 MB tree at tens of MB a second, which is most of
    /// what a scan that asks it of every file costs. Wherever `text.contains(needle)` is true this
    /// is true too (an exact byte match is all canonical equivalence can add to an ASCII needle), so
    /// a file this rules out is one the real check would have ruled out.
    func mentions(_ needle: String) -> Bool {
        var haystack = text   // already contiguous UTF-8 (see `init`): no copy is made
        var needle = needle
        return haystack.withUTF8 { bytes in
            needle.withUTF8 { pattern in
                guard !pattern.isEmpty else { return true }
                guard let base = bytes.baseAddress, let key = pattern.baseAddress else { return false }
                return memmem(base, bytes.count, key, pattern.count) != nil
            }
        }
    }

    private let lock = NSLock()
    private var made: [String: Any] = [:]

    /// `text.components(separatedBy: .newlines)`.
    var lines: [String] {
        memo("lines") { $0.text.components(separatedBy: .newlines) }
    }

    /// The code with block comments, line comments and string literals removed: what the file can
    /// actually reach. Comments become a space and a literal becomes `""`, so no new identifier is
    /// formed and a name found here is always in `text` too.
    var codeWithoutCommentsOrStrings: String {
        memo("codeWithoutCommentsOrStrings") {
            var text = $0.text
            text = text.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: #"//[^\n]*"#, with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: #""(?:[^"\\\n]|\\.)*""#, with: "\"\"", options: .regularExpression)
            return text
        }
    }

    /// Anything else a test derives from the file, made the first time `key` is asked for and kept.
    /// Keys are the caller's to choose; prefix them with the test class's name.
    func memo<T>(_ key: String, _ make: (SourceFile) -> T) -> T {
        lock.lock()
        if let value = made[key] as? T {
            lock.unlock()
            return value
        }
        lock.unlock()
        // Made outside the lock so `make` may ask for another memo; two threads racing make the
        // same value from the same text, and the first one stored wins.
        let value = make(self)
        lock.lock()
        defer { lock.unlock() }
        if let existing = made[key] as? T { return existing }
        made[key] = value
        return value
    }
}
