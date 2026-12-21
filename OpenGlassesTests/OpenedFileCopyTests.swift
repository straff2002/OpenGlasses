import XCTest
@testable import OpenGlasses

/// The system's copy of an opened file goes once it is read; the person's own file never does.
@MainActor
final class OpenedFileCopyTests: XCTestCase {

    private var made: [URL] = []

    override func tearDown() async throws {
        for url in made { try? FileManager.default.removeItem(at: url) }
        made = []
    }

    private func file(in folder: URL, named name: String = "\(UUID().uuidString).avenkintour",
                      _ data: Data = Data("{}".utf8)) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        made.append(url)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    func testBothFoldersTheSystemCopiesIntoAreCleared() throws {
        // Documents/Inbox, and the share sheet's tmp/<bundle id>-Inbox.
        XCTAssertEqual(OpenedFileCopy.inboxes.count, 2)
        for inbox in OpenedFileCopy.inboxes {
            let url = try file(in: inbox)
            OpenedFileCopy.discard(url)
            XCTAssertFalse(exists(url), inbox.lastPathComponent)
        }
    }

    func testTheCopyIsKnownHoweverItsPathIsSpelled() throws {
        let inbox = try XCTUnwrap(OpenedFileCopy.inboxes.last)
        let url = try file(in: inbox)
        let spelled = URL(fileURLWithPath: url.deletingLastPathComponent().path + "/../" + inbox.lastPathComponent
                          + "/" + url.lastPathComponent)
        XCTAssertTrue(OpenedFileCopy.isSystemCopy(spelled))
    }

    func testAnythingElseIsLeftAlone() throws {
        let temporary = FileManager.default.temporaryDirectory
        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let inbox = try XCTUnwrap(OpenedFileCopy.inboxes.first)
        let folder = temporary.appendingPathComponent(UUID().uuidString, isDirectory: true)
        made.append(folder)
        for place in [temporary, documents, folder.appendingPathComponent("Inbox"),
                      folder.appendingPathComponent("somebody-Inbox"), inbox.appendingPathComponent(UUID().uuidString)] {
            let url = try file(in: place)
            OpenedFileCopy.discard(url)
            XCTAssertTrue(exists(url), place.path)
        }
        XCTAssertFalse(OpenedFileCopy.isSystemCopy(try XCTUnwrap(URL(string: "https://example.com/Inbox/a.avenkintour"))))
    }

    /// Each reader lets go of a share sheet's copy, whether or not it could read the file.
    func testEveryReaderLetsGoOfTheCopy() throws {
        let inbox = try XCTUnwrap(OpenedFileCopy.inboxes.last)
        let junk = Data("not one of ours".utf8)
        let readers: [(String, (URL) -> Void)] = [
            ("avenkintour", { TourFileService().open($0) }),
            ("ogjob", { JobFileService().open($0) }),
            ("ogcase", { _ = ExpertHandoverFile.receive($0) }),
            ("ogexpert", { _ = ExpertCardInbox().open($0) }),
            ("xlsx", { VanStockImportService().open($0) }),
        ]
        for (type, read) in readers {
            let copy = try file(in: inbox, named: "\(UUID().uuidString).\(type)", junk)
            read(copy)
            XCTAssertFalse(exists(copy), "\(type) left its copy behind")
            let own = try file(in: FileManager.default.temporaryDirectory, named: "\(UUID().uuidString).\(type)", junk)
            read(own)
            XCTAssertTrue(exists(own), "\(type) deleted the person's own file")
        }
    }

    /// With opening in place on, a file tapped in Files is the original. Only `OpenedFileCopy` may
    /// decide that one is the system's to delete, so no reader grows a rule of its own.
    func testNoOtherCodeDecidesWhatIsACopy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources", isDirectory: true)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var read = 0
        for case let url as URL in files where url.pathExtension == "swift" && url.lastPathComponent != "OpenedFileCopy.swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            read += 1
            XCTAssertFalse(text.contains("\"Inbox\"") || text.contains("-Inbox\""), url.lastPathComponent)
        }
        XCTAssertGreaterThan(read, 100)
    }
}
