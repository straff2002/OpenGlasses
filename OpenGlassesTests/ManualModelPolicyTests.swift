import XCTest
@testable import OpenGlasses

/// The pure rules behind a manual re-index (Plan IV P4): which vault is held on a better index
/// while the chosen model is missing and for how long, when it is looked for again, and how long a
/// re-index rests between passages.
final class ManualModelPolicyTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Holding

    func testTheFamiliesAreOrderedAndReadFromAModelId() {
        XCTAssertTrue(ManualSearchModel.standard < .smarter)
        XCTAssertTrue(ManualSearchModel.smarter < .searchTrained)
        XCTAssertEqual(ManualSearchModel(modelId: "nl-sentence.en"), .standard)
        XCTAssertEqual(ManualSearchModel(modelId: "nl-word.en"), .standard)
        XCTAssertEqual(ManualSearchModel(modelId: "nl-contextual.5C45D94E"), .smarter)
        XCTAssertEqual(ManualSearchModel(modelId: "eg2-text.768"), .searchTrained)
        XCTAssertNil(ManualSearchModel(modelId: "none.en"))
        XCTAssertNil(ManualSearchModel(modelId: ""))
    }

    func testAVaultIsHeldOnlyOnABetterIndexNoBetterThanTheChoice() {
        // Every combination, so a change to the rule has to change this table.
        for serving in ManualSearchModel.allCases {
            for target in ManualSearchModel.allCases {
                for choice in ManualSearchModel.allCases {
                    XCTAssertEqual(ManualModelHold.keeps(serving: serving, target: target, choice: choice),
                                   target < serving && serving <= choice, "\(serving) \(target) \(choice)")
                }
            }
        }
        XCTAssertTrue(ManualModelHold.keeps(serving: .smarter, target: .standard, choice: .smarter),
                      "the contextual model is missing for the moment")
        XCTAssertTrue(ManualModelHold.keeps(serving: .searchTrained, target: .smarter, choice: .searchTrained))
        XCTAssertFalse(ManualModelHold.keeps(serving: .smarter, target: .standard, choice: .standard),
                       "Standard was chosen")
        XCTAssertFalse(ManualModelHold.keeps(serving: .searchTrained, target: .smarter, choice: .smarter),
                       "Smarter was chosen over Search-trained")
        XCTAssertFalse(ManualModelHold.keeps(serving: .searchTrained, target: .standard, choice: .smarter),
                       "even when Smarter itself is missing: the index is one nobody chose")
        XCTAssertFalse(ManualModelHold.keeps(serving: .standard, target: .smarter, choice: .smarter), "an upgrade")
        XCTAssertFalse(ManualModelHold.keeps(serving: nil, target: .standard, choice: .smarter), "no index to keep")
        XCTAssertFalse(ManualModelHold.keeps(serving: .smarter, target: nil, choice: .smarter))
    }

    func testSearchTrainedIsSmarterUntilItIsDownloaded() {
        XCTAssertEqual(ManualSearchModel.effective(.searchTrained, searchModelInstalled: false), .smarter)
        XCTAssertEqual(ManualSearchModel.effective(.searchTrained, searchModelInstalled: true), .searchTrained)
        XCTAssertEqual(ManualSearchModel.effective(.smarter, searchModelInstalled: true), .smarter)
        XCTAssertEqual(ManualSearchModel.effective(.standard, searchModelInstalled: false), .standard)
    }

    // MARK: - How long it has been missing

    func testTheFirstTimeAModelIsFoundMissingIsKept() {
        let first = ManualModelHold.recording(nil, missing: .smarter, at: start)
        XCTAssertEqual(first, .init(model: .smarter, since: start))
        XCTAssertEqual(ManualModelHold.recording(first, missing: .smarter, at: start.addingTimeInterval(900)), first)
        let other = ManualModelHold.recording(first, missing: .searchTrained, at: start.addingTimeInterval(900))
        XCTAssertEqual(other, .init(model: .searchTrained, since: start.addingTimeInterval(900)),
                       "another model's time is its own")
        let setBack = start.addingTimeInterval(-3600)
        XCTAssertEqual(ManualModelHold.recording(first, missing: .smarter, at: setBack).since, setBack,
                       "a clock set back starts again rather than never running out")
    }

    func testTheRecordSurvivesALaunchAndIsCleared() throws {
        let suite = "ManualModelPolicyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(MissingModelDefaults.load(from: defaults))
        MissingModelDefaults.save(.init(model: .smarter, since: start), to: defaults)
        XCTAssertEqual(MissingModelDefaults.load(from: try XCTUnwrap(UserDefaults(suiteName: suite))),
                       .init(model: .smarter, since: start))
        MissingModelDefaults.save(nil, to: defaults)
        XCTAssertNil(MissingModelDefaults.load(from: defaults))
    }

    // MARK: - Looking again

    func testEveryWaitIsPastTheMinuteAFailedLoadIsHeldFor() {
        XCTAssertGreaterThan(ManualModelHold.firstRetry, NLContextualBackend.loadRetryInterval)
        for attempt in 0..<200 {
            for left in [nil, -1, 0, 1, 500, 100_000] as [TimeInterval?] {
                let delay = ManualModelHold.retryDelay(attempt: attempt, untilFallback: left)
                XCTAssertGreaterThanOrEqual(delay, ManualModelHold.firstRetry)
                XCTAssertLessThanOrEqual(delay, ManualModelHold.longestRetry)
            }
        }
    }

    func testTheWaitsGrowAndEndWithTheGrace() {
        XCTAssertEqual((0..<6).map { ManualModelHold.retryDelay(attempt: $0, untilFallback: nil) },
                       [65, 130, 260, 520, 600, 600])
        XCTAssertEqual(ManualModelHold.retryDelay(attempt: 4, untilFallback: 225), 225)
        XCTAssertEqual(ManualModelHold.retryDelay(attempt: 4, untilFallback: 10), 65)
        XCTAssertEqual(ManualModelHold.retryDelay(attempt: 0, untilFallback: 1800), 65)
        XCTAssertEqual(ManualModelHold.retryDelay(attempt: 0, untilFallback: -300), 65,
                       "a grace that ran out before launch still waits the first time")
    }

    // MARK: - Resting

    func testARestIsAboutAsLongAsThePassageAndOnlyOnScreenOnTheMainThread() {
        func rest(_ passage: TimeInterval, onScreen: Bool = true, offMain: Bool = false) -> TimeInterval {
            ReindexRest.seconds(afterPassage: passage, onScreen: onScreen, embedsOffMainThread: offMain)
        }
        XCTAssertEqual(rest(0.034), 0.034)
        XCTAssertEqual(rest(0), ReindexRest.floor, "a quick passage still lets a frame in")
        XCTAssertEqual(rest(4), ReindexRest.cap, "a slow one doesn't stretch the run")
        XCTAssertEqual(rest(0.034, onScreen: false), 0)
        XCTAssertEqual(rest(0.034, offMain: true), 0)
    }

    func testARestIsTakenInShortEqualParts() {
        XCTAssertEqual(ReindexRest.slices(of: 0), [])
        XCTAssertEqual(ReindexRest.slices(of: 0.034), [0.034])
        XCTAssertEqual(ReindexRest.slices(of: ReindexRest.cap).count, 5)
        for rest in [ReindexRest.floor, 0.05, 0.0501, 0.12, ReindexRest.cap] {
            let parts = ReindexRest.slices(of: rest)
            XCTAssertEqual(parts.reduce(0, +), rest, accuracy: 0.0001)
            XCTAssertTrue(parts.allSatisfy { $0 <= ReindexRest.slice + 0.0001 }, "\(parts)")
        }
    }

    // MARK: - A wait that can be ended

    @MainActor
    func testWakingEndsTheWaitThatIsRunningAndNoOther() async {
        let wait = WakeableWait()
        let forever: (TimeInterval) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
        wait.wake()
        let natural = await wait.sleep(1, using: { _ in })
        XCTAssertFalse(natural, "a wake before the wait isn't remembered, and this one ran its course")

        let sleeping = Task { await wait.sleep(1, using: forever) }
        await Task.yield()
        wait.wake()
        let woken = await sleeping.value
        XCTAssertTrue(woken)
        let after = await wait.sleep(1, using: { _ in })
        XCTAssertFalse(after, "an earlier wake doesn't count for this wait")
    }

    @MainActor
    func testCancellingTheTaskEndsItsWait() async {
        let wait = WakeableWait()
        let sleeping = Task { await wait.sleep(1, using: { _ in try? await Task.sleep(for: .seconds(3600)) }) }
        await Task.yield()
        sleeping.cancel()
        let woken = await sleeping.value
        XCTAssertFalse(woken, "cancelled, not woken")
    }

    // MARK: - Why a model isn't here

    func testEveryReasonIsAShortTokenTheLogKeeps() {
        for reason in EmbeddingUnavailability.allCases {
            for model in ManualSearchModel.allCases {
                let detail = "\(model.logLabel).\(reason.rawValue)"
                XCTAssertEqual(PrivacyToken(detail).description, detail)
            }
        }
        XCTAssertEqual(Set(EmbeddingUnavailability.allCases.map(\.rawValue)).count, EmbeddingUnavailability.allCases.count)
    }
}
