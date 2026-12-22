import Foundation

/// Keeps the wearer's sounds on this phone (Plan OO): one small index of what was chosen, and one
/// file per sound they brought. It follows `CharacterStore`.
///
/// A recorded sound may hold somebody's voice, so it is treated as one: registered in
/// `DataStoreRegistry` as `conversationSounds`, never in a log, a report or a request to a model, and
/// `deleteAll()` removes every copy. The name of a chosen file isn't kept.
@MainActor
final class SoundStore: ObservableObject {
    static let shared = SoundStore()

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    @Published private(set) var profile = SoundProfile()

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("sounds.json") }
    /// The index is there but couldn't be read: the app was started before the phone's first unlock.
    private var unread = false

    init(directory: URL? = nil) {
        folder = directory ?? Self.defaultDirectory()
        load()
    }

    nonisolated static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("ConversationSounds", isDirectory: true)
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else {
            unread = FileManager.default.fileExists(atPath: indexURL.path)
            return
        }
        unread = false
        if let kept = try? RecordJSONCodec.decoder().decode(SoundProfile.self, from: data) { profile = kept }
    }

    /// Read again what an early start couldn't, now that something is asking.
    func loadIfNeeded() { if unread { load() } }

    func fileURL(_ sound: OwnSound) -> URL { folder.appendingPathComponent("\(sound.id.uuidString).wav") }

    /// The wearer's sound, or nil when its file has gone.
    func data(for sound: OwnSound) -> Data? { try? Data(contentsOf: fileURL(sound)) }

    /// Whether listening and heard are both the wearer's own and the same sound, so that one can't
    /// be told from the other. Allowed, and said on the screen.
    func listeningSoundsLikeHeard() -> Bool {
        let sounds = [ConversationSound.listening, .heard].compactMap { moment in
            profile.choice(for: moment) == .own ? profile.ownSound(for: moment).flatMap(data(for:)) : nil
        }
        guard sounds.count == 2 else { return false }
        return SoundPreparation.alike(SoundPreparation.samples(ofSaved: sounds[0]),
                                      SoundPreparation.samples(ofSaved: sounds[1]))
    }

    // MARK: - The wearer's choices

    /// Choose a set for every moment. A moment turned off stays off, and one with a sound of the
    /// wearer's own keeps it; a moment given another set's sound follows the new set.
    @discardableResult
    func use(_ set: SoundSet) -> Bool {
        change { profile in
            profile.set = set.rawValue
            for moment in ConversationSound.allCases {
                // The answer sound is only there because it was asked for: it changes with the set.
                if moment == .answer, profile.choice(for: moment)?.set != nil {
                    profile.choices[moment.rawValue] = SoundChoice(set).rawValue
                } else if profile.choice(for: moment)?.set != nil {
                    profile.choices[moment.rawValue] = nil
                }
            }
        }
    }

    /// Choose for one moment; nil follows the set.
    @discardableResult
    func choose(_ choice: SoundChoice?, for moment: ConversationSound) -> Bool {
        if choice == .own, profile.ownSound(for: moment) == nil { return false }
        return change { $0.choices[moment.rawValue] = choice?.rawValue }
    }

    /// Save a prepared sound for a moment and use it. The one it replaces is deleted.
    @discardableResult
    func add(_ prepared: SoundPreparation.Prepared, for moment: ConversationSound) -> Bool {
        let sound = OwnSound(id: UUID(), seconds: prepared.seconds, bandShare: prepared.bandShare)
        let url = fileURL(sound)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try prepared.wav.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: false, to: url)
        let replaced = profile.ownSound(for: moment)
        let saved = change { profile in
            profile.own[moment.rawValue] = sound
            profile.choices[moment.rawValue] = SoundChoice.own.rawValue
        }
        if !saved {
            try? FileManager.default.removeItem(at: url)
        } else if let replaced {
            try? FileManager.default.removeItem(at: fileURL(replaced))
        }
        return saved
    }

    /// Delete the wearer's sound for a moment, which goes back to the set.
    @discardableResult
    func removeOwn(for moment: ConversationSound) -> Bool {
        guard let own = profile.ownSound(for: moment) else { return true }
        let saved = change { profile in
            profile.own[moment.rawValue] = nil
            if profile.choice(for: moment) == .own { profile.choices[moment.rawValue] = nil }
        }
        if saved { try? FileManager.default.removeItem(at: fileURL(own)) }
        return saved
    }

    /// Back to the standard sounds: every sound the wearer brought, every choice.
    func deleteAll() {
        try? FileManager.default.removeItem(at: folder)
        profile = SoundProfile()
        unread = false
    }

    // MARK: - Storage

    /// Apply a change and keep it. A change that can't be written is undone, so the screen never
    /// shows a choice that would be gone at the next launch.
    private func change(_ edit: (inout SoundProfile) -> Void) -> Bool {
        // Never write over choices that are there but not read yet.
        loadIfNeeded()
        guard !unread else { return false }
        var next = profile
        edit(&next)
        guard next != profile else { return true }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try RecordJSONCodec.encoder().encode(next)
            try data.write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: false, to: indexURL)
        profile = next
        return true
    }
}
