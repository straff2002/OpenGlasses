import Foundation
@testable import OpenGlasses

/// Plan NZ P0 — the invented fixtures in `OpenGlassesTests/Fixtures/AssistantImport/`, and the
/// export zips built from them at run time with the app's own `StoredZipWriter`, so no zip is
/// committed and every layout is one list of entry names.
///
/// Read from the source tree (`SourceTree.repoRoot`), like the other guard tests, so the hygiene
/// test sees any file dropped into the folder, whatever it is called.
enum AssistantImportFixtures {

    static let directory = SourceTree.repoRoot
        .appendingPathComponent("OpenGlassesTests/Fixtures/AssistantImport")

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: directory.appendingPathComponent(name))
    }

    static func text(_ name: String) throws -> String {
        try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
    }

    static func zip(_ entries: [(String, Data)]) -> Data {
        StoredZipWriter.zip(entries.map { (name: $0.0, data: $0.1) })
    }

    static func bytes(_ text: String) -> Data { Data(text.utf8) }

    // MARK: - Layouts

    /// ChatGPT, one `conversations.json` beside its viewer page.
    static func chatGPTSingle(hostile: Bool = false) throws -> Data {
        zip([("conversations.json", try data(hostile ? "nz-chatgpt-hostile-conversations.json"
                                                     : "nz-chatgpt-conversations.json")),
             ("chat.html", bytes("<html></html>"))])
    }

    /// ChatGPT, numbered conversation files and a manifest.
    static func chatGPTNumbered() throws -> Data {
        zip([("conversations-000.json", try data("nz-chatgpt-conversations-000.json")),
             ("conversations-001.json", try data("nz-chatgpt-conversations-001.json")),
             ("export_manifest.json", bytes("{}"))])
    }

    /// Claude, everything in one zip (the layout before the split by category).
    static func claudeSingle(hostile: Bool = false) throws -> Data {
        zip([("conversations.json", try data("nz-claude-conversations.json")),
             ("users.json", bytes("[]")),
             ("projects.json", bytes("[]")),
             ("memories.json", try data(hostile ? "nz-claude-hostile-memories.json" : "nz-claude-memories.json"))])
    }

    /// Claude, the memories zip of an export split by category, picked on its own.
    static func claudeMemoriesZip(hostile: Bool = false) throws -> Data {
        zip([("memories.json", try data(hostile ? "nz-claude-hostile-memories.json" : "nz-claude-memories.json"))])
    }

    /// Claude, the conversations zip of an export split by category, picked on its own.
    static func claudeConversationsZip() throws -> Data {
        zip([("conversations.json", try data("nz-claude-conversations.json"))])
    }

    /// Claude, one zip holding the manifest and every category's zip.
    static func claudeAllCategories(hostile: Bool = false) throws -> Data {
        zip([("manifest.json", bytes("{}")),
             ("conversations-000.zip", try claudeConversationsZip()),
             ("memories-000.zip", try claudeMemoriesZip(hostile: hostile))])
    }

    // MARK: - The survey's conversations (P2)

    /// ChatGPT, the survey's conversations in one file beside the viewer page. Two trips (one
    /// planned for March 2027, one from 2024), a conversation come back to on six days, two with
    /// one title, filler, a regenerated reply, non-text content and one object of no known shape.
    static func chatGPTSurvey(hostile: Bool = false) throws -> Data {
        zip([("conversations.json", try data(hostile ? "nz-chatgpt-survey-hostile-conversations.json"
                                                     : "nz-chatgpt-survey-conversations.json")),
             ("chat.html", bytes("<html></html>"))])
    }

    /// Claude, everything in one zip, with the same planted conversations as `chatGPTSurvey`.
    static func claudeSurveySingle() throws -> Data {
        zip([("conversations.json", try data("nz-claude-survey-conversations.json")),
             ("users.json", bytes("[]")),
             ("projects.json", bytes("[]")),
             ("memories.json", try data("nz-claude-memories.json"))])
    }

    /// Claude, the conversations zip of an export split by category, picked on its own.
    static func claudeSurveyConversationsZip() throws -> Data {
        zip([("conversations.json", try data("nz-claude-survey-conversations.json"))])
    }

    /// Claude, one zip holding the manifest and every category's zip, the survey's conversations
    /// among them.
    static func claudeSurveyAllCategories() throws -> Data {
        zip([("manifest.json", bytes("{}")),
             ("conversations-000.zip", try claudeSurveyConversationsZip()),
             ("memories-000.zip", try claudeMemoriesZip())])
    }

    // MARK: - A tour from one conversation (P3)

    /// ChatGPT, one conversation: a three-day ride planned, then revised three times (three
    /// days, a new start, then dates and a packing list), and a last reply after the plan.
    static func chatGPTTour() throws -> Data {
        zip([("conversations.json", try data("nz-chatgpt-tour-conversations.json")),
             ("chat.html", bytes("<html></html>"))])
    }

    /// The moment the survey tests are run as of, and their calendar (UTC).
    static let surveyNow = Date(timeIntervalSince1970: 1_797_595_200) // 2026-12-18T12:00:00Z
    static let surveyCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar
    }()

    // MARK: - Expected lines

    static let chatGPTCandidates = [
        "I run a two-person bike repair shop called Spoke & Pedal in Kettle Bay.",
        "I work with Ivo on wheel builds.",
        "Keep answers short.",
        "Always use metric units.",
    ]

    static let claudeCandidates = [
        "Rua runs a two-person bike repair shop called Spoke & Pedal in Kettle Bay.",
        "Prefers short answers with the conclusion first.",
        "Works with Ivo, who does the wheel builds.",
        "Allergic to penicillin.",
        "Shop hours: Tuesday to Saturday, eight till five.",
        "Prefers invoices in NZD.",
    ]
}
