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
    /// Keep the whole payload for the dispatch-time comparison, including what the preview omits.
    var workizReport: WorkizWriteBack.Report? = nil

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
        "send_picture": "Send a picture",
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
        if PromptInjectionPolicy.readsAsShortcutEntry(tool) { return "Run a Shortcut" }
        let words = tool.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map(String.init)
        guard let first = words.first else { return "Do something" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + words.dropFirst()).joined(separator: " ")
    }
}

/// The approval card for the deterministic text written to Workiz.
enum ApprovalCardBuilder {
    static func workizReport(_ report: WorkizWriteBack.Report, jobNumber: String?,
                             customer: String?, address: String?) -> ApprovalCard {
        let ref = "Job \(jobNumber ?? report.jobID)"
        let who = [customer, address].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        var lines: [String] = []
        if !who.isEmpty { lines.append(String(localized: "For: \(who)")) }
        lines.append(String(localized: "Goes to: \(report.fieldName) on \(ref) in Workiz"))
        lines.append(String(localized: "Includes: Report text"))
        if report.clientNote, report.clientID != nil {
            lines.append(String(localized: "A copy also goes to the client's notes in Workiz."))
        }
        let preview = report.text.components(separatedBy: "\n").dropFirst()
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.prefix(3)
        return ApprovalCard(
            title: String(localized: "Send the report for \(ref)?"),
            lines: lines,
            preview: Array(preview),
            primary: String(localized: "Send to Workiz"),
            alternative: String(localized: "Choose another way…"),
            decline: String(localized: "Not now"),
            spoken: String(localized: "Send the report for \(ref) to Workiz? Say yes to send it, or no."),
            workizReport: report)
    }
}
