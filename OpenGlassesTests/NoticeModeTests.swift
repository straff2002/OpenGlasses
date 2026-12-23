import XCTest
@testable import OpenGlasses

/// A result spoken under a mode borrows that mode for the reply and hands it back (`NoticeMode`).
///
/// The queue used to store the mode's model and prompt as the wearer's own to answer a reply, and
/// nothing put theirs back. Each test here is a way a reply can go, and ends with the wearer's
/// mode, model and prompt as they were.
final class NoticeModeTests: XCTestCase {

    private func borrows() -> (model: BorrowedModels.Token, prompt: BorrowedPrompt) {
        var models = BorrowedModels()
        var prompts = BorrowedModels()
        return (models.borrow("mode-model"), BorrowedPrompt(token: prompts.borrow("mode-prompt")))
    }

    func testWithNoLoanAConversationEndingHandsNothingBack() {
        var notice = NoticeMode()
        XCTAssertNil(notice.conversationEnded())
        XCTAssertNil(notice.modeChanged(to: "travel"))
        XCTAssertNil(notice.modeAfterConversation)
    }

    func testTheLoanEndsWithTheConversationAndTheWearersModeGoesBack() {
        var notice = NoticeMode()
        let lent = borrows()
        XCTAssertNil(notice.begin(modeId: "chef", modeBefore: "travel", model: lent.model, prompt: lent.prompt))

        let ended = notice.conversationEnded()
        XCTAssertEqual(ended, NoticeMode.Ended(model: lent.model, prompt: lent.prompt,
                                               restoresMode: true, modeBefore: "travel"))
        XCTAssertNil(notice.loan)
        XCTAssertNil(notice.conversationEnded(), "a conversation ends once")
    }

    func testTheLoansOwnModeAndTheEndOfConversationClearingItChangeNothing() {
        var notice = NoticeMode()
        let lent = borrows()
        _ = notice.begin(modeId: "chef", modeBefore: nil, model: lent.model, prompt: lent.prompt)

        XCTAssertNil(notice.modeChanged(to: "chef"))
        XCTAssertNil(notice.modeChanged(to: nil))
        XCTAssertNotNil(notice.loan)
    }

    func testTheWearerSwitchingModeEndsTheLoanAndTheirSwitchStands() {
        var notice = NoticeMode()
        let lent = borrows()
        _ = notice.begin(modeId: "chef", modeBefore: "travel", model: lent.model, prompt: lent.prompt)

        let ended = notice.modeChanged(to: "golf")
        XCTAssertEqual(ended, NoticeMode.Ended(model: lent.model, prompt: lent.prompt,
                                               restoresMode: false, modeBefore: nil))
        XCTAssertNil(notice.conversationEnded(), "the conversation's end has nothing left to put back")
        XCTAssertNil(notice.modeAfterConversation)
    }

    func testASecondResultTakesTheLoanOverAndTheModeToPutBackIsStillTheWearers() {
        var notice = NoticeMode()
        let first = borrows()
        let second = borrows()
        _ = notice.begin(modeId: "chef", modeBefore: "travel", model: first.model, prompt: first.prompt)

        // The mode in use is now the first result's, and that is what the caller sees as "before".
        let replaced = notice.begin(modeId: "baker", modeBefore: "chef", model: second.model,
                                    prompt: second.prompt)
        XCTAssertEqual(replaced, NoticeMode.Ended(model: first.model, prompt: first.prompt,
                                                  restoresMode: false, modeBefore: nil))
        XCTAssertEqual(notice.conversationEnded()?.modeBefore, "travel")
    }

    // MARK: - The mode owed back while the conversation is put away

    func testTheWearersModeIsOwedUntilTheNextConversationBegins() {
        var notice = NoticeMode()
        _ = notice.begin(modeId: "chef", modeBefore: "travel", model: nil, prompt: nil)
        _ = notice.conversationEnded()

        XCTAssertEqual(notice.modeAfterConversation, "travel")
        XCTAssertNil(notice.modeChanged(to: "travel"), "putting it back is not a change")
        XCTAssertEqual(notice.modeAfterConversation, "travel")

        notice.conversationBegan()
        XCTAssertNil(notice.modeAfterConversation, "the next conversation's end clears the mode, as always")
    }

    func testAModeTheWearerChangesOrClearsAfterwardsIsNotBroughtBack() {
        for change in ["golf", nil] as [String?] {
            var notice = NoticeMode()
            _ = notice.begin(modeId: "chef", modeBefore: "travel", model: nil, prompt: nil)
            _ = notice.conversationEnded()

            XCTAssertNil(notice.modeChanged(to: change))
            XCTAssertNil(notice.modeAfterConversation, "\(change ?? "none")")
        }
    }

    func testANewLoanOwesNothingFromTheLastOne() {
        var notice = NoticeMode()
        _ = notice.begin(modeId: "chef", modeBefore: "travel", model: nil, prompt: nil)
        _ = notice.conversationEnded()
        _ = notice.begin(modeId: "baker", modeBefore: nil, model: nil, prompt: nil)
        XCTAssertNil(notice.modeAfterConversation)
        XCTAssertNil(notice.conversationEnded()?.modeBefore)
    }
}

/// The same replies run through `NoticeModeKeeper`, against a stand-in for the app: a mode in use,
/// a conversation flag, a chosen model and prompt, and the borrows on top of them. No settings
/// store and no Keychain. The stand-in has no way to store a choice, which is the point: whatever
/// the keeper does, the chosen model and prompt are what a relaunch would start on.
@MainActor
final class NoticeModeKeeperTests: XCTestCase {

    @MainActor
    private final class App {
        let chosenModel = "chatgpt"
        let chosenPrompt = "my-prompt"
        var models = BorrowedModels()
        var prompts = BorrowedModels()
        let keeper = NoticeModeKeeper()
        var refreshes = 0
        /// The modes the wearer has saved, as they are now.
        var saved: [Persona] = []

        var mode: Persona? {
            didSet { keeper.modeChanged(to: mode?.id) }
        }
        var inConversation = false {
            didSet {
                guard inConversation != oldValue else { return }
                if inConversation { keeper.conversationBegan() } else { keeper.conversationEnded() }
            }
        }

        var modelInUse: String { models.modelInUse(chosen: chosenModel) }
        var promptInUse: String { prompts.modelId ?? chosenPrompt }
        var nothingBorrowed: Bool { models.isEmpty && prompts.isEmpty }

        init() {
            keeper.hands = NoticeModeKeeper.Hands(
                modeInUse: { [unowned self] in mode },
                savedMode: { [unowned self] id in saved.first { $0.id == id } },
                inConversation: { [unowned self] in inConversation },
                setMode: { [unowned self] in mode = $0 },
                // As `Config.borrowPersonaModel`: a mode that names no model borrows none.
                borrowModel: { [unowned self] id in id.isEmpty ? nil : models.borrow(id) },
                returnModel: { [unowned self] token in if let token { models.handBack(token) } },
                borrowPrompt: { [unowned self] id in BorrowedPrompt(token: prompts.borrow(id)) },
                returnPrompt: { [unowned self] prompt in if let prompt { prompts.handBack(prompt.token) } },
                modelInUseChanged: { [unowned self] in refreshes += 1 })
        }

        /// The queue opening the microphone for a reply.
        func openReply(for persona: Persona) {
            keeper.replyOpens(for: persona)
            inConversation = true
        }

        /// The end of a conversation as `returnToWakeWord` puts it away.
        func putAway() {
            inConversation = false
            mode = keeper.modeAfterConversation
        }
    }

    private let chef = Persona(id: "chef", name: "Chef", wakePhrase: "hey chef", alternativeWakePhrases: [],
                               modelId: "apple-intelligence", presetId: "chef-prompt", enabled: true)
    private let baker = Persona(id: "baker", name: "Baker", wakePhrase: "hey baker", alternativeWakePhrases: [],
                                modelId: "claude", presetId: "baker-prompt", enabled: true)
    private let travel = Persona(id: "travel", name: "Travel", wakePhrase: "hey travel", alternativeWakePhrases: [],
                                 modelId: "", presetId: "travel-prompt", enabled: true)

    private func makeApp() -> App {
        let app = App()
        app.saved = [chef, baker, travel]
        return app
    }

    private func assertTheWearersOwn(_ app: App, mode: Persona?, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.mode, mode, file: file, line: line)
        XCTAssertEqual(app.modelInUse, app.chosenModel, file: file, line: line)
        XCTAssertEqual(app.promptInUse, app.chosenPrompt, file: file, line: line)
        XCTAssertTrue(app.nothingBorrowed, file: file, line: line)
        XCTAssertFalse(app.keeper.isOnLoan, file: file, line: line)
    }

    func testTheModeThatSpokeAnswersTheReplyThenTheWearersOwnAreBack() {
        let app = makeApp()
        app.openReply(for: chef)

        XCTAssertEqual(app.mode, chef)
        XCTAssertEqual(app.modelInUse, "apple-intelligence")
        XCTAssertEqual(app.promptInUse, "chef-prompt")
        XCTAssertTrue(app.keeper.isOnLoan)

        app.putAway()   // silence, or the end of the reply
        assertTheWearersOwn(app, mode: nil)
        XCTAssertGreaterThanOrEqual(app.refreshes, 2, "the model's name is read again both ways")
    }

    /// The daily task, every day for a week: the model in use afterwards is the chosen one each time.
    func testARepeatedResultNeverMovesTheChoice() {
        let app = makeApp()
        for _ in 0..<7 {
            app.openReply(for: chef)
            app.putAway()
            assertTheWearersOwn(app, mode: nil)
        }
    }

    func testAModeTheWearerPickedBeforehandIsBackAfterTheReply() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)
        XCTAssertEqual(app.mode, chef)

        app.putAway()
        assertTheWearersOwn(app, mode: travel)

        // Their next conversation runs under it and ends it, as it always did.
        app.inConversation = true
        app.putAway()
        assertTheWearersOwn(app, mode: nil)
    }

    /// "Goodbye" ends the conversation, speaks, and only then puts it away.
    func testAConversationPutAwayLaterStillLeavesTheWearersMode() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)

        app.inConversation = false
        assertTheWearersOwn(app, mode: travel)
        app.mode = app.keeper.modeAfterConversation
        app.mode = app.keeper.modeAfterConversation   // cancel clears it, then puts it away
        assertTheWearersOwn(app, mode: travel)
    }

    /// The glasses released, access lost, a mode switch tearing the conversation down: the flag
    /// drops and nothing else runs.
    func testAConversationThatOnlyStopsStillHandsEverythingBack() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)
        app.inConversation = false
        assertTheWearersOwn(app, mode: travel)
    }

    func testTheWearerSwitchingModeInTheReplyKeepsTheirSwitch() {
        let app = makeApp()
        app.openReply(for: chef)

        app.mode = travel   // "hey travel", the picker, the watch
        XCTAssertFalse(app.keeper.isOnLoan)
        XCTAssertTrue(app.nothingBorrowed, "the borrows end at the switch, so its own model and prompt apply")
        XCTAssertEqual(app.mode, travel)

        app.putAway()
        assertTheWearersOwn(app, mode: nil)
    }

    func testAModeWithNoModelOfItsOwnLeavesTheModelInUseAlone() {
        let app = makeApp()
        app.openReply(for: travel)
        XCTAssertEqual(app.modelInUse, app.chosenModel)
        XCTAssertEqual(app.promptInUse, "travel-prompt")
        app.putAway()
        assertTheWearersOwn(app, mode: nil)
    }

    func testTwoResultsInARowHandBothBack() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)
        app.openReply(for: baker)
        XCTAssertEqual(app.mode, baker)
        XCTAssertEqual(app.modelInUse, "claude")
        XCTAssertEqual(app.promptInUse, "baker-prompt")

        app.putAway()
        assertTheWearersOwn(app, mode: travel)
    }

    /// A result that lands inside a conversation: that conversation's mode ends with it.
    func testAReplyInsideARunningConversationRestoresNoMode() {
        let app = makeApp()
        app.inConversation = true
        app.mode = travel
        app.openReply(for: chef)
        XCTAssertEqual(app.modelInUse, "apple-intelligence")

        app.putAway()
        assertTheWearersOwn(app, mode: nil)
    }

    func testAModeRemovedAfterTheReplyIsNotBroughtBack() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)
        app.putAway()

        app.mode = nil   // the tour was removed, or a prompt was picked
        app.mode = app.keeper.modeAfterConversation   // a later tidy-up
        assertTheWearersOwn(app, mode: nil)
    }

    /// Removing a tour clears the mode in use only when the tour is the one in use, and during
    /// the reply it isn't.
    func testAModeRemovedDuringTheReplyIsNotBroughtBack() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)
        app.saved.removeAll { $0.id == "travel" }

        app.putAway()
        assertTheWearersOwn(app, mode: nil)
    }

    /// A tour's stop moves on during the reply: the saved tour goes back, not the copy from before.
    func testTheSavedCopyOfTheWearersModeIsWhatGoesBack() {
        let app = makeApp()
        app.mode = travel
        app.openReply(for: chef)
        var moved = travel
        moved.name = "Travel, day two"
        app.saved = [chef, baker, moved]

        app.putAway()
        assertTheWearersOwn(app, mode: moved)
    }

    /// A pick during the reply ends every borrow (`BorrowedModels.picked`), and the loan's tokens
    /// handed back afterwards change nothing.
    func testAModelPickedDuringTheReplyStaysPicked() {
        let app = makeApp()
        app.openReply(for: chef)
        app.models.picked()
        XCTAssertEqual(app.modelInUse, app.chosenModel)
        _ = app.models.borrow("a-turns-fallback")

        app.putAway()
        XCTAssertEqual(app.modelInUse, "a-turns-fallback", "another turn's borrow is not the loan's to end")
        XCTAssertNil(app.mode)
    }

    func testWithNoHandsNothingHappens() {
        let keeper = NoticeModeKeeper()
        keeper.replyOpens(for: chef)
        keeper.conversationEnded()
        keeper.modeChanged(to: "travel")
        XCTAssertFalse(keeper.isOnLoan)
        XCTAssertNil(keeper.modeAfterConversation)
    }
}

/// The prompt in use is borrowed the way the model is: `Config.borrowPrompt` stores nothing, and
/// only a pick stores. Settings only: the prompt's id is a plain setting, no Keychain.
final class BorrowedPromptConfigTests: XCTestCase {

    private let key = "activePromptPresetId"
    private var storedBefore: Any?

    override func setUp() {
        super.setUp()
        storedBefore = UserDefaults.standard.object(forKey: key)
    }

    override func tearDown() {
        if let storedBefore {
            UserDefaults.standard.set(storedBefore, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        storedBefore = nil
        super.tearDown()
    }

    func testABorrowedPromptIsInUseAndStoresNothing() {
        Config.setActivePresetId("prompt-test-chosen")

        let borrow = Config.borrowPrompt("prompt-test-borrowed")
        XCTAssertEqual(Config.activePresetId, "prompt-test-borrowed")
        XCTAssertEqual(Config.chosenPresetId, "prompt-test-chosen")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "prompt-test-chosen",
                       "an app killed here starts again on the wearer's prompt")

        Config.returnPrompt(borrow)
        XCTAssertEqual(Config.activePresetId, "prompt-test-chosen")
        XCTAssertNil(Config.borrowedPresetId)
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "prompt-test-chosen")
    }

    func testOverlappingRunsHandBackInAnyOrder() {
        Config.setActivePresetId("prompt-test-chosen")
        let task = Config.borrowPrompt("prompt-test-task")
        let reply = Config.borrowPrompt("prompt-test-reply")
        XCTAssertEqual(Config.activePresetId, "prompt-test-reply")

        Config.returnPrompt(task)
        XCTAssertEqual(Config.activePresetId, "prompt-test-reply")
        Config.returnPrompt(reply)
        XCTAssertEqual(Config.activePresetId, "prompt-test-chosen")
    }

    func testAPickedPromptEndsTheBorrowAndIsStored() {
        Config.setActivePresetId("prompt-test-chosen")
        let borrow = Config.borrowPrompt("prompt-test-borrowed")

        Config.setActivePresetId("prompt-test-picked")
        XCTAssertEqual(Config.activePresetId, "prompt-test-picked")

        Config.returnPrompt(borrow)
        Config.returnPrompt(nil)
        XCTAssertEqual(Config.activePresetId, "prompt-test-picked")
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "prompt-test-picked",
                       "the run ending puts nothing back")
    }
}

/// Read from the sources, because a new call that stores a run's prompt or mode would pass every
/// test of the run itself. The model's half is `TurnModelBorrowGuardTests`.
final class PromptBorrowGuardTests: XCTestCase {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    /// How many times each file may store a prompt as the wearer's choice, and why each is a pick.
    private static let storesThePrompt: [String: Int] = [
        "OpenGlassesApp.swift": 2,           // a picked prompt or a mode's wake phrase; the lens launcher's mode list
        "PersonaPickerSheet.swift": 2,       // the mode picker, as a sheet and as a tab
        "CarPlaySceneDelegate.swift": 1,     // CarPlay's mode list
        "WatchConnectivityManager.swift": 1, // the watch's mode list
    ]

    /// Every Swift source with its comment lines taken out, by file name.
    private func code() throws -> [String: String] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources, includingPropertiesForKeys: nil))
        var files: [String: String] = [:]
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            files[url.lastPathComponent] = try String(contentsOf: url, encoding: .utf8)
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
        }
        XCTAssertGreaterThan(files.count, 100, "the sources were not found")
        return files
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    func testAPromptBecomesTheChoiceOnlyWhereTheWearerPicksOne() throws {
        var found: [String: Int] = [:]
        for (file, text) in try code() where file != "Config.swift" {
            let calls = count("setActivePresetId(", in: text)
            if calls > 0 { found[file] = calls }
        }
        XCTAssertEqual(found, Self.storesThePrompt,
                       "a run under a mode borrows its prompt: Config.borrowPrompt")
    }

    func testOnlyConfigAndSettingsTouchTheStoredKey() throws {
        let readers = try code().filter { $0.value.contains("\"activePromptPresetId\"") }.keys.sorted()
        // The two Settings screens read it to mark the wearer's choice; they write through AppState.
        XCTAssertEqual(readers, ["Config.swift", "PromptPresetsView.swift", "SettingsScreens.swift"])
    }

    /// The queue and the scheduler run under a mode without making anything of it the wearer's.
    func testASpokenResultAndAScheduledRunStoreNothing() throws {
        let files = try code()
        for file in ["AgentNotificationQueue.swift", "AgentScheduler.swift"] {
            let text = try XCTUnwrap(files[file])
            for store in ["setActivePresetId(", "adoptPersonaModel(", "setActiveModelId(",
                          "chooseAssistantModel(", "applyPersonaRouting(", "applyActivePresetChange("] {
                XCTAssertFalse(text.contains(store), "\(file) calls \(store)")
            }
        }
        let queue = try XCTUnwrap(files["AgentNotificationQueue.swift"])
        XCTAssertEqual(count("activePersona = ", in: queue), 1, "the keeper's hand: the reply's mode is on loan")
        XCTAssertEqual(count("noticeMode.replyOpens(", in: queue), 1)

        let scheduler = try XCTUnwrap(files["AgentScheduler.swift"])
        XCTAssertTrue(scheduler.contains("Config.borrowPrompt("))
        XCTAssertTrue(scheduler.contains("Config.returnPrompt("))
    }

    /// Every way a conversation ends reaches the loan through the flag itself, and the places
    /// that clear the conversation's mode leave the one the wearer had before the reply.
    func testEveryEndOfAConversationHandsTheLoanBack() throws {
        let app = try XCTUnwrap(try code()["OpenGlassesApp.swift"])
        XCTAssertEqual(count("noticeMode.conversationEnded()", in: app), 1)
        XCTAssertEqual(count("noticeMode.conversationBegan()", in: app), 1)
        XCTAssertEqual(count("noticeMode.modeChanged(to:", in: app), 1)

        let observer = try XCTUnwrap(app.range(of: "var inConversation: Bool = false {"))
        XCTAssertTrue(app[observer.upperBound...].prefix(700).contains("noticeMode.conversationEnded()"),
                      "the loan ends in the flag's own observer, not at each place that drops it")

        let lines = app.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() where line.contains("inConversation = false") {
            let after = lines[(index + 1)...].prefix(6).joined(separator: "\n")
            XCTAssertFalse(after.contains("activePersona = nil"),
                           "line \(index + 1): clear the mode with noticeMode.modeAfterConversation")
        }
    }

    /// The mode in use is mirrored into settings for the prompt's name. No mode is in use at
    /// launch, so the mirror is cleared there: a mode on loan when the app died is not left behind.
    func testNoModeIsLeftInSettingsAcrossALaunch() throws {
        let app = try XCTUnwrap(try code()["OpenGlassesApp.swift"])
        XCTAssertEqual(count("Config.setActivePersonaId(nil)", in: app), 1)
    }
}
