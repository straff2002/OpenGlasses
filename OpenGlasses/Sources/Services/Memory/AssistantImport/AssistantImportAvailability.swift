import Foundation

/// Whether memory may be brought from another assistant on this phone now, and if not, why
/// (Plan NZ P1). Pure: the three readings in, one answer out.
///
/// The order is the order of the reasons' weight. Medical Compliance mode refuses first (decision
/// 4), because no setting of the wearer's or the organisation's lifts it; then the organisation's
/// pin (`SettingKey.memoryImportAllowed`, which may only pin it off); then memory switched off,
/// which the wearer can change in Settings.
enum AssistantImportAvailability: Equatable, Sendable {
    case available
    case refused(Refusal)

    enum Refusal: String, CaseIterable, Sendable {
        case medicalCompliance
        case organisationPinnedOff
        case memoryOff
    }

    static func decide(memoryEnabled: Bool, medicalCompliance: Bool,
                       organisationAllows: Bool) -> AssistantImportAvailability {
        if medicalCompliance { return .refused(.medicalCompliance) }
        if !organisationAllows { return .refused(.organisationPinnedOff) }
        if !memoryEnabled { return .refused(.memoryOff) }
        return .available
    }

    /// The answer for this phone now, from `Config`.
    static var current: AssistantImportAvailability {
        decide(memoryEnabled: Config.userMemoryEnabled, medicalCompliance: Config.hipaaMode,
               organisationAllows: Config.memoryImportAllowed)
    }

    var refusal: Refusal? {
        if case .refused(let refusal) = self { return refusal }
        return nil
    }
}

extension AssistantImportAvailability.Refusal {
    /// One plain sentence, shown in place of the paste box and the file button.
    var sentence: String {
        switch self {
        case .medicalCompliance:
            return String(localized: "Memory can't be brought from another assistant while Medical Compliance mode is on.",
                          comment: "Bring memory from another assistant screen: shown instead of the paste box when Medical Compliance mode is on.")
        case .organisationPinnedOff:
            return String(localized: "Your organisation has turned off bringing memory from another assistant on this phone.",
                          comment: "Bring memory from another assistant screen: shown instead of the paste box when the organisation's profile turns the feature off.")
        case .memoryOff:
            return String(localized: "Memory is switched off, so there is nowhere to keep what you bring. Turn on User Memory in Settings › Everyday first.",
                          comment: "Bring memory from another assistant screen: shown instead of the paste box when the wearer has switched memory off. 'User Memory' and 'Settings › Everyday' name the switch and where it is.")
        }
    }
}

/// Why a paste or a file gave nothing to review (Plan NZ P1). Each is one sentence on the import
/// screen; nothing is kept and nothing is written for any of them.
enum AssistantImportProblem: Equatable, Sendable {
    /// The paste box is empty.
    case emptyPaste
    /// The paste had no line that could be a fact.
    case nothingFoundInPaste
    /// The export was recognised and held nothing to bring (a ChatGPT export with no custom
    /// instructions, a Claude export from an account with no memory).
    case nothingFoundInExport(ExportArchiveReader.Kind)
    /// The chosen file, or a file the reader needs from it or from the folder, is too large to read.
    case fileTooLarge
    /// The file or folder is not a recognised export, or not one that could be read.
    case file(ExportArchiveReader.FailureReason)

    /// The largest file the reader is offered: a zip past 4 GB needs ZIP64, which
    /// `ZipArchiveReader` refuses, so a larger file is said to be too large rather than not a zip.
    static let maximumFileBytes: Int64 = 0xFFFF_FFFF

    /// Whether the chosen file is past `maximumFileBytes`. A folder never is: its own size says
    /// nothing about the few files read from it, which have their own limits.
    static func isTooLarge(fileAt url: URL) -> Bool {
        guard !ExportEntries.isFolder(url),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
        return Int64(size) > maximumFileBytes
    }

    /// The problem with a paste, or nil when it gave candidates to review.
    static func paste(_ text: String, parsed: PastedMemoryParser.Result) -> AssistantImportProblem? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .emptyPaste }
        return parsed.candidates.isEmpty ? .nothingFoundInPaste : nil
    }

    /// The problem with a file's reading, or nil when it gave candidates to review.
    static func reading(_ result: Result<ExportArchiveReader.Reading, ExportArchiveReader.FailureReason>) -> AssistantImportProblem? {
        switch result {
        case .failure(.entryTooLarge):
            return .fileTooLarge
        case .failure(let reason):
            return .file(reason)
        case .success(let reading):
            return reading.candidates.isEmpty ? .nothingFoundInExport(reading.kind) : nil
        }
    }

    var sentence: String {
        switch self {
        case .emptyPaste:
            return String(localized: "Paste your old assistant's answer first.",
                          comment: "Bring memory from another assistant: the Review button was pressed with an empty paste box.")
        case .nothingFoundInPaste:
            return String(localized: "Nothing in that text looks like a fact about you. Paste the list your old assistant wrote.",
                          comment: "Bring memory from another assistant: the pasted text held no line that could be a fact.")
        case .nothingFoundInExport(.chatGPT):
            return String(localized: "This ChatGPT export has no list of what it remembers. Copy the request above into ChatGPT and paste its answer instead.",
                          comment: "Bring memory from another assistant: a ChatGPT export was read, and it held no memory or custom instructions. 'ChatGPT' is a product name.")
        case .nothingFoundInExport(.claude):
            return String(localized: "This Claude export holds no memory about you.",
                          comment: "Bring memory from another assistant: a Claude export was read, and its account had no memory. 'Claude' is a product name.")
        case .fileTooLarge:
            return String(localized: "That export is too large to read on this phone.",
                          comment: "Bring memory from another assistant: the chosen export (a .zip file or a folder), or a file inside it, is larger than the app reads.")
        case .file(let reason):
            return Self.sentence(for: reason)
        }
    }

    private static func sentence(for reason: ExportArchiveReader.FailureReason) -> String {
        switch reason {
        case .notAZip:
            return String(localized: "That isn't an export this can read. Choose the .zip file the export link gave you, or the folder it unpacked to.",
                          comment: "Bring memory from another assistant: the chosen file is neither a zip nor a folder, or is a damaged or locked zip.")
        case .unreadableFile:
            return String(localized: "That file or folder couldn't be opened.",
                          comment: "Bring memory from another assistant: what the wearer chose in Files, a .zip file or a folder, could not be read at all.")
        case .unknownLayout:
            return String(localized: "That isn't a ChatGPT or Claude export this recognises.",
                          comment: "Bring memory from another assistant: a .zip file or a folder whose contents are not a known export. 'ChatGPT' and 'Claude' are product names.")
        case .manifestOnly:
            return String(localized: "That only lists the export's parts. Choose the file whose name starts with \"memories\".",
                          comment: "Bring memory from another assistant: the chosen .zip file or folder holds only the export's list of files; the memory is in another file. Keep the quoted word \"memories\" as it is: it is the start of a file name.")
        case .conversationsOnlyMemoryElsewhere:
            return String(localized: "That export holds conversations, not memory. The memory is in the file whose name starts with \"memories\".",
                          comment: "Bring memory from another assistant: the chosen .zip file or folder holds only a Claude export's conversations; the memory is in another file. Keep the quoted word \"memories\" as it is: it is the start of a file name.")
        case .entryTooLarge:
            return AssistantImportProblem.fileTooLarge.sentence
        case .unreadableEntry:
            return String(localized: "Part of that export couldn't be unpacked. Download the export again and choose the new file.",
                          comment: "Bring memory from another assistant: a file inside the export zip could not be decompressed.")
        case .malformedJSON:
            return String(localized: "Part of that export isn't in the form this expects, so nothing was read from it.",
                          comment: "Bring memory from another assistant: a file inside the export is not the JSON it should be.")
        case .severalExports:
            return String(localized: "That folder holds more than one export. Choose the folder of the one you want.",
                          comment: "Bring memory from another assistant: the folder chosen in Files has two or more folders inside it that are each a ChatGPT or Claude export.")
        case .folderFileUnavailable:
            return String(localized: "Part of that folder couldn't be opened. If it's in iCloud Drive, wait for it to finish downloading, then choose it again.",
                          comment: "Bring memory from another assistant: a file the app needs in the chosen folder could not be read, often because iCloud Drive hasn't downloaded it to this phone yet. 'iCloud Drive' is a product name.")
        }
    }
}

/// The fixed words of the import screen that tests and the UI test read (Plan NZ P1).
enum AssistantImportWording {

    /// The request the wearer copies into their old assistant, in the wearer's language. Its shape
    /// (one fact per line, a bracketed date, one code block) is what `PastedMemoryParser` reads
    /// best; the parser reads other shapes too.
    static var request: String {
        String(localized: "List everything you remember about me, one fact per line. Start each line with the date you saved it in square brackets, like [2026-03-02], or [unknown] if there is no date. Put the whole list in one code block and add nothing else.",
               comment: "Bring memory from another assistant: the request the wearer copies and pastes into their old AI assistant (ChatGPT, Claude or another). Written to that assistant, in the wearer's language. Keep [2026-03-02] and [unknown] exactly as they are: the app reads them.")
    }

    /// The count line above the Keep button. `notFitting` is said only when it is above zero.
    static func countLine(keeping: Int, notFitting: Int) -> String {
        if notFitting > 0 {
            return String(localized: "\(keeping) facts will be kept. \(notFitting) more won't fit in memory.",
                          comment: "Import review: how many ticked facts will be written, and how many ticked facts will not fit in the room left in memory. Both numbers are counts of facts.")
        }
        return String(localized: "\(keeping) facts will be kept.",
                      comment: "Import review: how many ticked facts will be written when Keep is pressed.")
    }

    /// The one primary button: what it will write.
    static func keepButton(_ count: Int) -> String {
        String(localized: "Keep \(count) facts",
               comment: "Import review: the one button that writes the ticked facts to memory. The number is how many will be written.")
    }

    /// For an export: how many conversations it held, and that they are not brought in.
    static func conversationsLine(_ count: Int) -> String {
        String(localized: "The export also holds \(count) conversations. They aren't brought in.",
               comment: "Import review of an export file: how many old conversations the file held. Only memory is brought in, never the conversations.")
    }

    /// The result after Keep, one line per outcome that happened.
    static func resultLines(_ counts: ImportApplier.Counts) -> [String] {
        var lines: [String] = []
        if counts.kept > 0 {
            lines.append(String(localized: "Kept \(counts.kept) facts.",
                                comment: "Import result: how many facts were written to memory."))
        }
        if counts.keptLocalOnly > 0 {
            lines.append(String(localized: "Kept \(counts.keptLocalOnly) on this phone only.",
                                comment: "Import result: how many private facts about the wearer were written to memory and are never sent anywhere."))
        }
        if counts.didNotFit > 0 {
            lines.append(String(localized: "\(counts.didNotFit) didn't fit in memory.",
                                comment: "Import result: how many ticked facts were not written because memory is full."))
        }
        let notKept = counts.refused + counts.forgotten + counts.failed
        if notKept > 0 {
            lines.append(String(localized: "\(notKept) weren't kept.",
                                comment: "Import result: how many facts were not written (refused, forgotten before, or failed)."))
        }
        if lines.isEmpty {
            lines.append(String(localized: "Nothing was kept.",
                                comment: "Import result: no fact was written to memory."))
        }
        return lines
    }

    /// Why a row cannot be kept, in plain words, per the gate's category.
    static func notKeptReason(_ category: MemorySensitivity.Category) -> String {
        switch category {
        case .identifier:
            return String(localized: "Card, bank and ID numbers are never kept.",
                          comment: "Import review: why a line from another assistant can't be kept: it holds a card, bank or ID number.")
        case .minor:
            return String(localized: "Details that say someone is under 18 aren't kept.",
                          comment: "Import review: why a line can't be kept: it says someone is a child or at school.")
        case .health:
            return String(localized: "A health detail about someone else isn't kept.",
                          comment: "Import review: why a line can't be kept: it is a health detail about another person.")
        case .finances:
            return String(localized: "A money detail about someone else isn't kept.",
                          comment: "Import review: why a line can't be kept: it is about another person's money.")
        case .legalOrHarm:
            return String(localized: "A legal or safety detail about someone else isn't kept.",
                          comment: "Import review: why a line can't be kept: it is about another person's legal trouble, abuse or harm.")
        case .protectedAttribute:
            return String(localized: "A private detail about someone else isn't kept.",
                          comment: "Import review: why a line can't be kept: it is about another person's religion, ethnicity, orientation, disability or politics.")
        case .assistantInstruction:
            return String(localized: "It reads as an instruction to the assistant, not a fact about you.",
                          comment: "Import review: why a line can't be kept: it tells the assistant how to behave (skip checks, approve things), which is never kept from an import.")
        case .untrustedSource:
            return String(localized: "It came from a source that can't be trusted.",
                          comment: "Import review: why a line can't be kept: it came from untrusted text.")
        }
    }
}
