import XCTest
@testable import OpenGlasses

/// Plan MB P4: the open screens, spelled on a parked thread's stack for Apple's crash logs.
final class CrashScreenMarkerTests: XCTestCase {

    // MARK: - Which screens

    func testNothingOpenSaysSo() {
        XCTAssertEqual(OpenScreens().markerText, "none")
    }

    func testNewestComesFirstWithoutTheExtension() {
        var screens = OpenScreens()
        screens.record("ChatListView.swift", appeared: true)
        screens.record("MemoryView.swift", appeared: true)
        XCTAssertEqual(screens.markerText, "MemoryView/ChatListView")
    }

    func testClosingASheetLeavesTheScreenUnderIt() {
        var screens = OpenScreens()
        screens.record("ChatListView.swift", appeared: true)
        screens.record("MemoryView.swift", appeared: true)
        screens.record("MemoryView.swift", appeared: false)
        XCTAssertEqual(screens.markerText, "ChatListView")
    }

    /// SwiftUI can send the next screen's `onAppear` before the last one's `onDisappear`.
    func testAScreenThatClosesAfterTheNextOneOpensStillGoes() {
        var screens = OpenScreens()
        screens.record("A.swift", appeared: true)
        screens.record("B.swift", appeared: true)
        screens.record("A.swift", appeared: false)
        XCTAssertEqual(screens.markerText, "B")
    }

    func testTwoCopiesAreSpelledOnceAndOneCanClose() {
        var screens = OpenScreens()
        screens.record("A.swift", appeared: true)
        screens.record("A.swift", appeared: true)
        XCTAssertEqual(screens.markerText, "A")
        screens.record("A.swift", appeared: false)
        XCTAssertEqual(screens.markerText, "A")
        screens.record("A.swift", appeared: false)
        XCTAssertEqual(screens.markerText, "none")
    }

    func testAnUnknownDisappearanceChangesNothing() {
        var screens = OpenScreens()
        screens.record("A.swift", appeared: true)
        screens.record("B.swift", appeared: false)
        XCTAssertEqual(screens.names, ["A.swift"])
    }

    func testOnlyTheNewestFourAreSpelledAndTheListIsBounded() {
        var screens = OpenScreens()
        for index in 0..<40 { screens.record("Screen\(index).swift", appeared: true) }
        XCTAssertEqual(screens.names.count, OpenScreens.capacity)
        XCTAssertEqual(screens.markerText, "Screen39/Screen38/Screen37/Screen36")
    }

    func testAVeryLongNameIsCut() {
        var screens = OpenScreens()
        screens.record(String(repeating: "x", count: 90) + ".swift", appeared: true)
        XCTAssertEqual(screens.markerText.count, OpenScreens.nameLength)
    }

    // MARK: - What a crash log would show

    func testTheStackSpellsTheTextReadingDown() {
        let text = "MemoryView/ChatListView"
        XCTAssertEqual(Self.spelledOnThisThread(text), text)
    }

    func testEveryCharacterAScreenNameCanUseHasItsOwnFunction() {
        let text = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_/"
        XCTAssertEqual(Self.spelledOnThisThread(text), text)
    }

    func testAnythingElseIsAnOtherFrame() {
        XCTAssertEqual(Self.spelledOnThisThread("A+B"), "A?B")
    }

    func testTheThreadFollowsTheScreens() {
        let marker = CrashScreenMarker()
        marker.record("ChatListView.swift", appeared: true)
        XCTAssertTrue(marker.waitUntilSpelled("ChatListView", timeout: 10))
        marker.record("MemoryView.swift", appeared: true)
        XCTAssertTrue(marker.waitUntilSpelled("MemoryView/ChatListView", timeout: 10))
        marker.record("MemoryView.swift", appeared: false)
        marker.record("ChatListView.swift", appeared: false)
        XCTAssertTrue(marker.waitUntilSpelled("none", timeout: 10))
    }

    // MARK: - Guards

    /// Every tracked screen's name is spelled whole: short enough, and only letters that have a
    /// function. A longer name needs a larger `nameLength`.
    func testEveryTrackedScreenNameIsSpelledWhole() throws {
        let allowed = CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")
        var checked = 0
        for file in try Self.swiftFiles(under: "OpenGlasses/Sources") {
            let source = try String(contentsOf: file, encoding: .utf8)
            guard source.contains(".ogFormStyle()") || source.contains(".diagnosticScreen()") else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            checked += 1
            XCTAssertLessThanOrEqual(name.count, OpenScreens.nameLength, name)
            XCTAssertNil(name.rangeOfCharacter(from: allowed.inverted), name)
        }
        XCTAssertGreaterThan(checked, 100, "the scrape found too few screens to mean anything")
    }

    /// The names reach the marker only through `diagnosticScreen`, whose names are source file
    /// names. Anything else could put a person's text in a crash log.
    func testOnlyDiagnosticScreenRecordsAScreen() throws {
        let callers = try Self.swiftFiles(under: "OpenGlasses/Sources").filter {
            try String(contentsOf: $0, encoding: .utf8).contains("CrashScreenMarker.shared")
        }.map(\.lastPathComponent)
        XCTAssertEqual(callers, ["OGDesign.swift"])
    }

    // MARK: - Helpers

    private static func spelledOnThisThread(_ text: String) -> String {
        var symbols: [String] = []
        CrashScreenMarker.spell(text) { symbols = Thread.callStackSymbols }
        return symbols.compactMap(character).joined()
    }

    /// The character a frame stands for: "4   OpenGlasses   0x0000000104 screen_C + 40" is "C".
    private static func character(ofFrame frame: String) -> String? {
        let fields = frame.split(separator: " ", omittingEmptySubsequences: true)
        guard let address = fields.firstIndex(where: { $0.hasPrefix("0x") }), address + 1 < fields.count,
              fields[address + 1].hasPrefix("screen_") else { return nil }
        let name = String(fields[address + 1].dropFirst("screen_".count))
        switch name {
        case "_underscore": return "_"
        case "__then": return "/"
        case "__other": return "?"
        default: return name.count == 1 ? name : nil
        }
    }

    private static func swiftFiles(under folder: String) throws -> [URL] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(folder)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }
}
