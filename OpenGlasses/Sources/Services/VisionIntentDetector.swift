import Foundation

/// Lightweight, local detector that determines if a user query is vision-related
/// (needs camera input) or text-only (no camera needed).
///
/// Used by Smart Camera Activation to auto-activate the glasses camera only when
/// the query would benefit from visual input, saving battery and improving privacy.
///
/// The phrases are the camera groups of `CommandPhrases`, matched as whole words.
/// This is purely keyword/pattern-based — no API calls, no latency.
struct VisionIntentDetector {

    enum CameraIntent {
        case vision      // Query needs camera input
        case textOnly    // Query can be answered without vision
    }

    /// Determine if a transcript needs camera input, by the words of `language`, the recogniser's,
    /// and the English ones beside them (`CommandPhrases`).
    /// Errs on the side of activation — false negatives (missing a vision query)
    /// are worse than false positives (unnecessarily activating the camera).
    static func classify(_ transcript: String, language: String = SpeechLocaleResolver.current.identifier,
                         table: CommandPhrases = .shipped) -> CameraIntent {
        // A meter's reading said aloud ("the voltage show me 125 V", build 799) asks for no look:
        // its "show me" is not a trigger, though any other phrase in it still is. A request after
        // the reading looks only if it would on its own: "show me the diagram" does, "pull up the
        // diagram" doesn't.
        let request = ShowMeReadout.requestAfterReading(in: transcript)
        if let request, classify(request, language: language, table: table) == .vision { return .vision }
        let readout = request != nil || ShowMeReadout.isReadout(transcript)

        let looks = groups.flatMap { table.heard($0, language: language) }
            .contains { $0.isSaid(in: transcript, except: readout ? ["show me"] : []) }
        return looks ? .vision : .textOnly
    }

    /// Whether the words of `language` alone, English left out, ask for a look.
    static func asksInOwnWords(_ transcript: String, language: String,
                               table: CommandPhrases = .shipped) -> Bool {
        CommandPhrases.languageCode(language) != "en"
            && groups.compactMap { table.own($0, language: language) }.contains { $0.isSaid(in: transcript) }
    }

    private static let groups: [CommandPhrases.Group] = [.cameraQuestion, .cameraPointing, .cameraShort]
}
