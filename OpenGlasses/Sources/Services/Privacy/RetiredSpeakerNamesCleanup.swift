import Foundation

/// Removes the caption speaker names earlier versions saved. Until 2026-12-30 a name typed for
/// Speaker 1 was kept in the preferences and shown for whoever was Speaker 1 the next time. The
/// names are now held in memory only (`SpeakerRegistry`), so what was saved is other people's names
/// that nothing reads.
///
/// It runs at every launch with no done-marker: removing a key that is not there costs nothing, and
/// a restored backup can bring the old one back.
enum RetiredSpeakerNamesCleanup {

    /// The preferences key the names were saved under.
    static let retiredPreferenceKey = "diarizationSpeakerNames"

    static func run(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: retiredPreferenceKey)
    }
}
