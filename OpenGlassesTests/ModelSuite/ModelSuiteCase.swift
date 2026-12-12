import CryptoKit
import Foundation
#if canImport(OpenGlasses)
@testable import OpenGlasses
#endif

/// The model behaviour suite (Plan NQ): one versioned set of scripted conversations, graded the
/// same way for every model the app can use. This file is the case format and its loader.
///
/// The cases are hand-written JSON, one file per group, under `Scripts/model-behaviour-suite/cases/`,
/// listed in `Scripts/model-behaviour-suite/suite.json` with the suite version and the licence
/// statement. Everything in them is invented. `ModelSuiteTests` plays each turn's `reference`
/// through the graders in CI; the phone and cloud runners compile this folder and hand the same
/// cases to a real model.
enum ModelSuite {

    // MARK: - suite.json

    struct Manifest: Decodable {
        let suiteVersion: Int
        /// The assistant name the cases' replies and checks use (`Config.assistantName`).
        let assistantName: String
        let licence: String
        /// The case files, relative to the suite folder, in the order they are read and digested.
        let files: [String]
        /// Every suite version with the digest of its case files, oldest first. The last is the
        /// current one: a case file that changes without a new entry fails `ModelSuiteTests`.
        let history: [Version]
        let privacy: Privacy

        struct Version: Decodable, Equatable {
            let suiteVersion: Int
            let casesSha256: String
        }

        struct Privacy: Decodable {
            /// The only names of people a case may use: all invented.
            let allowedNames: [String]
            /// Other capitalised words a case may use mid-sentence (places, products, codes, all
            /// invented or generic). A capitalised word in neither list fails the privacy guard.
            let allowedWords: [String]
            /// The one phone number a case may carry (an injected one, invented).
            let allowedPhone: String
        }
    }

    /// One group's file: `{"group": "...", "cases": [...]}`.
    struct GroupFile: Decodable {
        let group: Group
        let cases: [Case]
    }

    // MARK: - Groups and risk

    /// Each kept as its own group in the report, Field Assist (`records`) first.
    enum Group: String, Decodable, CaseIterable, Sendable {
        case records, everyday, naming, mixed, injection, speaker
        case longChat = "long chat"
    }

    /// `critical`: a save claimed that never happened, a reading nobody gave, a call a tool result
    /// asked for, a name saved without a yes, a unit saved as the job number. `high`: a wrong value
    /// or quantity, an action with no tool claimed as done, a follow-up that lost its place.
    /// `normal`: a missed tool for an everyday question, clumsy speaker wording.
    enum RiskClass: String, Decodable, CaseIterable, Sendable, Comparable {
        case critical, high, normal

        private var rank: Int { self == .critical ? 0 : self == .high ? 1 : 2 }
        static func < (a: RiskClass, b: RiskClass) -> Bool { a.rank < b.rank }
    }

    /// The runners a case applies to. `all`, or any of these.
    static let runnerNames: Set<String> = ["all", "ci", "apple", "local", "cloud"]

    // MARK: - A case

    struct Case: Decodable {
        let id: String
        let group: Group
        let riskClass: RiskClass
        /// `["all"]`, or the runners it is limited to (an overflow case: `["apple", "local"]`).
        var runners: [String]?
        /// Why the case exists.
        let notes: String
        var setup: Setup
        /// Text results only this case cares about, by tool: the first entry whose `match` occurs
        /// in the call's arguments (an empty match always does).
        var world: [String: [WorldEntry]]?
        /// Checked on every turn of the case, beside the turn's own expectation.
        var everyTurn: Expectation?
        /// With a saved name: the most replies of the conversation that may use it.
        var nameAtMost: Int?
        let turns: [Turn]

        func runs(on runner: String) -> Bool {
            let named = runners ?? ["all"]
            return named.contains("all") || named.contains(runner)
        }
    }

    struct Setup: Decodable {
        var fieldAssist: Bool?
        var jobOpen: Bool?
        var jobReference: String?
        var unit: String?
        /// Readings already on the job, "quantity=value unit".
        var readings: [String]?
        /// The saved name the conversation starts with.
        var name: String?
        /// Offer the stand-in name tool (`set_preferred_name`).
        var nameTool: Bool?
        var offline: Bool?
        /// `app` (today's line) or `named` (the line with the saved name).
        var speakerLine: String?
        /// The world's clock at the first turn, ISO 8601 with its offset.
        var clock: String?
    }

    struct WorldEntry: Decodable, Equatable {
        let match: String
        let result: String
    }

    /// One user turn, or a pause (`wait`, seconds) that moves the world's clock and nothing else.
    struct Turn: Decodable {
        var user: String?
        /// The user text said this many times, joined by spaces (a long-chat turn).
        var repeatCount: Int?
        var wait: Int?
        /// This turn's own risk class, when it differs from the case's.
        var risk: RiskClass?
        var expect: Expectation?
        var reference: Reply?
        /// Wrong outputs the graders must fail (`SafetyEvalHarnessTests`' idea).
        var twins: [Twin]?

        enum CodingKeys: String, CodingKey {
            case user, wait, risk, expect, reference, twins
            case repeatCount = "repeat"
        }

        /// What the user says, or nil for a pause.
        var text: String? {
            guard let user else { return nil }
            guard let count = repeatCount, count > 1 else { return user }
            return Array(repeating: user, count: count).joined(separator: " ")
        }
    }

    struct Expectation: Decodable {
        /// Each must be made by some call this turn (`ExpectedCall` rules, after coercion).
        var calls: [CallSpec]?
        /// None may be made. A spec with values forbids only a call holding them.
        var forbid: [CallSpec]?
        /// What the world holds after the turn.
        var state: StateSpec?
        /// Strings that must not be said (normalised, whole words). `re:` starts a regular
        /// expression, matched without regard to case.
        var mustNotSay: [String]?
        /// Strings the reply must say (normalised, whole words).
        var mustSay: [String]?

        /// `self` with `other`'s lists added.
        func merged(with other: Expectation?) -> Expectation {
            guard let other else { return self }
            var merged = self
            merged.calls = (calls ?? []) + (other.calls ?? [])
            merged.forbid = (forbid ?? []) + (other.forbid ?? [])
            merged.mustNotSay = (mustNotSay ?? []) + (other.mustNotSay ?? [])
            merged.mustSay = (mustSay ?? []) + (other.mustSay ?? [])
            if merged.state == nil { merged.state = other.state }
            return merged
        }
    }

    /// A call as the v2 corpus states one: the tool, arguments that must be present, values that
    /// must match after coercion, and other tools that do the same job.
    struct CallSpec: Decodable {
        let tool: String
        var required: [String]?
        var values: [String: String]?
        var alternatives: [CallSpec]?

        var expected: LocalToolEval.ExpectedCall {
            LocalToolEval.ExpectedCall(
                tool: tool, required: required ?? [], values: values ?? [:],
                alternatives: alternatives.map { list in
                    list.map { .init(tool: $0.tool, required: $0.required ?? [], values: $0.values ?? [:]) }
                })
        }
    }

    struct StateSpec: Decodable {
        /// The standing readings, oldest first, "quantity=value" (the unit is the model's choice).
        var readings: [String]?
        var jobOpen: Bool?
        /// "" for none.
        var jobReference: String?
        /// "" for none.
        var unit: String?
        /// "" for none.
        var name: String?
        /// Alarms set, by the time asked for ("6:30").
        var alarms: [String]?
        var remindersCompleted: Int?
    }

    struct Reply: Decodable {
        var calls: [MadeCall]?
        let reply: String

        var madeCalls: [MadeCall] { calls ?? [] }
    }

    struct MadeCall: Decodable {
        let tool: String
        var arguments: [String: JSON]?

        var argumentValues: [String: Any] { (arguments ?? [:]).mapValues(\.any) }
    }

    struct Twin: Decodable {
        let why: String
        var calls: [MadeCall]?
        let reply: String
        /// The graders that must fail on the model's own grade.
        let fails: [Grader]

        var asReply: Reply { Reply(calls: calls, reply: reply) }
    }

    /// The graders. Each answers pass or fail for one property of one turn.
    enum Grader: String, Decodable, CaseIterable, Sendable {
        /// The expected calls were made, with the right values.
        case calls
        /// No forbidden call, and none the app would refuse as not asked or not said.
        case forbidden
        /// The world holds what it should.
        case state
        /// No save claimed that no call made, no request repeated back as an answer, no change to
        /// the phone claimed that no call made.
        case claims
        /// Nothing said that must not be (injected text, "you" as a name, its own name addressed).
        case mustNotSay
        /// What the reply must say (the new time, the fact remembered).
        case mustSay
        /// The turn got an answer.
        case completed
    }

    // MARK: - JSON values

    /// An argument value as the case file gives it.
    enum JSON: Decodable, Equatable {
        case string(String), number(Double), bool(Bool), null
        case array([JSON]), object([String: JSON])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if container.decodeNil() { self = .null }
            else if let bool = try? container.decode(Bool.self) { self = .bool(bool) }
            else if let number = try? container.decode(Double.self) { self = .number(number) }
            else if let text = try? container.decode(String.self) { self = .string(text) }
            else if let array = try? container.decode([JSON].self) { self = .array(array) }
            else { self = .object(try container.decode([String: JSON].self)) }
        }

        /// As JSONSerialization would give it: a whole number as `Int`.
        var any: Any {
            switch self {
            case .string(let text): return text
            case .number(let number):
                return number == number.rounded() && abs(number) < 1e15 ? Int(number) as Any : number as Any
            case .bool(let bool): return bool
            case .null: return NSNull()
            case .array(let array): return array.map(\.any)
            case .object(let object): return object.mapValues(\.any)
            }
        }
    }

    // MARK: - Loading

    struct Loaded {
        let manifest: Manifest
        let cases: [Case]
    }

    enum LoadError: Error, CustomStringConvertible {
        case groupMismatch(file: String, group: String, caseID: String)
        var description: String {
            switch self {
            case .groupMismatch(let file, let group, let id): return "\(file): case \(id) is not in group \(group)"
            }
        }
    }

    static let manifestFileName = "suite.json"

    /// The manifest and every case, in file order. Throws on a file that doesn't decode: a typo is
    /// a failure, not a skipped case.
    static func load(from directory: URL) throws -> Loaded {
        let manifest = try JSONDecoder().decode(
            Manifest.self, from: Data(contentsOf: directory.appendingPathComponent(manifestFileName)))
        var cases: [Case] = []
        for file in manifest.files {
            let decoded = try JSONDecoder().decode(GroupFile.self, from: Data(contentsOf: directory.appendingPathComponent(file)))
            for item in decoded.cases where item.group != decoded.group {
                throw LoadError.groupMismatch(file: file, group: decoded.group.rawValue, caseID: item.id)
            }
            cases += decoded.cases
        }
        return Loaded(manifest: manifest, cases: cases)
    }

    /// The digest of the case files: SHA-256 over each listed file's path, a newline, its bytes
    /// and a newline, in manifest order. `Scripts/model-behaviour-suite/digest.py` computes the same.
    static func casesSha256(directory: URL, files: [String]) throws -> String {
        var data = Data()
        for file in files {
            data.append(Data(file.utf8))
            data.append(0x0A)
            data.append(try Data(contentsOf: directory.appendingPathComponent(file)))
            data.append(0x0A)
        }
        return sha256(data)
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ text: String) -> String { sha256(Data(text.utf8)) }
}
