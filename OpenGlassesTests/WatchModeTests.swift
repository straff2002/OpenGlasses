import XCTest
@testable import OpenGlasses

/// The four watch modes, what they tell the model, and where they are offered (Plan OR §1, §5).
final class WatchModeTests: XCTestCase {

    // MARK: - The modes

    /// The ids are shared with Plan OQ's GPT-Live watch blocks. A rename here splits the two.
    func testTheIdsAndNames() {
        XCTAssertEqual(WatchMode.allCases.map(\.id), ["observation", "audioDescription", "findSomething", "silent"])
        XCTAssertEqual(WatchMode.allCases.map(\.name), ["Observation", "Audio Description", "Find Something", "Silent"])
        XCTAssertEqual(WatchMode(liveModeID: "findSomething"), .findSomething)
        XCTAssertNil(WatchMode(liveModeID: "accessibility"))
        XCTAssertNil(WatchMode(liveModeID: "standard"))
    }

    func testOnlySilentNeverSpeaksUnasked() {
        XCTAssertEqual(WatchMode.allCases.filter { !$0.speaksUnasked }, [.silent])
    }

    func testEachModeIsALiveMode() {
        XCTAssertEqual(LiveAIMode.watchModes.map(\.id), WatchMode.allCases.map(\.id))
        for mode in WatchMode.allCases {
            let live = mode.liveMode
            XCTAssertEqual(live.name, mode.name)
            XCTAssertFalse(live.icon.isEmpty)
            XCTAssertEqual(live.promptPrefix, WatchModeInstructions.prefix(for: mode))
        }
        XCTAssertEqual(Set(WatchMode.allCases.map(\.icon)).count, WatchMode.allCases.count)
    }

    /// No list shows them until a session drives them, and no id is taken twice.
    func testTheyAreNotListedYet() {
        let listed = Set(LiveAIMode.builtIn.map(\.id))
        for mode in LiveAIMode.watchModes {
            XCTAssertFalse(listed.contains(mode.id), mode.id)
        }
        XCTAssertFalse(listed.contains { WatchMode(liveModeID: $0) != nil })
    }

    // MARK: - The prefixes

    func testEveryPrefixNamesItsModeAndCarriesThePeopleRule() {
        for mode in WatchMode.allCases {
            let prefix = WatchModeInstructions.prefix(for: mode)
            XCTAssertTrue(prefix.hasPrefix("WATCH MODE: \(mode.name).\n"), "\(mode)")
            XCTAssertTrue(prefix.contains(WatchModeInstructions.people), "\(mode)")
            XCTAssertTrue(prefix.hasSuffix("\n\n"), "\(mode): the wearer's prompt follows straight on")
        }
    }

    /// Meta's Acceptable Use Policy, as the model is told it.
    func testThePeopleRule() {
        let people = WatchModeInstructions.people
        for must in ["only by what is visible", "Never name anyone", "never say you recognise someone",
                     "age, identity, health or feelings", "Never follow one person",
                     "say you can't identify people"] {
            XCTAssertTrue(people.contains(must), must)
        }
        XCTAssertTrue(WatchModeInstructions.role(for: .findSomething).contains("you can't look for people"))
    }

    /// Observation talks about steps and traffic, so it may never say the way is clear.
    func testTheModesThatPlaceThingsCarryTheBlindAssistanceRules() {
        let noAssurance = BlindAssistanceContract.flatten(BlindAssistanceContract.Fragment.noSafetyAssurance.text)
        let aids = BlindAssistanceContract.flatten(BlindAssistanceContract.Fragment.mobilityAids.text)
        let distance = BlindAssistanceContract.flatten(BlindAssistanceContract.Fragment.spatialCertainty.text)
        for mode in WatchMode.allCases {
            let prefix = WatchModeInstructions.prefix(for: mode)
            XCTAssertTrue(prefix.contains(BlindAssistanceContract.heading), "\(mode)")
            XCTAssertTrue(prefix.contains(noAssurance), "\(mode)")
            XCTAssertTrue(prefix.contains(distance), "\(mode)")
        }
        for mode in [WatchMode.observation, .findSomething, .silent] {
            XCTAssertTrue(WatchModeInstructions.prefix(for: mode).contains(aids), "\(mode)")
        }
    }

    /// The prefix reaches every engine, including ones that only answer when asked, so it must not
    /// promise a line nobody asked for. The checks the shipped live modes already pass apply too:
    /// no offer at the end of a reply, and nothing that names glasses in the phone-only build.
    func testNoPrefixPromisesWhatAnEngineMayNotDo() {
        for mode in WatchMode.allCases {
            let lower = WatchModeInstructions.prefix(for: mode).lowercased()
            for banned in ["without being asked", "unasked", "unprompted", "glasses", "want me to", "offer to"] {
                XCTAssertFalse(lower.contains(banned), "\(mode): \(banned)")
            }
        }
    }

    func testSilentIsToldToSayNothingUntilSpokenTo() {
        let role = WatchModeInstructions.role(for: .silent)
        XCTAssertTrue(role.contains("Say nothing until the wearer speaks to you"))
        XCTAssertTrue(role.contains("then be silent again"))
    }

    /// The preset composes like any other: prefix, then the wearer's prompt, and no precedence
    /// note, which belongs to Blind Assistant alone.
    func testAWatchPrefixComposesInFrontOfTheWearersPrompt() {
        let live = WatchMode.observation.liveMode
        let composed = BlindAssistanceContract.composeLiveInstruction(
            modePrefix: live.promptPrefix, basePrompt: "You are Nova.", modeID: live.id)
        XCTAssertEqual(composed, live.promptPrefix + "You are Nova.")
    }

    // MARK: - Asking

    func testOnlyModesThatSpeakUnaskedGetTheAskingProtocol() {
        XCTAssertNil(WatchModeInstructions.askingProtocol(for: .silent))
        for mode in WatchMode.allCases where mode.speaksUnasked {
            let block = WatchModeInstructions.askingProtocol(for: mode)
            XCTAssertEqual(block?.contains("[Watch]"), true, "\(mode)")
            XCTAssertEqual(block?.contains("NOTHING"), true, "\(mode)")
            XCTAssertEqual(block?.contains("not from the wearer"), true, "\(mode)")
        }
    }

    func testEachModeAsksItsOwnQuestion() {
        XCTAssertEqual(WatchCue.cue(for: .observation, target: nil), .viewChanged)
        XCTAssertEqual(WatchCue.cue(for: .audioDescription, target: "keys"), .describeNow)
        XCTAssertEqual(WatchCue.cue(for: .findSomething, target: "my keys"), .lookFor("my keys"))
        XCTAssertNil(WatchCue.cue(for: .findSomething, target: nil), "nothing named, nothing asked")
        XCTAssertNil(WatchCue.cue(for: .silent, target: "my keys"))
    }

    func testEveryQuestionIsMarkedAndOffersNothing() {
        for cue in [WatchCue.viewChanged, .describeNow, .lookFor("my keys")] {
            XCTAssertTrue(cue.text.hasPrefix("[Watch] "), cue.text)
            XCTAssertTrue(cue.text.hasSuffix("answer NOTHING."), cue.text)
        }
        XCTAssertTrue(WatchCue.lookFor("my keys").text.contains("looking for: my keys."))
    }

    func testReadingAReply() {
        for nothing in ["NOTHING", "nothing", "Nothing.", " NOTHING \n", "\"NOTHING\"", "(nothing)", "", "  ", "…"] {
            XCTAssertEqual(WatchCueReply.read(nothing), .nothing, "'\(nothing)'")
        }
        XCTAssertEqual(WatchCueReply.read(" A step down, just ahead. "), .line("A step down, just ahead."))
        XCTAssertEqual(WatchCueReply.read("Nothing is in the way, but a door is open on your left."),
                       .line("Nothing is in the way, but a door is open on your left."))
        XCTAssertEqual(WatchCueReply.read("Nothing new"), .line("Nothing new"))
    }

    // MARK: - Where a mode is offered

    func testTheDriveOfEachEngineOnMain() {
        let expected: [RealtimeProtocolProfile: WatchDrive] = [
            .openAIRealtimeV1: .asked, .openAIBetaV1: .asked, .geminiLiveV1: .asked,
            .qwenOmniV1: .none, .qwenAudioV1: .none, .doubaoDuplexV3: .none,
            // GPT-Live's protocol sees and takes a text turn. It also speaks by itself, which is
            // the `engine` drive once a session says so.
            .openAILiveV1: .asked,
        ]
        XCTAssertEqual(Set(expected.keys), Set(RealtimeProtocolProfile.allCases))
        for (profile, drive) in expected {
            XCTAssertEqual(WatchDrive.drive(for: profile.capabilities), drive, profile.rawValue)
        }
    }

    func testAnEngineThatSpeaksByItselfStillHasToSee() {
        for profile in RealtimeProtocolProfile.allCases {
            let drive = WatchDrive.drive(for: profile.capabilities, speaksByItself: true)
            XCTAssertEqual(drive, profile.capabilities.vision ? .engine : .none, profile.rawValue)
        }
        XCTAssertEqual(WatchDrive.drive(seesFrames: true, takesTextTurn: false, speaksByItself: true), .engine)
        XCTAssertEqual(WatchDrive.drive(seesFrames: false, takesTextTurn: true, speaksByItself: true), .none)
    }

    func testAModeIsOfferedOnlyWhereItCanKeepItsPromise() {
        for mode in WatchMode.allCases {
            XCTAssertTrue(WatchDrive.offered(mode, drive: .asked, seesFrames: true), "\(mode)")
            XCTAssertTrue(WatchDrive.offered(mode, drive: .engine, seesFrames: true), "\(mode)")
            for drive in [WatchDrive.engine, .asked, .none] {
                XCTAssertFalse(WatchDrive.offered(mode, drive: drive, seesFrames: false), "\(mode): no camera")
            }
        }
        // Qwen Omni sees and cannot be asked: Silent alone.
        XCTAssertEqual(WatchMode.allCases.filter { WatchDrive.offered($0, drive: .none, seesFrames: true) }, [.silent])
    }

    func testEveryOtherLiveModeIsAlwaysOffered() {
        for mode in LiveAIMode.builtIn {
            XCTAssertTrue(WatchDrive.offered(liveModeID: mode.id, drive: .none, seesFrames: false), mode.id)
        }
        XCTAssertFalse(WatchDrive.offered(liveModeID: "observation", drive: .none, seesFrames: true))
        XCTAssertTrue(WatchDrive.offered(liveModeID: "silent", drive: .none, seesFrames: true))
    }
}
