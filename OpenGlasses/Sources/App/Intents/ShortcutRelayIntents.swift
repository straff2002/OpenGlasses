import AppIntents

/// "Get Next Shortcut to Run": the relay Shortcut asks Avenkin what to run (`AutomationShortcutRelay`).
///
/// It answers with one waiting run as text, handed out once, or with an empty one when nothing is
/// waiting. The relay asks again after each, so a Shortcut that stops on an error, which stops the
/// relay with it, takes no other run down.
///
/// Both actions run in the background and with the phone locked: that is the whole point of them.
/// Only runs the assistant has already been allowed to make are ever waiting here.
struct GetNextShortcutRunIntent: AppIntent {
    static var title: LocalizedStringResource = "Get Next Shortcut to Run"
    static var description = IntentDescription(
        "For the Avenkin Relay shortcut: gives it the next shortcut your assistant wants to run, or nothing."
    )

    static var isDiscoverable: Bool { true }
    static var openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Relay Version", description: "The version of the relay shortcut that is asking", default: 1)
    var relayVersion: Int

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: AutomationShortcutRelay.shared.next(forRelayVersion: relayVersion))
    }
}

/// "Hand Back Shortcut Result": the relay Shortcut gives Avenkin what a run returned.
///
/// The result is outside text, like any Shortcut's output, and reaches the model framed as such by
/// the tool that asked for the run. It is accepted only for a run that is out, by that run's own
/// random id, and only once.
struct HandBackShortcutResultIntent: AppIntent {
    static var title: LocalizedStringResource = "Hand Back Shortcut Result"
    static var description = IntentDescription(
        "For the Avenkin Relay shortcut: gives your assistant what a shortcut returned."
    )

    static var isDiscoverable: Bool { true }
    static var openAppWhenRun: Bool = false
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @Parameter(title: "Run", description: "Which run this is the result of")
    var run: String

    /// Optional, so that a Shortcut that returns nothing raises no question.
    @Parameter(title: "Result", description: "What the shortcut returned")
    var result: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        AutomationShortcutRelay.shared.handBack(requestID: run, result: result ?? "")
        return .result()
    }
}
