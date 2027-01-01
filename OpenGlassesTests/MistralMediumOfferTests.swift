import XCTest
@testable import OpenGlasses

/// The one-time notice that Mistral Medium is ending: who sees it, that nothing moves until the
/// wearer says so, and that an answer is final.
@MainActor
final class MistralMediumOfferTests: XCTestCase {
    private let suite = "MistralMediumOfferTests"
    private var defaults: UserDefaults!
    private var saved: [ModelConfig] = []
    private var saves = 0
    private var canSave = true
    private var company: String?
    private var today = ModelShutdown(year: 2027, month: 1, day: 2).date

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func medium(_ id: String = "mine", model: String = "mistral-medium-latest") -> ModelConfig {
        var config = ModelConfig.defaultConfig(for: .mistral)
        config.id = id
        config.apiKey = "fixture-key"
        config.model = model
        return config
    }

    /// As the app makes it at launch: refreshed once.
    private func launch() -> MistralMediumOffer {
        let offer = MistralMediumOffer(seams: .init(
            defaults: defaults,
            loadModels: { self.saved },
            saveModels: {
                guard self.canSave else { return false }
                self.saved = $0
                self.saves += 1
                return true
            },
            companyModelID: { self.company },
            today: { self.today }))
        offer.refresh()
        return offer
    }

    // MARK: - Who sees it

    func testSomeoneWithMediumSeesItAndNothingMovesByItself() {
        for id in ["mistral-medium-latest", "mistral-medium-3-5", "mistral-medium-2508", " Mistral-Medium-Latest "] {
            saved = [medium(model: id)]
            XCTAssertNotNil(launch().ending, id)
            XCTAssertEqual(saved, [medium(model: id)], id)
        }
        XCTAssertEqual(saves, 0)
    }

    func testNobodyElseSeesIt() {
        var openRouter = medium()
        openRouter.provider = LLMProvider.openrouter.rawValue
        var ownServer = medium()
        ownServer.baseURL = "https://mistral.ai.example.com/v1/chat/completions"
        let others = [medium(model: "mistral-5-flash"), medium(model: "mistral-large-latest"),
                      medium(model: "magistral-medium-latest"), medium(model: "mistral-medium-4"),
                      openRouter, ownServer]
        for other in others {
            saved = [other]
            XCTAssertNil(launch().ending, "\(other.provider) \(other.model)")
        }
        saved = []
        XCTAssertNil(launch().ending)
    }

    func testTheCompanysModelIsLeftToTheCompany() {
        company = "firm"
        saved = [medium("firm")]
        XCTAssertNil(launch().ending)

        saved = [medium("firm"), medium("mine")]
        XCTAssertTrue(launch().switchToFlash())
        XCTAssertEqual(saved.map(\.model), ["mistral-medium-latest", "mistral-5-flash"])
    }

    func testRemovingMediumTakesTheOfferDown() {
        saved = [medium()]
        let offer = launch()
        saved = []
        offer.refresh()
        XCTAssertNil(offer.ending)
    }

    // MARK: - The answer

    func testNotNowChangesNothingAndIsNotAskedAgain() {
        saved = [medium()]
        let offer = launch()
        offer.notNow()
        XCTAssertNil(offer.ending)
        XCTAssertEqual(saved, [medium()])
        XCTAssertEqual(saves, 0)
        offer.refresh()
        XCTAssertNil(offer.ending)
        XCTAssertNil(launch().ending, "asked again at the next launch")
    }

    func testSwitchingKeepsWhatIsTheWearersAndIsNotAskedAgain() {
        var config = medium()
        config.smallContext = true
        config.reasoningEffort = ReasoningEffort.high.rawValue
        var expected = config
        expected.model = "mistral-5-flash"
        saved = [config]
        XCTAssertTrue(launch().switchToFlash())
        XCTAssertEqual(saved, [expected])

        saved = [medium()]
        XCTAssertNil(launch().ending, "Medium picked again after the answer is the wearer's choice")
    }

    func testAnUnansweredOfferIsStillThereNextLaunch() {
        saved = [medium()]
        _ = launch()
        XCTAssertNotNil(launch().ending)
    }

    func testARefusedSaveKeepsTheOfferUp() {
        saved = [medium()]
        canSave = false
        let offer = launch()
        XCTAssertFalse(offer.switchToFlash())
        XCTAssertNotNil(offer.ending)
        XCTAssertEqual(saved, [medium()])
        XCTAssertFalse(defaults.bool(forKey: MistralMediumOffer.answeredKey))
    }

    // MARK: - Words

    func testItSaysEndingBeforeTheDayAndEndedAfter() {
        saved = [medium()]
        let before = launch()
        XCTAssertEqual(before.title, "Mistral Medium is ending")
        XCTAssertTrue(before.message.contains("2027"), before.message)
        today = ModelShutdown(year: 2027, month: 4, day: 30).date
        XCTAssertEqual(launch().title, "Mistral Medium has ended")
    }

    func testAMediumThatStillAnswersIsNeverCalledEnded() {
        saved = [medium("old", model: "mistral-medium-2508")]
        XCTAssertEqual(launch().title, "Mistral Medium has ended")
        saved.append(medium())
        XCTAssertEqual(launch().title, "Mistral Medium is ending")
    }

    func testALabelThatNamesMediumIsCorrectedAndOthersStay() {
        let labels = [
            "Mistral Medium": "Mistral 5 Flash",
            "Mistral Medium 3.5": "Mistral 5 Flash",
            "Mistral AI — mistral-medium-latest": "Mistral AI — Mistral 5 Flash",
            "mistral medium (work)": "Mistral 5 Flash (work)",
            "Mistral AI": "Mistral AI",
            "Magistral Medium": "Magistral Medium",
            "Work": "Work",
        ]
        for (old, new) in labels { XCTAssertEqual(MistralMediumRetirement.renamed(old), new) }
    }

    func testOnlyAVisionChoiceSurvivesTheSwitch() {
        var blind = medium("blind", model: "mistral-medium-2505")
        blind.supportsVision = false   // what the editor saved for a model it thought text-only
        var switchedOff = medium("off")
        switchedOff.supportsVision = false
        saved = [blind, switchedOff, medium("plain")]
        XCTAssertTrue(launch().switchToFlash())
        XCTAssertEqual(saved.map(\.visionEnabled), [true, false, true],
                       "switched off on a model that sees is a choice")
    }

    func testTheReplacementIsTheDefault() {
        XCTAssertEqual(MistralMediumRetirement.replacement, LLMProvider.mistral.defaultModel)
        XCTAssertNil(MistralMediumRetirement.lastDay(of: MistralMediumRetirement.replacement))
    }
}
