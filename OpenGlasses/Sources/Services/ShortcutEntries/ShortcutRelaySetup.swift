import Combine
import Foundation
import UserNotifications

/// How Test the Relay ended. It says which step failed, so the screen can say what to do about it.
enum ShortcutRelayTestOutcome: Equatable, Sendable {
    case passed(version: Int)
    /// Shortcuts could not run it, or something else of that name answered.
    case notFound
    /// It ran in front and gave no answer: a question left unanswered, or the wearer came back early.
    case unfinished
    /// Avenkin may not post notifications, so nothing can start the relay.
    case notificationsOff
    /// It answers, and the notification did not start it: the automation is off.
    case notStarted
    /// The notification started it, and no answer came back.
    case startedNoAnswer
}

/// Test the Relay, in two steps. First Shortcuts is opened to run the relay with the wearer there,
/// which shows it is installed and is when Shortcuts asks its questions. Then the notification is
/// posted, as for any run, which shows that the automation is on.
///
/// The run it asks for both times is the relay itself. The one inside finds nothing waiting and says
/// so, which is handed back. So the test does what a real run does, one Shortcut run by the relay and
/// its answer returned, and touches nothing. The Shortcut has no step of its own for being tested.
@MainActor
struct ShortcutRelayTest {
    let relay: AutomationShortcutRelay
    /// Opens Shortcuts to run the relay, and says how that ended.
    var runInFront: @MainActor () async -> ShortcutRunner.Ending = {
        await ShortcutRunner.runToEnding(shortcutName: AutomationShortcutRelay.shortcutName, input: nil,
                                         toolName: "shortcut_check", relay: NoShortcutRelay()).ending
    }
    /// Whether notifications may be posted, asking the first time.
    var notificationsAllowed: @MainActor () async -> Bool = ShortcutRelayTest.askForNotifications
    var post: @MainActor (_ requestID: String) async -> Bool = ShortcutRelayNotification.post

    func run() async -> ShortcutRelayTestOutcome {
        let outcome = await steps()
        if case .passed(let version) = outcome {
            relay.note(.passedTest(version: version))
        } else {
            relay.note(.failedTest)
        }
        return outcome
    }

    private func steps() async -> ShortcutRelayTestOutcome {
        guard await notificationsAllowed() else { return .notificationsOff }

        var ending = ShortcutRunner.Ending.notRun
        // The answer comes back before Shortcuts does, so there is nothing to wait for afterwards.
        let inFront = await relay.run(shortcutName: AutomationShortcutRelay.shortcutName,
                                      input: "{}",
                                      collectWithin: 0, answerWithin: 0) { _ in
            ending = await runInFront()
            return false
        }
        guard case .answered(let reply) = inFront else { return ending == .failed ? .notFound : .unfinished }
        guard version(answering: reply) != nil else { return .notFound }

        let byItself = await relay.run(shortcutName: AutomationShortcutRelay.shortcutName,
                                       input: "{}",
                                       collectWithin: AutomationShortcutRelay.collectTimeout,
                                       answerWithin: ShortcutRunner.relayAnswerTimeout, start: post)
        switch byItself {
        case .answered(let reply): return version(answering: reply).map { .passed(version: $0) } ?? .notFound
        case .notTaken: return .notStarted
        case .takenNoAnswer: return .startedNoAnswer
        }
    }

    /// The version that asked for work, when what came back is the relay's own answer.
    private func version(answering reply: ShortcutCallbackManager.Reply) -> Int? {
        guard reply.text.trimmingCharacters(in: .whitespacesAndNewlines) == AutomationShortcutRelay.idleReply
        else { return nil }
        return relay.record?.lastVersion
    }

    static func askForNotifications() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .notDetermined: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        case .denied: return false
        @unknown default: return false
        }
    }
}

/// What the relay's screen shows, and what its buttons do.
@MainActor
final class ShortcutRelaySetupModel: ObservableObject {
    @Published private(set) var standing: ShortcutRelayStanding
    @Published private(set) var updateAvailable: Bool
    @Published private(set) var lastAsked: Date?
    @Published private(set) var isTesting = false
    @Published private(set) var outcome: ShortcutRelayTestOutcome?

    private let relay: AutomationShortcutRelay
    private let test: ShortcutRelayTest

    init(relay: AutomationShortcutRelay? = nil, test: ShortcutRelayTest? = nil) {
        let relay = relay ?? .shared
        self.relay = relay
        self.test = test ?? ShortcutRelayTest(relay: relay)
        standing = relay.standing
        updateAvailable = ShortcutRelayStandings.updateAvailable(relay.record)
        lastAsked = relay.record?.lastAsked
    }

    func refresh() {
        standing = relay.standing
        updateAvailable = ShortcutRelayStandings.updateAvailable(relay.record)
        lastAsked = relay.record?.lastAsked
    }

    func noteAddOpened() {
        outcome = nil
        relay.note(.addOpened)
        refresh()
    }

    func runTest() async {
        guard !isTesting else { return }
        isTesting = true
        outcome = nil
        outcome = await test.run()
        isTesting = false
        refresh()
    }

    /// Runs open Shortcuts again. The Shortcut stays until the wearer deletes it.
    func stopUsing() {
        outcome = nil
        relay.note(.removed)
        refresh()
    }

    /// The signed Shortcut in the app; nil when it is missing.
    nonisolated static func file(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: AutomationShortcutRelay.shortcutName, withExtension: "shortcut")
    }
}

/// The screen's words for each state and each way the test can end.
enum ShortcutRelayWording {
    static var screenTitle: String {
        String(localized: "Run in the Background", comment: "Screen title: the assistant runs Shortcuts without the Shortcuts app opening.")
    }

    static func standing(_ standing: ShortcutRelayStanding) -> String {
        switch standing {
        case .notSetUp: return String(localized: "Not set up", comment: "Shortcuts run in the background: not set up yet.")
        case .setUpNotTested: return String(localized: "Not tested", comment: "Shortcuts run in the background: added, and the test hasn't passed.")
        case .ready: return String(localized: "On", comment: "Shortcuts run in the background: working.")
        }
    }

    static func outcome(_ outcome: ShortcutRelayTestOutcome) -> String {
        let name = AutomationShortcutRelay.shortcutName
        switch outcome {
        case .passed:
            return String(localized: "It works. Shortcuts the assistant runs now stay in the background, with your iPhone locked too.")
        case .notFound:
            return String(localized: "Shortcuts has no “\(name)” that answers as this one should. Add it again and keep its name as it is.")
        case .unfinished:
            return String(localized: "The test didn't finish. Try again, answer anything Shortcuts asks with Always Allow, and wait until Avenkin is back.")
        case .notificationsOff:
            return String(localized: "Avenkin's notifications are off, and one is needed to start each run. Turn them on in iPhone Settings, under Avenkin.")
        case .notStarted:
            return String(localized: "The Shortcut is there, but its automation didn't start. In Shortcuts, open “\(name)” and turn on Enabled. Also check that Avenkin's notifications arrive at once, not in a summary.")
        case .startedNoAnswer:
            return String(localized: "The automation started and didn't finish. Look for a notification from Shortcuts, answer it with Always Allow, then test again.")
        }
    }
}
