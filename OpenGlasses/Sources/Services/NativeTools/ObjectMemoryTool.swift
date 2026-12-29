import Foundation
import CoreLocation

/// Spatial object memory: "Remember where I put my keys" → saves object + location + time.
/// "Where are my keys?" → retrieves with distance and directions.
struct ObjectMemoryTool: NativeTool {
    let name = "object_memory"
    let description = "Remember where physical objects are. Actions: 'save' (remember an object's location), 'find' (where is something? Matches part of a name and also checks the user's other saved facts), 'list' (all remembered objects; try it if 'find' has nothing, in case it was saved under another name), 'forget' (remove an object by its saved name)."

    let locationService: LocationService
    var store: ObjectMemoryStore = .shared
    /// The wearer's other saved facts, already scoped (see `MyMemoryToolScope`): something said as
    /// "remember that…" is kept there rather than here.
    var facts: @MainActor () -> [MemoryFact] = { [] }
    /// The wearer's memory switch. Off, their saved facts are not read (Plan FI).
    var memoryEnabled: () -> Bool = { Config.userMemoryEnabled }

    static let maxSpoken = 4

    var parametersSchema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "action": ["type": "string", "description": "save, find, list, or forget"],
                "object": ["type": "string", "description": "The object name (e.g. 'keys', 'wallet', 'passport'). Where the car is parked belongs to the parking tool."],
                "location_description": ["type": "string", "description": "Where the object is (e.g. 'kitchen counter', 'left jacket pocket'). For save only."],
            ],
            "required": ["action"],
        ]
    }

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change where you put something")
        let action = (args["action"] as? String ?? "list").lowercased()
        let objectName = (args["object"] as? String)?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        switch action {
        case "save", "remember", "put":
            guard let name = objectName, !name.isEmpty else {
                return "What object should I remember? Say something like: remember my keys are on the kitchen counter."
            }
            let locationDesc = (args["location_description"] as? String) ?? "here"
            // "Here" means nothing later without a position.
            if args["location_description"] as? String == nil { _ = await locationService.fixForRequest() }
            let currentLoc = await MainActor.run { locationService.recentFix() }

            let entry = ObjectMemoryEntry(
                id: UUID().uuidString,
                objectName: name,
                locationDescription: locationDesc,
                latitude: currentLoc?.coordinate.latitude,
                longitude: currentLoc?.coordinate.longitude,
                savedAt: Date()
            )
            store.save(entry)
            ActivityToolReporting.title("Remembered where you put something")
            return "Got it — I'll remember your \(name) is at \(locationDesc)."

        case "find", "where", "locate":
            ActivityToolReporting.noRow()
            guard let name = objectName, !name.isEmpty else {
                return "What are you looking for?"
            }
            return find(name)

        case "list":
            ActivityToolReporting.noRow()
            let entries = store.all()
            if entries.isEmpty {
                return "I'm not remembering any objects right now. Say something like: remember my keys are on the hall table."
            }
            let list = entries.map { "\($0.objectName) at \($0.locationDescription) (\($0.timeAgoString) ago)" }.joined(separator: ". ")
            return "I'm remembering \(entries.count) objects: \(list)"

        case "forget", "remove", "delete":
            guard let name = objectName, !name.isEmpty else {
                return "Which object should I forget?"
            }
            return forget(name)

        default:
            return "Unknown action '\(action)'. Use: save, find, list, or forget."
        }
    }

    // MARK: - Find

    private func find(_ name: String) -> String {
        let match = ObjectNameMatcher.closest(to: name, in: store.all(), name: \.objectName)
        let savedFacts = memoryEnabled() ? facts() : []

        if let match, match.closeness != .looser {
            var reply = match.items.count == 1 ? "" : "I have \(match.items.count) that could be your \(name). "
            reply += match.items.prefix(Self.maxSpoken).map { place($0) }.joined(separator: " ")
            if match.items.count > Self.maxSpoken {
                reply += " There are \(match.items.count - Self.maxSpoken) more."
            }
            // Told more recently, as a fact: it may have moved.
            let newer = ObjectFactFinder.facts(about: name, in: savedFacts, after: match.items[0].savedAt)
            if !newer.isEmpty {
                reply += " Saved since then: \(newer.prefix(2).map(\.text).joined(separator: "; "))."
            }
            return reply
        }

        let about = ObjectFactFinder.facts(about: name, in: savedFacts)
        if !about.isEmpty {
            return "From your saved facts: "
                + about.prefix(Self.maxSpoken).map(\.text).joined(separator: "; ") + "."
        }
        if let match {
            return "I don't have anything saved for your \(name). The closest I have is: "
                + match.items.prefix(Self.maxSpoken).map { place($0) }.joined(separator: " ")
        }
        let nothing = "I don't have anything saved about where your \(name) is."
        return memoryEnabled() ? nothing
            : nothing + " Saved memory is turned off, so I only checked the objects you've had me keep track of."
    }

    /// "Spare garage remote: hallway cabinet, saved 3 days ago. That's about 80 meters from here."
    private func place(_ entry: ObjectMemoryEntry) -> String {
        let location = entry.locationDescription == "here"
            ? "where you were when you told me" : entry.locationDescription
        var text = "\(entry.objectName.prefix(1).uppercased() + entry.objectName.dropFirst()): "
            + "\(location), saved \(entry.timeAgoString) ago."

        // Add distance if we have GPS for both
        if let savedLat = entry.latitude, let savedLng = entry.longitude,
           let current = locationService.recentFix(within: LocationFreshness.area) {
            let distance = current.distance(from: CLLocation(latitude: savedLat, longitude: savedLng))
            if distance < 50 {
                text += " That's very close to where you are now."
            } else if distance < 500 {
                text += " That's about \(Int(distance)) meters from here."
            } else {
                text += " That's about \(String(format: "%.1f", distance / 1000)) km from here."
            }
        }
        return text
    }

    // MARK: - Forget

    /// Removing is stricter than finding: only the same name goes. Anything less certain is named,
    /// so the wearer can say which, because there is no way back from a wrong one.
    private func forget(_ name: String) -> String {
        guard let match = ObjectNameMatcher.closest(to: name, in: store.all(), name: \.objectName) else {
            return "I don't have an object called \(name) saved. If you asked me to remember it as a fact, it can be forgotten with my_memory."
        }
        let doomed = match.items.first { $0.objectName == name } ?? match.items[0]
        guard match.closeness == .same, match.items.count == 1 || doomed.objectName == name else {
            let names = match.items.prefix(Self.maxSpoken).map(\.objectName).joined(separator: ", ")
            return "I haven't forgotten anything. I don't have exactly \(name) saved; the closest is: \(names). Say which one to forget by its full name."
        }
        guard store.delete(doomed.objectName) else {
            return "I couldn't forget where your \(doomed.objectName) is."
        }
        ActivityToolReporting.title("Forgot where something was")
        return "Forgotten: \(doomed.objectName)."
    }
}

// MARK: - Storage

struct ObjectMemoryEntry: Codable, Identifiable {
    let id: String
    let objectName: String
    let locationDescription: String
    let latitude: Double?
    let longitude: Double?
    let savedAt: Date

    var timeAgoString: String {
        let seconds = max(0, Int(Date().timeIntervalSince(savedAt)))
        func span(_ count: Int, _ unit: String) -> String { "\(count) \(unit)\(count == 1 ? "" : "s")" }
        if seconds < 60 { return span(seconds, "second") }
        if seconds < 3600 { return span(seconds / 60, "minute") }
        if seconds < 86400 { return span(seconds / 3600, "hour") }
        return span(seconds / 86400, "day")
    }
}

class ObjectMemoryStore {
    static let shared = ObjectMemoryStore()
    private let key = "objectMemory"

    /// Injectable so an erasure test can seed and clear entries without touching the wearer's own
    /// preference domain.
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func all() -> [ObjectMemoryEntry] {
        guard let data = defaults.data(forKey: key),
              let entries = try? JSONDecoder().decode([ObjectMemoryEntry].self, from: data) else {
            return []
        }
        return entries.sorted { $0.savedAt > $1.savedAt }
    }

    func save(_ entry: ObjectMemoryEntry) {
        var entries = all()
        entries.removeAll { $0.objectName == entry.objectName }
        entries.append(entry)
        persist(entries)
    }

    func find(_ objectName: String) -> ObjectMemoryEntry? {
        all().first { $0.objectName == objectName.lowercased() }
    }

    func delete(_ objectName: String) -> Bool {
        var entries = all()
        let before = entries.count
        entries.removeAll { $0.objectName == objectName.lowercased() }
        if entries.count < before {
            persist(entries)
            return true
        }
        return false
    }

    private func persist(_ entries: [ObjectMemoryEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }
}
