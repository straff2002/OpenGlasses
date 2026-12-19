import XCTest
@testable import OpenGlasses

/// Plan NZ § Folder or zip — an export read from the folder its zip unpacked to: the same reading
/// as the zip for every layout, which folder is read, and that nothing else in it is opened.
/// Every folder is made from the invented fixtures (`AssistantImportFixtures`) in a temporary
/// folder that is removed after each test.
final class ExportFolderSourceTests: XCTestCase {

    private typealias Fixtures = AssistantImportFixtures
    private typealias Reason = ExportArchiveReader.FailureReason

    private var root = FileManager.default.temporaryDirectory

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("nz-folder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // A test may have taken the permissions off something; put them back so it can be removed.
        for case let item as URL in FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) ?? .init() {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: item.path)
        }
        try FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// `zip` unpacked into `folder`, one file per entry, as Files and Safari unpack it.
    private func unpack(_ zip: Data, into folder: URL) throws {
        let archive = try XCTUnwrap(ZipArchiveReader(data: zip))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for entry in archive.entryMetadata {
            try XCTUnwrap(archive.entryData(named: entry.name)).write(to: folder.appendingPathComponent(entry.name))
        }
    }

    private func folder(_ path: String) throws -> URL {
        let url = root.appendingPathComponent(path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func memoryFailure(_ url: URL, limits: ExportArchiveReader.Limits = .standard) -> Reason? {
        if case .failure(let reason) = ExportArchiveReader.read(fileAt: url, limits: limits) { return reason }
        return nil
    }

    private func conversationsFailure(_ url: URL, archive: ExportArchiveReader.Limits = .standard) -> Reason? {
        var limits = ExportConversationReader.Limits.standard
        limits.archive = archive
        if case .failure(let reason) = ExportConversationReader.read(fileAt: url, limits: limits) { return reason }
        return nil
    }

    /// A source that keeps the names of the files it was asked to open.
    private final class RecordingSource: ExportEntrySource {
        let source: ExportFolderSource
        private(set) var opened: [String] = []

        init(_ source: ExportFolderSource) { self.source = source }

        var exportEntries: [ExportEntry] { source.exportEntries }

        func contents(of entry: ExportEntry, limit: Int) -> Result<Data, ExportArchiveReader.FailureReason> {
            opened.append(entry.name)
            return source.contents(of: entry, limit: limit)
        }
    }

    // MARK: - A folder reads as its zip

    func testAFolderReadsAsItsZipForEveryLayout() throws {
        let layouts: [(name: String, zip: Data)] = [
            ("ChatGPT, one file", try Fixtures.chatGPTSingle()),
            ("ChatGPT, one file, hostile", try Fixtures.chatGPTSingle(hostile: true)),
            ("ChatGPT, numbered files", try Fixtures.chatGPTNumbered()),
            ("ChatGPT, the survey", try Fixtures.chatGPTSurvey()),
            ("ChatGPT, a tour", try Fixtures.chatGPTTour()),
            ("Claude, one zip", try Fixtures.claudeSingle()),
            ("Claude, one zip, hostile", try Fixtures.claudeSingle(hostile: true)),
            ("Claude, the survey", try Fixtures.claudeSurveySingle()),
            ("Claude, the memories alone", try Fixtures.claudeMemoriesZip()),
            ("Claude, the conversations alone", try Fixtures.claudeConversationsZip()),
            ("Claude, a zip per category", try Fixtures.claudeAllCategories()),
            ("Claude, a zip per category, the survey", try Fixtures.claudeSurveyAllCategories()),
            ("a manifest alone", Fixtures.zip([("manifest.json", Fixtures.bytes("{}"))])),
            ("not an export", Fixtures.zip([("notes.txt", Fixtures.bytes("Runs a shop."))])),
        ]
        for (index, layout) in layouts.enumerated() {
            let unpacked = root.appendingPathComponent("layout-\(index)", isDirectory: true)
            try unpack(layout.zip, into: unpacked)
            XCTAssertEqual(ExportArchiveReader.read(fileAt: unpacked), ExportArchiveReader.read(data: layout.zip),
                           "\(layout.name): memory")
            XCTAssertEqual(ExportConversationReader.read(fileAt: unpacked), ExportConversationReader.read(data: layout.zip),
                           "\(layout.name): conversations")
        }
        // Equal failures would pass too, so the ones that matter are readings.
        let numbered = try ExportArchiveReader.read(fileAt: root.appendingPathComponent("layout-2")).get()
        XCTAssertEqual(numbered.layout, .chatGPTNumberedFiles)
        XCTAssertEqual(numbered.conversationCount, 4)
        let categories = try ExportArchiveReader.read(fileAt: root.appendingPathComponent("layout-10")).get()
        XCTAssertEqual(categories.candidates.map(\.text), Fixtures.claudeCandidates)
        XCTAssertEqual(try ExportConversationReader.read(fileAt: root.appendingPathComponent("layout-10")).get()
            .conversations.count, 3)
    }

    func testAFolderOpensTheSurvey() throws {
        try unpack(try Fixtures.chatGPTSurvey(), into: root)
        let prepared = try PreparedExportSurvey.read(fileAt: root, now: Fixtures.surveyNow,
                                                     calendar: Fixtures.surveyCalendar).get()
        XCTAssertEqual(prepared.conversations.count, 9)
        XCTAssertEqual(prepared.survey.suggestions.count, 4)
        XCTAssertNil(prepared.memoryNote)
    }

    // MARK: - Which folder

    func testOneFolderInsideTheChosenOne() throws {
        try unpack(try Fixtures.claudeSingle(), into: root.appendingPathComponent("export"))
        _ = try folder("Pictures")
        try Fixtures.bytes("Runs a shop.").write(to: root.appendingPathComponent("notes.txt"))
        let reading = try ExportArchiveReader.read(fileAt: root).get()
        XCTAssertEqual(reading.candidates.map(\.text), Fixtures.claudeCandidates)
        XCTAssertEqual(reading.conversationCount, 3)
    }

    func testTwoExportsAreNeverMixedOrGuessedAt() throws {
        try unpack(try Fixtures.claudeSingle(), into: root.appendingPathComponent("first"))
        try unpack(try Fixtures.chatGPTSingle(), into: root.appendingPathComponent("second"))
        XCTAssertEqual(memoryFailure(root), .severalExports)
        XCTAssertEqual(conversationsFailure(root), .severalExports)
        guard case .failure(let problem) = PreparedExportSurvey.read(fileAt: root, now: Fixtures.surveyNow,
                                                                     calendar: Fixtures.surveyCalendar) else {
            return XCTFail("two exports are not one")
        }
        XCTAssertEqual(problem, .file(.severalExports))
    }

    func testTheChosenFolderComesBeforeTheOnesInsideIt() throws {
        try unpack(try Fixtures.claudeSingle(), into: root)
        try unpack(try Fixtures.chatGPTSingle(), into: root.appendingPathComponent("second"))
        try unpack(try Fixtures.chatGPTSingle(), into: root.appendingPathComponent("third"))
        XCTAssertEqual(try ExportArchiveReader.read(fileAt: root).get().kind, .claude)
        XCTAssertEqual(try ExportConversationReader.read(fileAt: root).get().kind, .claude)
    }

    func testDeeperThanOneFolderIsNotLookedIn() throws {
        try unpack(try Fixtures.claudeSingle(), into: root.appendingPathComponent("outer/inner"))
        XCTAssertEqual(memoryFailure(root), .unknownLayout)
        XCTAssertEqual(conversationsFailure(root), .unknownLayout)
    }

    func testAnEmptyFolder() {
        XCTAssertEqual(memoryFailure(root), .unknownLayout)
        XCTAssertEqual(conversationsFailure(root), .unknownLayout)
    }

    func testAMissingFolderAndAPlainFile() throws {
        XCTAssertEqual(memoryFailure(root.appendingPathComponent("missing", isDirectory: true)), .unreadableFile)
        let file = root.appendingPathComponent("conversations.json")
        try Fixtures.data("nz-chatgpt-conversations.json").write(to: file)
        XCTAssertEqual(memoryFailure(file), .notAZip, "one file out of an export is not an export")
        XCTAssertEqual(conversationsFailure(file), .notAZip)
    }

    func testAFolderThatCannotBeListed() throws {
        let locked = try folder("locked")
        try unpack(try Fixtures.claudeSingle(), into: locked)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        XCTAssertEqual(memoryFailure(locked), .unreadableFile)
        XCTAssertEqual(memoryFailure(root), .folderFileUnavailable,
                       "the folder that may be the export would not say, so it is not called unrecognised")
    }

    func testTheListingStopsAtItsLimitsAndPicksNothing() throws {
        try unpack(try Fixtures.claudeSingle(), into: root.appendingPathComponent("export"))
        for index in 0..<4 { _ = try folder("folder-\(index)") }
        func opened(_ limits: ExportFolderSource.ListingLimits) -> Reason? {
            if case .failure(let reason) = ExportFolderSource.open(root, limits: limits) { return reason }
            return nil
        }
        XCTAssertNil(opened(.init(items: 9, subfolders: 5)), "five folders, and the four files of the export")
        XCTAssertEqual(opened(.init(items: 8, subfolders: 5)), .unknownLayout)
        XCTAssertEqual(opened(.init(items: 9, subfolders: 4)), .unknownLayout)
    }

    // MARK: - Which files

    func testLinksOutOfTheFolderAreNotFollowed() throws {
        let outside = try folder("outside")
        try unpack(try Fixtures.claudeSingle(), into: outside)
        let chosen = try folder("chosen")
        let manager = FileManager.default

        try manager.createSymbolicLink(at: chosen.appendingPathComponent("linked"), withDestinationURL: outside)
        XCTAssertEqual(memoryFailure(chosen), .unknownLayout, "a link to a folder")

        try manager.createSymbolicLink(at: chosen.appendingPathComponent("memories.json"),
                                       withDestinationURL: outside.appendingPathComponent("memories.json"))
        XCTAssertEqual(memoryFailure(chosen), .unknownLayout, "a link to a file")
        XCTAssertEqual(conversationsFailure(chosen), .unknownLayout)
    }

    /// The file is swapped for a link after it was listed.
    func testAFileThatBecomesALinkIsNotFollowed() throws {
        let outside = try folder("outside").appendingPathComponent("private.json")
        try Fixtures.data("nz-claude-memories.json").write(to: outside)
        let chosen = try folder("chosen")
        try unpack(try Fixtures.claudeMemoriesZip(), into: chosen)
        let source = try ExportFolderSource.open(chosen).get()
        let listed = chosen.appendingPathComponent("memories.json")
        try FileManager.default.removeItem(at: listed)
        try FileManager.default.createSymbolicLink(at: listed, withDestinationURL: outside)
        guard case .failure(let reason) = ExportArchiveReader.read(.success(source)) else {
            return XCTFail("read through a link")
        }
        XCTAssertEqual(reason, .folderFileUnavailable)
    }

    func testHiddenFilesAndTheCopiesFoldersAreSkipped() throws {
        try Fixtures.data("nz-claude-memories.json").write(to: root.appendingPathComponent("._memories.json"))
        try unpack(try Fixtures.claudeSingle(), into: root.appendingPathComponent("__MACOSX"))
        try unpack(try Fixtures.claudeSingle(), into: root.appendingPathComponent(".hidden"))
        XCTAssertEqual(memoryFailure(root), .unknownLayout)
    }

    func testOnlyTheFilesTheReadersNeedAreOpened() throws {
        try unpack(try Fixtures.chatGPTNumbered(), into: root)
        let others = ["file-0001.png", "voice.wav", "chat.html", "user.json", "strange.bin"]
        for name in others {
            let url = root.appendingPathComponent(name)
            try Data([0, 1, 2, 3]).write(to: url)
            // Opening it would fail, and the readings below would not notice; the record would.
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        }
        let recording = RecordingSource(try ExportFolderSource.open(root).get())
        XCTAssertTrue(Set(others).isSubset(of: Set(recording.exportEntries.map(\.name))), "they are listed")
        let memory = try ExportArchiveReader.read(.success(recording)).get()
        XCTAssertEqual(memory.conversationCount, 4)
        let conversations = try ExportConversationReader.read(.success(recording)).get()
        XCTAssertEqual(conversations.conversations.count, 4)
        let needed = ["conversations-000.json", "conversations-001.json"]
        XCTAssertEqual(recording.opened, needed + needed, "once for memory, once for conversations, and nothing else")
    }

    // MARK: - A file that cannot be had

    func testAFileItNeedsThatCannotBeOpened() throws {
        try unpack(try Fixtures.chatGPTNumbered(), into: root)
        try FileManager.default.setAttributes([.posixPermissions: 0o000],
                                              ofItemAtPath: root.appendingPathComponent("conversations-001.json").path)
        XCTAssertEqual(memoryFailure(root), .folderFileUnavailable)
        XCTAssertEqual(conversationsFailure(root), .folderFileUnavailable)
    }

    func testAFileThatGoesAwayAfterItWasListed() throws {
        try unpack(try Fixtures.claudeMemoriesZip(), into: root)
        let source = try ExportFolderSource.open(root).get()
        try FileManager.default.removeItem(at: root.appendingPathComponent("memories.json"))
        guard case .failure(let reason) = ExportArchiveReader.read(.success(source)) else {
            return XCTFail("read a file that is gone")
        }
        XCTAssertEqual(reason, .folderFileUnavailable)
    }

    /// The stand-in iCloud Drive may leave for a file that is not on the phone: the part is said to
    /// be missing, not left out.
    func testAPartThatIsNotDownloadedIsNotLeftOut() throws {
        XCTAssertEqual(ExportFolderSource.notDownloadedName(".conversations-001.json.icloud"), "conversations-001.json")
        XCTAssertNil(ExportFolderSource.notDownloadedName(".DS_Store"))
        XCTAssertNil(ExportFolderSource.notDownloadedName("conversations.json.icloud"))
        XCTAssertNil(ExportFolderSource.notDownloadedName(".icloud"))

        try unpack(try Fixtures.chatGPTNumbered(), into: root)
        try FileManager.default.moveItem(at: root.appendingPathComponent("conversations-001.json"),
                                         to: root.appendingPathComponent(".conversations-001.json.icloud"))
        XCTAssertEqual(memoryFailure(root), .folderFileUnavailable)
        XCTAssertEqual(conversationsFailure(root), .folderFileUnavailable)
    }

    // MARK: - Limits

    func testAFolderKeepsTheLimits() throws {
        let claude = root.appendingPathComponent("claude"), chatGPT = root.appendingPathComponent("chatgpt")
        let categories = root.appendingPathComponent("categories")
        try unpack(try Fixtures.claudeMemoriesZip(), into: claude)
        try unpack(try Fixtures.chatGPTNumbered(), into: chatGPT)
        try unpack(try Fixtures.claudeAllCategories(), into: categories)

        var limits = ExportArchiveReader.Limits.standard
        limits.memoryEntryBytes = 16
        XCTAssertEqual(memoryFailure(claude, limits: limits), .entryTooLarge)

        limits = .standard
        limits.conversationEntryBytes = 16
        XCTAssertEqual(memoryFailure(chatGPT, limits: limits), .entryTooLarge)
        XCTAssertEqual(conversationsFailure(chatGPT, archive: limits), .entryTooLarge)

        limits = .standard
        let first = try Fixtures.data("nz-chatgpt-conversations-000.json").count
        limits.conversationTotalBytes = first + 1
        XCTAssertEqual(memoryFailure(chatGPT, limits: limits), .entryTooLarge, "each fits, both do not")
        XCTAssertEqual(conversationsFailure(chatGPT, archive: limits), .entryTooLarge)

        limits = .standard
        limits.nestedZipBytes = 16
        limits.nestedConversationZipBytes = 16
        XCTAssertEqual(memoryFailure(categories, limits: limits), .entryTooLarge)
        XCTAssertEqual(conversationsFailure(categories, archive: limits), .entryTooLarge)
    }

    /// A file that grew after it was listed is held to the limit by its real size, on its own and
    /// in the total.
    func testTheRealSizeIsHeldToTheLimitsToo() throws {
        try unpack(try Fixtures.chatGPTNumbered(), into: root)
        let first = root.appendingPathComponent("conversations-000.json")
        let whole = try Data(contentsOf: first)
        let second = try Fixtures.data("nz-chatgpt-conversations-001.json").count
        try Fixtures.bytes("[]").write(to: first)
        let source = try ExportFolderSource.open(root).get()
        try whole.write(to: first)

        var entry = ExportArchiveReader.Limits.standard
        entry.conversationEntryBytes = whole.count - 1
        var total = ExportArchiveReader.Limits.standard
        total.conversationTotalBytes = whole.count + second - 1
        for (name, archive) in [("entry", entry), ("total", total)] {
            var limits = ExportConversationReader.Limits.standard
            limits.archive = archive
            XCTAssertEqual(ExportArchiveReader.read(.success(source), limits: archive), .failure(.entryTooLarge), name)
            XCTAssertEqual(ExportConversationReader.read(.success(source), limits: limits), .failure(.entryTooLarge), name)
        }
    }
}
