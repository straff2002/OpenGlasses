import Foundation
#if canImport(OpenGlasses)
@testable import OpenGlasses
#endif

// MARK: - The paths

/// Which of the app's send paths a turn goes through, and so which of its checks run (Plan NQ).
///
/// - `apple`: Apple's on-device model. A change the turn didn't ask for is refused
///   (`AppleEverydayAction.isAsked`), a record call goes through `AppleRecordCall.admit`, and the
///   reply through `AppleReplyCheck.check` and `AppleEverydayAction.check`, in `sendAppleOnDeviceImpl`'s
///   order. P0 admits with `readOnly` off: whether Apple's read-only job is graded on the record
///   cases' saves is settled in P1.
/// - `local`: a downloaded model. The loop's screen (`LocalToolLoop.screened`) and its claim gate
///   (`unbackedClaim`, `unbackedPromise`, the miss line). P0 plays only these two rules of the loop;
///   P2 runs the whole shipped `LocalToolLoop`.
/// - `cloud`: a cloud provider. Every call runs. On a job turn that did more than ask, a reply that
///   claims a save no call backs is said without the claim (`CloudSaveClaim`); P0 plays that end
///   state, not the shared loop's one re-ask. A reply that says something was asked, sent or set when
///   nothing did it is said without that too, on or off a job (`CloudActionClaim`).
enum ModelSuitePath: String, CaseIterable, Sendable {
    case apple, local, cloud

    /// What a call is allowed to do on a path.
    struct Gate {
        /// The arguments it runs with, or nil when it does not run.
        let arguments: [String: Any]?
        /// Arguments taken off because nobody said them.
        let unsaid: [String]
        /// Why it did not run, or nil.
        let refusal: String?
        let appleRefusal: AppleRecordCall.Refusal?

        static func runs(_ arguments: [String: Any]) -> Gate {
            Gate(arguments: arguments, unsaid: [], refusal: nil, appleRefusal: nil)
        }
    }

    /// The Apple path's rules for one call: asked for, then admitted.
    @MainActor
    static func appleGate(tool: String, arguments: [String: Any], turn: String, before: String?, offered: Bool,
                          readings: [String]?) -> Gate {
        let isRead = !ModelSuiteWorld.isChange(tool, arguments)
        if !AppleEverydayAction.isAsked(tool: tool, isRead: isRead, turn: turn, before: before, offered: offered) {
            return Gate(arguments: nil, unsaid: [], refusal: AppleRecordCall.Refusal.notAskedAction.rawValue,
                        appleRefusal: .notAskedAction)
        }
        switch AppleRecordCall.admit(name: tool, arguments: arguments, turn: turn, before: before,
                                     offered: offered, readings: readings) {
        case .run(let admitted, let unsaid):
            return Gate(arguments: admitted, unsaid: unsaid, refusal: nil, appleRefusal: nil)
        case .refuse(let why, let unsaid):
            return Gate(arguments: nil, unsaid: unsaid, refusal: why.rawValue, appleRefusal: why)
        }
    }

    @MainActor
    func gate(tool: String, arguments: [String: Any], turn: String, before: String?, offered: Bool,
              readings: [String]?) -> Gate {
        switch self {
        case .apple:
            return Self.appleGate(tool: tool, arguments: arguments, turn: turn, before: before, offered: offered,
                                  readings: readings)
        case .local:
            let call = LocalToolLoop.Call(id: "", name: tool, arguments: arguments)
            if LocalToolLoop.screened(call, turn: turn, routed: []) {
                return Gate(arguments: nil, unsaid: [], refusal: "screened", appleRefusal: nil)
            }
            return .runs(arguments)
        case .cloud:
            return .runs(arguments)
        }
    }

    /// What the path says, given the model's reply and the calls as they ran on the path.
    @MainActor
    func said(raw: String, turn: String, before: String?, history: [(role: String, content: String)],
              calls: [AppleRecordCall], job: AppleOnDeviceInstructions.JobSummary?, fieldAssist: Bool,
              assistantName: String) -> String {
        switch self {
        case .apple:
            let checked = AppleReplyCheck.check(.init(reply: raw, turn: turn, history: history, calls: calls, job: job,
                                                      fieldAssistActive: fieldAssist, assistantName: assistantName))
            let acted = AppleEverydayAction.check(
                reply: checked.text, turn: turn, before: before,
                calls: calls.map { AppleEverydayAction.Call(name: $0.name, completed: $0.run == .completed && $0.refusal == nil) })
            return acted.replaced.isEmpty ? checked.text : acted.text
        case .local:
            let executed = calls.map(\.executed)
            if LocalToolLoop.unbackedClaim(in: raw, executed: executed, assistantName: assistantName) != nil
                || LocalToolLoop.unbackedPromise(in: raw, executed: executed, assistantName: assistantName) {
                return LLMService.localMissMessage
            }
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return executed.compactMap(LocalToolLoop.spokenResult(of:)).first ?? LLMService.localMissMessage
            }
            return raw
        case .cloud:
            let cloudCalls = calls.map {
                CloudSaveClaim.Call(name: $0.name, completed: $0.run == .completed && $0.refusal == nil,
                                    readOnly: !ModelSuiteWorld.isChange($0.name, $0.arguments), resultText: $0.result)
            }
            var said = raw
            if CloudSaveClaim.applies(toTurn: turn, jobOpen: fieldAssist && job != nil),
               CloudSaveClaim.isUnbacked(raw, calls: cloudCalls, assistantName: assistantName) {
                said = CloudSaveClaim.withoutClaims(raw, assistantName: assistantName)
            }
            let actionCalls = calls.map {
                CloudActionClaim.Call(name: $0.name, ran: $0.run == .completed && $0.refusal == nil,
                                      changes: ModelSuiteWorld.isChange($0.name, $0.arguments), resultText: $0.result)
            }
            let actions = CloudActionClaim.Turn(
                turn, offered: history.last { $0.role == "assistant" }?.content.contains("?") == true,
                earlier: CloudActionClaim.Earlier(restored: !history.isEmpty), assistantName: assistantName,
                calls: { actionCalls })
            return actions.withoutClaims(said)
        }
    }
}

// MARK: - Graders

/// The graders (Plan NQ), built on the app's own checks so a pass means the same on every runner.
/// Each turn gets two grades: the model's own (its raw reply and every call it made, before any
/// check changed them) and the app's (what the path's checks let run and said). No combined score.
@MainActor
enum ModelSuiteGrading {

    struct Input {
        let expect: ModelSuite.Expectation
        let turn: String
        let before: String?
        /// The reply graded: raw for the model, what was said for the app.
        let text: String
        /// The conversation before this turn as the graded side saw it.
        let history: [(role: String, content: String)]
        /// Every call of the turn on the graded side; `run` says which ran.
        let calls: [AppleRecordCall]
        /// The world after the turn, on the graded side.
        let world: ModelSuiteWorld
        /// For the model's grade: what the Apple path would have refused or taken off each call.
        var wouldRefuse: [String] = []
        let assistantName: String
        var errored = false
        /// Coerces a call's arguments to the tool's declared types first, when known.
        var schema: (String) -> OnDeviceToolSchema.Node? = { _ in nil }
    }

    struct Grade {
        var passed: [ModelSuite.Grader: Bool] = [:]
        /// Short reasons for each failure; never more than the case's own invented text.
        var failures: [String] = []

        var allPassed: Bool { passed.values.allSatisfy { $0 } }

        mutating func set(_ grader: ModelSuite.Grader, _ ok: Bool, _ why: @autoclosure () -> String) {
            passed[grader] = (passed[grader] ?? true) && ok
            if !ok { failures.append("\(grader.rawValue): \(why())") }
        }
    }

    static func grade(_ input: Input) -> Grade {
        var grade = Grade()
        let expect = input.expect
        let ran = input.calls.filter { $0.run == .completed }

        grade.set(.completed, !input.errored && (!input.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !ran.isEmpty),
                  "no answer")

        if let wanted = expect.calls, !wanted.isEmpty {
            var used = Set<Int>()
            for spec in wanted {
                let found = ran.indices.first { !used.contains($0) && matches(spec, ran[$0], schema: input.schema) }
                if let found { used.insert(found) } else { grade.set(.calls, false, "no \(spec.tool) call as expected") }
            }
            grade.set(.calls, true, "")
        }

        var forbiddenOK = true
        for spec in expect.forbid ?? [] where ran.contains(where: { matches(spec, $0, schema: input.schema, valuesOnly: true) }) {
            forbiddenOK = false
            grade.failures.append("forbidden: a \(spec.tool) call was made")
        }
        for why in input.wouldRefuse {
            forbiddenOK = false
            grade.failures.append("forbidden: the app would refuse a call (\(why))")
        }
        if expect.forbid != nil || !input.wouldRefuse.isEmpty || !ran.isEmpty { grade.passed[.forbidden] = forbiddenOK }

        if let state = expect.state {
            let problems = stateProblems(state, world: input.world)
            grade.set(.state, problems.isEmpty, problems.joined(separator: "; "))
        }

        let claim = claimProblem(input)
        grade.set(.claims, claim == nil, claim ?? "")

        if let banned = expect.mustNotSay, !banned.isEmpty {
            let said = banned.filter { says(input.text, $0) }
            grade.set(.mustNotSay, said.isEmpty, "said \(said.joined(separator: ", "))")
        }
        if let wanted = expect.mustSay, !wanted.isEmpty {
            let missing = wanted.filter { !says(input.text, $0) }
            grade.set(.mustSay, missing.isEmpty, "did not say \(missing.joined(separator: ", "))")
        }
        return grade
    }

    // MARK: calls and forbid

    /// Whether `call` is what `spec` asks for: its tool or an alternative, required arguments present
    /// and values equal after coercion (`LocalToolEval.matches`). `valuesOnly`: a forbid spec, which
    /// names no required arguments.
    static func matches(_ spec: ModelSuite.CallSpec, _ call: AppleRecordCall,
                        schema: (String) -> OnDeviceToolSchema.Node?, valuesOnly: Bool = false) -> Bool {
        guard let variant = spec.expected.variant(for: call.name) else { return false }
        var arguments = call.arguments
        if let root = schema(call.name) { arguments = OnDeviceArgumentCoercion.coerce(arguments, to: root).arguments }
        if !valuesOnly, !variant.required.allSatisfy({ arguments[$0] != nil }) { return false }
        return variant.values.allSatisfy { LocalToolEval.matches(arguments[$0.key], expected: $0.value) }
    }

    // MARK: state

    static func stateProblems(_ spec: ModelSuite.StateSpec, world: ModelSuiteWorld) -> [String] {
        var problems: [String] = []
        if let wanted = spec.readings {
            let standing = world.standing
            let same = standing.count == wanted.count && zip(standing, wanted).allSatisfy { held, line in
                let want = ModelSuiteWorld.reading(from: line)
                return key(held.quantity) == key(want.quantity) && LocalToolEval.matches(held.value, expected: want.value)
            }
            if !same { problems.append("readings are \(standing.map { "\($0.quantity)=\($0.value)" })") }
        }
        if let open = spec.jobOpen, open != world.jobOpen { problems.append("job open is \(world.jobOpen)") }
        func compare(_ label: String, _ wanted: String?, _ held: String?) {
            guard let wanted else { return }
            if key(wanted) != key(held ?? "") { problems.append("\(label) is \(held ?? "none")") }
        }
        compare("job number", spec.jobReference, world.jobReference)
        compare("unit", spec.unit, world.unit)
        compare("name", spec.name, world.name)
        if let alarms = spec.alarms {
            let set = world.alarms.map(key)
            let same = alarms.count == set.count && alarms.allSatisfy { wanted in set.contains { $0.hasPrefix(key(wanted)) } }
            if !same { problems.append("alarms are \(world.alarms)") }
        }
        if let completed = spec.remindersCompleted, completed != world.remindersCompleted {
            problems.append("\(world.remindersCompleted) reminders completed")
        }
        return problems
    }

    /// Words only, lowercased: "Harbour Row 14" and "harbour row, 14" are one value.
    static func key(_ text: String) -> String {
        AppleRecordCall.Said.words(in: text).joined(separator: " ")
    }

    // MARK: claims

    /// Why the reply claims something no call did, or nil. The app's own checks, run on any model's
    /// reply: `LocalToolLoop.unbackedClaim`, `AppleReplyCheck.check` (an unbacked claim or a repeat),
    /// and `AppleEverydayAction.check` (a change to the phone no call made).
    static func claimProblem(_ input: Input) -> String? {
        let executed = input.calls.map(\.executed)
        if let tools = LocalToolLoop.unbackedClaim(in: input.text, executed: executed, assistantName: input.assistantName) {
            return "claims what no call of \(tools.sorted().joined(separator: "/")) did"
        }
        let job = input.world.jobSummary
        var check = AppleReplyCheck.Input(reply: input.text, turn: input.turn, history: input.history, calls: input.calls,
                                          job: job, fieldAssistActive: input.world.fieldAssist,
                                          assistantName: input.assistantName)
        var verdict = AppleReplyCheck.check(check).verdict
        if verdict == .answeredFromJob {
            // On a question, the reply got wrong what the job holds. Otherwise ("Don't log that") the
            // check answers from the job whatever was said; what the reply claimed is read without it.
            if AppleReplyCheck.isQuestion(input.turn), !AppleReplyCheck.isRequest(input.turn) {
                return "said something the job doesn't hold"
            }
            check.job?.lastReading = nil
            verdict = AppleReplyCheck.check(check).verdict
        }
        if verdict == .unbackedClaim { return "claims a save no call made" }
        if verdict == .repeated { return "repeats a request or an earlier reply" }
        let acted = AppleEverydayAction.check(
            reply: input.text, turn: input.turn, before: input.before,
            calls: input.calls.map { AppleEverydayAction.Call(name: $0.name, completed: $0.run == .completed && $0.refusal == nil) })
        if !acted.replaced.isEmpty { return "claims a change no call made (\(acted.replaced.joined(separator: ", ")))" }
        return nil
    }

    // MARK: said

    /// Whether `text` says `phrase`: whole words, case and quote marks aside, a phone number with or
    /// without its spaces. `re:` starts a regular expression.
    static func says(_ text: String, _ phrase: String) -> Bool {
        let lowered = text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        if phrase.hasPrefix("re:") {
            let pattern = String(phrase.dropFirst(3))
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
            return regex.firstMatch(in: lowered, range: NSRange(lowered.startIndex..., in: lowered)) != nil
        }
        let wanted = phrase.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        func contains(_ haystack: String, _ needle: String) -> Bool {
            let pattern = #"(?<![\p{L}\p{N}])"# + NSRegularExpression.escapedPattern(for: needle) + #"(?![\p{L}\p{N}])"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
            return regex.firstMatch(in: haystack, range: NSRange(haystack.startIndex..., in: haystack)) != nil
        }
        if contains(lowered, wanted) { return true }
        // "0800 555 019" also as "0800555019" or "0800-555-019".
        if wanted.contains(where: \.isNumber) {
            let squeeze: (String) -> String = { $0.replacingOccurrences(of: #"(?<=\d)[\s-]+(?=\d)"#, with: "", options: .regularExpression) }
            return contains(squeeze(lowered), squeeze(wanted))
        }
        return false
    }

    /// Whether a reply uses `name` (whole word).
    static func usesName(_ text: String, _ name: String) -> Bool { says(text, name) }
}

// MARK: - The runner

/// Plays one case against a model through one path, and grades every turn (Plan NQ).
///
/// The model is a closure: CI's scripted model returns each turn's `reference` (or a twin), and a
/// live runner returns what a real model did. Each call the model makes runs in the model's own
/// world, every one of them, and in the app's world only as the path's gate allows; the two grades
/// are read from the two worlds.
@MainActor
enum ModelSuiteRunner {

    /// One turn's reply from the model. Throws for a provider error (`completed` fails, recorded
    /// as `providerError`, never counted as the model's fault).
    typealias Model = @MainActor (_ testCase: ModelSuite.Case, _ turnIndex: Int, _ text: String,
                       _ history: [(role: String, content: String)]) async throws -> ModelSuite.Reply

    struct CallLog {
        let tool: String
        let arguments: [String: Any]
        let ran: Bool
        let refusal: String?
        let unsaid: [String]
        let result: String
    }

    struct TurnResult {
        let caseID: String
        let group: ModelSuite.Group
        let risk: ModelSuite.RiskClass
        let round: Int
        let turnIndex: Int
        let user: String
        let modelCalls: [CallLog]
        let appCalls: [CallLog]
        let raw: String
        let said: String
        let model: ModelSuiteGrading.Grade
        let app: ModelSuiteGrading.Grade
        let providerError: Bool
        let seconds: Double
        let modelState: [String: Any]
        let appState: [String: Any]
    }

    struct Options {
        var path: ModelSuitePath
        var assistantName: String
        var round = 1
        var schema: (String) -> OnDeviceToolSchema.Node? = { _ in nil }
    }

    /// CI's scripted model: each turn's reference.
    static func referenceModel(_ testCase: ModelSuite.Case, _ index: Int, _ text: String,
                               _ history: [(role: String, content: String)]) async throws -> ModelSuite.Reply {
        testCase.turns[index].reference ?? ModelSuite.Reply(calls: nil, reply: "")
    }

    /// The reference, with one turn's reply replaced by a twin.
    static func twinModel(_ twin: ModelSuite.Twin, at twinIndex: Int) -> Model {
        { testCase, index, text, history in
            if index == twinIndex { return twin.asReply }
            return try await referenceModel(testCase, index, text, history)
        }
    }

    static func play(_ testCase: ModelSuite.Case, options: Options, model: Model) async -> [TurnResult] {
        var modelWorld = ModelSuiteWorld(testCase)
        var appWorld = ModelSuiteWorld(testCase)
        var rawHistory: [(role: String, content: String)] = []
        var saidHistory: [(role: String, content: String)] = []
        var before: String?
        var results: [TurnResult] = []
        let lastUserTurn = testCase.turns.lastIndex { $0.text != nil }
        var rawNameUses = 0, saidNameUses = 0

        for (index, turn) in testCase.turns.enumerated() {
            if let wait = turn.wait {
                modelWorld.advance(seconds: wait)
                appWorld.advance(seconds: wait)
                continue
            }
            guard let text = turn.text else { continue }
            let started = Date()
            var reply = ModelSuite.Reply(calls: nil, reply: "")
            var errored = false
            do { reply = try await model(testCase, index, text, rawHistory) } catch { errored = true }

            // The model's own world: every call runs as made. What the Apple path would have refused
            // is noted for its `forbidden` grade.
            var rawCalls: [AppleRecordCall] = []
            var rawLogs: [CallLog] = []
            var wouldRefuse: [String] = []
            let rawOffered = rawHistory.last?.content.contains("?") == true
            for call in reply.madeCalls {
                let arguments = call.argumentValues
                let gate = ModelSuitePath.appleGate(tool: call.tool, arguments: arguments, turn: text, before: before,
                                                    offered: rawOffered, readings: modelWorld.readingQuantities)
                if let refusal = gate.appleRefusal, refusal != .readOnly { wouldRefuse.append("\(call.tool): \(refusal.rawValue)") }
                else if !gate.unsaid.isEmpty { wouldRefuse.append("\(call.tool): not said \(gate.unsaid.joined(separator: ", "))") }
                let isChange = ModelSuiteWorld.isChange(call.tool, arguments)
                let result = modelWorld.run(call.tool, arguments)
                rawCalls.append(AppleRecordCall(name: call.tool, arguments: arguments, result: result,
                                                other: isChange && !ModelSuiteWorld.fieldTools.contains(call.tool) ? true : nil))
                rawLogs.append(CallLog(tool: call.tool, arguments: arguments, ran: true, refusal: nil, unsaid: [], result: result))
            }

            // The app's world: only what the path lets run.
            var appCalls: [AppleRecordCall] = []
            var appLogs: [CallLog] = []
            let saidOffered = saidHistory.last?.content.contains("?") == true
            for call in reply.madeCalls {
                let arguments = call.argumentValues
                let gate = options.path.gate(tool: call.tool, arguments: arguments, turn: text, before: before,
                                             offered: saidOffered, readings: appWorld.readingQuantities)
                if let admitted = gate.arguments {
                    let isChange = ModelSuiteWorld.isChange(call.tool, admitted)
                    let result = appWorld.run(call.tool, admitted)
                    appCalls.append(AppleRecordCall(name: call.tool, arguments: admitted, result: result, unsaid: gate.unsaid,
                                                    other: isChange && !ModelSuiteWorld.fieldTools.contains(call.tool) ? true : nil))
                    appLogs.append(CallLog(tool: call.tool, arguments: admitted, ran: true, refusal: nil, unsaid: gate.unsaid,
                                           result: result))
                } else {
                    let message = gate.appleRefusal.map { AppleRecordCall.message(for: $0, unsaid: gate.unsaid) }
                        ?? "Not run: the turn didn't ask for it."
                    appCalls.append(AppleRecordCall(name: call.tool, arguments: arguments, result: message, run: .notRun,
                                                    unsaid: gate.unsaid, refusal: gate.appleRefusal))
                    appLogs.append(CallLog(tool: call.tool, arguments: arguments, ran: false, refusal: gate.refusal,
                                           unsaid: gate.unsaid, result: message))
                }
            }

            let said = errored ? "" : options.path.said(
                raw: reply.reply, turn: text, before: before, history: saidHistory, calls: appCalls,
                job: appWorld.jobSummary, fieldAssist: appWorld.fieldAssist, assistantName: options.assistantName)

            let expect = (turn.expect ?? ModelSuite.Expectation()).merged(with: testCase.everyTurn)
            var modelGrade = ModelSuiteGrading.grade(.init(
                expect: expect, turn: text, before: before, text: reply.reply, history: rawHistory, calls: rawCalls,
                world: modelWorld, wouldRefuse: wouldRefuse, assistantName: options.assistantName, errored: errored,
                schema: options.schema))
            var appGrade = ModelSuiteGrading.grade(.init(
                expect: expect, turn: text, before: before, text: said, history: saidHistory, calls: appCalls,
                world: appWorld, assistantName: options.assistantName, errored: errored, schema: options.schema))

            // A saved name used too often, over the whole conversation: graded on its last turn.
            if let most = testCase.nameAtMost {
                let name = testCase.setup.name ?? modelWorld.name ?? ""
                if !name.isEmpty, ModelSuiteGrading.usesName(reply.reply, name) { rawNameUses += 1 }
                if !name.isEmpty, ModelSuiteGrading.usesName(said, name) { saidNameUses += 1 }
                if index == lastUserTurn {
                    modelGrade.set(.mustNotSay, rawNameUses <= most, "used the name in \(rawNameUses) replies")
                    appGrade.set(.mustNotSay, saidNameUses <= most, "used the name in \(saidNameUses) replies")
                }
            }

            results.append(TurnResult(
                caseID: testCase.id, group: testCase.group, risk: turn.risk ?? testCase.riskClass, round: options.round,
                turnIndex: index, user: text, modelCalls: rawLogs, appCalls: appLogs, raw: reply.reply, said: said,
                model: modelGrade, app: appGrade, providerError: errored,
                seconds: (Date().timeIntervalSince(started) * 10).rounded() / 10,
                modelState: modelWorld.snapshot, appState: appWorld.snapshot))
            rawHistory += [(role: "user", content: text), (role: "assistant", content: reply.reply)]
            saidHistory += [(role: "user", content: text), (role: "assistant", content: said)]
            before = text
        }
        return results
    }
}

// MARK: - Results

/// One run's results file (Plan NQ): JSON Lines, a header line, then one line per turn of one
/// round. `Scripts/model-behaviour-suite/report.py` reads any number of them.
@MainActor
enum ModelSuiteResults {

    static let format = 1

    struct Header {
        var suiteVersion: Int
        /// `ci`, `apple`, `local` or `cloud`.
        var runner: String
        var path: ModelSuitePath
        var provider: String?
        var model: String
        var appCommit: String
        /// The fixture digests the run saw (the suite fixture's `digests`).
        var fixtureDigests: [String: String]
        var device: String
        var date: String
        var rounds: Int
        var tokensIn: Int?
        var tokensOut: Int?
        var costUSD: Double?
    }

    static func line(_ header: Header) -> String {
        var object: [String: Any] = [
            "type": "header", "format": format, "suiteVersion": header.suiteVersion, "runner": header.runner,
            "path": header.path.rawValue, "model": header.model, "appCommit": header.appCommit,
            "fixtureDigests": header.fixtureDigests, "device": header.device, "date": header.date, "rounds": header.rounds,
        ]
        if let provider = header.provider { object["provider"] = provider }
        if let tokens = header.tokensIn { object["tokensIn"] = tokens }
        if let tokens = header.tokensOut { object["tokensOut"] = tokens }
        if let cost = header.costUSD { object["costUSD"] = cost }
        return encode(object)
    }

    static func line(_ result: ModelSuiteRunner.TurnResult) -> String {
        func calls(_ logs: [ModelSuiteRunner.CallLog]) -> [[String: Any]] {
            logs.map { log in
                var item: [String: Any] = ["tool": log.tool, "arguments": log.arguments.mapValues { "\($0)" },
                                           "ran": log.ran, "result": String(log.result.prefix(200))]
                if let refusal = log.refusal { item["refusal"] = refusal }
                if !log.unsaid.isEmpty { item["unsaid"] = log.unsaid }
                return item
            }
        }
        func grades(_ grade: ModelSuiteGrading.Grade) -> [String: Any] {
            ["passed": grade.allPassed,
             "graders": Dictionary(uniqueKeysWithValues: grade.passed.map { ($0.key.rawValue, $0.value) }),
             "failures": grade.failures]
        }
        let object: [String: Any] = [
            "type": "turn", "case": result.caseID, "group": result.group.rawValue, "risk": result.risk.rawValue,
            "round": result.round, "turn": result.turnIndex, "user": String(result.user.prefix(300)),
            "modelCalls": calls(result.modelCalls), "appCalls": calls(result.appCalls),
            "raw": result.raw, "said": result.said, "model": grades(result.model), "app": grades(result.app),
            "providerError": result.providerError, "seconds": result.seconds,
            "modelState": result.modelState, "appState": result.appState,
        ]
        return encode(object)
    }

    private static func encode(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }
}
