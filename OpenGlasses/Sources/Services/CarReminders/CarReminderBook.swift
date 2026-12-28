import Foundation

/// The two moments a car reminder can wait for. One event with a direction, whoever reports it.
enum CarEvent: String, Codable, CaseIterable, Sendable {
    case gettingIn = "getting_in"
    case gettingOut = "getting_out"

    /// "when you get …", for the model's replies.
    var phrase: String {
        switch self {
        case .gettingIn: return "get in the car"
        case .gettingOut: return "get out of the car"
        }
    }
}

struct CarReminder: Codable, Equatable, Identifiable {
    let id: String
    let message: String
    let event: CarEvent
    /// Said every time rather than once.
    let repeats: Bool
    var lastSaidAt: Date?
}

/// Plan PC: the wearer's car reminders and which of them are due. Pure, with the clock passed in.
///
/// A once-only reminder is taken out when it is said, so two reports of one drive cannot say it twice.
/// A repeating one stays quiet for `minimumGap`, so a connection that drops and returns, or a second
/// report of the same moment, is not a second reminder.
struct CarReminderBook: Codable, Equatable {
    static let minimumGap: TimeInterval = 10 * 60
    static let mostKept = 20

    private(set) var reminders: [CarReminder] = []
    /// The directions this phone has ever been told about. Until one has been, a reminder for it may
    /// be waiting for something that is not set up.
    private(set) var heard: Set<CarEvent> = []

    enum AddResult: Equatable { case added, alreadyThere, full }

    mutating func add(message: String, event: CarEvent, repeats: Bool, id: String = UUID().uuidString) -> AddResult {
        if reminders.contains(where: { $0.event == event && $0.repeats == repeats
            && $0.message.caseInsensitiveCompare(message) == .orderedSame }) { return .alreadyThere }
        guard reminders.count < Self.mostKept else { return .full }
        reminders.append(CarReminder(id: id, message: message, event: event, repeats: repeats))
        return .added
    }

    /// Takes out every reminder whose words contain `text`, and returns them.
    mutating func remove(matching text: String) -> [CarReminder] {
        let gone = reminders.filter { $0.message.localizedCaseInsensitiveContains(text) }
        reminders.removeAll { gone.contains($0) }
        return gone
    }

    mutating func removeAll() -> Int {
        defer { reminders = [] }
        return reminders.count
    }

    /// The reminders to say for `event`, in the order they were set.
    mutating func due(for event: CarEvent, at now: Date) -> [CarReminder] {
        heard.insert(event)
        let due = reminders.filter { reminder in
            guard reminder.event == event else { return false }
            guard let last = reminder.lastSaidAt else { return true }
            // A clock set back must not silence a reminder for good.
            return abs(now.timeIntervalSince(last)) >= Self.minimumGap
        }
        let ids = Set(due.map(\.id))
        reminders.removeAll { ids.contains($0.id) && !$0.repeats }
        for index in reminders.indices where ids.contains(reminders[index].id) {
            reminders[index].lastSaidAt = now
        }
        return due
    }
}
