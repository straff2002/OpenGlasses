import CryptoKit
import XCTest
@testable import OpenGlasses

/// Guards the vendored llama.cpp package's pin and its recorded digests (Plan DZ P1/PR2).
///
/// The engine binary is committed, as SherpaOnnx's is, so a clone links exactly what was reviewed
/// without first spending four minutes compiling an inference engine. A binary in a repository
/// says nothing about where it came from, so what is committed beside it has to: `REVISION` says
/// which sources, `SHA256SUMS` says which bytes, `BUILD-INFO` says what produced them, and the
/// Engine Reproducibility workflow rebuilds from the pin and requires the same bytes back.
///
/// This file asserts the shape of those three, their agreement with each other and with the
/// binary, and that the workflow tying the bytes to the sources still exists — that last one
/// because deleting it would leave an unexplained blob behind and nothing would notice.
final class LlamaRuntimePackageTests: XCTestCase {

    // MARK: - Repo anchor
    //
    // Same anchor as the telemetry and privacy-logging guards: `#filePath` is baked in at compile
    // time, and the simulator shares the host filesystem.

    private static var repoRoot: URL {
        URL(fileURLWithPath: #filePath)   // <repo>/OpenGlassesTests/<thisfile>.swift
            .deletingLastPathComponent()  // <repo>/OpenGlassesTests
            .deletingLastPathComponent()  // <repo>
    }

    private static var packageRoot: URL { repoRoot.appendingPathComponent("Vendor/LlamaCpp") }

    private func packageText(_ name: String) throws -> String {
        try String(contentsOf: Self.packageRoot.appendingPathComponent(name), encoding: .utf8)
    }

    /// `key=value` lines, `#` comments ignored — the format the two shell scripts parse.
    private func keyedValues(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let separator = line.firstIndex(of: "=") else { continue }
            let key = String(line[line.startIndex..<separator])
            let value = String(line[line.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            if values[key] == nil { values[key] = value }   // first wins, as `head -n 1` does
        }
        return values
    }

    private func revision() throws -> [String: String] { keyedValues(try packageText("REVISION")) }

    // MARK: - The pin

    func testRevisionPinsAnExactCommitOnTheExpectedRepository() throws {
        let pin = try revision()

        let repository = try XCTUnwrap(pin["repository"], "REVISION must declare repository=")
        XCTAssertEqual(repository, "https://github.com/ggml-org/llama.cpp.git",
                       "the engine is expected to come from upstream llama.cpp, not a fork")
        XCTAssertTrue(repository.hasPrefix("https://"), "the engine source must be fetched over HTTPS")

        let tag = try XCTUnwrap(pin["tag"], "REVISION must declare tag=")
        XCTAssertFalse(tag.isEmpty)

        let commit = try XCTUnwrap(pin["commit"], "REVISION must declare commit=")
        XCTAssertEqual(commit.count, 40, "commit= must be a full sha, not an abbreviation: \(commit)")
        XCTAssertTrue(commit.allSatisfy { $0.isHexDigit && !$0.isUppercase },
                      "commit= must be lowercase hex: \(commit)")
    }

    /// The plan's rule is "never build a moving branch". A `branch=` key would be exactly that,
    /// and a tag alone would be one too — tags can be repointed.
    func testRevisionDoesNotPinAMovingTarget() throws {
        let pin = try revision()
        XCTAssertNil(pin["branch"], "REVISION must not pin a branch — pin the commit")
        XCTAssertNotNil(pin["commit"], "a tag alone is not a pin; tags can be moved")
    }

    // MARK: - The digests

    func testChecksumsAreWellFormedAndCoverBothSlices() throws {
        let lines = try packageText("SHA256SUMS")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        XCTAssertFalse(lines.isEmpty, "SHA256SUMS is empty — nothing is being verified")

        var paths: [String] = []
        for line in lines {
            // `shasum -a 256` format: 64 hex, two spaces, path. `shasum -c` reads exactly this,
            // so a line that does not match is a line that silently verifies nothing.
            let parts = line.components(separatedBy: "  ")
            XCTAssertEqual(parts.count, 2, "malformed SHA256SUMS line: \(line)")
            guard parts.count == 2 else { continue }
            XCTAssertEqual(parts[0].count, 64, "not a sha256 digest: \(parts[0])")
            XCTAssertTrue(parts[0].allSatisfy { $0.isHexDigit && !$0.isUppercase },
                          "digest must be lowercase hex: \(parts[0])")
            XCTAssertTrue(parts[1].hasPrefix("Frameworks/llama.xcframework/"),
                          "SHA256SUMS must only cover the vendored framework, found: \(parts[1])")
            XCTAssertFalse(parts[1].contains(".."), "no traversal in a recorded path: \(parts[1])")
            paths.append(parts[1])
        }

        XCTAssertTrue(paths.contains("Frameworks/llama.xcframework/Info.plist"),
                      "the xcframework manifest itself must be covered")
        let libraries = paths.filter { $0.hasSuffix("/libllama.a") }
        XCTAssertEqual(libraries.count, 2,
                       "expected a device and a simulator slice, found: \(libraries)")
        XCTAssertTrue(libraries.contains { $0.contains("simulator") },
                      "no simulator slice recorded: \(libraries)")
        XCTAssertTrue(libraries.contains { !$0.contains("simulator") },
                      "no device slice recorded: \(libraries)")
    }

    func testBuildInfoAgreesWithThePin() throws {
        let pin = try revision()
        let info = keyedValues(try packageText("BUILD-INFO"))

        XCTAssertEqual(info["revision"], pin["commit"],
                       "BUILD-INFO records digests for a different revision than REVISION pins")
        XCTAssertEqual(info["tag"], pin["tag"])
        XCTAssertNotNil(info["options_digest"], "BUILD-INFO must fingerprint the build options")
        XCTAssertNotNil(info["xcodebuild"], "BUILD-INFO must record the toolchain")

        // The engine's minimum has to be the app's, otherwise the binary is built against a
        // different floor than everything linking it.
        let spec = try String(contentsOf: Self.repoRoot.appendingPathComponent("project.base.yml"),
                              encoding: .utf8)
        let target = try XCTUnwrap(info["ios_deployment_target"])
        XCTAssertTrue(spec.contains("iOS: \"\(target)\""),
                      "the framework targets iOS \(target), which project.base.yml no longer declares")
    }

    // MARK: - The binary, when it is here

    /// What a *local* build recorded for itself, if one has run here. `Vendor/LlamaCpp/.build` is
    /// gitignored, so this is absent in an ordinary clone — where the framework is the committed
    /// one and the committed digests describe it exactly, which is the case the check below is
    /// strict about.
    private func locallyBuiltProvenance() -> [String: String]? {
        let url = Self.packageRoot.appendingPathComponent(".build/BUILD-INFO.built")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return keyedValues(text)
    }

    /// The whole point of recorded digests is that they match something. Verifying every file
    /// keeps the check honest about the artefact rather than about the file listing.
    ///
    /// The bytes an engine build produces depend on the toolchain that produced them, so this
    /// asserts equality only when the framework on disk came from the same inputs the digests
    /// were recorded from. When it did not — a runner's Xcode is never the recorded one — the
    /// honest outcome is a skip that names the difference. It must not be a pass: this test used
    /// to be handed a SHA256SUMS that the build in the same run had just rewritten to match, and
    /// a green check that compares a file to itself is worse than no check at all.
    func testRecordedChecksumsMatchTheBuiltFramework() throws {
        let frameworkPath = Self.packageRoot.appendingPathComponent("Frameworks/llama.xcframework")
        try skipUnlessFrameworkPresent(frameworkPath)

        if let built = locallyBuiltProvenance() {
            let recorded = keyedValues(try packageText("BUILD-INFO"))
            for field in ["revision", "options_digest", "xcodebuild", "cmake"] {
                if let mine = built[field], let theirs = recorded[field], mine != theirs {
                    throw XCTSkip(
                        "the framework here was built with \(field) = \(mine), and SHA256SUMS "
                        + "was recorded from a build with \(field) = \(theirs). Its bytes are "
                        + "expected to differ, so comparing them would assert nothing. Re-run "
                        + "the build with --update-sums on this toolchain to make this check "
                        + "meaningful here.")
                }
            }
        }

        for line in try packageText("SHA256SUMS").split(separator: "\n") {
            let parts = line.components(separatedBy: "  ")
            guard parts.count == 2 else { continue }
            let url = Self.packageRoot.appendingPathComponent(parts[1])
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Self.sha256Hex(data), parts[0],
                           "\(parts[1]) does not match its recorded digest — rebuild or re-fetch")
        }
    }

    /// The engine reports its own revision, stamped in at build time from `REVISION`. This is the
    /// check that catches a framework built from some *other* revision sitting in a working copy
    /// whose `REVISION` file says otherwise.
    func testEngineReportsThePinnedRevision() throws {
        try skipUnlessFrameworkPresent(
            Self.packageRoot.appendingPathComponent("Frameworks/llama.xcframework"))
        let pin = try revision()

        XCTAssertEqual(LlamaRuntimeAvailability.engineRevision, pin["commit"],
                       "the linked engine reports a different revision than REVISION pins")
        XCTAssertEqual(LlamaRuntimeAvailability.engineTag, pin["tag"])
        XCTAssertTrue(LlamaRuntimeAvailability.engineDescription.contains(pin["tag"] ?? "—"))
    }

    // MARK: - The flag

    /// The availability shim reads the app's one flag, which is on by default.
    func testTheShimReadsTheAppsFlag() {
        XCTAssertEqual(LlamaRuntimeAvailability.isEnabled, Config.ggufModelsEnabled,
                       "the shim must read the shipping flag, not a second copy of it")
        XCTAssertTrue(Config.ggufModelsEnabled, "GGUF models ship on")
    }

    // MARK: - The notices

    func testNoticesRecordTheLicenceAndTheRevision() throws {
        let notices = try packageText("NOTICES.md")
        let pin = try revision()

        XCTAssertTrue(notices.contains("MIT"), "llama.cpp's MIT licence must be recorded")
        XCTAssertTrue(notices.contains("The ggml authors"), "attribution must be recorded")
        XCTAssertTrue(notices.contains(try XCTUnwrap(pin["commit"])),
                      "NOTICES.md names a different revision than REVISION pins")
    }

    /// The engine is committed, as SherpaOnnx's is, so a clone builds the app without first
    /// compiling an inference engine. What must stay out of commits is the build tree: the
    /// upstream checkout, the cmake trees, and the digests of whatever build last ran locally —
    /// the last of which would otherwise be mistaken for the committed record.
    func testTheBuildTreeIsIgnoredAndTheEngineIsNot() throws {
        let ignores = try String(contentsOf: Self.repoRoot.appendingPathComponent(".gitignore"),
                                 encoding: .utf8)
        XCTAssertTrue(ignores.contains("Vendor/LlamaCpp/.build/"),
                      ".gitignore must keep the upstream checkout and cmake trees out of commits")
        XCTAssertFalse(ignores.contains("Vendor/LlamaCpp/Frameworks/"),
                       "the engine is committed — an ignore rule here would silently drop it from a clone")
        XCTAssertFalse(ignores.contains("Vendor/LlamaCpp/REVISION"),
                       "the pin is the tracked half of this arrangement")
    }

    /// Committing a binary is only defensible while something still checks it came from the
    /// pinned sources. That something is a workflow, so its absence is a real regression.
    func testAWorkflowRebuildsTheEngineFromItsPinnedSources() throws {
        let workflow = try String(
            contentsOf: Self.repoRoot.appendingPathComponent(".github/workflows/engine-reproducibility.yml"),
            encoding: .utf8)
        XCTAssertTrue(workflow.contains("build-llamacpp-framework.sh --clean --strict"),
                      "the rebuild must be from scratch and refuse any difference")
        XCTAssertTrue(workflow.contains("schedule:"),
                      "a rebuild that only runs when someone remembers is not a guarantee")
        XCTAssertTrue(workflow.contains("Vendor/LlamaCpp/REVISION"),
                      "changing the pin must trigger the rebuild that proves the new bytes")
        XCTAssertTrue(workflow.contains("Vendor/LlamaCpp/vision/"),
                      "changing what is compiled of the picture library must trigger it too")
    }

    // MARK: - The picture library (Plan PG P3)

    func testTheRecordedFrameworkHasThePictureLibraryInBothSlices() throws {
        let paths = try packageText("SHA256SUMS").split(separator: "\n")
            .compactMap { $0.components(separatedBy: "  ").last }
        XCTAssertEqual(paths.filter { $0.hasSuffix("/Headers/llama-vision/mtmd.h") }.count, 2,
                       "the header ships in the device slice and the simulator slice")
    }

    /// Only what a photo needs is compiled: no audio, no video, and none of the file decoders that
    /// come with upstream's helper.
    func testOnlyThePicturePartOfTheLibraryIsCompiled() throws {
        let list = try packageText("vision/CMakeLists.txt").split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.joined(separator: "\n")
        XCTAssertTrue(list.contains("mtmd.cpp"))
        for leftOut in ["mtmd-audio", "mtmd-helper", "mtmd-tts", "miniaudio", "stb_image", "wuffs", "sheredom"] {
            XCTAssertFalse(list.contains(leftOut), "\(leftOut) is not needed for a photo")
        }
        XCTAssertTrue(try packageText("NOTICES.md").contains("### The picture library"))
    }

    // MARK: - Helpers

    private func skipUnlessFrameworkPresent(_ url: URL,
                                            file: StaticString = #filePath,
                                            line: UInt = #line) throws {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip(
                "Vendor/LlamaCpp/Frameworks/llama.xcframework is not present. It is committed, so "
                + "this means a partial checkout rather than a missing build step. The pin and "
                + "digest checks in this file still ran.", file: file, line: line)
        }
    }

    private static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
