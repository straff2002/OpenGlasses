import XCTest
@testable import OpenGlasses

/// Plan ON: what a wake phrase does while the assistant is asleep, read partial by partial.
final class AssistantSleepPolicyTests: XCTestCase {

    private typealias Candidate = WakePhraseMatcher.Candidate

    private let english = [Candidate(phrase: "hey avenkin"),
                           Candidate(phrase: "aven kin", primary: "hey avenkin"),
                           Candidate(phrase: "hey museum guide")]
    private let chinese = [Candidate(phrase: "阿文金", primary: "hey avenkin"), Candidate(phrase: "hey avenkin")]

    /// The phrase that fired, or nil when every partial was ignored.
    private func hear(_ partials: [String], candidates: [WakePhraseMatcher.Candidate]? = nil,
                      language: String = "en-US", asleep: Bool = true,
                      secondsApart: TimeInterval = 0.3) -> String? {
        var listener = AssistantSleepListener()
        var now = Date(timeIntervalSince1970: 0)
        for partial in partials {
            switch listener.hear(tokens: PhraseMatcher.tokenize(partial), candidates: candidates ?? english,
                                 allowedStarts: [0], asleep: asleep, language: language, now: now) {
            case .startConversation(let match):
                XCTAssertFalse(asleep, "asleep, only a wake may fire: \(partial)")
                return match.primary
            case .wake(let match):
                XCTAssertTrue(asleep, partial)
                return match.primary
            case .ignore:
                break
            }
            now += secondsApart
        }
        return nil
    }

    func testAwakeTheWakePhraseAloneStartsAConversation() {
        XCTAssertEqual(hear(["hey avenkin"], asleep: false), "hey avenkin")
    }

    func testAsleepTheWakePhraseAloneIsIgnored() {
        XCTAssertNil(hear(["hey", "hey avenkin", "hey avenkin what's the weather"]))
    }

    func testWakeUpAfterTheWakePhraseWakesInOnePartialOrSeveral() {
        XCTAssertEqual(hear(["Hey Avenkin, wake up!"]), "hey avenkin")
        XCTAssertEqual(hear(["hey avenkin", "hey avenkin wake", "hey avenkin wake up"]), "hey avenkin")
    }

    func testWakeUpInAResultOfItsOwnCountsOnlyAfterAShortPause() {
        XCTAssertEqual(hear(["hey avenkin", "wake", "wake up"]), "hey avenkin")
        XCTAssertNil(hear(["hey avenkin", "wake up"], secondsApart: 5))
        XCTAssertNil(hear(["hey avenkin", "come here", "wake up"]), "something else was said in between")
    }

    func testWakeUpAnywhereElseIsIgnored() {
        XCTAssertNil(hear(["hey avenkin wake me", "hey avenkin wake me up at seven"]))
        XCTAssertNil(hear(["wake up"]))
        XCTAssertNil(hear(["wake up hey avenkin"]))
        XCTAssertNil(hear(["hey avenkin it's time to wake up"]))
    }

    func testAMisheardWakePhraseStillWakes() {
        XCTAssertEqual(hear(["hey evenkin wake up"]), "hey avenkin")
    }

    func testAnyModesPhraseWakesInThatMode() {
        XCTAssertEqual(hear(["hey museum guide wake up"]), "hey museum guide")
    }

    /// A Chinese recogniser can write the wake phrase and "wake up" as one token.
    func testChineseIsReadByCharacter() {
        for heard in ["阿文金醒醒", "阿文金，醒醒吧", "hey avenkin醒醒"] {
            XCTAssertEqual(hear([heard], candidates: chinese, language: "zh-CN"), "hey avenkin", heard)
        }
        for heard in ["阿文金", "阿文金今天天气", "阿文金叫醒我", "醒醒阿文金"] {
            XCTAssertNil(hear([heard], candidates: chinese, language: "zh-CN"), heard)
        }
    }

    /// Nobody may be locked out by a phrase their recogniser has no words for.
    func testALanguageWithNoPhraseWakesOnTheWakePhraseAlone() {
        XCTAssertNil(AssistantSleepPhrases.wakePhrases(forLanguage: "sv-SE"))
        XCTAssertEqual(hear(["hey avenkin"], language: "sv-SE"), "hey avenkin")
    }

    func testEveryLanguagesOwnWordsPutItToSleepAndWakeIt() {
        for (language, set) in AssistantSleepPhrases.sets {
            let parser = VoiceCommandParser.default.named("Avenkin")
                .hearingSleep(language: language, names: ["hey avenkin"])
            XCTAssertFalse(set.sleep.isEmpty, language)
            XCTAssertFalse(set.wake.isEmpty, language)
            for phrase in set.sleep { XCTAssertTrue(parser.isSleep(phrase), "\(language): \(phrase)") }
            for phrase in set.wake {
                XCTAssertFalse(parser.isSleep(phrase), "\(language): \(phrase)")
                XCTAssertEqual(hear(["hey avenkin " + phrase], language: language), "hey avenkin",
                               "\(language): \(phrase)")
            }
        }
    }

    /// Every language the interface ships in has the words.
    func testEveryInterfaceLanguageHasPhrases() throws {
        let catalog = SourceTree.appSourcesRoot.appendingPathComponent("Resources/Localizable.xcstrings")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any])
        let strings = try XCTUnwrap(json["strings"] as? [String: [String: Any]])
        var languages: Set<String> = ["en"]
        for entry in strings.values {
            languages.formUnion((entry["localizations"] as? [String: Any] ?? [:]).keys)
        }
        XCTAssertGreaterThan(languages.count, 5, "the scan found the catalog's languages")
        for language in languages {
            XCTAssertNotNil(AssistantSleepPhrases.set(forLanguage: language), language)
        }
    }

    // MARK: - State

    func testSleepSurvivesARelaunch() throws {
        let suite = "AssistantSleepPolicyTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let since = Date(timeIntervalSince1970: 1_000)
        AssistantSleepStore(defaults: defaults).since = since

        let relaunched = AssistantSleepStore(defaults: defaults)
        XCTAssertEqual(relaunched.since, since)
        XCTAssertEqual(AssistantSleepPolicy.restored(since: relaunched.since, listeningEnabled: true,
                                                     pushToTalk: false), .asleep(since: since))
        relaunched.since = nil
        XCTAssertNil(AssistantSleepStore(defaults: defaults).since)
    }

    func testThereIsNoSleepWithoutAWakePhraseToIgnore() {
        let since = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(AssistantSleepPolicy.canSleep(listeningEnabled: true, pushToTalk: true))
        XCTAssertFalse(AssistantSleepPolicy.canSleep(listeningEnabled: false, pushToTalk: false))
        XCTAssertEqual(AssistantSleepPolicy.restored(since: since, listeningEnabled: true, pushToTalk: true), .awake)
        XCTAssertEqual(AssistantSleepPolicy.restored(since: since, listeningEnabled: false, pushToTalk: false), .awake)
    }

    func testTheFirstThreeSleepsSayHowToWakeIt() {
        XCTAssertEqual((0...4).map { AssistantSleepPolicy.explainsWaking(sleepsBefore: $0, always: false) },
                       [true, true, true, false, false])
        XCTAssertTrue(AssistantSleepPolicy.explainsWaking(sleepsBefore: 50, always: true))
    }

    // MARK: - A live session

    func testALiveSessionReadsSleepFromTheWearersWords() {
        let parser = VoiceCommandParser.default.named("Avenkin")
            .hearingSleep(language: "en-US", names: ["hey avenkin"])
        func asks(_ words: String, replied: Bool = true, ending: Bool = false, job: Bool = false,
                  interpreting: Bool = false) -> Bool {
            LiveVoiceEndPolicy.asksForSleep(transcript: words, modelReplied: replied, sessionEnding: ending,
                                            jobActive: job, interpreting: interpreting, parser: parser)
        }
        XCTAssertTrue(asks("Go to sleep."))
        XCTAssertTrue(asks("go to sleep", replied: false, ending: true), "the model ended the session first")
        XCTAssertFalse(asks("go to sleep", replied: false), "nobody answered, so it may not be ours")
        XCTAssertFalse(asks("bye", ending: true), "a goodbye is not sleep")
        XCTAssertFalse(asks("my son won't go to sleep"))
        XCTAssertFalse(asks("go to sleep", interpreting: true))
        XCTAssertFalse(asks("go to sleep", job: true))
        XCTAssertTrue(asks("go to sleep", ending: true, job: true))
    }
}
