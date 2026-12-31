import Foundation
import Combine

/// What shape of answer the card should collect (Plan FE P1).
///
/// A coding agent can ask for two different things — permission, or words — and a card that only
/// offers Approve/Deny cannot carry the second. Keeping them apart in the type keeps them apart on
/// screen: approve/deny never becomes a text box, and a typed answer never becomes an approval.
enum ConfirmationReplyKind: Equatable {
    case approval
    case text(prefill: String)

    var isText: Bool {
        if case .text = self { return true }
        return false
    }
}

/// What the wearer answered.
enum ConfirmationAnswer: Equatable {
    case approved
    case denied
    case text(String)
    /// "Choose another way…" on a card that offers one. Never an approval.
    case alternative
    /// A yes to this one, and to later ones the option covers.
    case always(StandingApprovalOption)
}

/// How an approve/deny request came back.
///
/// `busy` is kept apart from `declined` so that nobody is told the wearer said no to something they
/// were never shown. It is never an approval: every caller treats it as "nothing was done".
enum ConfirmationOutcome: Equatable {
    case approved
    case declined
    /// Another confirmation was already on screen, so nothing was asked.
    case busy

    var isApproved: Bool { self == .approved }

    /// The tool result for a busy surface: the wearer was not asked, and a retry once the other
    /// prompt is answered may succeed. For the model, never spoken as it stands.
    static let busyToolResult = "The user wasn't asked: another confirmation was already on screen. Nothing was done. Try again once that one is answered."
}

/// How a request for the wearer's words came back.
enum TextAnswerOutcome: Equatable {
    /// What the wearer confirmed, edited or not.
    case answered(String)
    /// They chose not to send anything.
    case declined
    /// Another confirmation was already on screen, so nothing was asked.
    case busy
}

/// A high-impact tool action waiting for the user to approve or deny it.
struct PendingToolConfirmation: Identifiable {
    let id = UUID()
    let toolName: String
    /// Human-readable description of what will happen (e.g. "Send a message to Mom: …").
    let summary: String
    /// Who is asking (BN P1) — drives the source line on the consent card + spoken prompt.
    let source: RemoteActionSource
    /// Approve/deny, or a text field (Plan FE P1). Defaults to approve/deny.
    let reply: ConfirmationReplyKind
    /// The plain-language card to show instead of the summary line, when the action has one.
    let card: ApprovalCard?
    /// Whether the app could undo it (Plan NC §1): the lens card opens on Deny when it could not.
    let reversibility: ApprovalReversibility
    /// All of what is being approved, under the summary.
    let detail: String?
    /// The card has more on it than was read out. Voice still answers it.
    let hasMoreOnPhone: Bool
    /// What the wearer can say "always" to, narrowest first. Empty where the app always asks.
    let alwaysOptions: [StandingApprovalOption]
    /// The whole line a question for the wearer's words is asked with ("Claude Code asks: …").
    /// It is a question put to them, not something wanting approval, and is worded as one.
    let question: String?
    fileprivate let continuation: CheckedContinuation<ConfirmationAnswer, Never>

    fileprivate init(toolName: String, summary: String, source: RemoteActionSource,
                     reply: ConfirmationReplyKind = .approval, card: ApprovalCard? = nil,
                     reversibility: ApprovalReversibility = .irreversible,
                     detail: String? = nil, hasMoreOnPhone: Bool = false,
                     alwaysOptions: [StandingApprovalOption] = [], question: String? = nil,
                     continuation: CheckedContinuation<ConfirmationAnswer, Never>) {
        self.question = question
        self.card = card
        self.reversibility = reversibility
        self.detail = detail
        self.hasMoreOnPhone = hasMoreOnPhone
        self.alwaysOptions = alwaysOptions
        self.toolName = toolName
        self.summary = summary
        self.source = source
        self.reply = reply
        self.continuation = continuation
    }
}

/// What a request for a *bound* approval came back with.
///
/// `approved` carries a single-use nonce rather than a bare `true`: a yes that is only a boolean
/// can be spent by any call that happens to be next, which is the hole this closes.
enum ApprovalDecision: Equatable {
    case approved(nonce: String)
    case denied
    /// The wearer picked "Choose another way…": nothing was approved, and the caller opens the
    /// choice of where it goes.
    case chooseAnother
    /// The wearer has withdrawn consent for this source, so nothing was asked.
    case consentWithdrawn
    /// Another approval was already on screen, so nothing was asked. Not a no: told apart so the
    /// model is never told the wearer declined something they were never shown.
    case busy
}

/// Human-in-the-loop gate for destructive / high-impact tool calls.
///
/// When agent mode is on, ``NativeToolRouter`` routes high-impact actions (see
/// ``PromptInjectionPolicy/highImpactTools``) through here before executing them: this publishes a
/// `pending` request, the UI presents an Approve / Deny prompt, and the router's call suspends
/// until the user decides. This is the prompt-injection backstop — even if injected text in a tool
/// result convinces the model to call a destructive tool, nothing actually happens without an
/// explicit human approval.
@MainActor
final class ToolConfirmationCoordinator: ObservableObject {
    /// The action currently awaiting a decision, or nil. Observed by the UI to present a prompt.
    @Published var pending: PendingToolConfirmation?

    /// Optional hook to speak the confirmation prompt aloud (wired to TTS by AppState), so the
    /// user can hear what they're being asked to approve when wearing the glasses.
    var onSpeakPrompt: ((String) -> Void)?

    /// Issues the single-use grants that bind an approval to the exact call it was given for.
    /// Owned here because this is where a person actually says yes; the dispatch point spends
    /// them.
    let approvalGrants: ApprovalGrantStore

    /// The versioned consent register behind the shared surface. Optional so a headless or
    /// test-built coordinator keeps the plain confirm-only behaviour; when set, a source whose
    /// consent has been withdrawn is refused without asking, and a terms version bump changes what
    /// the wearer is asked.
    var consentStore: ConsentStore?

    /// What the wearer always allows. Nil keeps "always" off every card.
    var standingApprovals: StandingApprovalStore?

    /// `approvalGrants` is optional rather than defaulted to a fresh store because a default
    /// argument is evaluated at the call site, which is not always on the main actor.
    init(approvalGrants: ApprovalGrantStore? = nil, consentStore: ConsentStore? = nil) {
        self.approvalGrants = approvalGrants ?? ApprovalGrantStore()
        self.consentStore = consentStore
    }

    /// Suspend until the user approves or denies `toolName`. Only `.approved` means proceed.
    /// If another confirmation is already outstanding, nothing is asked and the result is `.busy`
    /// rather than stacking prompts; the caller says so, and the model can retry after the user
    /// has dealt with the first one. `source` attributes the ask on the card and in the spoken
    /// prompt (BN P1). `reversibility` is irreversible unless the caller knows better: these asks
    /// carry no arguments to read it from. `answerWithin`: the card is taken away after that many
    /// seconds, as a no, for a caller that will not act on a later yes.
    func requestConfirmation(toolName: String, summary: String, source: RemoteActionSource = .assistant,
                             spokenPrompt: String? = nil,
                             reversibility: ApprovalReversibility = .irreversible,
                             detail: String? = nil, hasMoreOnPhone: Bool = false,
                             alwaysOptions: [StandingApprovalOption] = [],
                             answerWithin: TimeInterval? = nil) async -> ConfirmationOutcome {
        switch await ask(toolName: toolName, summary: summary, source: source, reply: .approval,
                         spokenPrompt: spokenPrompt, reversibility: reversibility,
                         detail: detail, hasMoreOnPhone: hasMoreOnPhone,
                         alwaysOptions: standingApprovals == nil ? [] : alwaysOptions,
                         answerWithin: answerWithin) {
        case .busy: return .busy
        case .answered(.approved), .answered(.always): return .approved
        case .answered(.denied), .answered(.text), .answered(.alternative): return .declined
        }
    }

    /// Ask the wearer to confirm — and, if they like, edit — an answer before it is sent (Plan FE
    /// P1). Returns what they confirmed, `.declined` if they chose not to send anything, or
    /// `.busy` when another confirmation was on screen and nothing was asked.
    ///
    /// This is the free-text half of the same user-originated boundary: the model can propose the
    /// words, but only what comes back from this prompt leaves the device.
    func requestTextAnswer(toolName: String, summary: String,
                           source: RemoteActionSource = .assistant,
                           prefill: String) async -> TextAnswerOutcome {
        switch await ask(toolName: toolName, summary: summary, source: source,
                         reply: .text(prefill: prefill)) {
        case .busy: return .busy
        case .answered(.text(let confirmed)): return .answered(confirmed)
        case .answered(.approved), .answered(.denied), .answered(.alternative), .answered(.always): return .declined
        }
    }

    /// Put a question to the wearer that they answer in their own words, typed on the card or, once
    /// `takeSpokenWords()` is called, said. `aloud` false shows the card and says nothing.
    func requestAnswer(toolName: String, text: String, line: String, source: RemoteActionSource,
                       aloud: Bool) async -> TextAnswerOutcome {
        switch await ask(toolName: toolName, summary: text, source: source, reply: .text(prefill: ""),
                         spokenPrompt: aloud ? line : nil, question: line) {
        case .busy: return .busy
        case .answered(.text(let words)): return .answered(words)
        case .answered(.approved), .answered(.denied), .answered(.alternative), .answered(.always): return .declined
        }
    }

    /// The question whose answer the microphone is open for.
    private var listeningFor: UUID?

    /// The next thing the wearer says is the answer to the question on the card. Only for a question
    /// asked with `requestAnswer`, and only until the microphone closes.
    func takeSpokenWords() {
        guard let pending, pending.question != nil else { return }
        listeningFor = pending.id
    }

    func stopTakingSpokenWords() { listeningFor = nil }

    /// What `ask` came back with: the wearer's answer, or nothing asked because the surface was busy.
    private enum AskResult {
        case answered(ConfirmationAnswer)
        case busy
    }

    /// `spokenPrompt`, when given, is said instead of the attributed "… wants: …. Approve?" line —
    /// for an ask whose sentence is already a question in its own words (a plan's one ask, Plan LP).
    /// The card still shows the source and `summary`.
    private func ask(toolName: String, summary: String, source: RemoteActionSource,
                     reply: ConfirmationReplyKind, spokenPrompt: String? = nil,
                     card: ApprovalCard? = nil,
                     reversibility: ApprovalReversibility = .irreversible,
                     detail: String? = nil, hasMoreOnPhone: Bool = false,
                     alwaysOptions: [StandingApprovalOption] = [],
                     question: String? = nil, answerWithin: TimeInterval? = nil) async -> AskResult {
        // Never stack prompts, and never report this as the wearer's no: they were not asked.
        if pending != nil { return .busy }
        if question == nil || spokenPrompt != nil {
            onSpeakPrompt?(spokenPrompt ?? card?.spoken ?? RemoteActionConsentRequest(source: source, summary: summary).spokenPrompt)
        }
        let answer = await withCheckedContinuation { (continuation: CheckedContinuation<ConfirmationAnswer, Never>) in
            pending = PendingToolConfirmation(toolName: toolName, summary: summary, source: source,
                                              reply: reply, card: card, reversibility: reversibility,
                                              detail: detail, hasMoreOnPhone: hasMoreOnPhone,
                                              alwaysOptions: alwaysOptions, question: question,
                                              continuation: continuation)
            if let answerWithin, let id = pending?.id { withdraw(id, after: answerWithin) }
        }
        return .answered(answer)
    }

    /// Take the question away if it is still the one on screen by then.
    private func withdraw(_ id: UUID, after seconds: TimeInterval) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, self.pending?.id == id else { return }
            self.resolve(false)
        }
    }

    /// Ask for an approval that is *bound* to one call, and hand back a single-use nonce for it.
    ///
    /// This is the same prompt, the same card and the same spoken line as
    /// ``requestConfirmation(toolName:summary:source:)`` — only what a yes is worth has changed.
    /// Before asking, the versioned consent register is consulted: a source the wearer has
    /// withdrawn consent for is refused without a prompt, and terms the wearer has not agreed to at
    /// the current version are named in the ask and recorded when they agree.
    func requestApproval(toolName: String, summary: String,
                         source: RemoteActionSource = .assistant,
                         binding: ApprovalBinding,
                         card: ApprovalCard? = nil,
                         reversibility: ApprovalReversibility = .irreversible,
                         alwaysOptions: [StandingApprovalOption] = [],
                         at now: Date = Date(),
                         ttl: TimeInterval = ApprovalGrant.defaultTTL) async -> ApprovalDecision {
        let consent = consentDecision(for: source, at: now)
        guard consent.allowsPrompt else {
            PrivacyLog.toolGate(.consentWithdrawn, tool: toolName)
            return .consentWithdrawn
        }
        guard pending == nil else { return .busy }
        let asked = consent.promptPrefix.map { "\($0) \(summary)" } ?? summary
        switch await ask(toolName: toolName, summary: asked, source: source, reply: .approval, card: card,
                         reversibility: reversibility,
                         alwaysOptions: standingApprovals == nil ? [] : alwaysOptions) {
        case .busy: return .busy
        case .answered(.approved): break
        case .answered(.always): break   // already kept, by resolveAlways
        case .answered(.alternative): return .chooseAnother
        case .answered(.denied), .answered(.text): return .denied
        }
        record(consent, for: source, at: now)
        return .approved(nonce: approvalGrants.issue(for: binding, at: now, ttl: ttl).nonce)
    }

    /// Ask once for a whole plan's confirmable steps, and on a yes issue one bound grant per step
    /// (Plan LP §1).
    ///
    /// Each grant is bound exactly as the step's own call would bind it — seam, tool, definition
    /// digest, argument digest, session — and additionally scoped to the plan run, so it is spent
    /// only by that step's call inside that run. Grants are issued here and only here, from the
    /// wearer's live answer; nothing is issued for a no, a busy surface or withdrawn consent.
    func requestPlanApproval(_ approval: PlanApproval, scope: String,
                             source: RemoteActionSource = .assistant,
                             at now: Date = Date(),
                             ttl: TimeInterval = PlanApproval.grantLifetimeCeiling) async -> PlanApprovalOutcome {
        guard !approval.items.isEmpty else { return .approved(grants: [:]) }
        let consent = consentDecision(for: source, at: now)
        guard consent.allowsPrompt else {
            PrivacyLog.toolGate(.consentWithdrawn, tool: Self.planToolName)
            return .consentWithdrawn
        }
        guard pending == nil else { return .busy }
        let card = consent.promptPrefix.map { "\($0)\n\(approval.cardSummary)" } ?? approval.cardSummary
        let spoken = consent.promptPrefix.map { "\($0) \(approval.spokenPrompt)" } ?? approval.spokenPrompt
        switch await requestConfirmation(toolName: Self.planToolName, summary: card,
                                         source: source, spokenPrompt: spoken) {
        case .approved: break
        case .declined: return .declined
        case .busy: return .busy
        }
        record(consent, for: source, at: now)
        var grants: [Int: PlanStepGrant] = [:]
        for item in approval.items {
            let grant = approvalGrants.issue(for: item.binding, at: now,
                                             ttl: min(ttl, PlanApproval.grantLifetimeCeiling),
                                             scope: scope)
            grants[item.stepIndex] = PlanStepGrant(nonce: grant.nonce, scope: scope, summary: item.summary)
        }
        return .approved(grants: grants)
    }

    /// The name a plan's card is raised under. Not a tool; it names the card in logs only.
    static let planToolName = "agent_plan"

    private func consentDecision(for source: RemoteActionSource,
                                 at now: Date) -> RemoteActionConsentGate.Decision {
        guard let consentStore else { return .noLedger }
        return RemoteActionConsentGate.decide(source: source, records: consentStore.records, at: now)
    }

    private func record(_ decision: RemoteActionConsentGate.Decision,
                        for source: RemoteActionSource, at now: Date) {
        guard let consentStore, decision.shouldRecordOnApproval else { return }
        let terms = RemoteActionConsentGate.terms(for: source)
        consentStore.recordWearerApproval(purpose: terms.purpose, dataClass: terms.dataClass,
                                          recipient: terms.recipient, version: terms.version,
                                          at: now)
    }

    /// Resolve the outstanding confirmation. Called by the UI when the user taps Approve / Deny.
    func resolve(_ approved: Bool) {
        guard let p = pending else { return }
        pending = nil
        p.continuation.resume(returning: approved ? .approved : .denied)
    }

    /// Whether something the wearer always allows covers one of `options`. Never for an assistant
    /// whose consent has been withdrawn, or not yet given.
    func standingYesCovers(_ options: [StandingApprovalOption], at now: Date = Date()) -> Bool {
        let consent = consentDecision(for: .assistant, at: now)
        guard consent.allowsPrompt, consent.promptPrefix == nil else { return false }
        return standingApprovals?.rule(covering: options) != nil
    }

    /// Approve this one, and later ones `option` covers. Only an option the pending card offered.
    /// False when it could not be kept: this one still runs, and the next one asks.
    @discardableResult
    func resolveAlways(_ option: StandingApprovalOption) -> Bool {
        guard let p = pending, p.alwaysOptions.contains(option) else { return false }
        let kept = standingApprovals?.allow(option) ?? false
        pending = nil
        p.continuation.resume(returning: .always(option))
        return kept
    }

    /// The wearer chose the card's other way. Only a card that offers one can be answered so.
    func resolveAlternative() {
        guard let p = pending, p.card?.alternative != nil else { return }
        pending = nil
        p.continuation.resume(returning: .alternative)
    }

    /// Resolve a text prompt with what the wearer typed. Ignored for an approve/deny prompt: a
    /// typed string must never be able to stand in for a yes.
    func resolveText(_ text: String) {
        guard let p = pending, p.reply.isText else { return }
        pending = nil
        p.continuation.resume(returning: .text(text))
    }

    /// Said when "always" is asked of something that has no such answer: a lock, a door, or a
    /// question that is only ever about one thing. It is approved this once.
    static var asksEveryTimeLine: String { String(localized: "Approved this time. I'll keep asking about that one.") }

    static func alwaysLine(_ option: StandingApprovalOption) -> String {
        String(localized: "OK. I won't ask again about \(option.title). You can change that in Settings, under Always Allowed.",
               comment: "Spoken. The value is what is now allowed, such as: messages to Mom.")
    }

    /// Voice half of the shared consent surface (BN P1): interpret a wearer utterance as an
    /// answer to the pending prompt. Returns `true` when the utterance was consumed (the prompt
    /// resolved); `false` leaves the prompt pending and the utterance for the normal turn
    /// pipeline. Never resolves on an ambiguous phrase.
    @discardableResult
    func resolveByVoice(_ text: String, language: String = SpeechLocaleResolver.current.identifier) -> Bool {
        if let pending, pending.id == listeningFor {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            listeningFor = nil
            // "No" is an answer here. Only words that can't be one leave it unanswered.
            if RemoteActionVoiceConsent.leavesUnanswered(text) { resolve(false) } else { resolveText(text) }
            return true
        }
        // Only an approve/deny prompt: "yes" is not an answer to "which files should I change?".
        guard let pending, !pending.reply.isText else { return false }
        if let always = RemoteActionVoiceConsent.interpretAlways(text, language: language) {
            return resolveAlways(always, for: pending)
        }
        guard let approved = RemoteActionVoiceConsent.interpret(text, language: language) else { return false }
        resolve(approved)
        return true
    }

    /// A plain "always" takes the narrowest answer the card offers. "The whole home" is taken only
    /// where the card offers it, and never read as a smaller yes.
    private func resolveAlways(_ always: RemoteActionVoiceConsent.Always, for pending: PendingToolConfirmation) -> Bool {
        let option: StandingApprovalOption?
        switch always {
        case .thisOne: option = pending.alwaysOptions.first
        case .wholeHome: option = pending.alwaysOptions.first(where: \.isWholeHome)
        }
        if let option {
            // Answered first, on its own line: inside the call it would be skipped with nobody to speak.
            let kept = resolveAlways(option)
            onSpeakPrompt?(kept ? Self.alwaysLine(option) : Self.asksEveryTimeLine)
        } else {
            resolve(true)
            onSpeakPrompt?(Self.asksEveryTimeLine)
        }
        return true
    }
}
