import XCTest
@testable import OpenGlasses

/// Plan NO P2 — the report screen's choices: what each way in opens on and can change to, the
/// unlock, late builds, and what happens when something changes while a report is open (checks 6
/// and 9). Everything around the model is made up (`ReportScreenHarness`).
@MainActor
final class ReportScreenModelTests: XCTestCase {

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
    private static let contacts = ["lead@northbridge.example"]

    /// One way in: what it opens on, and everything it can be changed to.
    private struct WayIn {
        let name: String
        let entry: ReportEntryPoint
        var policy = ReportFixtures.policy()
        let opensOn: ReportContents
        /// What each choice on the screen makes, in the screen's order.
        let choices: [ReportContents]
        /// Whether *Include conversations outside jobs* can be changed on its day.
        var otherConversations = false
        /// Whether its technical details have a choice of how far back.
        var hasPeriods = true
    }

    /// §2's table, written out here. It's never worked out by the policy or the model.
    private static let waysIn: [WayIn] = [
        WayIn(name: "Settings", entry: .settings, opensOn: .technical(.lastDay),
              choices: [.technical(.lastDay), .conversation(threadId: "thread-2"),
                        .day(ReportFixtures.calendar.startOfDay(for: day), otherConversations: true),
                        .job(sessionId: "job-1")],
              otherConversations: true),
        WayIn(name: "failed turn", entry: .failedTurn(threadId: "thread-2", day: day),
              opensOn: .conversation(threadId: "thread-2"),
              choices: [.technical(.lastDay), .conversation(threadId: "thread-2"),
                        .day(day, otherConversations: true)],
              otherConversations: true),
        WayIn(name: "failed turn with no conversation", entry: .failedTurn(threadId: nil, day: day),
              opensOn: .day(day, otherConversations: true),
              choices: [.technical(.lastDay), .day(day, otherConversations: true)],
              otherConversations: true),
        WayIn(name: "a reply", entry: .reply(threadId: "thread-2", messageId: "message-2"),
              opensOn: .reply(threadId: "thread-2", messageId: "message-2"),
              choices: [.technical(.lastDay), .reply(threadId: "thread-2", messageId: "message-2"),
                        .conversation(threadId: "thread-2")]),
        WayIn(name: "a day", entry: .day(day), opensOn: .day(day, otherConversations: true),
              choices: [.technical(.lastDay), .day(day, otherConversations: true)],
              otherConversations: true),
        WayIn(name: "a past job", entry: .pastJob(sessionId: "job-1"), opensOn: .job(sessionId: "job-1"),
              choices: [.technical(.lastDay), .job(sessionId: "job-1")]),
        WayIn(name: "a crash, with a full report", entry: .crash(day: day),
              opensOn: .day(day, otherConversations: true),
              choices: [.technical(.dayOfCrash(day)), .day(day, otherConversations: true)],
              hasPeriods: false),
        WayIn(name: "a crash, company phone with no support email", entry: .crash(day: day),
              policy: ReportFixtures.policy(company: true, office: [ReportFixtures.office]),
              opensOn: .technical(.dayOfCrash(day)), choices: [.technical(.dayOfCrash(day))],
              hasPeriods: false),
        WayIn(name: "a pilot day", entry: .pilot(day: day),
              policy: ReportFixtures.policy(contacts: contacts),
              opensOn: .day(day, otherConversations: true), choices: [.day(day, otherConversations: true)],
              otherConversations: true, hasPeriods: false),
    ]

    func testEveryWayInIsInTheTable() {
        XCTAssertEqual(Set(Self.waysIn.map { $0.entry.kind }), Set(ReportEntryPoint.Kind.allCases))
    }

    func testEachWayInOpensOnAndOffersOnlyWhatThePlanSays() async {
        for way in Self.waysIn {
            harness = ReportScreenHarness(way.policy)
            let model = await harness.opened(way.entry)
            XCTAssertEqual(model.selection?.contents, way.opensOn, way.name)
            XCTAssertEqual(model.report?.contents, way.opensOn, way.name)
            XCTAssertEqual(model.kinds, way.choices.map { $0.kind }, way.name)
            XCTAssertEqual(harness.gathered, [way.opensOn], "\(way.name): one report was made")
        }
    }

    func testEachChoiceMakesExactlyThat() async {
        var changes = 0
        for way in Self.waysIn {
            for choice in way.choices {
                harness = ReportScreenHarness(way.policy)
                let model = await harness.opened(way.entry)
                await model.chooseContents(choice.kind)
                await harness.settle(model)
                let label = "\(way.name), \(choice)"
                XCTAssertEqual(model.selection?.contents, choice, label)
                XCTAssertEqual(model.report?.contents, choice, label)
                XCTAssertEqual(model.periods, choice.isTechnical && way.hasPeriods ? [.lastDay, .allKept] : [], label)
                let canChange = choice.kind == .day && way.otherConversations
                XCTAssertEqual(model.otherConversations, canChange ? true : nil, label)
                if choice != way.opensOn { changes += 1 }
            }
        }
        XCTAssertGreaterThan(changes, 8)
    }

    /// A choice that isn't offered changes nothing, however it's asked for.
    func testAChoiceThatIsntOfferedChangesNothing() async {
        var refused = 0
        for way in Self.waysIn {
            harness = ReportScreenHarness(way.policy)
            let model = await harness.opened(way.entry)
            let offered = Set(way.choices.map { $0.kind })
            for kind in ReportContents.Kind.allCases where !offered.contains(kind) {
                await model.chooseContents(kind)
                model.chooseDay(F.now.addingTimeInterval(-86_400))
                model.chooseJob("job-9")
                await harness.settle(model)
                XCTAssertEqual(model.selection?.contents, way.opensOn, "\(way.name), \(kind)")
                refused += 1
            }
            XCTAssertEqual(harness.gathered, [way.opensOn], way.name)
        }
        XCTAssertGreaterThan(refused, 10)
    }

    func testConversationsOutsideJobsCanBeTurnedOffAndOn() async {
        let model = await harness.opened(.day(Self.day))
        XCTAssertTrue(F.text(model.report!).contains(F.Planted.threadTitle), "it was planted")
        model.includeOtherConversations(false)
        XCTAssertNil(model.outcome, "the old report goes at once")
        await harness.settle(model)
        XCTAssertEqual(model.otherConversations, false)
        XCTAssertEqual(model.report?.contents, .day(Self.day, otherConversations: false))
        XCTAssertFalse(F.text(model.report!).contains(F.Planted.threadTitle))
        model.includeOtherConversations(true)
        await harness.settle(model)
        XCTAssertTrue(F.text(model.report!).contains(F.Planted.threadTitle))

        // Not on a crash report, whose day is fixed.
        let crash = await harness.opened(.crash(day: Self.day))
        crash.includeOtherConversations(false)
        await harness.settle(crash)
        XCTAssertEqual(crash.report?.contents, .day(Self.day, otherConversations: true))
    }

    // MARK: - Settings

    /// Settings opens on technical details. Nothing else is read until it's chosen.
    func testSettingsReadsNothingElseUntilItsChosen() async {
        harness.isLocked = true
        let model = await harness.opened(.settings)
        model.choosePeriod(.allKept)
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .technical(.allKept))
        XCTAssertEqual(harness.gathered, [.technical(.lastDay), .technical(.allKept)])
        XCTAssertEqual(harness.choiceReads, 0)
        XCTAssertEqual(harness.unlockCount, 0)
        XCTAssertTrue(model.days.isEmpty && model.jobs.isEmpty)
    }

    func testSettingsOffersOnlyTheListedDaysAndJobs() async {
        let today = F.calendar.startOfDay(for: F.now)
        let yesterday = today.addingTimeInterval(-86_400)
        harness.days = [JobTranscriptExport.Day(day: yesterday, jobCount: 1)]
        let model = await harness.opened(.settings)
        await model.chooseContents(.day)
        XCTAssertEqual(model.days.map { $0.day }, [today, yesterday], "today is always there")
        model.chooseDay(yesterday.addingTimeInterval(-86_400))
        XCTAssertEqual(model.selection?.contents, .day(today, otherConversations: true), "not a listed day")
        model.includeOtherConversations(false)
        model.chooseDay(yesterday)
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .day(yesterday, otherConversations: false))

        await model.chooseContents(.job)
        XCTAssertEqual(model.jobs.map { $0.id }, ["job-1", "job-0"])
        model.chooseJob("job-9")
        XCTAssertEqual(model.selection?.contents, .job(sessionId: "job-1"), "not a listed job")
        model.chooseJob("job-0")
        XCTAssertEqual(model.selection?.contents, .job(sessionId: "job-0"))

        harness.days = [JobTranscriptExport.Day(day: today, jobCount: 2)]
        let again = await harness.opened(.settings)
        await again.chooseContents(.day)
        XCTAssertEqual(again.days.map { $0.jobCount }, [2], "today isn't listed twice")
    }

    func testSettingsSaysWhenTheresNothingToChoose() async {
        harness.lastConversation = nil
        harness.jobs = []
        let model = await harness.opened(.settings)
        await model.chooseContents(.conversation)
        XCTAssertEqual(model.notice?.text, "There's no conversation on this phone yet.")
        await model.chooseContents(.job)
        XCTAssertEqual(model.notice?.text, "There are no saved jobs on this phone.")
        XCTAssertEqual(model.report?.contents, .technical(.lastDay), "and the report is still there")
        XCTAssertEqual(harness.gathered.count, 1)
        XCTAssertEqual(harness.said.count, 2)
    }

    // MARK: - Locked conversations

    func testOnlyAReportWithConversationsAsksForTheUnlock() async {
        for way in Self.waysIn {
            harness = ReportScreenHarness(way.policy)
            harness.isLocked = true
            let model = await harness.opened(way.entry)
            XCTAssertEqual(harness.unlockCount, way.opensOn.isTechnical ? 0 : 1, way.name)
            XCTAssertEqual(model.report?.contents, way.opensOn, way.name)
        }
    }

    func testCancellingTheUnlockKeepsTheEarlierChoiceAndMakesNothing() async {
        harness.isLocked = true
        harness.unlocks = false
        let model = await harness.opened(.settings)
        let before = model.report?.data
        for kind in [ReportContents.Kind.conversation, .day, .job] {
            await model.chooseContents(kind)
            XCTAssertEqual(model.selection?.contents, .technical(.lastDay))
            XCTAssertEqual(model.notice?.text, "Conversations are locked. Unlock them to choose that.")
        }
        XCTAssertEqual(harness.unlockCount, 3)
        XCTAssertEqual(harness.gathered, [.technical(.lastDay)])
        XCTAssertEqual(harness.choiceReads, 0, "nothing was read while they were locked")
        XCTAssertEqual(model.report?.data, before)
        XCTAssertNotNil(before)

        harness.unlocks = true
        await model.chooseContents(.conversation)
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .conversation(threadId: "thread-2"))
        XCTAssertNil(model.notice)
    }

    /// Opened on conversations, there's no earlier choice to go back to. It says so, and offers the
    /// unlock and technical details.
    func testOpeningOnLockedConversationsMakesNothing() async {
        harness.isLocked = true
        harness.unlocks = false
        let model = await harness.opened(.day(Self.day))
        XCTAssertEqual(problem(of: model), .locked)
        XCTAssertTrue(harness.gathered.isEmpty)
        XCTAssertFalse(model.canEmail || model.canSave || model.canCopy)

        await model.chooseContents(.technical)
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .technical(.lastDay))
        XCTAssertEqual(harness.unlockCount, 1, "technical details don't ask")

        let again = await harness.opened(.day(Self.day))
        XCTAssertEqual(problem(of: again), .locked)
        harness.unlocks = true
        again.tryAgain()
        await harness.settle(again)
        XCTAssertEqual(again.report?.contents, .day(Self.day, otherConversations: true))
    }

    /// Technical details are chosen again while the unlock is up, so its answer changes nothing.
    func testAnUnlockThatEndsAfterANewerChoiceChangesNothing() async {
        harness.isLocked = true
        let gate = ReportGate()
        let model = await harness.opened(.settings)
        harness.duringUnlock = { await gate.wait() }
        let older = Task { await model.chooseContents(.conversation) }
        await harness.until { gate.count == 1 }
        model.choosePeriod(.allKept)
        gate.open()
        await older.value
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .technical(.allKept))
        XCTAssertEqual(harness.choiceReads, 0)
    }

    private func problem(of model: ReportScreenModel) -> ReportScreenModel.Problem? {
        guard case .failure(let problem)? = model.outcome else { return nil }
        return problem
    }

    // MARK: - Private conversations

    /// *Report this reply* isn't offered in one, or on the wearer's own words.
    func testAReplyInAPrivateConversationHasNoReport() throws {
        let reply = ConversationMessage(role: "assistant", content: F.Planted.spoken)
        let question = ConversationMessage(role: "user", content: F.Planted.spoken)
        let request = try XCTUnwrap(ReportScreenRequest.reply(threadId: "t", message: reply, isPrivate: false))
        XCTAssertEqual(request.entry, .reply(threadId: "t", messageId: reply.id))
        XCTAssertFalse(try XCTUnwrap(request.reason).contains(F.Planted.spoken))
        XCTAssertNil(ReportScreenRequest.reply(threadId: "t", message: reply, isPrivate: true))
        XCTAssertNil(ReportScreenRequest.reply(threadId: "t", message: question, isPrivate: false))
    }

    // MARK: - The banners

    func testABannerOpensOnItsOwnTurnOrCrash() throws {
        let turn = SupportPrompt(at: Self.day, reason: "the AI service took too long", threadId: "thread-2")
        XCTAssertEqual(ReportScreenRequest.from(turn).entry, .failedTurn(threadId: "thread-2", day: Self.day))
        XCTAssertTrue(try XCTUnwrap(ReportScreenRequest.from(turn).reason).contains("took too long"))
        let alone = SupportPrompt(at: Self.day, reason: "no internet connection")
        XCTAssertEqual(ReportScreenRequest.from(alone).entry, .failedTurn(threadId: nil, day: Self.day))
        let crash = SupportPrompt(at: Self.day, reason: "", crashNoteID: "note")
        XCTAssertEqual(ReportScreenRequest.from(crash).entry, .crash(day: Self.day))
        XCTAssertTrue(try XCTUnwrap(ReportScreenRequest.from(crash).reason).contains("closed unexpectedly"))
    }

    /// The reason is on the screen and in the email, and never in the file, its title or its name.
    func testTheReasonIsOnlyOnTheScreenAndInTheEmail() async throws {
        let reason = "The made-up reason \(F.Planted.recordWord)"
        let model = harness.model(ReportScreenRequest(entry: .day(Self.day), reason: reason))
        model.start()
        await harness.settle(model)
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(model.request.reason, reason)
        for text in [F.text(report), report.title, report.fileName] { XCTAssertFalse(text.contains(reason)) }
        model.email()
        guard case .mail(let email)? = model.sheet else { return XCTFail("Mail didn't open") }
        XCTAssertTrue(email.message.hasPrefix(reason))
        XCTAssertFalse(email.subject.contains(reason) || email.fileName.contains(reason))

        let without = await harness.opened(.day(Self.day))
        without.email()
        guard case .mail(let plain)? = without.sheet else { return XCTFail("Mail didn't open") }
        XCTAssertTrue(plain.message.hasPrefix("The report is attached (\(plain.fileName))."))
    }

    // MARK: - Who it goes to

    func testTakingTheDeveloperOffAReportIsSaid() async {
        harness.policy = F.policy(company: true, email: F.support)
        let model = await harness.opened(.settings)
        XCTAssertEqual(model.selection?.recipient, .supportEmail(F.support))
        model.chooseRecipient(.developer(F.developer))
        XCTAssertNil(model.outcome, "a report for someone else is another report")
        await harness.settle(model)
        XCTAssertEqual(model.report?.addresses, [F.developer])
        XCTAssertNil(model.notice)

        await model.chooseContents(.day)
        let words = "This report can't go to the developer, so it now goes to \(F.support)."
        XCTAssertEqual(model.notice?.text, words)
        XCTAssertEqual(harness.said, [words])
        await harness.settle(model)
        XCTAssertEqual(model.report?.addresses, [F.support])
        XCTAssertEqual(model.notice?.text, words, "it's still said once the report is made")

        await model.chooseContents(.technical)
        await harness.settle(model)
        XCTAssertEqual(model.report?.addresses, [F.support], "going back doesn't bring them back")
        XCTAssertNil(model.notice)
    }

    func testOnlySomeoneOnTheListCanBeChosen() async {
        harness.policy = F.policy(company: true, email: F.support)
        let model = await harness.opened(.day(Self.day))
        for stranger in [ReportRecipient.developer(F.developer), .office(F.office),
                         .supportEmail("other@northbridge.example"), .pilotContacts(Self.contacts)] {
            model.chooseRecipient(stranger)
            await harness.settle(model)
            XCTAssertEqual(model.report?.addresses, [F.support])
        }
    }

    // MARK: - Late builds

    /// *This reply* can't sit above a whole conversation: the older build finishes last, and its
    /// report is dropped.
    func testALateBuildNeverReplacesANewerOne() async throws {
        let gate = ReportGate()
        let model = harness.model(.reply(threadId: "thread-2", messageId: "message-2"))
        harness.duringMake = { await gate.wait() }
        model.start()
        await harness.until { gate.count == 1 }
        let older = try XCTUnwrap(model.building)

        harness.duringMake = nil
        await model.chooseContents(.technical)
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .technical(.lastDay))
        gate.open()
        await older.value
        XCTAssertEqual(model.report?.contents, .technical(.lastDay))
        XCTAssertFalse(F.text(try XCTUnwrap(model.report)).contains(F.Planted.threadTitle))
    }

    /// The same choice twice: only the newer build's report counts.
    func testACancelledBuildIsDroppedEvenForTheSameChoice() async throws {
        let gate = ReportGate()
        let model = harness.model(.settings)
        harness.duringPrepare = { await gate.wait() }
        model.start()
        await harness.until { gate.count == 1 }
        let older = try XCTUnwrap(model.building)
        model.choosePeriod(.allKept)
        model.choosePeriod(.lastDay)
        await harness.until { gate.count >= 2 }
        harness.duringPrepare = nil
        XCTAssertNil(model.outcome)
        gate.open()
        await older.value
        await harness.settle(model)
        XCTAssertEqual(model.report?.contents, .technical(.lastDay))
        XCTAssertEqual(harness.gathered, [.technical(.lastDay)], "only the newest build read anything")
    }

    func testClosingStopsABuildAndAnUnlock() async throws {
        let gate = ReportGate()
        let model = harness.model(.settings)
        harness.duringMake = { await gate.wait() }
        model.start()
        await harness.until { gate.count == 1 }
        let building = try XCTUnwrap(model.building)
        model.close()
        gate.open()
        await building.value
        XCTAssertNil(model.report)

        harness.duringMake = nil
        harness.isLocked = true
        let locked = await harness.opened(.settings)
        harness.duringUnlock = { await gate.wait() }
        let choosing = Task { await locked.chooseContents(.conversation) }
        await harness.until { gate.count == 1 }
        locked.close()
        gate.open()
        await choosing.value
        XCTAssertEqual(locked.selection?.contents, .technical(.lastDay))
        XCTAssertEqual(harness.choiceReads, 0)
    }

    // MARK: - The rules change while it's being made

    /// The rules are read after each wait, so the report shown is made under the newest ones.
    func testRulesThatChangeDuringTheBuildAreTheOnesItsShownUnder() async throws {
        let company = F.policy(company: true, office: [F.office])
        for wait in ["prepare", "make"] {
            let harness = ReportScreenHarness(F.policy())
            if wait == "prepare" {
                harness.duringPrepare = { harness.policy = company }
            } else {
                harness.duringMake = { harness.policy = company }
            }
            let model = await harness.opened(.day(Self.day))
            let report = try XCTUnwrap(model.report, wait)
            XCTAssertEqual(report.addresses, [F.office], "\(wait): never the developer")
            XCTAssertTrue(report.maySend(under: company, keptTurns: harness.keptTurns), wait)
            XCTAssertNil(model.notice, "\(wait): nobody had seen the first one")
        }
    }

    /// A crash report that loses its full day while it's being made never shows the day.
    func testACrashReportNarrowedDuringTheBuildHasOnlyTechnicalDetails() async throws {
        let harness: ReportScreenHarness = self.harness
        harness.duringMake = { harness.policy = F.policy(company: true) }
        let model = await harness.opened(.crash(day: Self.day))
        XCTAssertEqual(harness.gathered.first, .day(Self.day, otherConversations: true), "it began as the day")
        XCTAssertEqual(model.report?.contents, .technical(.dayOfCrash(Self.day)))
        XCTAssertEqual(model.kinds, [.technical])
        XCTAssertFalse(F.text(try XCTUnwrap(model.report)).contains(F.Planted.spoken))
    }

    /// Rules that never settle end in a message, not a loop.
    func testRulesThatKeepChangingStop() async {
        let harness: ReportScreenHarness = self.harness
        var next = 0
        harness.duringMake = {
            next += 1
            harness.policy = F.policy(email: "help\(next)@northbridge.example")
        }
        let model = await harness.opened(.settings)
        XCTAssertEqual(problem(of: model), .nothing)
        XCTAssertLessThan(next, 10)
    }

    // MARK: - Something changes while it's open

    func testDeletingTurnRecordsMakesTheReportAgainWithoutThem() async throws {
        let model = await harness.opened(.day(Self.day))
        XCTAssertTrue(F.text(try XCTUnwrap(model.report)).contains(F.Planted.query), "it was planted")
        harness.keptTurns = []
        model.turnRecordsWereDeleted()
        XCTAssertNil(model.outcome, "the old report goes at once")
        await harness.settle(model)
        let report = try XCTUnwrap(model.report)
        XCTAssertEqual(report.turnCount, 0)
        XCTAssertFalse(F.text(report).contains(F.Planted.query))
        XCTAssertEqual(model.notice?.text, ReportWording.madeAgain)
        XCTAssertEqual(harness.said, [ReportWording.madeAgain])
    }

    func testDeletingTurnRecordsLeavesAReportWithNoneOfThem() async {
        let model = await harness.opened(.settings)
        harness.keptTurns = []
        model.turnRecordsWereDeleted()
        XCTAssertEqual(model.report?.contents, .technical(.lastDay))
        XCTAssertEqual(harness.gathered.count, 1)
        XCTAssertNil(model.notice)
    }

    /// They're deleted while it's being made. The first file had them, and nobody sees it.
    func testDeletingTurnRecordsDuringTheBuild() async throws {
        let harness: ReportScreenHarness = self.harness
        harness.duringMake = { harness.keptTurns = [] }
        let model = await harness.opened(.day(Self.day))
        XCTAssertEqual(try XCTUnwrap(model.report).turnCount, 0)
        XCTAssertEqual(harness.gathered.count, 2)
    }

    /// Once its settings change, a pilot report can't be made again or sent.
    func testAPilotReportIsVoidOnceItsSettingsChange() async {
        harness.policy = F.policy(contacts: Self.contacts)
        let model = await harness.opened(.pilot(day: Self.day))
        XCTAssertEqual(model.report?.addresses, Self.contacts)
        harness.policy = F.policy(contacts: ["new@northbridge.example"])
        model.email()
        XCTAssertNil(model.sheet)
        XCTAssertNil(model.selection)
        XCTAssertEqual(problem(of: model), .pilotSettingsChanged)
        XCTAssertFalse(model.canEmail || model.canSave || model.canCopy)

        // Not even if they change back.
        harness.policy = F.policy(contacts: Self.contacts)
        model.email()
        model.share()
        model.includeOtherConversations(false)
        await model.chooseContents(.day)
        XCTAssertNil(model.sheet)
        XCTAssertTrue(harness.filesOnDisk.isEmpty && harness.pilotDays.isEmpty && harness.audits.isEmpty)
        XCTAssertEqual(harness.said, [ReportWording.pilotSettingsChanged])
    }

    /// Opened with pilot reports already off, there's nothing to make.
    func testAPilotReportNeedsItsSettings() async {
        let model = await harness.opened(.pilot(day: Self.day))
        XCTAssertEqual(problem(of: model), .pilotSettingsChanged)
        XCTAssertTrue(harness.gathered.isEmpty && model.kinds.isEmpty)
    }

    // MARK: - What's in it

    func testTheSummaryCountsWhatsInTheReport() async throws {
        let day = await harness.opened(.day(Self.day))
        let dayReport = try XCTUnwrap(day.report)
        XCTAssertEqual(dayReport.turnCount, 2)
        XCTAssertTrue(ReportSummary.text(dayReport).hasPrefix("1 job · 4 lines of conversation · 2 AI turns"))
        let reply = await harness.opened(.reply(threadId: "thread-2", messageId: "message-2"))
        let replyReport = try XCTUnwrap(reply.report)
        XCTAssertTrue(ReportSummary.text(replyReport).hasPrefix("1 reported reply · 2 lines of conversation · 1 AI turn"))
        let settings = await harness.opened(.settings)
        let technical = try XCTUnwrap(settings.report)
        XCTAssertEqual(ReportSummary.text(technical).filter { $0.isNumber }, String(technical.rows.count))
    }

    /// The live builder, off the main thread, makes the same file as the builder itself.
    func testTheLiveBuilderMakesTheSameFile() async throws {
        for (name, entry, contents) in F.fullReports {
            let approval = try F.approval(entry, contents)
            let full = try F.full(contents)
            let parts = ReportScreenModel.Parts(technical: F.technical, full: full, now: F.now, calendar: F.calendar)
            let made = await ReportScreenModel.makeFile(approval, parts)
            XCTAssertEqual(made?.data, F.build(approval, full: full)?.data, name)
            XCTAssertNotNil(made, name)
        }
    }
}
