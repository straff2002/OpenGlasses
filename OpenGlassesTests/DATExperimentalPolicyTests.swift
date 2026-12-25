import XCTest
@testable import OpenGlasses

/// When one of Meta's experimental glasses features may run (Plan JV P0).
final class DATExperimentalPolicyTests: XCTestCase {

    private typealias Policy = DATExperimentalPolicy

    private func defaults() -> UserDefaults {
        let name = "DATExperimentalPolicyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testEverythingHoldingRuns() {
        for channel in [AppBuildIdentity.Channel.testFlight, .development, .simulator] {
            XCTAssertEqual(Policy.verdict(flagged: true, channel: channel, glassesSupported: true, switchOn: true),
                           .runs, channel.rawValue)
        }
    }

    func testTheCompileFlagIsTheGateNothingElseTurnsAFeatureOn() {
        for channel in [AppBuildIdentity.Channel.appStore, .testFlight, .development, .simulator] {
            XCTAssertEqual(Policy.verdict(flagged: false, channel: channel, glassesSupported: true, switchOn: true),
                           .notInThisBuild, channel.rawValue)
        }
    }

    /// A flagged build that reached the store by mistake still runs nothing.
    func testTheAppStoreChannelHoldsAFlaggedBuildOff() {
        XCTAssertEqual(Policy.verdict(flagged: true, channel: .appStore, glassesSupported: true, switchOn: true),
                       .heldOnThisChannel)
        XCTAssertFalse(Policy.allowedChannels.contains(.appStore))
    }

    func testTheConditionsWinInOrder() {
        XCTAssertEqual(Policy.verdict(flagged: true, channel: .appStore, glassesSupported: false, switchOn: false),
                       .heldOnThisChannel)
        XCTAssertEqual(Policy.verdict(flagged: true, channel: .testFlight, glassesSupported: false, switchOn: false),
                       .glassesNotSupported)
        XCTAssertEqual(Policy.verdict(flagged: true, channel: .testFlight, glassesSupported: true, switchOn: false),
                       .switchedOff)
    }

    func testTheVoiceInvocationSwitchDefaultsOnAndRemembersTheWearersChoice() {
        let defaults = defaults()
        XCTAssertTrue(Policy.isSwitchOn(.voiceInvocation, defaults: defaults))
        Policy.setSwitch(.voiceInvocation, on: false, defaults: defaults)
        XCTAssertFalse(Policy.isSwitchOn(.voiceInvocation, defaults: defaults))
        Policy.setSwitch(.voiceInvocation, on: true, defaults: defaults)
        XCTAssertTrue(Policy.isSwitchOn(.voiceInvocation, defaults: defaults))
    }

    func testThePageSwipesSwitchDefaultsOnAndRemembersTheWearersChoice() {
        let defaults = defaults()
        XCTAssertTrue(Policy.isSwitchOn(.lensPageSwipes, defaults: defaults))
        Policy.setSwitch(.lensPageSwipes, on: false, defaults: defaults)
        XCTAssertFalse(Policy.isSwitchOn(.lensPageSwipes, defaults: defaults))
        XCTAssertTrue(Policy.isSwitchOn(.voiceInvocation, defaults: defaults), "each feature has its own switch")
    }

    /// Plan NB decisions 2 and 7: the twist and the arm pan start off, each its own switch, and
    /// "Reverse the twist" starts off.
    func testTheWristGestureSwitchesStartOffAndAreEachTheirOwn() {
        let defaults = defaults()
        XCTAssertFalse(Policy.isSwitchOn(.lensTwistZoom, defaults: defaults))
        XCTAssertFalse(Policy.isSwitchOn(.lensArmPan, defaults: defaults))
        XCTAssertFalse(Policy.isTwistReversed(defaults: defaults))
        Policy.setSwitch(.lensTwistZoom, on: true, defaults: defaults)
        XCTAssertTrue(Policy.isSwitchOn(.lensTwistZoom, defaults: defaults))
        XCTAssertFalse(Policy.isSwitchOn(.lensArmPan, defaults: defaults), "each gesture has its own switch")
        Policy.setTwistReversed(true, defaults: defaults)
        XCTAssertTrue(Policy.isTwistReversed(defaults: defaults))
        XCTAssertNotEqual(Policy.twistReversedKey, Policy.Feature.lensTwistZoom.defaultsKey)
    }

    /// Plan OD decision 2: the capture button starts off — whether Meta still takes its own photo
    /// on a press waits for the device pass — and remembers the wearer's choice.
    func testTheCaptureButtonSwitchStartsOffAndRemembersTheWearersChoice() {
        let defaults = defaults()
        XCTAssertFalse(Policy.Feature.captureButtonTalk.defaultOn)
        XCTAssertFalse(Policy.isSwitchOn(.captureButtonTalk, defaults: defaults))
        XCTAssertEqual(Policy.Feature.captureButtonTalk.defaultsKey, "datExperimental.captureButtonTalk")
        Policy.setSwitch(.captureButtonTalk, on: true, defaults: defaults)
        XCTAssertTrue(Policy.isSwitchOn(.captureButtonTalk, defaults: defaults))
        XCTAssertTrue(Policy.isSwitchOn(.voiceInvocation, defaults: defaults), "each feature has its own switch")
        XCTAssertFalse(Policy.isSwitchOn(.lensArmPan, defaults: defaults))
    }

    /// Plan OX: full-size photos start off until they have been taken on real glasses.
    func testTheFullSizePhotosSwitchStartsOffAndRemembersTheWearersChoice() {
        let defaults = defaults()
        XCTAssertFalse(Policy.isSwitchOn(.fullSizePhotos, defaults: defaults))
        Policy.setSwitch(.fullSizePhotos, on: true, defaults: defaults)
        XCTAssertTrue(Policy.isSwitchOn(.fullSizePhotos, defaults: defaults))
        XCTAssertFalse(Policy.isSwitchOn(.captureButtonTalk, defaults: defaults), "each feature has its own switch")
    }

    func testTheReportLineForAnUnflaggedBuild() {
        XCTAssertEqual(Policy.reportLine(flagged: false, stamped: false, channel: .appStore, glassesSupported: true,
                                         switches: [:]),
                       "Experimental glasses features: not in this build")
    }

    func testTheReportLineForAFlaggedBuildNamesEachFeaturesVerdict() {
        XCTAssertEqual(Policy.reportLine(flagged: true, stamped: true, channel: .testFlight, glassesSupported: true,
                                         switches: [.voiceInvocation: true]),
                       "Experimental glasses features: in this build (TestFlight only) · voiceInvocation runs, lensPageSwipes runs, lensTwistZoom switchedOff, lensArmPan switchedOff, captureButtonTalk switchedOff, fullSizePhotos switchedOff")
        XCTAssertEqual(Policy.reportLine(flagged: true, stamped: true, channel: .testFlight, glassesSupported: true,
                                         switches: [.voiceInvocation: false, .lensPageSwipes: false,
                                                    .lensTwistZoom: true, .lensArmPan: true, .captureButtonTalk: true,
                                                    .fullSizePhotos: true]),
                       "Experimental glasses features: in this build (TestFlight only) · voiceInvocation switchedOff, lensPageSwipes switchedOff, lensTwistZoom runs, lensArmPan runs, captureButtonTalk runs, fullSizePhotos runs")
        XCTAssertEqual(Policy.reportLine(flagged: true, stamped: true, channel: .appStore, glassesSupported: true,
                                         switches: [:]),
                       "Experimental glasses features: in this build (TestFlight only) · voiceInvocation heldOnThisChannel, lensPageSwipes heldOnThisChannel, lensTwistZoom heldOnThisChannel, lensArmPan heldOnThisChannel, captureButtonTalk heldOnThisChannel, fullSizePhotos heldOnThisChannel")
    }

    func testTheReportLineSaysWhenTheStampDisagrees() {
        XCTAssertTrue(Policy.reportLine(flagged: false, stamped: true, channel: .testFlight, glassesSupported: true,
                                        switches: [:]).hasSuffix(" · stamp disagrees (Info.plist says YES)"))
        XCTAssertTrue(Policy.reportLine(flagged: true, stamped: false, channel: .testFlight, glassesSupported: true,
                                        switches: [:]).hasSuffix(" · stamp disagrees (Info.plist says NO)"))
    }

    /// The report line never carries the SDK's module names, which the phone-only artifact check
    /// bans from the store binary.
    func testTheReportLineNamesNoSDKModule() {
        for flagged in [false, true] {
            let line = Policy.reportLine(flagged: flagged, stamped: !flagged, channel: .testFlight,
                                         glassesSupported: true, switches: [:])
            XCTAssertNil(line.range(of: "mwdat", options: .caseInsensitive), line)
        }
    }
}
