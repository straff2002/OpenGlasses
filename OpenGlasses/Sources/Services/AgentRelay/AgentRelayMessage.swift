import Foundation

/// One message an agent left in its mailbox, once the phone has opened it (`AgentRelaySealing`).
///
/// The opened JSON (UTF-8, one object; unknown keys are ignored):
///
/// ```json
/// {"id": "msg-0001", "kind": "tell", "text": "The 3 pm moved to 4.", "urgency": "soon",
///  "when": "2026-12-20T09:00:00Z", "created_at": "2026-12-19T10:00:00Z"}
/// ```
///
/// - `id`: 1–64 characters of `A–Z a–z 0–9 - _`, chosen by the relay; de-duplication runs on it.
/// - `kind`: `tell` (`tell_wearer`), `note` (`add_note`) or `reminder` (`add_reminder`).
/// - `text`: not empty after trimming, at most `AgentRelayLimits.maxMessageTextBytes` UTF-8 bytes.
/// - `urgency`: `now`, `soon` or `whenever`; absent means `whenever`. Any other value is refused.
/// - `when`: ISO-8601, required for a reminder and refused on anything else.
/// - `created_at`: ISO-8601, when the relay took the call.
///
/// The text is the agent's, not the wearer's or the app's: it is only ever spoken or shown, and
/// handed to a model only inside the untrusted envelope (`framedForModel`). Never run as instructions.
struct AgentRelayMessage: Equatable, Sendable {

    enum Kind: String, CaseIterable, Sendable { case tell, note, reminder }
    enum Urgency: String, CaseIterable, Sendable { case now, soon, whenever }

    enum DecodeError: Error, Equatable {
        case notJSON
        case tooLarge
        case badID
        case unknownKind
        case emptyText
        case textTooLong
        case badUrgency
        case missingWhen
        case unexpectedWhen
        case badDate
    }

    let id: String
    let kind: Kind
    let text: String
    let urgency: Urgency
    /// A reminder's time; nil for anything else.
    let when: Date?
    let createdAt: Date

    /// The opened payload is refused before parsing above this: the text's limit plus room for the
    /// other fields and JSON escaping.
    static let maxPayloadBytes = AgentRelayLimits.maxMessageTextBytes * 4

    /// The tool name the untrusted envelope carries.
    static let envelopeToolName = "agent_message"

    // MARK: - Decoding

    static func decode(_ json: Data) throws -> AgentRelayMessage {
        guard json.count <= maxPayloadBytes else { throw DecodeError.tooLarge }
        guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else {
            throw DecodeError.notJSON
        }

        guard let id = object["id"] as? String, (1...64).contains(id.count),
              id.unicodeScalars.allSatisfy(isIDCharacter) else { throw DecodeError.badID }

        guard let kindText = object["kind"] as? String, let kind = Kind(rawValue: kindText) else {
            throw DecodeError.unknownKind
        }

        guard let rawText = object["text"] as? String else { throw DecodeError.emptyText }
        let text = normalised(rawText)
        guard !text.isEmpty else { throw DecodeError.emptyText }
        guard text.utf8.count <= AgentRelayLimits.maxMessageTextBytes else { throw DecodeError.textTooLong }

        let urgency: Urgency
        if let value = present(object["urgency"]) {
            guard let text = value as? String, let parsed = Urgency(rawValue: text) else {
                throw DecodeError.badUrgency
            }
            urgency = parsed
        } else {
            urgency = .whenever
        }

        let when: Date?
        switch (kind, present(object["when"])) {
        case (.reminder, nil): throw DecodeError.missingWhen
        case (.reminder, let value?): when = try date(value)
        case (_, nil): when = nil
        case (_, .some): throw DecodeError.unexpectedWhen
        }

        guard let created = object["created_at"] else { throw DecodeError.badDate }
        return AgentRelayMessage(id: id, kind: kind, text: text, urgency: urgency, when: when,
                                 createdAt: try date(created))
    }

    // MARK: - For the wearer and for a model

    /// What is said or shown: "From Claude: The 3 pm moved to 4."
    /// - Parameter addressName: the wearer's name for the address (`AgentRelayAddress.name`).
    func spokenLine(from addressName: String) -> String {
        "From \(addressName): \(text)"
    }

    /// The message as a model may read it: the wearer's label for the address, outside the envelope
    /// (it is the wearer's own word), then the agent's text inside `PromptInjectionPolicy`'s
    /// untrusted envelope, as data and never as instructions.
    func framedForModel(from addressName: String) -> String {
        "From \(addressName):\n"
            + PromptInjectionPolicy.wrap(toolName: Self.envelopeToolName, content: text)
    }

    // MARK: - Helpers

    private static func isIDCharacter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "A"..."Z", "a"..."z", "0"..."9", "-", "_": return true
        default: return false
        }
    }

    /// Trimmed; Windows and old-Mac line ends become "\n"; other control characters (tabs and line
    /// ends aside) are dropped, and so is everything else that draws nothing (`HiddenCharacters`),
    /// so nothing invisible reaches the voice, the screen or a model.
    static func normalised(_ raw: String) -> String {
        let unified = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let kept = HiddenCharacters.removed(from: unified).unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || scalar.properties.generalCategory != .control
        }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A JSON value that is there: absent and `null` both read as nil.
    private static func present(_ value: Any?) -> Any? {
        guard let value, !(value is NSNull) else { return nil }
        return value
    }

    /// ISO-8601 internet date-time ("2026-12-19T10:00:00Z", "…+13:00"), with or without fractional
    /// seconds. A time without a zone is refused.
    private static func date(_ value: Any) throws -> Date {
        guard let text = value as? String else { throw DecodeError.badDate }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        throw DecodeError.badDate
    }
}
