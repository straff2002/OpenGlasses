import Foundation

/// One picture the wearer gave the character.
struct CharacterSticker: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let seeThrough: Bool
}

/// What the wearer chose for one mood.
struct CharacterMoodChoice: Codable, Equatable, Sendable {
    var stickers: [CharacterSticker] = []
    /// Nil follows the character's own movement.
    var movement: CharacterMovement?
}

/// The wearer's character (Plan OJ): which picture each mood has, and how it moves.
struct CharacterProfile: Codable, Equatable, Sendable {
    static let mostPerMood = 8

    var strength: CharacterStrength = .gentle
    /// Keyed by the mood's raw value, so a file from a newer build with a mood this one doesn't know
    /// still opens, and keeps it.
    var choices: [String: CharacterMoodChoice] = [:]
    /// The extra moods the wearer added, including any still waiting for a picture.
    var added: [String] = []

    var isEmpty: Bool { choices.values.allSatisfy(\.stickers.isEmpty) }

    func choice(for mood: CharacterMood) -> CharacterMoodChoice { choices[mood.rawValue] ?? CharacterMoodChoice() }
    func isAdded(_ mood: CharacterMood) -> Bool { mood.isCore || added.contains(mood.rawValue) }

    /// The moods the Character screen lists: the six, then the added ones.
    var listed: [CharacterMood] { CharacterMood.core + CharacterMood.extras.filter(isAdded) }
    var offered: [CharacterMood] { CharacterMood.extras.filter { !isAdded($0) } }

    /// The pictures to show for a mood: its own, or Ready's when it has none. Empty means the app
    /// shows its own symbol.
    func stickers(showing mood: CharacterMood) -> [CharacterSticker] {
        let own = isAdded(mood) ? choice(for: mood).stickers : []
        return own.isEmpty ? choice(for: .ready).stickers : own
    }
}

/// Which of a mood's pictures comes next: never the one it showed last, when there is another.
enum CharacterRotation {
    static func next(of stickers: [CharacterSticker], after last: UUID?,
                     pick: (Int) -> Int = { Int.random(in: 0..<$0) }) -> CharacterSticker? {
        let fresh = stickers.count > 1 ? stickers.filter { $0.id != last } : stickers
        guard !fresh.isEmpty else { return nil }
        return fresh[min(max(0, pick(fresh.count)), fresh.count - 1)]
    }
}

/// Keeps the character on this phone: one small index, and one picture file per sticker.
///
/// A sticker can be a likeness of the wearer, so it is registered in `DataStoreRegistry` as
/// `characterStickers`, goes to no model, log or report, and `deleteAll()` removes every copy.
@MainActor
final class CharacterStore: ObservableObject {
    static let shared = CharacterStore()

    nonisolated static let fileProtection = FileProtectionType.completeUntilFirstUserAuthentication

    enum AddResult: Equatable {
        case added
        case full
        case unreadable
        case notSaved
    }

    @Published private(set) var character = CharacterProfile()

    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("character.json") }

    init(directory: URL? = nil) {
        folder = directory ?? Self.defaultDirectory()
        load()
    }

    /// The index is there but couldn't be read: the app was started before the phone's first unlock.
    private var unread = false

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else {
            unread = FileManager.default.fileExists(atPath: indexURL.path)
            return
        }
        unread = false
        if let kept = try? RecordJSONCodec.decoder().decode(CharacterProfile.self, from: data) { character = kept }
    }

    /// Whether the character shows: the switch in Look & Feel › Experimental. Its stickers are kept
    /// while it is off.
    var isOn: Bool { Config.ownCharacterEnabled }

    func setOn(_ on: Bool) {
        objectWillChange.send()
        Config.ownCharacterEnabled = on
    }

    /// Read again what an early start couldn't, now that a screen is asking.
    func loadIfNeeded() { if unread { load() } }

    nonisolated static func defaultDirectory() -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Character", isDirectory: true)
    }

    func pictureURL(_ sticker: CharacterSticker) -> URL {
        folder.appendingPathComponent("\(sticker.id.uuidString).png")
    }

    // MARK: - The wearer's choices

    /// Add a picture to a mood. The picture is prepared off the main actor; anything that isn't a
    /// readable picture changes nothing.
    func add(_ data: Data, to mood: CharacterMood) async -> AddResult {
        guard character.choice(for: mood).stickers.count < CharacterProfile.mostPerMood else { return .full }
        guard let prepared = await Task.detached(priority: .userInitiated, operation: {
            CharacterStickerImage.prepare(data)
        }).value else { return .unreadable }
        // Another picture may have been added while this one was read.
        guard character.choice(for: mood).stickers.count < CharacterProfile.mostPerMood else { return .full }
        let sticker = CharacterSticker(id: UUID(), seeThrough: prepared.seeThrough)
        let url = pictureURL(sticker)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try prepared.png.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return .notSaved
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: false, to: url)
        let saved = change { set in
            if !set.isAdded(mood) { set.added.append(mood.rawValue) }
            set.choices[mood.rawValue, default: CharacterMoodChoice()].stickers.append(sticker)
        }
        if !saved { try? FileManager.default.removeItem(at: url) }
        return saved ? .added : .notSaved
    }

    func remove(_ sticker: CharacterSticker, from mood: CharacterMood) {
        let saved = change { $0.choices[mood.rawValue]?.stickers.removeAll { $0.id == sticker.id } }
        if saved { try? FileManager.default.removeItem(at: pictureURL(sticker)) }
    }

    func addMood(_ mood: CharacterMood) {
        guard !character.isAdded(mood) else { return }
        change { $0.added.append(mood.rawValue) }
    }

    /// Take an added mood away, with its pictures. The six stay.
    func removeMood(_ mood: CharacterMood) {
        guard !mood.isCore, character.isAdded(mood) else { return }
        let going = character.choice(for: mood).stickers
        let saved = change { set in
            set.added.removeAll { $0 == mood.rawValue }
            set.choices[mood.rawValue] = nil
        }
        if saved { going.forEach { try? FileManager.default.removeItem(at: pictureURL($0)) } }
    }

    func setStrength(_ strength: CharacterStrength) { change { $0.strength = strength } }

    func setMovement(_ movement: CharacterMovement?, for mood: CharacterMood) {
        change { $0.choices[mood.rawValue, default: CharacterMoodChoice()].movement = movement }
    }

    /// Remove the character: every picture, every choice.
    func deleteAll() {
        try? FileManager.default.removeItem(at: folder)
        character = CharacterProfile()
        unread = false
    }

    // MARK: - Storage

    /// Apply a change and keep it. A change that can't be written is undone, so the screen never
    /// shows a choice that would be gone at the next launch.
    @discardableResult
    private func change(_ edit: (inout CharacterProfile) -> Void) -> Bool {
        // Never write over a character that is there but not read yet.
        loadIfNeeded()
        guard !unread else { return false }
        var next = character
        edit(&next)
        guard next != character else { return true }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try RecordJSONCodec.encoder().encode(next)
            try data.write(to: indexURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        StoreProtection.apply(Self.fileProtection, backupExcluded: false, to: indexURL)
        character = next
        return true
    }
}
