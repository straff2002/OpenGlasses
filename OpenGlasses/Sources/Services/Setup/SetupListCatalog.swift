import Foundation

// Plan PW: setup by what you want Avenkin for. Each purpose has a short list of what it needs, in
// one place, in the order to do it. Lists, not profiles: picking a purpose writes nothing, and the
// wearer moves each switch. Pure data here; `SetupListState` decides how a row is drawn and
// `SetupListStore` reads and writes the settings.

/// What someone wants Avenkin for. Its own type rather than a new `ScenarioIntent` case: an older
/// build that read an intent it did not know would drop the whole Things to Try record.
enum SetupPurpose: String, CaseIterable, Identifiable, Sendable {
    case everyday
    case seeing
    case gettingAround
    case work
    /// The advanced list: last, so someone experienced finds it and everyone else reads past it.
    case automation

    var id: String { rawValue }

    /// The Things to Try group with the same meaning. The advanced list has none.
    var intent: ScenarioIntent? {
        switch self {
        case .everyday: return .everyday
        case .seeing: return .seeing
        case .gettingAround: return .gettingAround
        case .work: return .work
        case .automation: return nil
        }
    }

    var title: String {
        intent?.title ?? String(localized: "Automation and agents",
                                comment: "Set up: one of the things someone can want Avenkin for. The Settings page is called “Automation & Agents”.")
    }

    var subtitle: String {
        intent?.subtitle ?? String(localized: "Daily checks, tasks it does for you, and your computer",
                                   comment: "Set up: the line under “Automation and agents”.")
    }

    var icon: String {
        switch self {
        case .everyday: return "sun.max"
        case .seeing: return "text.viewfinder"
        case .gettingAround: return "map"
        case .work: return "briefcase"
        case .automation: return "stairs"
        }
    }
}

/// Everything a list can hold.
enum SetupRowID: String, CaseIterable, Hashable, Sendable {
    case myDay, morningBriefing, memorySuggestions, appleHome, homeAssistant
    case visionModel, readingAccessibility, describeScreenshots
    case location, parking, translation
    case emailChecks, meetingRecords, myManuals
    case workOnItsOwn, yourComputer, toolServers, wholePath
}

struct SetupRow: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Switched here. Never for anything that sends something new off the phone.
        case toggle
        /// Opens its own screen, where its own words and its own consent are.
        case connect
        /// iOS asks, when the row is pressed.
        case permission(SetupPermission)
    }

    let id: SetupRowID
    /// The entry in `SettingsIndex` this row follows: its screen, and whether this person may see it.
    let indexID: String
    let kind: Kind
    /// The row that has to be on first.
    var needs: SetupRowID?
}

enum SetupListCatalog {
    /// The most rows a list may have.
    static let maximumRows = 5

    static func rows(for purpose: SetupPurpose) -> [SetupRow] {
        ids(for: purpose).map(row)
    }

    private static func ids(for purpose: SetupPurpose) -> [SetupRowID] {
        switch purpose {
        case .everyday: return [.myDay, .morningBriefing, .memorySuggestions, .appleHome, .homeAssistant]
        case .seeing: return [.visionModel, .readingAccessibility, .describeScreenshots]
        case .gettingAround: return [.location, .parking, .myDay, .translation]
        case .work: return [.myDay, .emailChecks, .meetingRecords, .myManuals]
        case .automation: return [.emailChecks, .workOnItsOwn, .yourComputer, .toolServers, .wholePath]
        }
    }

    static func row(_ id: SetupRowID) -> SetupRow {
        switch id {
        case .myDay: return .init(id: id, indexID: "my-day", kind: .toggle)
        case .morningBriefing: return .init(id: id, indexID: "morning-briefing", kind: .toggle, needs: .myDay)
        case .memorySuggestions: return .init(id: id, indexID: "memory-suggestions", kind: .toggle)
        // Apple Home has no screen of its own. It works where the assistant may control the home.
        case .appleHome: return .init(id: id, indexID: "smart-home-control", kind: .permission(.homeData))
        case .homeAssistant: return .init(id: id, indexID: "home-assistant", kind: .connect)
        case .visionModel: return .init(id: id, indexID: "ai-models", kind: .connect)
        case .readingAccessibility: return .init(id: id, indexID: "reading-accessibility", kind: .toggle)
        case .describeScreenshots: return .init(id: id, indexID: "describe-screenshots", kind: .connect)
        case .location: return .init(id: id, indexID: "walking-navigation", kind: .permission(.location))
        case .parking: return .init(id: id, indexID: "save-when-a-drive-ends", kind: .toggle)
        // Its own screen, because captions can be translated by a cloud service.
        case .translation: return .init(id: id, indexID: "translation", kind: .connect)
        case .emailChecks: return .init(id: id, indexID: "email-message-checks", kind: .connect)
        case .meetingRecords: return .init(id: id, indexID: "meeting-records", kind: .connect)
        case .myManuals: return .init(id: id, indexID: "category-my-manuals", kind: .connect)
        case .workOnItsOwn: return .init(id: id, indexID: "work-on-its-own", kind: .toggle)
        case .yourComputer: return .init(id: id, indexID: "your-computer", kind: .connect, needs: .workOnItsOwn)
        case .toolServers: return .init(id: id, indexID: "mcp-servers", kind: .connect)
        case .wholePath: return .init(id: id, indexID: "the-whole-path", kind: .connect)
        }
    }
}

extension SetupRow {
    /// The name the setting has on its own screen, except where the row is not a setting.
    var title: String {
        switch id {
        case .appleHome:
            return String(localized: "Apple Home", comment: "Apple's smart home app. Use Apple's own name for it.")
        case .visionModel: return String(localized: "A model that can see pictures")
        case .location: return String(localized: "Location")
        default: return SettingsIndex.entry(indexID)?.title ?? ""
        }
    }

    /// One line: what the wearer gets.
    var detail: String {
        switch id {
        case .myDay: return String(localized: "Your calendar, reminders and weather together")
        case .morningBriefing: return String(localized: "Hear My Day at the start of each day")
        case .memorySuggestions: return String(localized: "Offers to remember what you tell it")
        case .appleHome: return String(localized: "Lights and scenes, by voice")
        case .homeAssistant: return String(localized: "Use the Home Assistant server you run")
        case .visionModel: return String(localized: "The one you use now can't")
        case .readingAccessibility: return String(localized: "Reads, simplifies and translates what you look at")
        case .describeScreenshots:
            return String(localized: "Take a screenshot in any app and hear what is on the screen.")
        case .location: return String(localized: "For places, directions and the weather")
        case .parking: return String(localized: "Then ask where you parked")
        case .translation: return String(localized: "Read what someone is saying in your language")
        case .emailChecks:
            return String(localized: "A daily look at what's unread. You hear only about what needs you.")
        case .meetingRecords: return String(localized: "Ask for a summary, and find it here")
        case .myManuals: return String(localized: "Ask about the manuals you add")
        case .workOnItsOwn: return String(localized: "Tasks on a schedule and jobs of more than one step. Risky actions still wait for your yes.")
        case .yourComputer: return String(localized: "Send it a picture, or ask Claude Code on it")
        case .toolServers: return String(localized: "Connect the services you use")
        case .wholePath: return String(localized: "What Automation & Agents can do, from the simplest up.")
        }
    }

    /// What a row that is done says. Nil for a switch, which shows it, and for a place to look.
    var doneWord: String? {
        switch id {
        case .location, .appleHome: return String(localized: "Allowed")
        case .translation: return String(localized: "On")
        case .myManuals: return String(localized: "Added")
        case .homeAssistant, .yourComputer, .toolServers: return String(localized: "Connected")
        default: return nil
        }
    }

    var icon: String {
        switch id {
        case .myDay: return "calendar"
        case .morningBriefing: return "sunrise"
        case .memorySuggestions: return "lightbulb"
        case .appleHome: return "house"
        case .homeAssistant: return "server.rack"
        case .visionModel: return "eye"
        case .readingAccessibility: return "text.viewfinder"
        case .describeScreenshots: return "camera.viewfinder"
        case .location: return "location"
        case .parking: return "car"
        case .translation: return "captions.bubble"
        case .emailChecks: return "envelope.badge"
        case .meetingRecords: return "text.book.closed"
        case .myManuals: return "book"
        case .workOnItsOwn: return "gearshape.arrow.triangle.2.circlepath"
        case .yourComputer: return "desktopcomputer"
        case .toolServers: return "wrench.and.screwdriver"
        case .wholePath: return "stairs"
        }
    }
}
