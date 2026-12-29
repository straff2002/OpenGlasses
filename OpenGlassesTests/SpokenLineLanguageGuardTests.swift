import XCTest
@testable import OpenGlasses

/// The app's own spoken lines are said in the app's language.
///
/// A phone set to Korean showed the app in Korean and heard the model answer in Korean, but every
/// line the app said for itself (the model-switch notice, the lifecycle cues, a recording that
/// stopped, a refused request) came out in English, read by an English voice. Those lines were
/// English string literals handed to the speech service as a plain `String`: nothing looked them
/// up in `Localizable.xcstrings`, so they never had a translation to show. The voice then followed
/// the text (`TTSVoiceResolver.voiceForReply` switches to a voice for the language it detects),
/// so the line was English in words and in accent.
///
/// The rule: a line the app speaks for itself is a `String(localized:)`, resolved through the same
/// catalog and the same bundle as the app's own screens, so it is in whatever language the screens
/// are in. Two checks hold it, reading the sources the way `SpeechSourceGuardTests` does:
///
/// - no call to the speech service, or to a seam that speaks, passes a bare literal;
/// - the files that build the switch, status, lifecycle and error lines hold no bare sentence,
///   except the names and model-facing text listed below, each with its reason.
final class SpokenLineLanguageGuardTests: XCTestCase {

    // MARK: - Call sites

    /// The speech service's entry points, and the seams that forward to them (`seams.speak`,
    /// `deps.announce`, `TurnAnnouncement.announce`, the first-aid `announce(text:)`).
    private static let speakingCalls: Set<String> = ["speak", "speakReporting", "speakStreaming", "announce"]

    func testNoSpokenLineIsABareLiteral() {
        var offenders: [String] = []
        for file in SourceTree.appSources() {
            guard Self.speakingCalls.contains(where: { file.mentions($0 + "(") }) else { continue }
            for call in SwiftLiteralScanner.calls(named: Self.speakingCalls, in: file.text) {
                let bare = call.firstArgumentLiterals.filter { !$0.isLocalized && $0.hasLetters }
                guard let first = bare.first else { continue }
                offenders.append("\(file.path):\(first.line) \(call.name)(\"\(first.text.prefix(60))\")")
            }
        }
        XCTAssertEqual(offenders, [], """
            A spoken line passed as a bare literal is never looked up in the catalog, so it is said \
            in English on every phone. Wrap it in String(localized:).
            """)
    }

    // MARK: - Line builders

    /// The pure types that word the switch notices, status notices, lifecycle cues and error lines.
    /// Whole files: everything in them that reads as a sentence is said to the wearer, apart from
    /// `notSpoken` below.
    private static let lineBuilders: [String] = [
        "Services/ModelSwitchNarrator.swift",
        "Services/SpokenErrorPolicy.swift",
        "Services/CredentialGap.swift",
        "Services/LLM/PerMinuteFit.swift",
        "Services/HopAfterTools.swift",
        "Services/Accessibility/AudibleLifecyclePolicy.swift",
        "Services/Accessibility/SessionAnnouncementPolicy.swift",
        "Services/Flow/BlindAssistantLaunchPolicy.swift",
        "Services/Flow/LiveControl.swift",
        "Services/Flow/LiveCuePolicy.swift",
        "Services/Live/LiveCameraAbsence.swift",
        "Services/Live/LockedSessionPolicy.swift",
        "Services/Offline/Handoff/HandoffAnnouncer.swift",
    ]

    /// Literals in those files that are not said to the wearer in their own words, by the start of
    /// their text. A name stays a name in every language; text for the model is the model's.
    private static let notSpoken: [String: Set<String>] = [
        // Read, not said: markers `looksHuman` looks for in an error's own description.
        "Services/SpokenErrorPolicy.swift": ["Error Domain"],
        // Product names.
        "Services/CredentialGap.swift": ["Apple Intelligence"],
        "Services/Flow/BlindAssistantLaunchPolicy.swift": ["OpenAI-compatible Realtime"],
        // What the next model is told about the tools another model already ran: the model's
        // input, not the wearer's, and kept in the language the system prompt is written in.
        "Services/HopAfterTools.swift": [
            " [cut short to fit",
            "Already fetched this turn",
            "\\n(\\(omitted) more",
        ],
        // What a live model is told about the camera: its instructions, in the language the rest
        // of them are written in. The wearer's line inside each one is localised.
        "Services/Live/LiveCameraAbsence.swift": [
            "This session has no camera",
            "Camera startup failed",
            "The camera did not start",
            "Camera images have stopped arriving",
            "Camera images are paused",
            "The camera stopped while the phone was locked",
        ],
    ]

    func testLineBuildersSpeakThroughTheCatalog() throws {
        var offenders: [String] = []
        for path in Self.lineBuilders {
            let file = try XCTUnwrap(SourceTree.appSource(path), "\(path) moved: update lineBuilders")
            let allowed = Self.notSpoken[path] ?? []
            for literal in SwiftLiteralScanner.literals(in: file.text)
            where !literal.isLocalized && !literal.isComparison && literal.hasWords
                && !allowed.contains(where: { literal.text.hasPrefix($0) }) {
                offenders.append("\(path):\(literal.line) \"\(literal.text.prefix(70))\"")
            }
        }
        XCTAssertEqual(offenders, [], """
            These files word lines the app speaks. A bare sentence in them is said in English on a \
            phone set to any other language: wrap it in String(localized:), or list it in notSpoken \
            with the reason it is not said.
            """)
    }

    // MARK: - The scanner checks itself

    func testScannerFindsBareAndLocalizedLiterals() {
        let code = #"""
            // speak("in a comment")
            await speechService.speak("Goodbye!", source: .acknowledgement)
            await speechService.speak(String(localized: "Goodbye!"), source: .acknowledgement)
            await seams.speak(done ? "All done here." : String(localized: "Still going."))
            let line = "Heads up — \(reason == "x" ? "one thing" : "another")."
            if provider == "ChatGPT" { }
            guard message["tool_calls"] == nil, let id = values["session.id"] else { return }
            let reason = "Sorry, I couldn't take a photo."
            """#
        let calls = SwiftLiteralScanner.calls(named: ["speak"], in: code)
        XCTAssertEqual(calls.count, 3, "the commented call is not a call")
        XCTAssertEqual(calls.map { $0.firstArgumentLiterals.filter { !$0.isLocalized }.map(\.text) },
                       [["Goodbye!"], [], ["All done here."]])
        XCTAssertEqual(calls.map { $0.firstArgumentLiterals.first?.line }, [2, 3, 4])

        let all = SwiftLiteralScanner.literals(in: code)
        let heads = all.first { $0.text.hasPrefix("Heads up") }
        XCTAssertEqual(heads?.text, #"Heads up — \(reason == "x" ? "one thing" : "another")."#,
                       "an interpolation's own literals stay inside the outer one")
        XCTAssertEqual(all.first { $0.text == "ChatGPT" }?.isComparison, true)
        XCTAssertFalse(all.contains { $0.text == "in a comment" })
        XCTAssertEqual(all.filter(\.hasWords).map(\.text).sorted(),
                       ["All done here.", "Heads up — \\(reason == \"x\" ? \"one thing\" : \"another\").",
                        "Sorry, I couldn't take a photo.", "Still going."],
                       "identifiers and key paths are not sentences; a contraction still is")
    }
}

/// Reads Swift string literals and calls out of source text, skipping comments. Small on purpose:
/// it knows single-line and multi-line literals, escapes and interpolation (whose own literals stay
/// inside the outer one), and nothing else of the grammar.
enum SwiftLiteralScanner {

    struct Literal: Equatable {
        /// The text between the quotes, escapes and interpolations as written.
        let text: String
        let line: Int
        /// The argument of `String(localized:)` or `LocalizedStringResource`, so the catalog has it.
        let isLocalized: Bool
        /// Compared against (`== "ChatGPT"`), not said.
        let isComparison: Bool

        /// The words as written, with each interpolation taken out: `"Heads up — \(reason)."` is
        /// `"Heads up — ."`.
        var prose: String {
            var result = ""
            var depth = 0
            var characters = text.makeIterator()
            var previous: Character?
            while let character = characters.next() {
                defer { previous = character }
                if depth > 0 {
                    if character == "(" { depth += 1 }
                    if character == ")" { depth -= 1 }
                    continue
                }
                if character == "(", previous == "\\" {
                    result.removeLast()
                    depth = 1
                    continue
                }
                result.append(character)
            }
            return result
        }

        /// Two words of letters with whitespace between them: a sentence, not an identifier
        /// (`tool_calls`), a key path, a symbol or a format.
        var hasWords: Bool {
            prose.range(of: #"[A-Za-z]{2,}\S*\s+\S*?[A-Za-z]{2,}"#, options: .regularExpression) != nil
        }

        /// Any word at all ("Goodbye!"): enough for a line handed straight to the speaker.
        var hasLetters: Bool {
            prose.range(of: #"[A-Za-z]{2,}"#, options: .regularExpression) != nil
        }
    }

    struct Call {
        let name: String
        let line: Int
        /// The literals in the call's first argument.
        let firstArgumentLiterals: [Literal]
    }

    /// Every top-level literal in `code`.
    static func literals(in code: String) -> [Literal] {
        scan(Array(code)).literals.map { $0.literal }
    }

    /// Every call to one of `names` (a bare call or a member call, not a declaration), with the
    /// literals in its first argument.
    static func calls(named names: Set<String>, in code: String) -> [Call] {
        let characters = Array(code)
        let scanned = scan(characters)
        var calls: [Call] = []
        for opening in scanned.openParentheses {
            // The identifier right before the parenthesis.
            var start = opening
            while start > 0, isIdentifier(characters[start - 1]) { start -= 1 }
            guard start < opening else { continue }
            let name = String(characters[start..<opening])
            guard names.contains(name) else { continue }
            // Not `func speak(`.
            let before = String(characters[max(0, start - 5)..<start])
            if before.hasSuffix("func ") { continue }
            let end = scanned.firstArgumentEnd[opening] ?? characters.count
            let literals = scanned.literals.filter { $0.offset > opening && $0.offset < end }.map { $0.literal }
            calls.append(Call(name: name, line: scanned.lineOf(opening), firstArgumentLiterals: literals))
        }
        return calls
    }

    // MARK: - The scan

    private struct Scanned {
        var literals: [(offset: Int, literal: Literal)] = []
        /// Offsets of every `(` in code, outside literals and comments.
        var openParentheses: [Int] = []
        /// For each `(`: the offset of its first top-level `,` or its matching `)`.
        var firstArgumentEnd: [Int: Int] = [:]
        var lineStarts: [Int] = [0]

        func lineOf(_ offset: Int) -> Int {
            var low = 0, high = lineStarts.count - 1
            while low < high {
                let mid = (low + high + 1) / 2
                if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
            }
            return low + 1
        }
    }

    private static func isIdentifier(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func scan(_ text: [Character]) -> Scanned {
        var scanned = Scanned()
        for (offset, character) in text.enumerated() where character == "\n" {
            scanned.lineStarts.append(offset + 1)
        }
        // Open brackets, each with whether a top-level comma has closed its first argument.
        var stack: [(offset: Int, isParenthesis: Bool, firstClosed: Bool)] = []
        var index = 0
        while index < text.count {
            let character = text[index]
            if character == "/", index + 1 < text.count, text[index + 1] == "/" {
                while index < text.count, text[index] != "\n" { index += 1 }
                continue
            }
            if character == "/", index + 1 < text.count, text[index + 1] == "*" {
                index += 2
                while index + 1 < text.count, !(text[index] == "*" && text[index + 1] == "/") { index += 1 }
                index += 2
                continue
            }
            if character == "\"" || (character == "#" && index + 1 < text.count && text[index + 1] == "\"") {
                let start = index
                let (body, end) = readLiteral(text, from: index)
                let before = String(text[max(0, start - 40)..<start])
                let trimmed = before.trimmingCharacters(in: .whitespacesAndNewlines)
                let localized = trimmed.hasSuffix("localized:") || trimmed.hasSuffix("LocalizedStringResource(")
                    || trimmed.hasSuffix("comment:")
                let comparison = trimmed.hasSuffix("==") || trimmed.hasSuffix("!=")
                scanned.literals.append((start, Literal(text: body, line: scanned.lineOf(start),
                                                        isLocalized: localized, isComparison: comparison)))
                index = end
                continue
            }
            switch character {
            case "(":
                scanned.openParentheses.append(index)
                stack.append((index, true, false))
            case "[", "{":
                stack.append((index, false, false))
            case ")", "]", "}":
                if let top = stack.popLast(), top.isParenthesis, !top.firstClosed {
                    scanned.firstArgumentEnd[top.offset] = index
                }
            case ",":
                if let top = stack.last, top.isParenthesis, !top.firstClosed {
                    scanned.firstArgumentEnd[top.offset] = index
                    stack[stack.count - 1].firstClosed = true
                }
            default:
                break
            }
            index += 1
        }
        return scanned
    }

    /// The literal starting at `start` (a `"`, `"""` or `#"`), and the offset just past it.
    private static func readLiteral(_ text: [Character], from start: Int) -> (String, Int) {
        var index = start
        var hashes = 0
        while index < text.count, text[index] == "#" { hashes += 1; index += 1 }
        let multiline = index + 2 < text.count && text[index + 1] == "\"" && text[index + 2] == "\""
        let quotes = multiline ? 3 : 1
        index += quotes
        let bodyStart = index
        var depth = 0   // interpolation depth
        while index < text.count {
            let character = text[index]
            if depth > 0 {
                if character == "\"" {
                    // A literal inside the interpolation: skip it whole.
                    index = readLiteral(text, from: index).1
                    continue
                }
                if character == "(" { depth += 1 }
                if character == ")" { depth -= 1 }
                index += 1
                continue
            }
            if character == "\\", hashes == 0, index + 1 < text.count {
                if text[index + 1] == "(" { depth = 1; index += 2; continue }
                index += 2
                continue
            }
            if character == "\"" {
                let closesQuotes = (0..<quotes).allSatisfy { index + $0 < text.count && text[index + $0] == "\"" }
                let closesHashes = (0..<hashes).allSatisfy {
                    index + quotes + $0 < text.count && text[index + quotes + $0] == "#"
                }
                if closesQuotes && closesHashes {
                    return (String(text[bodyStart..<index]), index + quotes + hashes)
                }
            }
            if character == "\n", !multiline { return (String(text[bodyStart..<index]), index) }
            index += 1
        }
        return (String(text[bodyStart..<min(index, text.count)]), text.count)
    }
}
