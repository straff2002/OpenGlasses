import XCTest
import UIKit
@testable import OpenGlasses

/// Plan NO P2 — emailing, sharing, saving and copying a report: the check before each one, the same
/// bytes everywhere, the one short-lived file, the clipboard, and when a pilot day counts as sent
/// (checks 5, 6, 8 and 9). Mail, the share sheet, the file picker and the clipboard are all made up.
@MainActor
final class ReportScreenSendingTests: XCTestCase {

    private typealias F = ReportFixtures

    private var harness: ReportScreenHarness!

    override func setUp() {
        super.setUp()
        harness = ReportScreenHarness()
    }

    override func tearDown() {
        harness.removeFiles()
        super.tearDown()
    }

    private static let day = ReportFixtures.now
    private static let contacts = ["lead@northbridge.example", "g@skunkworks.kiwi"]

    private enum Action: CaseIterable {
        case email, share, save, copy
    }

    private func tap(_ action: Action, _ model: ReportScreenModel) {
        switch action {
        case .email: model.email()
        case .share: model.share()
        case .save: model.save()
        case .copy: model.copy()
        }
    }

    private func openMail(_ model: ReportScreenModel) -> ReportEmail? {
        guard case .mail(let email)? = model.sheet else { return nil }
        return email
    }

    private func openFile(_ model: ReportScreenModel) -> ReportFileToSend? {
        switch model.sheet {
        case .share(let file)?, .save(let file)?: return file
        case .mail?, nil: return nil
        }
    }

    // MARK: - Each tap checks the phone as it is now

    private struct Change {
        let name: String
        let make: @MainActor (ReportScreenHarness) -> Void
    }

    /// Anything that means the report must be made again. Each is tried before each action.
    private static let changes: [Change] = [
        Change(name: "a new support email") { $0.policy = ReportFixtures.policy(email: "new@northbridge.example") },
        Change(name: "Medical Compliance") { $0.policy = ReportFixtures.policy(medical: true) },
        Change(name: "a company phone") { $0.policy = ReportFixtures.policy(company: true) },
        Change(name: "a new office address") {
            $0.policy = ReportFixtures.policy(office: [ReportFixtures.office])
        },
        Change(name: "deleted AI turns") { $0.keptTurns = [] },
    ]

    /// Nothing is presented, written, copied or recorded. The report is made again, and only then
    /// does the same tap work.
    func testAStaleReportIsMadeAgainInsteadOfSent() async throws {
        var checked = 0
        for action in Action.allCases {
            for change in Self.changes {
                // Copy is only for technical details, which have no turns to delete.
                if action == .copy, change.name == "deleted AI turns" { continue }
                let harness = ReportScreenHarness()
                defer { harness.removeFiles() }
                let label = "\(action), \(change.name)"
                let model = await harness.opened(action == .copy ? .settings : .day(Self.day))
                let before = try XCTUnwrap(model.report, label)

                change.make(harness)
                tap(action, model)
                XCTAssertNil(model.sheet, label)
                XCTAssertTrue(harness.filesOnDisk.isEmpty && harness.copied.isEmpty, label)
                XCTAssertTrue(harness.audits.isEmpty && harness.pilotDays.isEmpty, label)
                XCTAssertNil(model.report, "\(label): the old report has gone")
                // Tapping again while it's being made does nothing either.
                tap(action, model)
                XCTAssertNil(model.sheet, label)

                await harness.settle(model)
                let after = try XCTUnwrap(model.report, label)
                XCTAssertEqual(model.notice?.text, ReportWording.madeAgain, label)
                XCTAssertEqual(harness.said, [ReportWording.madeAgain], label)
                XCTAssertTrue(after.maySend(under: harness.policy, keptTurns: harness.keptTurns), label)
                XCTAssertFalse(before.maySend(under: harness.policy, keptTurns: harness.keptTurns), label)

                let canDoIt = action != .email || !after.addresses.isEmpty
                tap(action, model)
                XCTAssertEqual(model.sheet != nil || !harness.copied.isEmpty, canDoIt, label)
                if let email = openMail(model) { XCTAssertEqual(email.recipients, after.addresses, label) }
                model.close()
                checked += 1
            }
        }
        XCTAssertEqual(checked, 19)
    }

    /// On a company phone, or in Medical Compliance, the rebuilt report never has the developer.
    func testAStaleReportCantKeepTheDeveloper() async throws {
        for changed in [F.policy(company: true), F.policy(company: true, office: [F.office]), F.policy(medical: true)] {
            let model = await harness.opened(.day(Self.day))
            XCTAssertEqual(model.report?.addresses, [F.developer], "it was planted")
            harness.policy = changed
            model.email()
            await harness.settle(model)
            let addresses = try XCTUnwrap(model.report).addresses
            XCTAssertFalse(addresses.contains(where: DeveloperContact.isDeveloper))
            model.email()
            XCTAssertEqual(openMail(model)?.recipients ?? [], addresses)
            model.close()
            harness.policy = F.policy()
        }
    }

    func testNothingCanBeSentBeforeItsMadeOrAfterItCloses() async throws {
        let gate = ReportGate()
        harness.duringMake = { await gate.wait() }
        let model = harness.model(.settings)
        model.start()
        await harness.until { gate.count == 1 }
        for action in Action.allCases { tap(action, model) }
        XCTAssertFalse(model.canEmail || model.canSave || model.canCopy)
        let building = try XCTUnwrap(model.building)
        gate.open()
        await building.value
        XCTAssertNotNil(model.report)
        model.close()
        for action in Action.allCases { tap(action, model) }
        XCTAssertNil(model.sheet)
        XCTAssertTrue(harness.filesOnDisk.isEmpty && harness.copied.isEmpty && harness.audits.isEmpty)
    }

    // MARK: - The same bytes

    func testEveryWayOutHasTheSameBytes() async throws {
        for entry in [ReportEntryPoint.settings, .day(Self.day), .pastJob(sessionId: "job-1")] {
            let model = await harness.opened(entry)
            let report = try XCTUnwrap(model.report)
            XCTAssertEqual(Data(report.rows.joined(separator: "\n").utf8), report.data, "the preview")

            model.email()
            let email = try XCTUnwrap(openMail(model))
            XCTAssertEqual(email.attachment, report.data)
            XCTAssertEqual(email.subject, report.title)
            XCTAssertEqual(email.fileName, report.fileName)
            XCTAssertEqual(email.recipients, report.addresses)
            XCTAssertFalse(email.message.contains(F.Planted.spoken))
            model.mailEnded(email.id, .cancelled)

            for action in [Action.share, .save] {
                tap(action, model)
                let file = try XCTUnwrap(openFile(model))
                XCTAssertEqual(try Data(contentsOf: file.url), report.data, "\(action)")
                XCTAssertEqual(file.url.lastPathComponent, report.fileName, "\(action)")
                XCTAssertEqual(harness.filesOnDisk.count, 1, "\(action): one file")
                model.fileEnded(file.id, .cancelled)
            }

            model.copy()
            if report.contents.isTechnical {
                XCTAssertEqual(harness.copied.last.map { Data($0.text.utf8) }, report.data)
            }
        }
        XCTAssertEqual(harness.copied.count, 1, "only technical details were copied")
    }

    // MARK: - Mail

    func testEachMailResultSaysWhatHappened() async throws {
        let results: [(DiagnosticsEmailOutcome, String)] = [
            (.sent, "Mail accepted the report. Thank you."),
            (.saved, "Saved to your Mail drafts. It hasn't been sent yet."),
            (.cancelled, "Not sent."),
            (.failed, "Mail couldn't send the report. Share or save it instead."),
        ]
        for (outcome, words) in results {
            let harness = ReportScreenHarness()
            let model = await harness.opened(.day(Self.day))
            model.email()
            let email = try XCTUnwrap(openMail(model))
            XCTAssertTrue(harness.filesOnDisk.isEmpty, "email writes no file")
            model.mailEnded(email.id, outcome)
            XCTAssertNil(model.sheet)
            XCTAssertEqual(model.status?.text, words)
            XCTAssertEqual(harness.said, [words])
            // Once is enough: the sheet going away afterwards adds nothing.
            model.sheetDismissed()
            model.mailEnded(email.id, .sent)
            XCTAssertEqual(model.status?.text, words)
            XCTAssertEqual(harness.said, [words])
        }
    }

    func testMailsOwnResultsAreReadAsWhatHappened() {
        // MFMailComposeResult: cancelled 0, saved 1, sent 2, failed 3.
        XCTAssertEqual(DiagnosticsEmailOutcome.mail(result: 0, error: nil), .cancelled)
        XCTAssertEqual(DiagnosticsEmailOutcome.mail(result: 1, error: nil), .saved)
        XCTAssertEqual(DiagnosticsEmailOutcome.mail(result: 2, error: nil), .sent)
        XCTAssertEqual(DiagnosticsEmailOutcome.mail(result: 3, error: nil), .failed)
        XCTAssertEqual(DiagnosticsEmailOutcome.mail(result: 2, error: URLError(.timedOut)), .failed,
                       "an error is a failure whatever the result code says")
    }

    /// What the share sheet is given: the file, with the report's title as the subject. Only a
    /// destination someone picked counts as taking it.
    func testTheShareSheetGetsTheFileAndTheTitle() async throws {
        let model = await harness.opened(.day(Self.day))
        model.share()
        let file = try XCTUnwrap(openFile(model))
        var taken = 0
        let item = ReportShareItem(file: file, onTaken: { taken += 1 })
        let controller = UIActivityViewController(activityItems: [], applicationActivities: nil)
        XCTAssertEqual(item.activityViewControllerPlaceholderItem(controller) as? URL, file.url)
        XCTAssertEqual(item.activityViewController(controller, subjectForActivityType: .mail), model.report?.title)
        XCTAssertEqual(item.activityViewController(controller, itemForActivityType: nil) as? URL, file.url)
        XCTAssertEqual(taken, 0, "a preview takes nothing")
        XCTAssertEqual(item.activityViewController(controller, itemForActivityType: .mail) as? URL, file.url)
        XCTAssertEqual(taken, 1)
        model.fileEnded(file.id, .cancelled)
    }

    /// A swipe can close Mail without its saying so. Nothing can be sent after that.
    func testMailClosedBySwipingWasCancelled() async throws {
        let model = await harness.opened(.day(Self.day))
        model.email()
        XCTAssertNotNil(openMail(model))
        model.sheet = nil
        model.sheetDismissed()
        XCTAssertEqual(model.status?.text, "Not sent.")
        XCTAssertEqual(harness.audits.map { $0.result }, [.started, .cancelled])
    }

    func testWithNoMailAccountTheShareSheetOpensWithThisReportsAddress() async throws {
        harness.policy = F.policy(company: true, email: F.support)
        harness.canSendMail = false
        let model = await harness.opened(.settings)
        model.chooseRecipient(.developer(F.developer))
        await harness.settle(model)
        model.email()
        guard case .share(let file)? = model.sheet else { return XCTFail("the share sheet didn't open") }
        let words = "This phone has no Mail account, so the share sheet opened. Send the file to \(F.developer)."
        XCTAssertEqual(model.status?.text, words, "this report's address, not the support email")
        model.fileEnded(file.id, .completed)
        XCTAssertEqual(model.status?.text, words, "it's still needed after the sheet closes")
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
    }

    func testAReportWithNoAddressCantBeEmailed() async {
        harness.policy = F.policy(company: true)
        let model = await harness.opened(.day(Self.day))
        XCTAssertEqual(model.selection?.withoutAddress, .companyPhone)
        XCTAssertFalse(model.canEmail)
        model.email()
        XCTAssertNil(model.sheet)
        model.share()
        XCTAssertNotNil(openFile(model), "it can still be shared")
        model.close()
    }

    // MARK: - The short-lived file

    func testAFileIsOnlyWrittenByATapAndRemovedHoweverItEnds() async throws {
        for action in [Action.share, .save] {
            for outcome in [StagedExportCoordinator.ShareOutcome.completed, .cancelled, .failed] {
                let harness = ReportScreenHarness()
                defer { harness.removeFiles() }
                let model = await harness.opened(.day(Self.day))
                XCTAssertTrue(harness.filesOnDisk.isEmpty, "nothing is written before the tap")
                tap(action, model)
                let file = try XCTUnwrap(openFile(model))
                XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path))
                model.fileWasTaken(file.id)
                model.fileEnded(file.id, outcome)
                XCTAssertTrue(harness.filesOnDisk.isEmpty, "\(action), \(outcome)")
                XCTAssertEqual(harness.files.activeLeaseCount, 0, "\(action), \(outcome)")
                XCTAssertNil(model.sheet)
                let saved = action == .save && outcome == .completed
                XCTAssertEqual(model.status?.text, saved ? "Saved to Files." : nil, "\(action), \(outcome)")
                // Told twice, it's only done once.
                model.fileEnded(file.id, .completed)
                XCTAssertEqual(harness.audits.count, 2)
            }
        }
    }

    /// Swiped away before iOS asked for the file, so nothing can be copying it.
    func testAShareSheetClosedBeforeTheFileWasTakenRemovesIt() async throws {
        let model = await harness.opened(.day(Self.day))
        model.share()
        XCTAssertEqual(harness.filesOnDisk.count, 1)
        model.sheet = nil
        model.sheetDismissed()
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
        XCTAssertEqual(harness.audits.map { $0.result }, [.started, .cancelled])
    }

    /// Once iOS has the file, only iOS ends it. Neither closing the sheet or the screen, nor going
    /// to the background, can remove a file that's still being copied.
    func testAFileBeingCopiedIsKeptUntilItsDone() async throws {
        for action in [Action.share, .save] {
            let harness = ReportScreenHarness()
            defer { harness.removeFiles() }
            let model = await harness.opened(.day(Self.day))
            tap(action, model)
            let file = try XCTUnwrap(openFile(model))
            if action == .share { model.fileWasTaken(file.id) }

            harness.files.handleBackground()
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path), "\(action), in the background")
            model.sheet = nil
            model.sheetDismissed()
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path), "\(action), sheet closed")
            model.close()
            harness.files.handleBackground()
            harness.files.scavenge()
            XCTAssertTrue(FileManager.default.fileExists(atPath: file.url.path), "\(action), screen closed")

            model.fileEnded(file.id, .completed)
            XCTAssertTrue(harness.filesOnDisk.isEmpty, "\(action), done")
            XCTAssertEqual(harness.audits.map { $0.result }, [.started, .succeeded])
        }
    }

    /// The screen closes with the share sheet still up and nothing picked.
    func testClosingTheScreenRemovesAFileNobodyTook() async {
        let model = await harness.opened(.day(Self.day))
        model.share()
        model.close()
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.report)
        XCTAssertNil(model.status, "nothing is said on a closed screen")
    }

    /// Two at once: an earlier share still copying, and a new one. Each has its own file.
    func testANewShareLeavesAnEarlierOnesFileAlone() async throws {
        let model = await harness.opened(.day(Self.day))
        model.share()
        let first = try XCTUnwrap(openFile(model))
        model.fileWasTaken(first.id)
        model.sheet = nil
        model.sheetDismissed()
        model.save()
        let second = try XCTUnwrap(openFile(model))
        XCTAssertNotEqual(first.url, second.url)
        model.fileEnded(first.id, .completed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.url.path))
        XCTAssertNotNil(model.sheet, "the save is still open")
        model.fileEnded(second.id, .cancelled)
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
    }

    /// Leaving an organisation can't wait, so it removes every file, even one being shared.
    func testLeavingAnOrganisationRemovesEveryFile() async throws {
        let model = await harness.opened(.day(Self.day))
        model.share()
        let file = try XCTUnwrap(openFile(model))
        model.fileWasTaken(file.id)
        model.close()
        XCTAssertEqual(harness.files.revokeAll(), 1)
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
        model.fileEnded(file.id, .completed)
        XCTAssertEqual(harness.files.activeLeaseCount, 0)

        let manager = try F.source("Services/OrgProfile/OrgProfileManager.swift")
        let start = try XCTUnwrap(manager.range(of: "seams.beginDeparture = {"))
        XCTAssertTrue(manager[start.upperBound...].prefix(700).contains("AppStateProvider.shared?.closeReports()"))
        let gathering = try F.source("App/ReportGathering.swift")
        let close = try XCTUnwrap(gathering.range(of: "func closeReports() {"))
        let body = gathering[close.upperBound...].prefix(300)
        for part in ["reportRequest = nil", ".reportsMustClose", "StagedExportCoordinator.report.revokeAll()"] {
            XCTAssertTrue(body.contains(part), part)
        }
        XCTAssertTrue(try F.source("App/OpenGlassesApp.swift").contains(
            "StagedExportCoordinator.fieldSession.revokeAll()\n                StagedExportCoordinator.report.revokeAll()"))
        let screen = try F.source("App/Views/ReportScreen.swift")
        XCTAssertTrue(screen.contains(".publisher(for: .reportsMustClose)"))
        XCTAssertTrue(screen.contains(".onDisappear { model.close() }"))
    }

    func testAFileThatCantBeWrittenSaysSoAndOpensNothing() async throws {
        let model = await harness.opened(.day(Self.day))
        // A file where the folder should be, so the folder can't be made.
        try Data().write(to: harness.root)
        for action in [Action.share, .save] {
            tap(action, model)
            XCTAssertNil(model.sheet)
            XCTAssertEqual(model.status?.text, "The file could not be written on this phone. Try again.")
        }
        harness.canSendMail = false
        model.email()
        XCTAssertNil(model.sheet)
        XCTAssertEqual(model.status?.text, "The file could not be written on this phone. Try again.")
        XCTAssertTrue(harness.audits.isEmpty, "nothing was opened, so nothing was recorded")
    }

    /// A crash left one behind: a later launch removes it, after the hour a share may still need.
    func testAFileLeftByACrashGoesAtALaterLaunch() throws {
        var now = Date()
        func coordinator() -> StagedExportCoordinator {
            StagedExportCoordinator(
                channel: .reportExport, rootDirectoryName: "unused",
                store: ProtectedExportFileStore(rootDirectoryName: "unused", root: harness.root),
                clock: { now })
        }
        let lease = try coordinator().makeLease(data: Data("left".utf8), fileExtension: "txt", displayName: "Report",
                                                fallbackName: "report.txt", fileName: "Report 2027-01-15.txt")
        coordinator().scavenge()
        XCTAssertTrue(FileManager.default.fileExists(atPath: lease.fileURL.path))
        now = now.addingTimeInterval(7_200)
        XCTAssertEqual(coordinator().scavenge(), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.fileURL.path))
        XCTAssertTrue(StagedExportCoordinator.allFamilies.contains { $0 === StagedExportCoordinator.report })
        XCTAssertEqual(StagedExportCoordinator.report.root.lastPathComponent, "ReportExports")
    }

    /// What Export Diagnostics left behind in an earlier build all goes at once, however new it is.
    func testEverythingLeftInTheOldFolderGoesAtLaunch() throws {
        func store() -> ProtectedExportFileStore {
            ProtectedExportFileStore(rootDirectoryName: RetiredDiagnosticExports.rootDirectoryName,
                                     root: harness.root)
        }
        for _ in 0..<2 {
            _ = try store().createSession(fileExtension: "txt") { try Data("left".utf8).write(to: $0) }
        }
        XCTAssertEqual(harness.filesOnDisk.count, 2)
        XCTAssertEqual(RetiredDiagnosticExports.removeAll(store: store()), 2)
        XCTAssertTrue(harness.filesOnDisk.isEmpty)
        XCTAssertEqual(RetiredDiagnosticExports.removeAll(store: store()), 0)
        XCTAssertEqual(RetiredDiagnosticExports.rootDirectoryName, "DiagnosticExports")

        // The launch sweeps (a source check).
        let app = try F.source("App/OpenGlassesApp.swift")
        XCTAssertEqual(app.components(separatedBy: "RetiredDiagnosticExports.removeAll()").count, 3)
        XCTAssertTrue(app.contains("StagedExportCoordinator.handleBackgroundAll()"))
        XCTAssertFalse(app.contains("DiagnosticExportCoordinator"))
    }

    /// Only a name that needs no change can be a file's name. Anything else is a UUID, as before.
    func testOnlyAPlainNameIsUsedOnDisk() throws {
        for name in ["Report 2027-01-15.txt", "Report Job 90417 2027-01-15.txt"] {
            XCTAssertEqual(ProtectedExportFileStore.usableFileName(name), name)
        }
        for name in ["", ".complete", "../report.txt", "a/b.txt", "a:b.txt", "..", " report.txt",
                     String(repeating: "a", count: 121)] {
            XCTAssertNil(ProtectedExportFileStore.usableFileName(name), name)
        }
        let lease = try harness.files.makeLease(data: Data(), fileExtension: "txt", displayName: F.Planted.customer,
                                                fallbackName: "report.txt")
        XCTAssertNotNil(UUID(uuidString: lease.fileURL.deletingPathExtension().lastPathComponent))
        let odd = try harness.files.makeLease(data: Data(), fileExtension: "txt", displayName: "Report",
                                              fallbackName: "report.txt", fileName: "../../report.txt")
        XCTAssertNotNil(UUID(uuidString: odd.fileURL.deletingPathExtension().lastPathComponent))
        XCTAssertTrue(ProtectedExportFileStore.isContained(odd.fileURL, within: harness.root))
        harness.files.release(lease)
        harness.files.release(odd)
    }

    /// The named file is protected, and kept out of backup, as the others are.
    func testANamedFileIsStillKeptOutOfBackup() throws {
        let lease = try harness.files.makeLease(data: Data("x".utf8), fileExtension: "txt", displayName: "Report",
                                                fallbackName: "report.txt", fileName: "Report 2027-01-15.txt")
        for url in [lease.fileURL, lease.sessionDirectory] {
            XCTAssertEqual(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        }
        harness.files.release(lease)
    }

    // MARK: - The clipboard

    func testACopyStaysOnThisPhoneForTenMinutes() async throws {
        let model = await harness.opened(.settings)
        let report = try XCTUnwrap(model.report)
        model.copy()
        let item = try XCTUnwrap(harness.copied.first)
        XCTAssertEqual(Data(item.text.utf8), report.data)
        XCTAssertEqual(item.expires, F.now.addingTimeInterval(600))

        XCTAssertEqual(Set(item.options.keys), [.localOnly, .expirationDate])
        XCTAssertEqual(item.options[.localOnly] as? Bool, true)
        XCTAssertEqual(item.options[.expirationDate] as? Date, F.now.addingTimeInterval(600))
        XCTAssertEqual(item.items.count, 1)
        XCTAssertEqual(item.items.first?["public.utf8-plain-text"] as? String, item.text)

        XCTAssertEqual(model.status?.text, "Copied. It can be pasted on this phone for 10 minutes.")
        XCTAssertEqual(harness.said, ["Copied. It can be pasted on this phone for 10 minutes."])
        XCTAssertNil(model.sheet)
        XCTAssertTrue(harness.filesOnDisk.isEmpty && harness.audits.isEmpty)
    }

    func testOnlyTechnicalDetailsCanBeCopied() async {
        for (name, entry, _) in F.fullReports where entry != .settings {
            let model = await harness.opened(entry)
            XCTAssertNotNil(model.report, name)
            XCTAssertFalse(model.canCopy, name)
            model.copy()
        }
        let settings = await harness.opened(.settings)
        XCTAssertTrue(settings.canCopy)
        await settings.chooseContents(.conversation)
        await harness.settle(settings)
        XCTAssertFalse(settings.canCopy)
        settings.copy()
        XCTAssertTrue(harness.copied.isEmpty)
    }

    // MARK: - Pilot reports

    /// Only a sent email or a completed share marks the day sent.
    func testAPilotDayIsSentOnlyWhenMailOrSharingSaysSo() async throws {
        harness.policy = F.policy(contacts: Self.contacts)
        let mail: [(DiagnosticsEmailOutcome, Bool)] = [(.sent, true), (.saved, false), (.cancelled, false), (.failed, false)]
        for (outcome, isSent) in mail {
            let harness = ReportScreenHarness(self.harness.policy)
            let model = await harness.opened(.pilot(day: Self.day))
            model.email()
            XCTAssertTrue(harness.pilotDays.isEmpty)
            let email = try XCTUnwrap(openMail(model))
            XCTAssertEqual(email.recipients, Self.contacts)
            model.mailEnded(email.id, outcome)
            XCTAssertEqual(harness.pilotDays, isSent ? [Self.day] : [], "\(outcome)")
        }
        let share: [(StagedExportCoordinator.ShareOutcome, Bool)] = [(.completed, true), (.cancelled, false), (.failed, false)]
        for canSendMail in [true, false] {
            for (outcome, isSent) in share {
                let harness = ReportScreenHarness(self.harness.policy)
                harness.canSendMail = canSendMail
                let model = await harness.opened(.pilot(day: Self.day))
                if canSendMail { model.share() } else { model.email() }
                let file = try XCTUnwrap(openFile(model))
                XCTAssertTrue(harness.pilotDays.isEmpty)
                model.fileEnded(file.id, outcome)
                XCTAssertEqual(harness.pilotDays, isSent ? [Self.day] : [], "\(outcome)")
                harness.removeFiles()
            }
        }
    }

    /// Closed without saying how it ended, then finished after the screen has gone.
    func testAPilotShareThatFinishesLaterStillCounts() async throws {
        harness.policy = F.policy(contacts: Self.contacts)
        let model = await harness.opened(.pilot(day: Self.day))
        model.share()
        let file = try XCTUnwrap(openFile(model))
        model.fileWasTaken(file.id)
        model.sheet = nil
        model.sheetDismissed()
        model.close()
        XCTAssertTrue(harness.pilotDays.isEmpty)
        model.fileEnded(file.id, .completed)
        model.fileEnded(file.id, .completed)
        XCTAssertEqual(harness.pilotDays, [Self.day], "once")
    }

    func testAPilotReportCantBeSavedOrCopied() async {
        harness.policy = F.policy(contacts: Self.contacts)
        let model = await harness.opened(.pilot(day: Self.day))
        XCTAssertNotNil(model.report)
        XCTAssertFalse(model.canSave || model.canCopy)
        model.save()
        model.copy()
        XCTAssertNil(model.sheet)
        XCTAssertTrue(harness.copied.isEmpty && harness.filesOnDisk.isEmpty && harness.pilotDays.isEmpty)
    }

    /// Any other report's day is never marked, however it's sent.
    func testOnlyAPilotReportMarksADay() async throws {
        for entry in [ReportEntryPoint.day(Self.day), .crash(day: Self.day), .settings] {
            let model = await harness.opened(entry)
            model.email()
            let email = try XCTUnwrap(openMail(model))
            model.mailEnded(email.id, .sent)
            model.share()
            let file = try XCTUnwrap(openFile(model))
            model.fileEnded(file.id, .completed)
        }
        XCTAssertTrue(harness.pilotDays.isEmpty)
    }

    /// The live side (source checks: a test can't run `AppState`). The day is marked only under the
    /// enrolment it was opened with and while pilot reports are on. Crash offers are still made once
    /// per crash, and never over an open report.
    func testTheLivePilotAndCrashChecksAreKept() throws {
        let reporting = try F.source("App/SupportReporting.swift")
        func body(_ start: String) throws -> Substring {
            let from = try XCTUnwrap(reporting.range(of: start), start)
            let to = try XCTUnwrap(reporting.range(of: "\n    }\n", range: from.upperBound..<reporting.endIndex))
            return reporting[from.lowerBound..<to.lowerBound]
        }
        let sent = try body("func pilotReportWasSent(")
        XCTAssertTrue(sent.contains("enrolment == OrgProfileManager.shared.record?.enrolmentId"))
        XCTAssertTrue(sent.contains("PilotReportStore.shared.enabled else { return }"))
        let open = try body("func openPilotReport(")
        XCTAssertTrue(open.contains("guard mayShowPilotReports else { return }"))
        XCTAssertTrue(open.contains("pilotEnrolment: OrgProfileManager.shared.record?.enrolmentId"))
        let may = try body("var mayShowPilotReports: Bool {")
        XCTAssertTrue(may.contains("store.enabled && store.recipients != nil && !OrgProfileManager.shared.contentLocked"))
        XCTAssertTrue(try F.source("App/ReportGathering.swift").contains(
            "pilotSent: { day in self.pilotReportWasSent(day, enrolment: request.pilotEnrolment) }"))

        let crash = try body("func offerCrashReportIfDue() {")
        XCTAssertTrue(crash.contains("supportPrompt == nil, reportRequest == nil"))
        XCTAssertTrue(crash.contains("CrashNoteStore.shared.markOffered(note.id)"))
        XCTAssertTrue(try body("func offerPilotReports() {").contains("reportRequest == nil, supportPrompt == nil"))
    }

    /// The live builder reads the rules last, and locked stores and withheld records are read
    /// exactly as before (source checks).
    func testTheLiveReportIsReadAsBefore() throws {
        let gathering = try F.source("App/ReportGathering.swift")
        let start = try XCTUnwrap(gathering.range(of: "func reportParts("))
        let end = try XCTUnwrap(gathering.range(of: "/// Finished jobs, newest first"))
        let parts = gathering[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(parts.contains("await"), "nothing waits between the rules and the stores")
        XCTAssertFalse(parts.contains("unlock"))
        let technical = try XCTUnwrap(parts.range(of: "else { return .success(parts) }"))
        let stores = try XCTUnwrap(parts.range(of: "JobTranscriptExporter.gather("))
        XCTAssertLessThan(technical.lowerBound, stores.lowerBound, "technical details read no store")
        XCTAssertTrue(parts.contains("sessions: FieldSessionService.shared,"))
        XCTAssertTrue(parts.contains("store: conversationStore,"))
        XCTAssertTrue(gathering.contains("lastConversation: { JobTranscriptExport.lastConversation(in: store.threads)?.id },"))
    }
}
