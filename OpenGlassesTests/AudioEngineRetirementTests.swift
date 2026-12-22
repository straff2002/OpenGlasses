import AVFoundation
import XCTest
@testable import OpenGlasses

/// A dropped audio engine outlives the work AVFAudio still has queued for it (build 858 crashed
/// releasing one that had already been freed).
@MainActor
final class AudioEngineRetirementTests: XCTestCase {

    /// Reports the thread it is released on.
    private final class Probe {
        let onRelease: (Bool) -> Void
        init(onRelease: @escaping (Bool) -> Void) { self.onRelease = onRelease }
        deinit { onRelease(Thread.isMainThread) }
    }

    func testAKeptObjectOutlivesItsOwnerThenGoes() {
        let released = expectation(description: "released")
        weak var kept: Probe?
        autoreleasepool {
            let probe = Probe { _ in released.fulfill() }
            kept = probe
            AudioEngineRetirement.keepAlive(probe, for: 0.2)
        }
        XCTAssertNotNil(kept, "the owner's reference has gone, the hold has not")
        wait(for: [released], timeout: 5)
        XCTAssertNil(kept)
    }

    func testAnObjectKeptFromAnotherThreadIsReleasedOnTheMainThread() {
        let released = expectation(description: "released")
        DispatchQueue.global().async {
            let probe = Probe { onMain in
                XCTAssertTrue(onMain)
                released.fulfill()
            }
            AudioEngineRetirement.keepAlive(probe, for: 0.2)
        }
        wait(for: [released], timeout: 5)
    }

    func testARetiredEngineIsStillAliveWhenItsOwnerLetsGo() {
        weak var engine: AVAudioEngine?
        autoreleasepool {
            let owned = AVAudioEngine()
            engine = owned
            AudioEngineRetirement.retire(owned)
        }
        XCTAssertNotNil(engine)
    }
}

/// No engine is dropped raw: every property that stores one retires the engine it replaces, and
/// every file that makes one retires it.
final class AudioEngineRetirementGuardTests: XCTestCase {

    func testEveryStoredEngineRetiresTheOneItReplaces() throws {
        let stored = try NSRegularExpression(
            pattern: #"^    (?:[a-z()]+ )*var \w+(?:: AVAudioEngine\??| = AVAudioEngine\(\)).*$"#,
            options: .anchorsMatchLines)
        var guarded = 0
        var offenders: [String] = []
        for file in SourceTree.appSources() where file.mentions("AVAudioEngine") {
            let name = file.url.lastPathComponent
            let lines = file.text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated()
            where stored.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                let next = index + 1 < lines.count ? lines[index + 1] : ""
                if line.hasSuffix("{"), next.contains("didSet"), next.contains("AudioEngineRetirement.retire(oldValue)") {
                    guarded += 1
                } else {
                    offenders.append("\(name):\(index + 1)")
                }
            }
            let code = lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            if code.contains("AVAudioEngine()"), !code.contains("AudioEngineRetirement.retire(") {
                offenders.append(name)
            }
        }
        // The scan must see the engines it guards, or a moved folder would pass it silently.
        XCTAssertGreaterThanOrEqual(guarded, 5)
        XCTAssertEqual(offenders, [], "retire a replaced engine with AudioEngineRetirement.retire(_:)")
    }
}
