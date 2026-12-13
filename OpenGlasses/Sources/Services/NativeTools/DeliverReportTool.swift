import Foundation

/// Sends the job report — or rather, gets it ready and puts the operator's thumb on Send.
///
/// The tool resolves the channel and who it goes to, builds the report in its three shapes off one
/// record, and **stages** it on the session. The app root opens the composer from there, the same
/// way a staged figure reaches the phone. Nothing here presents anything and nothing here sends
/// anything: iOS requires a person to tap Send, and that requirement is the human-in-the-loop step
/// rather than an obstacle to route around.
@MainActor
final class DeliverReportTool: NativeTool {
    let name = "deliver_report"
    let description = """
    Send the job report for the active Field Assist session — "send the job report to base", \
    "email this to the office", "message the job to Dave", "share the report". Pass 'channel' \
    (email, messages, whatsapp, telegram, share, endpoint, workiz) when the technician names one; \
    omit it to use Workiz for an eligible finished job with no named recipient, or the organisation's \
    default otherwise. Workiz receives report text. Pass 'to' with a contact name, email address or phone \
    number when they name somebody; leave it out to use the configured recipients. The report is \
    the deterministic work record — the same one 'read back the job' speaks — with the work order \
    PDF and the JSON record attached on channels that can carry a file; WhatsApp and Telegram get \
    the short summary and the job reference. The composer opens on the technician's phone with \
    everything filled in and **they** tap Send; nothing leaves the device until they do. Parts \
    requests included in the report are marked sent once it goes. Clips chosen at close travel as \
    files of their own where the channel can take them; one that is over that channel's size limit \
    is named in the report and offered through the share sheet instead of being dropped. If the \
    channel is not allowed for this job, the tool says so and names the ones that are. Works on \
    the open job, or — when none is open — on the job just closed in this conversation, as long as \
    its report has not gone yet, so "close the job and send the report" works in either order. It \
    never reopens a closed job. A parts order is not the job report: to email the office an order \
    for a part, call parts_request with action 'send' instead.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "channel": [
                "type": "string",
                "enum": ["email", "messages", "whatsapp", "telegram", "share", "endpoint", "workiz"],
                "description": "How to send it. Omit for the eligible Workiz job or the organisation's default."
            ],
            "to": [
                "type": "string",
                "description": "Who to send it to — a contact name, an email address, or a phone number. Omit to use the configured recipients."
            ]
        ],
        "required": [] as [String]
    ]

    /// Session to stage on; nil means the shared service. Injectable for tests.
    private let injectedSession: FieldSessionService?
    private let flow: GuidedJobFlow?
    /// The delivery rules in force. Injectable so a test does not depend on this device's settings.
    private let settings: () -> DeliverySettings
    /// Contact-name → phone number resolution. Injected so a headless test never touches Contacts.
    private let resolveContact: (String) -> [String]
    /// Contact-name → email resolution. Injected for the same reason.
    private let resolveEmail: (String) -> [ContactLookupHelper.ResolvedEmail]
    /// The conversation the request arrived in, for deciding which finished job is meant
    /// (Plan GB P0). Injected so a test does not need a conversation store.
    private let thread: () -> ReportTargetResolver.Thread
    private let now: () -> Date

    init(sessionService: FieldSessionService? = nil, flow: GuidedJobFlow? = nil,
         thread: @escaping () -> ReportTargetResolver.Thread = { .none },
         now: @escaping () -> Date = Date.init,
         settings: @escaping () -> DeliverySettings = { DeliverySettings.load() },
         resolveContact: @escaping (String) -> [String] = { name in
             ContactLookupHelper.resolve(name: name).map(\.phoneNumber)
         },
         resolveEmail: @escaping (String) -> [ContactLookupHelper.ResolvedEmail] = { name in
             ContactLookupHelper.resolveEmails(name: name)
         }) {
        self.injectedSession = sessionService
        self.flow = flow
        self.thread = thread
        self.now = now
        self.settings = settings
        self.resolveContact = resolveContact
        self.resolveEmail = resolveEmail
    }

    private var session: FieldSessionService { injectedSession ?? .shared }

    private func reportTarget() -> ReportTargetResolver.Target {
        let date = now()
        return ReportTargetResolver.resolve(active: session.activeSession != nil,
                                            recentEnded: session.recentlyEndedJobs(now: date),
                                            thread: thread(), now: date)
    }

    func finishedReportForApproval() -> WorkRecord? {
        guard Config.fieldAssistActive, flow?.hasPendingVoiceClose != true,
              case .ended(let id) = reportTarget() else { return nil }
        return session.workRecord(sessionId: id)
    }

    /// The Activity trail's titles. Staging is all this tool does. A report for the endpoint waits
    /// for no tap, but it is still only on its way when the tool returns.
    nonisolated static let notPreparedTitle = "Didn't prepare a report"
    nonisolated static func preparedTitle(_ channel: DeliveryChannel) -> String {
        channel == .endpoint ? "Prepared a report for the office" : "Prepared a report for you to send"
    }

    func execute(args: [String: Any]) async throws -> String {
        // Until one is staged: every other reply below is a refusal or a question.
        ActivityToolReporting.record(.titled(Self.notPreparedTitle))
        guard Config.fieldAssistActive else {
            return "Field Assist is disabled. Enable it in Settings → Field Assist."
        }
        if flow?.hasPendingVoiceClose == true {
            return "The job is waiting to close. Finish the technician's requested changes before preparing its report."
        }
        // The open job, or the one just closed in this conversation (Plan GB P0). A finished job's
        // report is built from the finished session through the same path its page uses.
        let endedSessionId: String?
        switch reportTarget() {
        case .active: endedSessionId = nil
        case .ended(let sessionId): endedSessionId = sessionId
        case .refuse(let reason): return reason
        }
        let found = endedSessionId.map { session.workRecord(sessionId: $0) } ?? session.workRecord()
        guard let record = found else {
            return "No active Field Assist session. Start a session — the report is the record of one visit."
        }

        // No channel named (or Workiz named): a finished job with a Workiz reference goes to its
        // own Workiz record. Nothing opens, nothing is shared; the job shows the delivery line.
        let named = (args["channel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if WorkizWriteBack.requested(by: args), endedSessionId != nil,
           let line = session.sendReportToPlatform?(record) {
            ActivityToolReporting.record(.titled(line))
            return line
        }
        if named == "workiz" {
            return "Workiz can receive a finished Workiz job's report at its linked job record. Open the job to check the report and destination."
        }
        let policy = DeliveryPolicy(settings: settings())
        let requested = (args["channel"] as? String).flatMap { DeliveryChannel.named($0) }
        if let raw = args["channel"] as? String, requested == nil,
           !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "I don't know a channel called '\(raw)'. \(policy.allowedSentence())"
        }
        guard let channel = requested ?? policy.defaultChannel else {
            return "No channel is allowed for job reports on this device. "
                + "Set one up in Settings → Field Assist → Job reports."
        }

        switch resolve(spoken: args["to"] as? String, for: channel) {
        case .refused(let message): return message
        case .resolved(let named):
            switch policy.decide(channel: channel, spoken: named) {
            case .refused(let reason):
                return reason
            case .allowed(let recipients):
                // The clips are partitioned against this channel's budget before the PDF is
                // rendered, because the PDF prints which of them travelled (Plan FO P2b).
                let delivery = session.reportDelivery(
                    for: channel,
                    canSendAttachments: channel == .messages
                        ? ReportComposerAvailability.messagesCanAttach : true,
                    sessionId: endedSessionId,
                    recipients: recipients)
                // Spoken, so the send sheet's defaults: the transcript stays in the JSON only for
                // the office, and no transcript PDF unless the organisation attaches one (Plan HD).
                let request = DeliveryRequest.make(
                    record: record, channel: channel, recipients: recipients,
                    attachments: delivery.attachments,
                    clipPlan: delivery.clipPlan, clipItems: delivery.clipItems,
                    transcript: delivery.transcript)
                session.stageDelivery(request)
                ActivityToolReporting.record(.titled(Self.preparedTitle(channel)))
                return request.confirmation
            }
        }
    }

    /// What the technician said turned into an address this channel can use.
    ///
    /// A name becomes a number — or an address — through the contact lookup the messaging tools
    /// already use. Either way the tool never invents a recipient: a name Contacts does not know,
    /// or one that fits two people, gets a question rather than a guess, because the wrong inbox is
    /// the one mistake in this whole flow nobody would notice until the wrong person had the
    /// customer's job record.
    private func resolve(spoken raw: String?, for channel: DeliveryChannel) -> RecipientResolution {
        let wanted = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return .resolved([]) }

        switch channel {
        case .shareSheet, .endpoint:
            // Neither takes a recipient; naming one is not an error, it is simply not used.
            return .resolved([])
        case .email:
            if wanted.contains("@") { return .resolved([wanted]) }
            switch ContactLookupHelper.pickEmail(from: resolveEmail(wanted)) {
            case .one(let match):
                return .resolved([match.address])
            case .none:
                return .refused("No contact matching '\(wanted)' has an email address I can use. "
                                + "Say the address, or set the office address in Settings → Field Assist → Job reports.")
            case .ambiguous(let names):
                return .refused("'\(wanted)' could be \(Self.orList(names)). Say which one, or say the address.")
            }
        case .messages, .whatsapp, .telegram:
            if ContactLookupHelper.isPhoneNumber(wanted) { return .resolved([wanted]) }
            let matches = resolveContact(wanted)
            guard let first = matches.first else {
                return .refused("No contact matching '\(wanted)' has a number I can use. "
                                + "Say the number, or set a default in Settings → Field Assist → Job reports.")
            }
            return .resolved([first])
        }
    }

    /// Names read back the way a person would say them: "Dave Smith or Dave Jones".
    private static func orList(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " or " + last
    }

    /// An address this channel can use, or the sentence explaining why there is none.
    private enum RecipientResolution {
        case resolved([String])
        case refused(String)
    }
}
