import Foundation

/// What a caption row's speaker chip shows (BM P7). Pure value produced by `SpeakerChipModel` so
/// chip presence / label / colour are unit-testable; the SwiftUI capsule in
/// `AmbientCaptionOverlay` is the thin edge.
struct SpeakerChip: Equatable {
    let speakerId: Int
    let label: String
    let colorIndex: Int
    /// Whether tapping it can name the speaker. False on a line from an earlier connection: its
    /// number now means somebody else.
    var canRename = true
}

/// PURE chip decision for a caption entry: no speaker id (the single-speaker /
/// diarization-off path never sets one) ⇒ no chip; otherwise the registry resolves the display
/// name (or "Speaker N") and the stable palette slot, including merge-on-same-name
/// canonicalisation. A line whose label was settled (`settledLabel`) keeps it, and can't be renamed.
enum SpeakerChipModel {
    static func chip(speaker: Int?, settledLabel: String? = nil, registry: SpeakerRegistry) -> SpeakerChip? {
        guard let speaker else { return nil }
        if let settledLabel {
            return SpeakerChip(speakerId: speaker, label: settledLabel,
                               colorIndex: SpeakerRegistry.paletteIndex(for: speaker), canRename: false)
        }
        return SpeakerChip(
            speakerId: speaker,
            label: registry.displayLabel(for: speaker),
            colorIndex: registry.colorIndex(for: speaker))
    }
}
