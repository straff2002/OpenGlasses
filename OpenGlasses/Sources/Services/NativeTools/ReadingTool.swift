import Foundation

/// A value the technician reads out, and its correction (Plan GB P3).
///
/// Before this there was nowhere for "supply air 140" to go, so it became a finished task — and
/// "no, 135" a second one. A reading is recorded as the technician's report (never as observed),
/// and a correction supersedes the value it corrects.
@MainActor
final class ReadingTool: NativeTool {
    let name = "reading"
    let description = """
    Record a value the technician reads off the machine ("supply air is 140 degrees", "inducer \
    pressure 0.28") with 'record_reading', or correct one they gave earlier ("135, not 140") with \
    'correct_reading' — a correction replaces the earlier value on the record; never record it as a \
    new reading or a task. Pass 'quantity' (what was measured), 'value' as the number alone, and \
    'unit' when said. A size on the job ("the alcove is 900 wide") is a reading too: also pass \
    'subject' and 'side', and leave out a unit nobody said. Pass 'page' only for a manual page the technician confirmed. Readings are recorded as \
    the technician's report, not as verified. Requires an active session.
    """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "enum": ["record_reading", "correct_reading"],
                "description": "Record a new reading, or correct an earlier one."
            ],
            "quantity": [
                "type": "string",
                "description": "What was measured, e.g. 'supply air', 'manifold pressure'. On correct_reading, which reading (omit for the latest)."
            ],
            "value": ["type": "string", "description": "The number alone, without the unit, e.g. '140', '0.28'."],
            "unit": ["type": "string", "description": "The unit as said, e.g. '°F', 'inWC', 'volts'."],
            "subject": ["type": "string", "description": "For a size: what it is a size of, e.g. 'alcove', 'left cupboard'."],
            "side": [
                "type": "string",
                "enum": DimensionSide.allCases.map(\.rawValue),
                "description": "For a size: which way it was measured."
            ],
            "reading_id": ["type": "string", "description": "On correct_reading: the reading to correct, when known."],
            "page": ["type": "string", "description": "A manual page the technician confirmed this against."]
        ],
        "required": ["action", "value"]
    ]

    private let injectedSession: FieldSessionService?

    /// The technician's words this turn, which a reading is compared from (Plan MV P1).
    private let currentUtterance: @MainActor () -> String?

    init(sessionService: FieldSessionService? = nil,
         currentUtterance: @escaping @MainActor () -> String? = { TechnicianWords.current() }) {
        self.injectedSession = sessionService
        self.currentUtterance = currentUtterance
    }

    private var session: FieldSessionService { injectedSession ?? .shared }

    func execute(args: [String: Any]) async throws -> String {
        let reply = answer(args)
        ActivityToolReporting.record(Self.trailReport(action: args["action"] as? String, reply: reply))
        return reply
    }

    private func answer(_ args: [String: Any]) -> String {
        guard Config.fieldAssistActive else {
            return "Field Assist is disabled. Enable it in Settings → Field Assist."
        }
        guard session.activeSession != nil else {
            return "No active Field Assist session. Start a session before recording readings."
        }
        let value = (args["value"] as? String) ?? (args["value"] as? NSNumber)?.stringValue ?? ""
        let unit = args["unit"] as? String
        let page = args["page"] as? String
        switch (args["action"] as? String)?.lowercased() {
        case "record_reading":
            if let reply = dimensionReply(args, value: value, unit: unit, page: page) { return reply }
            guard let quantity = args["quantity"] as? String,
                  let reading = session.recordReading(quantity: quantity, value: value, unit: unit, page: page) else {
                return "Say what was measured and the value."
            }
            let recorded = "Recorded \(reading.quantity) \(reading.valueWithUnit), as the technician reported it."
                + citationNote(asked: page, kept: reading.citation)
            // Plan MV P1: where it falls in the one range printed for it. The app says it, so no
            // model gets to judge the reading. The record and this result are the same either way.
            if let said = currentUtterance(),
               let compared = session.readingComparison(said: said, quantity: quantity, value: value, unit: unit) {
                ExactToolReply.record(.joined([ManualReply(recorded), compared], separator: " "), isRequired: false)
            }
            return recorded
        case "correct_reading":
            switch session.correctReading(id: Self.text(args["reading_id"]), quantity: Self.correctedName(args),
                                          value: value, unit: unit, page: page) {
            case .success(let corrected):
                let size = corrected.dimensionLength?.text ?? corrected.valueWithUnit
                let reply = "Corrected \(corrected.quantity) to \(size). The earlier value stays "
                    + "on the record as corrected; it is not a second reading."
                    + citationNote(asked: page, kept: corrected.citation)
                if corrected.isDimension { ExactToolReply.record(ManualReply(reply), isRequired: true) }
                return reply
            case .failure(let refusal):
                return refusal.message
            }
        default:
            return "Use record_reading or correct_reading."
        }
    }

    /// Records a size of something on the job (Plan PD P2), or asks for what is missing before it
    /// saves anything. Nil when the call is an ordinary reading. The size is said back as the app
    /// understood it, so a misheard one is heard at once.
    private func dimensionReply(_ args: [String: Any], value: String, unit: String?, page: String?) -> String? {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let saidWithUnit = JobDimensions.read(value: value, unit: unit, assuming: nil)
        let isLength = (try? saidWithUnit.get()) != nil
        switch JobDimensions.naming(quantity: Self.text(args["quantity"]), subject: Self.text(args["subject"]),
                                    side: Self.text(args["side"]), isLength: isLength) {
        case .ordinary:
            return nil
        case .missingSide(let subject):
            return "Could not tell which side of the \(subject.prefix(48)) that is, so nothing was saved. "
                + "Ask if it is the width, depth, height, length or diameter."
        case .missingSubject(let side):
            return "Say what the \(side.rawValue) is of. Nothing was saved."
        case .dimension(let subject, let side, let quantity):
            switch JobDimensions.read(value: value, unit: unit, assuming: session.jobDimensions?.assumedUnit) {
            case .failure(let why):
                return JobDimensions.refusal(why, name: quantity, value: value)
            case .success(let read):
                let entry = JobDimensions.Entry(subject: subject, side: side, quantity: quantity,
                                                value: read.value, unit: read.unit, length: read.length)
                guard let reading = session.recordDimension(entry, page: page) else {
                    return "Say what was measured and the value."
                }
                let reply = "Recorded \(reading.quantity) \(read.length.text), as the technician reported it."
                    + (session.jobDimensions?.alsoHeld(beside: reading) ?? "")
                    + citationNote(asked: page, kept: reading.citation)
                ExactToolReply.record(ManualReply(reply), isRequired: true)
                return reply
            }
        }
    }

    /// What a correction names: the quantity, or a size's subject and side.
    private static func correctedName(_ args: [String: Any]) -> String? {
        let quantity = text(args["quantity"])
        guard text(args["subject"]) != nil || text(args["side"]) != nil else { return quantity }
        switch JobDimensions.naming(quantity: quantity, subject: text(args["subject"]), side: text(args["side"]),
                                    isLength: false) {
        case .dimension(_, _, let name): return name
        case .missingSubject(let side): return side.rawValue
        case .ordinary, .missingSide: return quantity ?? text(args["subject"])
        }
    }

    /// Text, or a number given as one: a name or an id that came as a number still says which reading.
    private static func text(_ value: Any?) -> String? {
        (value as? String) ?? (value as? NSNumber)?.stringValue
    }

    /// What the Activity trail says about a call that returned `reply`. A refusal is a reply too, so
    /// only one that opens as a save does is titled as one. Pure.
    static func trailReport(action: String?, reply: String) -> ActivityToolReport {
        let saved = reply.hasPrefix("Recorded ") || reply.hasPrefix("Corrected ")
        if action?.lowercased() == "correct_reading" {
            return .titled(saved ? "Corrected a reading" : "Didn't correct a reading")
        }
        return .titled(saved ? "Recorded a reading" : "Didn't record a reading")
    }

    /// A page asked for but not kept is one the technician has not confirmed (Decision 2).
    private func citationNote(asked: String?, kept: String?) -> String {
        guard let asked, !asked.isEmpty, kept == nil else { return "" }
        return " '\(asked)' was not cited: the technician has not confirmed that page."
    }
}
