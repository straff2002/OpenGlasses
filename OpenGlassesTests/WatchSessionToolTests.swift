import XCTest
@testable import OpenGlasses

/// The tools a watch mode adds to its own session, and what the prompt says about them (Plan OR P1).
final class WatchSessionToolTests: XCTestCase {

    func testSilentHasNoToolsAndOnlyFindSomethingHasTheSearchTools() {
        XCTAssertEqual(WatchSessionTool.names(for: .silent), [])
        XCTAssertEqual(WatchSessionTool.names(for: .observation), ["watch_quiet", "watch_resume"])
        XCTAssertEqual(WatchSessionTool.names(for: .audioDescription), ["watch_quiet", "watch_resume"])
        XCTAssertEqual(WatchSessionTool.names(for: .findSomething),
                       ["watch_quiet", "watch_resume", "find_something", "stop_looking"])
    }

    func testEveryDeclarationHasWhatBothWireShapesNeed() {
        for mode in WatchMode.allCases {
            let declarations = WatchSessionTool.declarations(for: mode)
            XCTAssertEqual(declarations.compactMap { $0["name"] as? String }, WatchSessionTool.names(for: mode))
            for declaration in declarations {
                let name = declaration["name"] as? String ?? ""
                XCTAssertFalse((declaration["description"] as? String ?? "").isEmpty, name)
                let parameters = declaration["parameters"] as? [String: Any]
                XCTAssertEqual(parameters?["type"] as? String, "object", name)
                let properties = parameters?["properties"] as? [String: Any]
                XCTAssertFalse(properties?.isEmpty ?? true, "\(name): an object with no properties is refused")
            }
        }
    }

    func testOnlyTheSearchNeedsAnArgument() {
        for declaration in WatchSessionTool.declarations(for: .findSomething) {
            let name = declaration["name"] as? String ?? ""
            let parameters = declaration["parameters"] as? [String: Any]
            let required = parameters?["required"] as? [String]
            XCTAssertEqual(required, name == WatchSessionTool.find ? ["thing"] : nil, name)
        }
    }

    func testTheSearchToolSaysItIsNotForPeople() {
        let find = WatchSessionTool.declarations(for: .findSomething).first { $0["name"] as? String == WatchSessionTool.find }
        XCTAssertTrue((find?["description"] as? String ?? "").contains("does not look for people"))
    }

    func testACallIsReadFromItsNameAndArguments() {
        XCTAssertEqual(WatchSessionTool.call(name: "watch_quiet", args: [:], mode: .observation), .quiet)
        XCTAssertEqual(WatchSessionTool.call(name: "watch_resume", args: ["reason": "asked"], mode: .audioDescription), .resume)
        XCTAssertEqual(WatchSessionTool.call(name: "find_something", args: ["thing": "my keys"], mode: .findSomething),
                       .find("my keys"))
        XCTAssertEqual(WatchSessionTool.call(name: "stop_looking", args: [:], mode: .findSomething), .stopLooking)
    }

    func testAMissingOrMistypedThingIsAnEmptyName() {
        XCTAssertEqual(WatchSessionTool.call(name: "find_something", args: [:], mode: .findSomething), .find(""))
        XCTAssertEqual(WatchSessionTool.call(name: "find_something", args: ["thing": 4], mode: .findSomething), .find(""))
    }

    func testAToolTheModeDoesNotHaveIsNotRun() {
        XCTAssertNil(WatchSessionTool.call(name: "find_something", args: ["thing": "my keys"], mode: .observation))
        XCTAssertNil(WatchSessionTool.call(name: "stop_looking", args: [:], mode: .audioDescription))
        XCTAssertNil(WatchSessionTool.call(name: "watch_quiet", args: [:], mode: .silent))
        XCTAssertNil(WatchSessionTool.call(name: "end_live_session", args: [:], mode: .findSomething))
        XCTAssertNil(WatchSessionTool.call(name: "send_message", args: [:], mode: .findSomething))
    }

    // MARK: - What the prompt says

    func testThePromptNamesEachToolTheModeHasAndNoOther() {
        for mode in WatchMode.allCases {
            let text = WatchModeInstructions.toolProtocol(for: mode) ?? ""
            for name in [WatchSessionTool.quiet, WatchSessionTool.resume, WatchSessionTool.find, WatchSessionTool.stopLooking] {
                XCTAssertEqual(text.contains(name), WatchSessionTool.names(for: mode).contains(name), "\(mode): \(name)")
            }
        }
        XCTAssertNil(WatchModeInstructions.toolProtocol(for: .silent))
    }

    func testTheSessionBlockAddsOnlyWhatTheSessionCanDo() {
        XCTAssertNil(WatchModeInstructions.sessionBlock(for: .observation, drive: .none, takesTools: false))
        XCTAssertNil(WatchModeInstructions.sessionBlock(for: .silent, drive: .asked, takesTools: true))
        XCTAssertNil(WatchModeInstructions.sessionBlock(for: .silent, drive: .engine, takesTools: true))

        let asked = WatchModeInstructions.sessionBlock(for: .observation, drive: .asked, takesTools: false)
        XCTAssertEqual(asked, WatchModeInstructions.askingProtocol(for: .observation))

        let tools = WatchModeInstructions.sessionBlock(for: .observation, drive: .none, takesTools: true)
        XCTAssertEqual(tools, WatchModeInstructions.toolProtocol(for: .observation))

        let unasked = WatchModeInstructions.sessionBlock(for: .observation, drive: .engine, takesTools: false)
        XCTAssertEqual(unasked, WatchModeInstructions.unaskedProtocol(for: .observation))

        let both = WatchModeInstructions.sessionBlock(for: .findSomething, drive: .asked, takesTools: true) ?? ""
        XCTAssertTrue(both.contains("WATCH QUESTIONS:"))
        XCTAssertTrue(both.contains("WATCH CONTROLS:"))
    }

    /// The prefix promises no unasked line, so a model that speaks by itself is told here that it
    /// may, and when it keeps quiet. A model that is asked is never told so.
    func testOnlyAModelThatSpeaksByItselfIsGivenLeaveToSpeak() {
        for mode in WatchMode.allCases {
            let leave = WatchModeInstructions.unaskedProtocol(for: mode)
            XCTAssertEqual(leave != nil, mode.speaksUnasked, "\(mode)")
            for drive in [WatchDrive.asked, .none] {
                let block = WatchModeInstructions.sessionBlock(for: mode, drive: drive, takesTools: true) ?? ""
                XCTAssertFalse(block.contains("SPEAKING UNASKED:"), "\(mode) \(drive)")
            }
        }
        let observation = WatchModeInstructions.unaskedProtocol(for: .observation) ?? ""
        XCTAssertTrue(observation.contains("While nothing has changed, say nothing."))
        XCTAssertFalse(observation.contains("named a thing"))
        let finding = WatchModeInstructions.unaskedProtocol(for: .findSomething) ?? ""
        XCTAssertTrue(finding.contains("Until the wearer has named a thing to look for, say nothing unasked."))
    }

    func testAnEngineThatIsNotAskedIsNotToldAboutQuestions() {
        for drive in [WatchDrive.engine, .none] {
            let block = WatchModeInstructions.sessionBlock(for: .observation, drive: drive, takesTools: true) ?? ""
            XCTAssertFalse(block.contains(WatchModeInstructions.cueMarker), "\(drive)")
        }
    }

    func testTheSpokenLineIsHandedOverWordForWord() {
        let text = WatchModeInstructions.sayExactly("A door is ahead on your left.")
        XCTAssertTrue(text.hasPrefix(WatchModeInstructions.cueMarker))
        XCTAssertTrue(text.contains("\"A door is ahead on your left.\""))
    }

    func testNothingTheModelIsToldSaysGlassesOrEndsOnAnOffer() {
        var texts: [String] = [WatchModeInstructions.searchNote("keys"), WatchModeInstructions.searchEndedNote,
                               WatchSessionTool.Result.quiet, WatchSessionTool.Result.resumed,
                               WatchSessionTool.Result.askWhat, WatchSessionTool.Result.noPeople,
                               WatchSessionTool.Result.stopped, WatchSessionTool.Result.looking("keys")]
        texts += WatchMode.allCases.compactMap(WatchModeInstructions.toolProtocol(for:))
        for text in texts {
            let lowered = text.lowercased()
            XCTAssertFalse(lowered.contains("glasses"), text)
            XCTAssertFalse(lowered.contains("want me to"), text)
            XCTAssertFalse(lowered.contains("offer to"), text)
        }
    }
}
