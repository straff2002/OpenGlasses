import Foundation

extension ShortcutEntry {
    /// The entry's inputs as the JSON Schema object a tool offers the model.
    var parametersSchema: [String: Any] {
        var properties: [String: Any] = [:]
        for input in inputs { properties[input.name] = input.propertySchema }
        return ["type": "object",
                "properties": properties,
                "required": inputs.filter(\.required).map(\.name).sorted()]
    }
}

private extension ShortcutEntryInput {
    var propertySchema: [String: Any] {
        switch kind {
        case .text:
            return ["type": "string", "description": meaning,
                    "maxLength": ShortcutEntryInputCoder.maxTextCharacters]
        case .person:
            return ["type": "string",
                    "description": meaning + " (a name as the user said it, or a relationship such as 'my mum')"]
        case .date:
            return ["type": "string", "description": meaning + " (a date or time, ISO 8601)"]
        case .choice:
            return ["type": "string", "description": meaning, "enum": choices ?? []]
        case .number:
            return ["type": "number", "description": meaning]
        case .boolean:
            return ["type": "boolean", "description": meaning]
        }
    }
}

/// Turns the model's arguments into the one text an entry is handed.
enum ShortcutEntryInputCoder {
    static let maxTextCharacters = 500
    /// The most the whole input may be, in UTF-8 bytes.
    static let maxInputBytes = 2000

    enum Encoded: Equatable {
        /// The input, and lines the answer should carry about how it was read.
        case input(text: String, notes: [String])
        /// Nothing is run; `message` says why in plain words.
        case refused(message: String)
    }

    /// One JSON object holding only the entry's named inputs, with sorted keys, so the same
    /// arguments always give the same text. The first thing wrong, in the entry's order, refuses it.
    static func encode(args: [String: Any], entry: ShortcutEntry,
                       resolvePerson: (String) -> ShortcutPersonResolution) -> Encoded {
        let given = namedValues(in: args, entry: entry)
        var object: [String: Any] = [:]
        var notes: [String] = []

        for input in entry.inputs {
            guard let value = given[input.name] else {
                if input.required { return .refused(message: missing(input)) }
                continue
            }
            if input.kind == .person {
                guard let spoken = trimmedText(value) else { return .refused(message: wrongKind(input)) }
                let resolution = resolvePerson(spoken)
                if case .ask(let names) = resolution {
                    return .refused(message: ShortcutPersonResolver.question(names: names, spoken: spoken))
                }
                object[input.name] = ShortcutPersonResolver.inputValue(for: resolution)
                if let note = ShortcutPersonResolver.note(for: resolution, spoken: spoken) { notes.append(note) }
            } else {
                // A read can lose the end of a long search. Words to be written or sent can't.
                if input.kind == .text, !entry.effect.isRead, (trimmedText(value)?.count ?? 0) > maxTextCharacters {
                    return .refused(message: "\(input.name) is longer than \(maxTextCharacters) characters, so nothing was done. Shorten it, or do it in parts.")
                }
                guard let plain = plainValue(value, for: input) else { return .refused(message: wrongKind(input)) }
                object[input.name] = plain
            }
        }

        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]),
              data.count <= maxInputBytes
        else { return .refused(message: "That is too much to hand to the Shortcut at once. Try again with less.") }
        return .input(text: String(decoding: data, as: UTF8.self), notes: notes)
    }

    // MARK: - Reading the arguments

    /// The values given for the entry's own inputs, blank ones left out. When there are none and the
    /// arguments hold exactly one text, whatever it was called, that text is the first input.
    private static func namedValues(in args: [String: Any], entry: ShortcutEntry) -> [String: Any] {
        let present = args.filter { !isAbsent($0.value) }
        let named = present.filter { argument in entry.inputs.contains { $0.name == argument.key } }
        guard named.isEmpty, let first = entry.inputs.first else { return named }
        let texts = present.values.compactMap(trimmedText)
        return texts.count == 1 ? [first.name: texts[0]] : [:]
    }

    private static func isAbsent(_ value: Any) -> Bool {
        value is NSNull || trimmedText(value)?.isEmpty == true
    }

    private static func trimmedText(_ value: Any) -> String? {
        (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The value as the entry is handed it, or nil when it is not of the input's kind.
    private static func plainValue(_ value: Any, for input: ShortcutEntryInput) -> Any? {
        switch input.kind {
        case .text: return trimmedText(value).map { String($0.prefix(maxTextCharacters)) }
        case .date, .person: return trimmedText(value)
        case .number: return number(value)
        case .boolean: return boolean(value)
        case .choice:
            guard let text = trimmedText(value)?.lowercased() else { return nil }
            return input.choices?.first { $0.lowercased() == text }
        }
    }

    private static func number(_ value: Any) -> NSNumber? {
        if let text = trimmedText(value) {
            // Only plain decimal spellings: `Double` alone would also take "nan" and hexadecimal.
            guard text.utf8.allSatisfy({ "0123456789+-.eE".utf8.contains($0) }) else { return nil }
            if let whole = Int(text) { return NSNumber(value: whole) }
            guard let double = Double(text), double.isFinite else { return nil }
            return NSNumber(value: double)
        }
        guard let number = value as? NSNumber, !isBoolean(number), number.doubleValue.isFinite else { return nil }
        return number
    }

    private static func boolean(_ value: Any) -> Bool? {
        if let text = trimmedText(value) {
            switch text.lowercased() {
            case "true", "yes": return true
            case "false", "no": return false
            default: return nil
            }
        }
        guard let number = value as? NSNumber, isBoolean(number) else { return nil }
        return number.boolValue
    }

    /// A decoded `true` and a decoded `1` both cast to `Bool` and to a number; only this tells them apart.
    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    // MARK: - Refusals

    private static func missing(_ input: ShortcutEntryInput) -> String {
        "This needs \(input.name): \(input.meaning)" + (input.meaning.hasSuffix(".") ? "" : ".")
    }

    private static func wrongKind(_ input: ShortcutEntryInput) -> String {
        switch input.kind {
        case .text: return "\(input.name) has to be text."
        case .person: return "\(input.name) has to be a person's name."
        case .number: return "\(input.name) has to be a number."
        case .boolean: return "\(input.name) has to be true or false."
        case .date: return "\(input.name) has to be a date or time, written as text."
        case .choice: return "\(input.name) has to be one of: \((input.choices ?? []).joined(separator: ", "))."
        }
    }
}

/// What the model is told once an entry has run.
enum ShortcutEntryReply {
    static let nothingReturned = "The Shortcut finished and returned nothing."

    /// The first line as it is, then the rest with the latest first. Each begins "yyyy-MM-dd HH:mm".
    /// Messages does not hand them over in order, and the end of a long output is cut, so without
    /// this the newest could be what is lost.
    static func newestFirst(_ output: String) -> String {
        // Only at "\n": the Shortcut has taken every other line break out of what people wrote.
        let lines = output.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let dated = lines.dropFirst().filter { !$0.isEmpty }.enumerated().sorted { first, second in
            let (one, other) = (first.element.prefix(16), second.element.prefix(16))
            return one == other ? first.offset < second.offset : one > other
        }
        return ([lines[0]] + dated.map(\.element)).joined(separator: "\n")
    }

    /// The notes, one per line, then the output cut to the limit for an entry. The notes come first
    /// so that a long output cannot push them out.
    static func forModel(output: String, notes: [String]) -> String {
        let limited = ShortcutReplyLimit.limited(output, to: ShortcutReplyLimit.entryOutputCharacters)
        let body = limited.text.isEmpty
            ? nothingReturned
            : limited.text + (limited.cut ? ShortcutReplyLimit.cutNote : "")
        return (notes + [body]).joined(separator: "\n")
    }
}

extension ShortcutEntry {
    /// What Set Up hands the entry, or nil when it can't be set up: one that changes or sends is not
    /// run just to be tried, nor is one that needs something said first.
    var inputForSetUp: String? {
        guard effect.isRead,
              case .input(let text, _) = ShortcutEntryInputCoder.encode(args: setUpInput ?? [:], entry: self,
                                                                       resolvePerson: { .unknown(spoken: $0) })
        else { return nil }
        return text
    }
}
