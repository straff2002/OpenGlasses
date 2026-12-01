import XCTest
@testable import OpenGlasses

/// Plan NO — which build's result the report screen may show. `ReportScreenModelTests` checks the
/// same rules through the screen's model.
final class CurrentReportBuildTests: XCTestCase {

    private typealias Key = ReportScreenModel.BuildKey
    private typealias Build = CurrentReportBuild<Key, String>

    private var reply: Key!
    private var conversation: Key!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let policy = ReportFixtures.policy()
        let opened = try XCTUnwrap(policy.open(.reply(threadId: "t", messageId: "m")))
        reply = Key(selection: opened, attempt: 1)
        let widened = try XCTUnwrap(policy.changing(opened, to: .conversation(threadId: "t")))
        conversation = Key(selection: widened, attempt: 1)
    }

    func testAnOlderBuildFinishingLastChangesNothing() {
        // The conversation was chosen and its build began. Then the choice went back to the reply.
        for cancelled in [true, false] {
            var build = Build()
            build.start()
            XCTAssertTrue(build.finish("the reply", for: reply, current: reply, cancelled: false))
            XCTAssertFalse(build.finish("the whole conversation", for: conversation, current: reply, cancelled: cancelled))
            XCTAssertEqual(build.value(for: reply), "the reply")
            XCTAssertNil(build.value(for: conversation))
        }
    }

    func testAnOlderBuildFinishingFirstIsNotShownWhileTheNewerOneRuns() {
        var build = Build()
        build.start()
        XCTAssertFalse(build.finish("the whole conversation", for: conversation, current: reply, cancelled: false))
        XCTAssertNil(build.value(for: reply))
        XCTAssertTrue(build.finish("the reply", for: reply, current: reply, cancelled: false))
        XCTAssertEqual(build.value(for: reply), "the reply")
    }

    /// Back to the same choice: the first build was cancelled, so only the new one counts.
    func testACancelledBuildIsDroppedEvenForTheCurrentChoice() {
        var build = Build()
        build.start()
        XCTAssertFalse(build.finish("stale", for: reply, current: reply, cancelled: true))
        XCTAssertNil(build.value(for: reply))
    }

    /// A finished report can't be shown or sent under a choice it wasn't made for, even before the
    /// next build has begun.
    func testAFinishedReportIsOnlyForItsOwnChoice() {
        var build = Build()
        build.finish("the reply", for: reply, current: reply, cancelled: false)
        XCTAssertNil(build.value(for: conversation))
        XCTAssertNil(build.value(for: Key(selection: reply.selection, attempt: 2)),
                     "made again for changed settings is another build")
        build.start()
        XCTAssertNil(build.value(for: reply), "nothing can be sent while a build runs")
    }
}
