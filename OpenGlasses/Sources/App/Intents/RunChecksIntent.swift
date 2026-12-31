import AppIntents

/// "Run Avenkin's Checks": what the wearer's own Shortcut runs at a time they chose (Plan LM P5).
///
/// iOS decides when background refresh runs, and may not run it at all overnight. This runs the same
/// pass, with the same limits: only what is due, inside the same seconds, recorded the same way.
///
/// It returns nothing and never fails, because Shortcuts would show the wearer each failure. What a
/// check finds reaches them the way that check always does.
struct RunChecksIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Avenkin's Checks"
    static var description = IntentDescription(
        "Checks what is due now: what you asked Avenkin to watch, your price watches, and reminders that keep asking."
    )

    static var isDiscoverable: Bool { true }
    static var openAppWhenRun: Bool = false
    // A time the wearer chose is often one when the phone is locked.
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    /// iOS ends an action after about thirty seconds. Waiting for the app takes up to four of them, and
    /// a search started just before the end can take five more than it was given.
    static let budget: TimeInterval = 20

    @MainActor
    func perform() async throws -> some IntentResult {
        // Some checks need the app set up and join the pass when it is. Without it the others still run.
        _ = try? await IntentSupport.awaitConnectedAppState()
        await BackgroundRefreshCoordinator.shared.runNow(trigger: .shortcut, budget: Self.budget)
        return .result()
    }
}
