import XCTest
@testable import OpenGlasses

/// "Stop", "quiet" and the words that steer a search, in a watch mode (Plan OR §3).
final class WatchQuietCommandTests: XCTestCase {

    // MARK: - Reading a line

    func testQuiet() {
        for line in ["stop", "Stop.", "Quiet!", "be quiet", "stop talking", "that's enough", "That\u{2019}s enough.",
                     "okay, stop", "stop please", "quiet now, thank you", "shush", "enough"] {
            XCTAssertEqual(WatchQuietCommand.read(line), .quiet, line)
        }
    }

    func testResume() {
        for line in ["carry on", "Keep going.", "continue", "you can talk again", "you can talk now",
                     "okay, start describing again please"] {
            XCTAssertEqual(WatchQuietCommand.read(line), .resume, line)
        }
    }

    func testSteeringASearch() {
        XCTAssertEqual(WatchQuietCommand.read("stop looking"), .stopLooking)
        XCTAssertEqual(WatchQuietCommand.read("Never mind."), .stopLooking)
        XCTAssertEqual(WatchQuietCommand.read("I've got it, thanks"), .haveIt)
        XCTAssertEqual(WatchQuietCommand.read("found them"), .haveIt)
        XCTAssertEqual(WatchQuietCommand.read("that's not it"), .keepLooking)
        XCTAssertEqual(WatchQuietCommand.read("keep looking please"), .keepLooking)
    }

    func testTheAssistantsNameMayComeBeforeOrAfter() {
        XCTAssertEqual(WatchQuietCommand.read("Hey Avenkin, stop", names: ["Avenkin"]), .quiet)
        XCTAssertEqual(WatchQuietCommand.read("quiet, Nova Prime", names: ["Nova Prime"]), .quiet)
        XCTAssertNil(WatchQuietCommand.read("Avenkin, stop"), "a name nobody gave is not ignored")
    }

    /// A sentence that only contains a command goes to the model.
    func testASentenceIsNotACommand() {
        for line in ["tell him to be quiet", "why did it stop", "stop the music", "can you stop describing the wall",
                     "it's very quiet in here", "carry on down the road", "I found it hard to hear",
                     "that's enough for the recipe, what's next", "don't stop", "", "please", "thank you",
                     "okay", "stop stop stop"] {
            XCTAssertNil(WatchQuietCommand.read(line), line)
        }
    }

    func testNoPhraseBelongsToTwoCommands() {
        var seen: [String: WatchQuietCommand] = [:]
        for command in WatchQuietCommand.allCases {
            for phrase in command.phrases {
                XCTAssertNil(seen[phrase], "\(phrase) is both \(String(describing: seen[phrase])) and \(command)")
                seen[phrase] = command
                XCTAssertEqual(WatchQuietCommand.read(phrase), command, phrase)
                XCTAssertEqual(WatchQuietCommand.normalised(phrase).joined(separator: " "), phrase,
                               "phrases are stored as they are compared")
            }
        }
    }

    // MARK: - What a command does

    func testQuietCutsTheLineHoldsTheGateAndEndsASearchWithoutAWord() {
        XCTAssertEqual(WatchQuietCommand.quiet.effects(assistantSpeaking: true),
                       [.cutSpeech, .holdUnasked, .search(.silenced),
                        .noteForModel(WatchModeInstructions.quietNote), .confirmSound])
        XCTAssertEqual(WatchQuietCommand.quiet.effects(assistantSpeaking: false).first, .holdUnasked,
                       "nothing to cut")
    }

    func testResumeReleasesTheGate() {
        XCTAssertEqual(WatchQuietCommand.resume.effects(assistantSpeaking: false),
                       [.releaseUnasked, .noteForModel(WatchModeInstructions.resumeNote), .confirmSound])
    }

    func testSearchCommandsReachTheSearchAndLeaveTheGateAlone() {
        let table: [(WatchQuietCommand, ObjectSearch.Event)] = [
            (.stopLooking, .stopAsked), (.haveIt, .haveIt), (.keepLooking, .keepLooking),
        ]
        for (command, event) in table {
            let effects = command.effects(assistantSpeaking: true)
            XCTAssertEqual(effects.first, .cutSpeech, "\(command)")
            XCTAssertTrue(effects.contains(.search(event)), "\(command)")
            XCTAssertFalse(effects.contains(.holdUnasked), "\(command)")
            XCTAssertFalse(effects.contains(.releaseUnasked), "\(command)")
        }
    }

    /// Quiet, carried out: the gate holds and the search is over.
    func testQuietAppliedToAGateAndASearch() {
        var gate = UnaskedSpeechGate(mode: .findSomething)
        var search = ObjectSearch()
        _ = search.handle(.named("my keys"), at: 0)
        var spoken: [ObjectSearch.Line] = []
        for effect in WatchQuietCommand.quiet.effects(assistantSpeaking: false) {
            switch effect {
            case .holdUnasked: gate.quiet()
            case .releaseUnasked: gate.resume()
            case .search(let event):
                for case .say(let line) in search.handle(event, at: 10) { spoken.append(line) }
            case .cutSpeech, .confirmSound, .noteForModel: break
            }
        }
        XCTAssertTrue(gate.isQuiet)
        XCTAssertFalse(search.isLooking)
        XCTAssertEqual(spoken, [])
    }

    func testTheWearerSpeakingCutsOffALineNobodyAskedFor() {
        XCTAssertEqual(WatchQuietCommand.wearerBeganSpeaking(unaskedLinePlaying: true), [.cutSpeech])
        XCTAssertEqual(WatchQuietCommand.wearerBeganSpeaking(unaskedLinePlaying: false), [])
    }
}
