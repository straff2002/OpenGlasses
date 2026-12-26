import Foundation

/// Gemini Live's proactive video (Plan OR P2): with it the model "speaks unprompted only when the
/// scene changes and visual help is useful". It is off unless the setup asks for it, it needs
/// proactive audio, and only two model families take it (Live guide, read 2026-12-26).
///
/// This endpoint closes the socket on a field it does not know, so the field goes out only for a
/// model named here, and only in a session whose mode speaks unasked.
enum GeminiLiveProactivity {

    /// `gemini-live-1` and `gemini-4-live`, and their dated or `-latest` forms.
    static let videoFamilies = ["gemini-live-1", "gemini-4-live"]

    /// Models in those families that do something else.
    static let excluded = ["translate", "transcribe", "duplex"]

    static func takesVideo(_ model: String) -> Bool {
        let id = model.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "models/", with: "").lowercased()
        guard !excluded.contains(where: id.contains) else { return false }
        return videoFamilies.contains { id == $0 || id.hasPrefix($0 + "-") }
    }

    /// The setup's `proactivity` field, or nil to leave it out. A top-level field of `setup`.
    static func setup(wanted: Bool, model: String) -> [String: Any]? {
        guard wanted, takesVideo(model) else { return nil }
        return ["proactiveAudio": true, "proactiveVideo": true]
    }
}
