import Foundation

/// One source Google sent with an answer from its Maps server.
struct GoogleMapsSource: Codable, Equatable, Hashable, Sendable {
    /// Google's own title for the source, shown as it came.
    let title: String
    /// Where the source opens. Nil when Google sent no address, or one that is not Google's.
    let url: String?

    static let titleLimit = 160

    init(title: String?, url: String?) {
        let title = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.isEmpty ? GoogleMapsAnswer.name : String(title.prefix(Self.titleLimit))
        self.url = url.flatMap { GoogleMapsAnswer.isGoogleAddress($0) ? $0 : nil }
    }

    /// Who the source is credited to. Weather can point at Google Search rather than Google Maps.
    var credit: String {
        guard let url, let parsed = URL(string: url), let host = parsed.host?.lowercased() else {
            return GoogleMapsAnswer.name
        }
        let isMaps = host.hasPrefix("maps.") || host == "goo.gl" || parsed.path.lowercased().hasPrefix("/maps")
        return isMaps ? GoogleMapsAnswer.name : "Google"
    }
}

/// That a reply rests on Google Maps, and the sources that go under it. The list can be empty:
/// looking up a place's id brings none.
struct GoogleMapsUse: Codable, Equatable, Sendable {
    let sources: [GoogleMapsSource]
}

/// What Google asks of an app that shows answers from its Maps server (Plan OY, "Google Maps"):
/// the sources directly under the answer, a notice when it is used, and nothing kept outside the
/// wearer's own conversation. It goes by the server's address, so a server added by hand gets the
/// same treatment as the catalogue's.
enum GoogleMapsAnswer {
    /// Never translated, never recased, never broken over two lines: Google's attribution rules.
    static let name = "Google Maps"
    static let host = "mapstools.googleapis.com"
    private static let sourceLimit = 60

    static func isGoogleMaps(serverURL: String) -> Bool {
        URL(string: serverURL)?.host?.lowercased() == host
    }

    /// What the model is told when the call came from somewhere that cannot show the sources.
    static let refusal = "Google Maps was not asked. Its answers can only be used in an ordinary saved "
        + "conversation, spoken or typed, because its sources must be shown under the reply. They cannot be used in "
        + "a live voice session, a private conversation, a task that runs by itself or an open job, or while "
        + "conversation history is off. Tell the user that, and do not answer as if Google Maps had been asked."

    /// Added to each of the server's tools as the model is told about it.
    static let toolNote = " When you use this, the app lists the Google Maps sources under your reply. If the user "
        + "asks where the information came from, say Google Maps, and that the sources are under the reply in "
        + "Avenkin. Leave out markers such as [0], and do not save the answer with another tool."

    /// The note the model reads with an earlier reply that rested on Google Maps.
    static let replayNote = "[Note from the app: this reply used information from Google Maps, and its sources are "
        + "listed under it in Avenkin. If the user asks where it came from, say so.]"

    // MARK: - Reading the sources

    /// Every source in a `tools/call` answer, in Google's order, each once.
    static func sources(in data: Data) -> [GoogleMapsSource] {
        guard let result = MCPAnswerReader.object(data)?["result"] as? [String: Any] else { return [] }
        var found: [GoogleMapsSource] = []
        if let structured = result["structuredContent"] { collect(structured, into: &found) }
        if found.isEmpty {
            for part in result["content"] as? [[String: Any]] ?? [] {
                guard let text = part["text"] as? String,
                      let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { continue }
                collect(json, into: &found)
            }
        }
        return merged(found)
    }

    static func merged(_ sources: [GoogleMapsSource]) -> [GoogleMapsSource] {
        var seen = Set<GoogleMapsSource>()
        return Array(sources.filter { seen.insert($0).inserted }.prefix(sourceLimit))
    }

    private static func collect(_ value: Any, into found: inout [GoogleMapsSource]) {
        if let list = value as? [Any] {
            for item in list { collect(item, into: &found) }
            return
        }
        guard let object = value as? [String: Any] else { return }
        let attribution = object["attribution"] as? [String: Any]
        let place = (object["googleMapsLinks"] as? [String: Any])?["placeUrl"] as? String
        if attribution != nil || place != nil {
            found.append(GoogleMapsSource(title: attribution?["title"] as? String,
                                          url: place ?? attribution?["url"] as? String))
        }
        for key in object.keys.sorted() where key != "attribution" && key != "googleMapsLinks" {
            collect(object[key] as Any, into: &found)
        }
    }

    /// An https address on one of Google's own hosts: a source is opened from the reply.
    static func isGoogleAddress(_ address: String) -> Bool {
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return false }
        if host == "maps.app.goo.gl" || host == "goo.gl" { return true }
        return host.range(of: #"^([a-z0-9-]+\.)*google\.(com|[a-z]{2}|com?\.[a-z]{2})$"#,
                          options: .regularExpression) != nil
    }
}

/// What the turn in flight got from Google Maps. Bound for a turn whose reply is saved with its
/// sources under it; with none bound, `MCPClient` does not ask Google Maps at all.
final class GoogleMapsTurn: @unchecked Sendable {
    @TaskLocal static var current: GoogleMapsTurn?

    private let lock = NSLock()
    private var isUsed = false
    private var sources: [GoogleMapsSource] = []

    /// Nil when the turn's reply could not carry the sources: it is not saved, or it would go into
    /// a job's record, which is kept and handed on.
    static func forTurn(isSaved: Bool, jobOpen: Bool) -> GoogleMapsTurn? {
        isSaved && !jobOpen ? GoogleMapsTurn() : nil
    }

    func note(_ more: [GoogleMapsSource]) {
        lock.lock(); defer { lock.unlock() }
        isUsed = true
        sources = GoogleMapsAnswer.merged(sources + more)
    }

    /// What goes with the reply; nil when Google Maps was not used.
    var use: GoogleMapsUse? {
        lock.lock(); defer { lock.unlock() }
        return isUsed ? GoogleMapsUse(sources: sources) : nil
    }
}

/// The notices Google asks for: on the screen each time, spoken the first time and again before
/// six months are out, and always to be found in Settings.
enum GoogleMapsNotice {
    /// Google allows six months between spoken notices.
    static let spokenEvery: TimeInterval = 150 * 86_400
    /// Google allows two years in the wearer's own conversation.
    static let keptFor: TimeInterval = 700 * 86_400
    static let lastSpokenKey = "googleMapsNoticeLastSpoken"

    static var text: String {
        String(localized: "AI-generated content might include information from Google Maps. The sources are under each answer in Avenkin.",
               comment: "A notice Google requires, shown under an answer and in Settings, and sometimes spoken. Keep “Google Maps” in English exactly as written.")
    }

    static var lensLine: String {
        String(localized: "Might include information from Google Maps. Sources on your phone",
               comment: "The last line of an answer on the glasses' display. Keep “Google Maps” in English exactly as written.")
    }

    static func isDue(lastSpoken: Date?, now: Date) -> Bool {
        guard let lastSpoken, lastSpoken <= now else { return true }
        return now.timeIntervalSince(lastSpoken) >= spokenEvery
    }

    static func isDue(defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        isDue(lastSpoken: defaults.object(forKey: lastSpokenKey) as? Date, now: now)
    }

    static func noteSpoken(defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(now, forKey: lastSpokenKey)
    }
}
