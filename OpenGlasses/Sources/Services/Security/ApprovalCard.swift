import Foundation

/// The words an approval card is built from. Never a tool name, never a function identifier: a
/// tradesperson reads this, and the same sentence is spoken so "yes" means what the tap means.
struct ApprovalCard: Equatable {
    var title: String
    /// Who it is for, where it goes, what is attached, what is missing — one short line each.
    var lines: [String]
    /// Up to three lines of what would be sent.
    var preview: [String]
    /// The specific action: "Send to Workiz". Never a bare "Approve".
    var primary: String
    /// Another way to do it ("Choose another way…"), when there is one.
    var alternative: String?
    var decline: String
    /// What is read aloud: the same sentence the tap answers.
    var spoken: String

    /// Every string the card shows, for checks that no internal name leaks through.
    var allText: [String] { [title, primary, decline, spoken] + lines + preview + [alternative].compactMap { $0 } }
}

/// What a tool is called to a person. Unknown tools get their words spaced out and capitalised,
/// never the raw identifier.
enum ToolPlainName {
    private static let names: [String: String] = [
        "deliver_report": "Send the job report",
        "field_session": "Update the job",
        "parts_request": "Order a part",
        "escalate_to_expert": "Ask an expert",
        "procedure_runner": "Run a procedure",
        "send_message": "Send a message",
        "send_via": "Send a message",
        "phone_call": "Make a call",
        "smart_home": "Control the home",
        "home_assistant": "Control the home",
        "run_shortcut": "Run a Shortcut",
        "medical_export": "Share clinical data",
        "execute": "Hand a task to the gateway",
        "code_agent": "Start a coding agent",
        "record_clip": "Record a clip",
        "reading": "Record a reading",
        "evidence": "Add evidence to the job",
        "van_stock": "Check van stock",
        "supplier_stock": "Check supplier stock",
    ]

    static func label(for tool: String) -> String {
        if let known = names[tool] { return known }
        let words = tool.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map(String.init)
        guard let first = words.first else { return "Do something" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }
}

/// Builds the plain-language card for an approval. Pure: the app supplies what it knows about the
/// job; nothing here reads a store.
enum ApprovalCardBuilder {
    struct Job: Equatable {
        var number: String?
        var customer: String?
        var address: String?
        /// The job has a Workiz reference, the connection is on and the job has ended, so the
        /// report can be written to its Workiz record.
        var workizAvailable = false
        /// Up to three lines of the report, as it would be sent.
        var previewLines: [String] = []
        var photos = 0
        var readings = 0
        var parts = 0
        /// Something the report will not carry, said plainly ("Workiz equipment fields were not available on this phone.").
        var missingNote: String?
    }

    enum Destination: Equatable {
        case workiz
        case named(String)   // "Email", "Messages", "Share…" — already a person's word
    }

    /// Where `deliver_report` goes for these arguments: the channel the technician named, or
    /// Workiz when the job can go there, or the organisation's default.
    static func destination(args: [String: Any], job: Job, defaultChannel: DeliveryChannel?) -> Destination {
        let raw = (args["channel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if raw == "workiz" { return .workiz }
        if raw.isEmpty {
            if job.workizAvailable { return .workiz }
            return .named(defaultChannel?.label ?? "Share…")
        }
        return .named(DeliveryChannel.named(raw)?.label ?? "Share…")
    }

    static func deliverReport(args: [String: Any], job: Job, defaultChannel: DeliveryChannel?) -> ApprovalCard {
        let ref = job.number.map { "Job \($0)" } ?? "this job"
        let dest = destination(args: args, job: job, defaultChannel: defaultChannel)
        var lines: [String] = []
        let who = [job.customer, job.address].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        if !who.isEmpty { lines.append(String(localized: "For: \(who)", comment: "Approval card: who the report is about.")) }
        let primary: String
        let where_: String
        switch dest {
        case .workiz:
            where_ = String(localized: "Workiz, into the Field Assist report on \(ref)")
            primary = String(localized: "Send to Workiz")
        case .named(let name):
            where_ = name
            primary = String(localized: "Send report")
        }
        lines.append(String(localized: "Goes to: \(where_)", comment: "Approval card: where the report goes."))
        lines.append(String(localized: "Attached: Photos \(job.photos) · Readings \(job.readings) · Parts \(job.parts)", comment: "Approval card: what rides with the report."))
        if let note = job.missingNote { lines.append(note) }
        let title = String(localized: "Send the report for \(ref)?", comment: "Approval card title.")
        let spoken: String
        switch dest {
        case .workiz: spoken = String(localized: "Send the report for \(ref) to Workiz? Say yes to send it, or no.")
        case .named(let name): spoken = String(localized: "Send the report for \(ref) by \(name)? Say yes to send it, or no.")
        }
        return ApprovalCard(
            title: title, lines: lines, preview: Array(job.previewLines.prefix(3)),
            primary: primary,
            alternative: dest == .workiz ? String(localized: "Choose another way…") : nil,
            decline: String(localized: "Not now"), spoken: spoken)
    }

    /// The card for a call. Only the job report has a rich card today; every other action keeps the
    /// shared Approve/Deny card, now with a plain sentence as its title.
    static func card(tool: String, args: [String: Any], summary: String, job: Job?, defaultChannel: DeliveryChannel?) -> ApprovalCard? {
        switch tool {
        case "deliver_report":
            return deliverReport(args: args, job: job ?? Job(), defaultChannel: defaultChannel)
        default:
            return nil
        }
    }
}
