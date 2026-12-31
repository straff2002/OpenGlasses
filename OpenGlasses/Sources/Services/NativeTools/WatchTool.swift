import Foundation

/// "Tell me when there's news about the ferry", "I'm waiting on a letter from the council" (Plan JO).
/// Sets, lists, pauses and removes; `WatchRunner` does the checking.
struct WatchTool: NativeTool {
    let name = "watch"
    let description = "Watch for something and tell the user by itself when it turns up. 'add' with 'topic' watches news headlines: 'tell me when there's news about the ferry strike'. 'add' with 'waiting_for' looks for something they are waiting on in their calendar, Reminders, and the email and notifications Avenkin is given: 'I'm waiting on a letter from the council'. Also 'list', 'pause', 'resume', 'remove', and 'why' for 'why did you tell me that?'. Not for news now (get_news), a price (price_watch) or a reminder at a time (reminder)."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": ["type": "string", "enum": ["add", "list", "pause", "resume", "remove", "why"]],
            "topic": ["type": "string",
                      "description": "For add: the news to watch for. Only the words a headline would have, as every one must be in it: 'ferry strike'"],
            "waiting_for": ["type": "string",
                            "description": "For add: what they are waiting on, in their words: 'a letter from the council'"],
            "name": ["type": "string",
                     "description": "For pause, resume, remove and why: words from the one meant. For why, leave out for the last thing told"],
            "id": ["type": "string", "description": "An id you were given, when several match"],
        ] as [String: Any],
        "required": ["action"],
    ]

    /// Plan LT §2: the topic is model-written and goes to the news search.
    var egressProfile: NativeEgressProfile? { .news }

    var runner: WatchRunner = .shared

    static let promise = "It checks a few times a day. If Avenkin is closed, the phone decides when, so it can be late. Tell the user so."
    static let handedOver = "Email is looked in only when the daily email check runs, and notifications only from apps the user has "
        + "read aloud. Both are set up in Settings, under Automation & Agents."
    static let unreadable = "The list of what is being watched can't be read on this phone right now, so nothing was changed."
    static let notificationsOff = "Notifications are off for Avenkin, so it can only tell them while the app is open. "
        + "The user can turn them on in the phone's Settings."

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change what I'm watching for")
        if runner.store.isUnreadable { runner.store.reload() }
        guard !runner.store.isUnreadable else { return Self.unreadable }
        switch (args["action"] as? String ?? "list").lowercased() {
        case "add", "set", "create": return await add(args)
        case "list", "show":
            ActivityToolReporting.noRow()
            return list()
        case "pause": return change(args) { pause($0) }
        case "resume": return change(args) { resume($0) }
        case "remove", "delete", "stop": return change(args) { remove($0) }
        case "why":
            ActivityToolReporting.noRow()
            return why(args)
        default: return "Unknown action. Use add, list, pause, resume, remove or why."
        }
    }

    // MARK: Adding

    private func add(_ args: [String: Any]) async -> String {
        let topic = Self.text(args["topic"]), awaited = Self.text(args["waiting_for"])
        guard (topic == nil) != (awaited == nil), let words = topic ?? awaited else {
            return "Not set. Give either 'topic', for news, or 'waiting_for', for something they are waiting on."
        }
        guard !WatchWords.tokens(words).isEmpty else { return "Not set. There are no words in that to look for." }
        if topic != nil, runner.conditions.medical {
            return "Not set. News isn't watched in Medical Compliance mode. Something they are waiting on still can be."
        }
        switch await runner.add(topic == nil ? .expectation : .topic, words) {
        case .full:
            return "Not set. \(Watcher.limit) things are being watched already, which is the most. Remove one first."
        case .noAccess:
            return "Not set. That is looked for in the calendar and Reminders, and Avenkin may read neither. "
                + "The user can allow it in the phone's Settings, under Privacy & Security."
        case .notSaved:
            return "Not set. It couldn't be saved on this phone."
        case .alreadyThere(let watcher):
            return "That is already being watched: \(watcher.words)."
        case .added(let watcher, let readable, let mayNotify):
            ActivityToolReporting.title("Started watching for something")
            var said: [String]
            switch watcher.kind {
            case .topic:
                said = ["Watching the news for: \(watcher.words). They'll be told of new headlines from now on, at most once a day."]
            case .expectation:
                let places = readable == [.calendar] ? "the calendar" : readable == [.reminders] ? "Reminders" : "the calendar and Reminders"
                said = ["Watching \(places) for: \(watcher.words).", Self.handedOver]
                if readable.count == 1 {
                    said.append(readable == [.calendar] ? "Avenkin isn't allowed to read Reminders." : "Avenkin isn't allowed to read the calendar.")
                }
            }
            said.append(Self.promise)
            if !mayNotify { said.append(Self.notificationsOff) }
            return said.joined(separator: " ")
        }
    }

    // MARK: Changing one

    private func change(_ args: [String: Any], _ make: (Watcher) -> String) -> String {
        switch find(args) {
        case .none(let words): return words
        case .one(let watcher): return make(watcher)
        }
    }

    private func pause(_ watcher: Watcher) -> String {
        guard !watcher.isPaused else { return "\(watcher.words) was already paused." }
        guard runner.setPaused(true, watcher.id) else { return "Not changed. It couldn't be saved on this phone." }
        ActivityToolReporting.title("Paused something I was watching for")
        return "Paused: \(watcher.words)."
    }

    private func resume(_ watcher: Watcher) -> String {
        guard watcher.isPaused else { return "\(watcher.words) wasn't paused." }
        guard runner.setPaused(false, watcher.id) else { return "Not changed. It couldn't be saved on this phone." }
        runner.checkSoon()
        ActivityToolReporting.title("Went back to watching for something")
        return "Watching again: \(watcher.words)."
    }

    private func remove(_ watcher: Watcher) -> String {
        guard runner.remove(watcher.id) else { return "Not changed. It couldn't be saved on this phone." }
        ActivityToolReporting.title("Stopped watching for something")
        return "Stopped watching for: \(watcher.words)."
    }

    // MARK: Reading

    /// Says that something was found, never what: a headline is only read out when it is asked for.
    private func list() -> String {
        let watchers = runner.store.watchers
        guard !watchers.isEmpty else { return "Nothing is being watched." }
        let conditions = runner.conditions
        return watchers.map { watcher in
            var line = watcher.kind == .topic ? "News about \(watcher.words)." : "Waiting on \(watcher.words)."
            if watcher.isPaused {
                line += " Paused."
            } else if watcher.kind == .topic, conditions.medical {
                line += " Not checked in Medical Compliance mode."
            } else if let checked = watcher.lastChecked {
                line += " Last checked \(when(checked))."
            } else {
                line += " Not checked yet."
            }
            if let last = watcher.findings.last { line += " Last told \(when(last.at))." }
            return "\(line) (id \(Self.id(watcher)))"
        }.joined(separator: "\n")
    }

    /// Why the wearer was told: what they asked for and when, and where it was found.
    private func why(_ args: [String: Any]) -> String {
        var watchers = runner.store.watchers
        if args["name"] != nil || args["id"] != nil {
            switch find(args) {
            case .none(let words): return words
            case .one(let watcher): watchers = [watcher]
            }
        }
        let told = watchers.flatMap { watcher in watcher.findings.map { (watcher: watcher, finding: $0) } }
        guard let last = told.max(by: { $0.finding.at < $1.finding.at }) else {
            return "Nothing that is being watched has been told to them."
        }
        let words = last.watcher.words
        let asked = "on \(when(last.watcher.createdAt)) they asked"
        guard let source = last.finding.source else {
            return "They were asked \(when(last.finding.at)) whether they are still waiting on \(words), because \(asked) and 30 days had passed."
        }
        let place: String
        switch source {
        case .news: place = "a news search" + (last.finding.publisher.map { ", published by \($0)" } ?? "")
        case .calendar: place = "their calendar"
        case .reminders: place = "their Reminders"
        case .email: place = "an email"
        case .notification: place = "a notification from another app"
        }
        let request = last.watcher.kind == .topic ? "for news about \(words)" : "to be told when \(words) turns up"
        return "They were told \(when(last.finding.at)) because \(asked) \(request). Found in \(place)"
            + (source.isMessage ? ", whose words aren't kept." : ": \"\(last.finding.text)\".")
            + (last.finding.isCertain ? "" : " Only some of their words were in it, so it might not be the one.")
    }

    // MARK: Finding one

    private enum Found {
        case none(String)
        case one(Watcher)
    }

    private func find(_ args: [String: Any]) -> Found {
        let all = runner.store.watchers
        guard !all.isEmpty else { return .none("Nothing is being watched.") }
        if let id = Self.text(args["id"])?.lowercased() {
            let matches = all.filter { $0.id.uuidString.lowercased().hasPrefix(id) }
            return matches.count == 1 ? .one(matches[0]) : .none("Nothing watched has that id. Use action 'list' to see them.")
        }
        // A model may name it under the word it was added with.
        let wanted = WatchWords.telling(Self.text(args["name"]) ?? Self.text(args["topic"]) ?? Self.text(args["waiting_for"]) ?? "")
        let matches = all.filter { Set(wanted).isSubset(of: WatchWords.tokens($0.words)) }
        if matches.count == 1 { return .one(matches[0]) }
        guard !matches.isEmpty else {
            return .none("Nothing watched has those words: \(all.map(\.words).joined(separator: "; ")).")
        }
        return .none("Which one? Nothing was changed. " + matches.map { "\($0.words) (id \(Self.id($0)))" }.joined(separator: "; ") + ".")
    }

    static func id(_ watcher: Watcher) -> String { String(watcher.id.uuidString.lowercased().prefix(8)) }

    private static func text(_ value: Any?) -> String? {
        guard let line = (value as? String)?.split(whereSeparator: \.isWhitespace).joined(separator: " "), !line.isEmpty else { return nil }
        return String(line.prefix(Watcher.wordsLength))
    }

    private func when(_ date: Date) -> String {
        WatchPhraser.when(date, hasTime: true, now: runner.now(), calendar: runner.calendar())
    }
}
