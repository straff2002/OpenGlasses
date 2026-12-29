import Foundation

/// "And check in every 30 minutes", for something asked of the wearer's computer. The computer keeps the
/// time (`Tools/avenkin-desk/checkin.go`); what it says arrives as a message from it.
@MainActor
final class ComputerCheckIn {
    /// The program's own limits, held here too.
    nonisolated static let allowed = 5...240

    let minutes: Int
    /// Whether the computer said it will. A program from before check-ins ignores the request.
    private(set) var accepted = false

    init(minutes: Int) { self.minutes = minutes }

    /// The model's argument, which may be a number or text such as "30". Nil when there is none.
    nonisolated static func minutes(in args: [String: Any]) -> Int? {
        let given = args["check_in_minutes"]
        let number = given as? Double ?? (given as? Int).map(Double.init) ?? (given as? String).flatMap(Double.init)
        guard let number, number.isFinite, number != 0 else { return nil }
        return Int(min(max(number.rounded(), -1), 100_000))
    }

    /// "every 30 minutes", "every hour", "every 2 hours".
    nonisolated static func every(_ minutes: Int) -> String {
        guard minutes % 60 == 0 else { return "every \(minutes) minutes" }
        return minutes == 60 ? "every hour" : "every \(minutes / 60) hours"
    }

    /// What the wearer is told once it was asked: only what will happen.
    func told(messagesOn: Bool) -> String {
        let answer = "The answer will be read out when it comes."
        guard accepted else {
            return "Asked, but without check-ins: Avenkin Desk on that computer is too old for them and has to be updated. \(answer)"
        }
        // They come as messages from the computer.
        guard messagesOn else {
            return "Asked, but check-ins won't be heard: messages from the computer are off. They are turned on in Settings, Agentic Features, Your computer. \(answer)"
        }
        return "Asked. It will say how it's going about \(Self.every(minutes)), while Avenkin is open or listening. \(answer)"
    }

    func added(to body: Data?) -> Data? {
        guard let body, var fields = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else { return nil }
        fields["checkInMinutes"] = minutes
        return try? JSONSerialization.data(withJSONObject: fields)
    }

    private struct Answer: Decodable { let checkInMinutes: Int? }

    func readAnswer(_ body: Data) {
        accepted = (try? JSONDecoder().decode(Answer.self, from: body))?.checkInMinutes == minutes
    }
}
