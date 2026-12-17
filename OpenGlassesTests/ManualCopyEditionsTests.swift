import XCTest
@testable import OpenGlasses

/// Copies of one manual (Plan NY P4 items 3, 4, 6 and 7): the same work, editions and duplicates
/// keyed by document id, a company's pin, the edition on a citation, and the note My Manuals shows
/// once. Pure; synthetic titles and revisions only.
@MainActor
final class ManualCopyEditionsTests: XCTestCase {

    private func copy(_ id: String, title: String = "Invented Boiler X200 Service Manual", kind: String? = "service_manual",
                      edition: String? = nil, printed: PrintedRevision? = nil, hash: String? = nil,
                      pinned: Bool = false) -> ManualCopy {
        ManualCopy(id: id, title: title, kind: kind, edition: edition, printed: printed,
                   contentHash: hash ?? "hash-\(id)", pinned: pinned)
    }

    // MARK: - The same work

    func testTheSameWorkSetsAsideEditionWordsCopyMarkersAndExtensions() {
        XCTAssertEqual(ManualWorkKey.normalisedTitle("Invented Boiler X200 Service Manual (copy).pdf"),
                       ManualWorkKey.normalisedTitle("Invented Boiler X200 Service Manual Rev C"))
        XCTAssertEqual(ManualWorkKey.normalisedTitle("Invented Boiler X200 Service Manual 2021"),
                       ManualWorkKey.normalisedTitle("Service Manual, Invented Boiler X200, 3rd Edition"))
        XCTAssertNotEqual(ManualWorkKey.normalisedTitle("Invented Boiler X200 Service Manual"),
                          ManualWorkKey.normalisedTitle("Invented Boiler X300 Service Manual"))
    }

    func testAGenericTitleIsNotOneWorkByTitleAlone() {
        let a = copy("a", title: "Service Manual"), b = copy("b", title: "Service Manual 2022")
        XCTAssertTrue(ManualWorkKey.isGeneric(ManualWorkKey.normalisedTitle("Service Manual (2)")))
        XCTAssertFalse(ManualWorkKey.sameWork(a, b))
    }

    func testPartNumbersDecideWhenBothPrintedOne() {
        let a = copy("a", title: "Boiler A", printed: PrintedRevision(letter: "B", partNumber: "900123-01"))
        let b = copy("b", title: "Completely Different Name", printed: PrintedRevision(letter: "C", partNumber: "900123-02"))
        XCTAssertTrue(ManualWorkKey.sameWork(a, b), "the same part apart from its revision suffix")
        let c = copy("c", printed: PrintedRevision(letter: "C", partNumber: "999999-01"))
        let d = copy("d", printed: PrintedRevision(letter: "D", partNumber: "900123-01"))
        XCTAssertFalse(ManualWorkKey.sameWork(c, d), "one title, two printed part numbers: two documents")
    }

    func testAnotherKindIsAnotherWork() {
        XCTAssertFalse(ManualWorkKey.sameWork(copy("a", kind: "service_manual"), copy("b", kind: "install_guide")))
    }

    // MARK: - Editions and duplicates by document id

    func testTheSameTextTwiceIsOneCopyAndAPinPicksWhichAnswers() {
        let editions = DocumentEditions(copies: [copy("a", hash: "same"), copy("b", hash: "same")])
        XCTAssertTrue(editions.keyedByDocumentId)
        XCTAssertEqual(editions.duplicates, ["b": "a"])
        XCTAssertTrue(editions.works.isEmpty)
        XCTAssertEqual(editions.searchableKeys(for: .newest, among: ["a", "b", "other"]), ["a", "other"])
        XCTAssertEqual(editions.searchableKeys(for: .compare, among: ["a", "b"]), ["a"], "a duplicate never answers")

        let pinned = DocumentEditions(copies: [copy("a", hash: "same"), copy("b", hash: "same", pinned: true)])
        XCTAssertEqual(pinned.duplicates, ["a": "b"])
    }

    func testTwoCopiesWithOneTitleAreEditionsNewestFirst() {
        let older = copy("old", printed: PrintedRevision(letter: "B"))
        let newer = copy("new", printed: PrintedRevision(letter: "C"))
        let editions = DocumentEditions(copies: [older, newer])
        XCTAssertEqual(editions.works.map { $0.map(\.id) }, [["new", "old"]])
        XCTAssertEqual(editions.labels, ["old": "Rev B", "new": "Rev C"])
        XCTAssertEqual(editions.searchableKeys(for: .newest, among: ["old", "new"]), ["new"])
        XCTAssertEqual(editions.searchableKeys(for: .previous, among: ["old", "new"]), ["old"])
        XCTAssertEqual(editions.searchableKeys(for: .compare, among: ["old", "new"]), ["old", "new"])

        // The technician's words reach past the default.
        func searched(_ turn: String) -> Set<String>? {
            editions.searchableKeys(for: EditionRequest.parse(turn, editions: editions), among: ["old", "new"])
        }
        XCTAssertEqual(searched("what did rev b say about the clearance"), ["old"])
        XCTAssertEqual(searched("what does revision b say"), ["old"])
        XCTAssertEqual(searched("rev b and rev c side by side"), ["old", "new"], "two revisions named: both")
        XCTAssertEqual(EditionRequest.parse("what does rev c say", editions: editions), .newest,
                       "naming the newest asks for nothing the default doesn't give")
        XCTAssertEqual(EditionRequest.parse("the previous edition please", editions: editions), .previous)
        XCTAssertEqual(EditionRequest.parse("what changed", editions: editions), .compare)
    }

    func testAPinnedOlderCopyAnswersForItsWork() {
        let older = copy("old", printed: PrintedRevision(letter: "B"), pinned: true)
        let newer = copy("new", printed: PrintedRevision(letter: "C"))
        let editions = DocumentEditions(copies: [newer, older])
        XCTAssertEqual(editions.works.first?.first?.id, "old")
        XCTAssertEqual(editions.searchableKeys(for: .newest, among: ["old", "new"]), ["old"])
        XCTAssertEqual(editions.searchableKeys(for: .named(["rev c"]), among: ["old", "new"]), ["new"],
                       "the newer copy is still there when asked for by its revision")
    }

    func testTheSameRevisionWithOtherTextIsADuplicate() {
        let editions = DocumentEditions(copies: [copy("a", printed: PrintedRevision(letter: "C")),
                                                 copy("b", printed: PrintedRevision(letter: "C"))])
        XCTAssertEqual(editions.duplicates, ["b": "a"])
        XCTAssertTrue(editions.works.isEmpty)
    }

    func testCopiesThatCannotBeOrderedAreLeftAlone() {
        let editions = DocumentEditions(copies: [copy("a", printed: PrintedRevision(letter: "C")),
                                                 copy("b", printed: PrintedRevision(year: 2021))])
        XCTAssertTrue(editions.works.isEmpty)
        XCTAssertTrue(editions.duplicates.isEmpty)
        XCTAssertNil(editions.searchableKeys(for: .newest, among: ["a", "b"]), "nothing filtered: both answer, as before")

        let unread = DocumentEditions(copies: [copy("a"), copy("b")])
        XCTAssertNil(unread.searchableKeys(for: .newest, among: ["a", "b"]), "no revision at all: both answer")
    }

    func testASupersedesLineOutranksThePrintedLetter() {
        let old = copy("old", title: "Boiler Manual", printed: PrintedRevision(letter: "D", partNumber: "1234-5678-02"))
        let new = copy("new", title: "Boiler Manual", printed: PrintedRevision(letter: "A", partNumber: "1234-5678-03",
                                                                               supersedes: ["1234-5678-02"]))
        let editions = DocumentEditions(copies: [old, new])
        XCTAssertEqual(editions.works.first?.first?.id, "new")
    }

    func testAManifestEditionOutranksWhatIsPrintedAndTheTitleYearIsTheLastResort() {
        let typed = copy("a", edition: "2024", printed: PrintedRevision(year: 2019))
        XCTAssertEqual(typed.revision?.year, 2024)
        XCTAssertEqual(typed.revisionLabel, "2024")
        let titled = copy("b", title: "Invented Code 2021", printed: PrintedRevision())
        XCTAssertEqual(titled.revision?.year, 2021)
    }

    /// Found on a real pair: one copy printed an edition number and a date, the other only a
    /// date in another form. Where the printed revisions cannot be compared, the years in the
    /// titles still order the copies, as they did before printed revisions were read.
    func testTitleYearsOrderCopiesWhosePrintedRevisionsCannotBeCompared() {
        var numbered = PrintedRevision(); numbered.number = 26; numbered.numberWord = "Edition"
        var lettered = PrintedRevision(); lettered.letter = "C"
        XCTAssertNil(PrintedRevision.compare(numbered, lettered))
        let editions = DocumentEditions(copies: [
            ManualCopy(id: "old", title: "Invented Code Book 2021", kind: "standard", printed: lettered),
            ManualCopy(id: "new", title: "Invented Code Book 2024", kind: "standard", printed: numbered),
        ])
        XCTAssertEqual(editions.works.map { $0.map(\.id) }, [["new", "old"]])
        XCTAssertEqual(editions.searchableKeys(for: .newest, among: ["old", "new"]), ["new"])
        // No year in either title and nothing comparable printed: left alone, both answer.
        let untitled = DocumentEditions(copies: [
            ManualCopy(id: "a", title: "Invented Code Book", kind: "standard", printed: lettered),
            ManualCopy(id: "b", title: "Invented Code Book (copy)", kind: "standard", printed: numbered),
        ])
        XCTAssertTrue(untitled.works.isEmpty)
    }

    func testUnrelatedCopiesFilterNothing() {
        let editions = DocumentEditions(copies: [copy("a", title: "Invented Boiler X200 Service Manual"),
                                                 copy("b", title: "Invented Chiller C9 Service Manual")])
        XCTAssertTrue(editions.filtersNothing)
    }

    // MARK: - A citation's edition (item 6)

    func testTheEditionMarkRoundTripsThroughTheSourceLine() {
        let marked = CitationEdition.marked("Invented Boiler Manual", edition: "Rev C, March 2021")
        XCTAssertEqual(marked, "Invented Boiler Manual (edition: Rev C \u{00B7} March 2021)")
        XCTAssertEqual(CitationEdition.marked("Invented Code 2024", edition: "2024"), "Invented Code 2024",
                       "a title that says its edition is not marked twice")
        XCTAssertEqual(CitationEdition.marked("Manual", edition: nil), "Manual")

        let split = CitationEdition.split(marked)
        XCTAssertEqual(split.title, "Invented Boiler Manual")
        XCTAssertEqual(split.edition, "Rev C \u{00B7} March 2021")
        XCTAssertNil(CitationEdition.split("Invented Boiler Manual").edition)
        XCTAssertTrue(CitationEdition.same("Rev C, March 2021", "Rev C \u{00B7} March 2021"))
        XCTAssertFalse(CitationEdition.same("Rev C", "Rev B"))

        let parsed = CitationLineParser.parse("The clearance is 150 mm.\nSource: \(marked), page 12")
        XCTAssertEqual(parsed.count, 1)
        XCTAssertEqual(parsed.first?.title, "Invented Boiler Manual", "the title a citation resolves by is unchanged")
        XCTAssertEqual(parsed.first?.page, 12)
        XCTAssertEqual(parsed.first?.edition, "Rev C \u{00B7} March 2021")
        XCTAssertEqual(parsed.first?.label, "\(marked), page 12")

        var passage = VaultRetriever.Passage(documentId: "d", documentName: "Invented Boiler Manual", chunkIndex: 0,
                                             text: "x", page: 12, section: nil, similarity: 0.5, score: 0.5, matchedTokens: [])
        XCTAssertEqual(passage.citation, "Invented Boiler Manual, page 12")
        passage.sourceEdition = "Rev C"
        XCTAssertEqual(passage.citation, "Invented Boiler Manual (edition: Rev C), page 12")
        XCTAssertEqual(CitationLineParser.parse("Source: " + passage.citation).first?.edition, "Rev C")
    }

    func testPreferredCopyOfTwoWithOneTitle() {
        let editions = DocumentEditions(copies: [copy("old", printed: PrintedRevision(letter: "B")),
                                                 copy("new", printed: PrintedRevision(letter: "C"))])
        XCTAssertEqual(editions.preferredCopy(among: ["old", "new"], edition: "Rev B"), "old")
        XCTAssertEqual(editions.preferredCopy(among: ["old", "new"], edition: nil), "new")
        XCTAssertEqual(editions.preferredCopy(among: ["old", "new"], edition: "Rev Q"), "new")
        XCTAssertEqual(DocumentEditions.none.preferredCopy(among: ["x", "y"], edition: nil), "x")
    }

    // MARK: - Stored shapes (items 2 and 4)

    func testALedgerWrittenBeforeRevisionsWereReadStillLoads() throws {
        let old = #"{"entries":[{"file":"a.pdf","title":"A","documentId":"doc-a","contentHash":"h","chunkCount":3}]}"#
        let ledger = try JSONDecoder().decode(VaultDocumentLedger.self, from: Data(old.utf8))
        XCTAssertNil(ledger.entries.first?.printedRevision)
        XCTAssertEqual(ledger.entriesMissingPrintedRevision.count, 1)
        XCTAssertEqual(VaultDocumentLedger.unlisted(storedIds: ["doc-a", "doc-orphan"], ledger: ledger), ["doc-orphan"])
    }

    /// A manual with no page breaks (no `physicalPageCount`) whose revision was read as one page
    /// is read again from its chunks, once; a paged manual's empty reading stands.
    func testAnEmptyReadingIsReadAgainOnlyForAManualWithNoPageBreaksNotYetReadByChunks() throws {
        let json = #"{"entries":[{"file":"a.md","title":"A","documentId":"a","contentHash":"h","chunkCount":3,"printedRevision":{}},"#
            + #"{"file":"b.pdf","title":"B","documentId":"b","contentHash":"h","chunkCount":3,"physicalPageCount":12,"printedRevision":{}},"#
            + #"{"file":"c.md","title":"C","documentId":"c","contentHash":"h","chunkCount":3,"printedRevision":{},"printedRevisionReadByChunks":true}]}"#
        let ledger = try JSONDecoder().decode(VaultDocumentLedger.self, from: Data(json.utf8))
        XCTAssertEqual(ledger.entriesMissingPrintedRevision.map(\.documentId), ["a"])
    }

    func testPinnedIsReadWhenPresentAndAbsentWhenNil() throws {
        let plain = VaultDocument(file: "a.pdf", title: "A")
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(json.contains("pinned"), json)
        let pinned = try JSONDecoder().decode(VaultDocument.self, from: Data(#"{"file":"a.pdf","title":"A","pinned":true}"#.utf8))
        XCTAssertEqual(pinned.pinned, true)
        let garbled = try JSONDecoder().decode(VaultDocument.self, from: Data(#"{"file":"a.pdf","title":"A","pinned":"yes"}"#.utf8))
        XCTAssertNil(garbled.pinned, "a value this build cannot read is no pin")
    }

    // MARK: - The note My Manuals shows (item 7)

    func testTheWearersOlderCopyIsToldOnceAboutTheNewerOne() {
        let mine = ManualCopyNotice.Own(manualId: "mine", copy: copy("my-doc", printed: PrintedRevision(letter: "B")))
        let company = ManualCopyNotice.Other(copy: copy("co-doc", printed: PrintedRevision(letter: "C")), place: "Company Manuals")
        let notices = ManualCopyNotice.notices(own: [mine], others: [company], said: [])
        XCTAssertEqual(notices.count, 1)
        let notice = notices[0]
        XCTAssertEqual(notice.kind, .older)
        XCTAssertEqual(notice.otherId, "co-doc")
        XCTAssertEqual(notice.otherPlace, "Company Manuals")
        XCTAssertTrue(notice.text.contains("Rev C"), notice.text)
        XCTAssertFalse(notice.text.lowercased().contains("beta"))

        XCTAssertTrue(ManualCopyNotice.notices(own: [mine], others: [company], said: [notice.pairKey]).isEmpty,
                      "said once, not again")
    }

    func testTheSameManualTwiceIsADuplicateAndTheNewestSaysNothing() {
        let mine = ManualCopyNotice.Own(manualId: "mine", copy: copy("my-doc", hash: "same"))
        let company = ManualCopyNotice.Other(copy: copy("co-doc", hash: "same"), place: "Company Manuals")
        let duplicate = ManualCopyNotice.notices(own: [mine], others: [company], said: [])
        XCTAssertEqual(duplicate.map(\.kind), [.duplicate], "the wearer's copy is the one called the duplicate")

        let newest = ManualCopyNotice.Own(manualId: "mine", copy: copy("my-doc", printed: PrintedRevision(letter: "D")))
        let older = ManualCopyNotice.Other(copy: copy("co-doc", printed: PrintedRevision(letter: "C")), place: "Company Manuals")
        XCTAssertTrue(ManualCopyNotice.notices(own: [newest], others: [older], said: []).isEmpty)
    }

    func testTheRecordKeepsPairKeysOnly() throws {
        let suite = "ManualCopyEditionsTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let notice = ManualCopyNotice(manualId: "m", kind: .older, otherId: "o", otherTitle: "Some Title",
                                      otherRevision: "Rev C", otherPlace: "Company")
        ManualCopyNoticeRecord.markSaid(notice, in: defaults)
        ManualCopyNoticeRecord.markSaid(notice, in: defaults)
        XCTAssertEqual(ManualCopyNoticeRecord.said(in: defaults), ["older|m|o"])
        XCTAssertEqual(defaults.stringArray(forKey: ManualCopyNoticeRecord.key), ["older|m|o"], "no title is kept")
    }

    // MARK: - My Manuals (item 5)

    func testMyManualsAnswersFromTheNewestCopyUnlessAskedOtherwise() {
        let manifest = VaultManifest(id: "personal_fixture", name: "My Manuals", version: "1.0.0", files: [],
                                     proceduresDir: nil, documentsDir: "documents", documents: [],
                                     gating: .init(iap: "enterprise"), promptRules: [])
        func manual(_ file: String, documentId: String, letter: String) -> PersonalManualLibrary.Manual {
            let document = VaultDocument(file: file, title: "Invented Boiler X200 Service Manual", kind: "service_manual")
            let entry = VaultDocumentLedger.Entry(file: file, title: document.title, documentId: documentId,
                                                  contentHash: "hash-\(documentId)", chunkCount: 2,
                                                  printedRevision: PrintedRevision(letter: letter))
            return PersonalManualLibrary.Manual(manifest: manifest, document: document, entry: entry)
        }
        let old = manual("old.pdf", documentId: "doc-old", letter: "B")
        let new = manual("new.pdf", documentId: "doc-new", letter: "C")
        let unindexed = PersonalManualLibrary.Manual(manifest: manifest,
                                                     document: VaultDocument(file: "x.pdf", title: "Invented Boiler X200 Service Manual"),
                                                     entry: nil)
        XCTAssertEqual(PersonalManualLibrary.answering([old, new], said: "boiler clearance").map(\.id), [new.id])
        XCTAssertEqual(PersonalManualLibrary.answering([old, new], said: "what does rev b say about clearance").map(\.id), [old.id])
        XCTAssertEqual(Set(PersonalManualLibrary.answering([old, new], said: "what changed").map(\.id)), [old.id, new.id])
        XCTAssertEqual(PersonalManualLibrary.answering([old, new, unindexed], said: nil).map(\.id), [new.id, unindexed.id],
                       "a book not indexed yet is left as it is")
        XCTAssertEqual(PersonalManualLibrary.answering([old], said: nil).map(\.id), [old.id])
    }
}
