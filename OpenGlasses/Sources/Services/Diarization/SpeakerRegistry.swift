import Foundation

/// Maps the transcription service's anonymous speaker numbers (`0, 1, 2, …`) to the names the wearer
/// typed for them, and to a display colour.
///
/// **Memory only, for one connection.** The service numbers speakers afresh every time it connects,
/// so a name kept past that would be given to whoever happens to be Speaker 1 next. That is the
/// wrong name on somebody, and it looks like recognising a person by voice, which this app does not
/// do. `AmbientCaptionService.settleSpeakerNames()` writes the names onto the lines already said and
/// then calls `forgetAll()`, whenever captions stop or the connection is torn down. Until 2026-12-30
/// the names were saved in the preferences; `RetiredSpeakerNamesCleanup` removes what that left.
///
/// "Merge on same name": if two ids are given the same name they're treated as one person —
/// `canonicalId(for:)` returns the lowest id sharing that name, so attribution and colour stay
/// consistent when Deepgram splits one speaker across two ids.
final class SpeakerRegistry {
    /// Number of distinct display colours; the view maps `colorIndex(for:)` onto its palette.
    static let paletteSize = 8

    private var names: [Int: String] = [:]

    // MARK: - Names

    /// The speaker ids that currently have a name, ascending.
    var namedSpeakerIds: [Int] {
        names.keys.sorted()
    }

    /// The assigned name for `id`, or `nil` if it hasn't been named.
    func name(for id: Int) -> String? {
        names[id]
    }

    /// Assign (or clear, with `nil`/empty) the name for `id`.
    func setName(_ name: String?, for id: Int) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmed, !trimmed.isEmpty {
            names[id] = trimmed
        } else {
            names.removeValue(forKey: id)
        }
    }

    /// Forget every name. The numbers they belonged to are about to mean other people.
    func forgetAll() {
        names.removeAll()
    }

    // MARK: - Display

    /// What to show on a chip: the name if set, else `"Speaker N"` (1-based), else `"Speaker"`
    /// for an unlabeled (`nil`) segment.
    func displayLabel(for id: Int?) -> String {
        guard let id else { return "Speaker" }
        if let name = names[canonicalId(for: id)] { return name }
        return "Speaker \(id + 1)"
    }

    /// A deterministic palette index for `id` (shared by merged ids).
    /// Returns `0` for `nil` so unlabeled segments get a consistent neutral slot.
    func colorIndex(for id: Int?) -> Int {
        guard let id else { return 0 }
        return Self.paletteIndex(for: canonicalId(for: id))
    }

    /// The palette slot a bare number takes, whatever it is named.
    static func paletteIndex(for id: Int) -> Int {
        ((id % paletteSize) + paletteSize) % paletteSize
    }

    /// The lowest id sharing `id`'s name (merge-on-same-name), or `id` itself if unnamed/unique.
    func canonicalId(for id: Int) -> Int {
        guard let name = names[id] else { return id }
        return names.filter { $0.value == name }.keys.min() ?? id
    }
}
