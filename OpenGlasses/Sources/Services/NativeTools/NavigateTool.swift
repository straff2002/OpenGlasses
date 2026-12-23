import Foundation

/// Plan CA — hands-free walking directions: "navigate to Blue Bottle Coffee", "stop
/// navigation", "how far to go?". Thin voice adapter over `WalkingRouteService` (resolved via
/// `AppStateProvider` at execution time — the service is per-app-state).
struct NavigateTool: NativeTool {
    let name = "navigate"
    /// The app's walking route. A seam for tests.
    var route: @MainActor () -> WalkingRouteService? = { AppStateProvider.shared?.walkingRoute }
    #if AVENKIN_PHONE_ONLY
    private static let turnDelivery = "is spoken at the right moment"
    #else
    // Most wearers have no display (and many use no glasses): a turn is spoken, and also shown
    // in-lens only when a glasses display is connected — never promise the lens.
    private static let turnDelivery = "is spoken at the right moment, and also shown in-lens when a glasses display is connected"
    #endif
    let description = """
        Start turn-by-turn WALKING directions to a place — each turn \(Self.turnDelivery). Use for "navigate to / take me to / walk me \
        to / directions to <place>". Actions: 'start' (requires destination), 'stop', 'status' \
        (remaining distance). Walking only; driving belongs to CarPlay.
        """
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "description": "Action: 'start' (default), 'stop', or 'status'."
            ],
            "destination": [
                "type": "string",
                "description": "Where to walk to — a place name or address (required for 'start')."
            ]
        ],
        "required": [] as [String]
    ]

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't start navigation")
        guard let route = route() else {
            return "Navigation isn't available right now."
        }
        let action = (args["action"] as? String ?? "start").lowercased()

        switch action {
        case "stop", "cancel", "end":
            ActivityToolReporting.title("Didn't stop navigation")
            guard route.state != .idle else { return "Navigation isn't running." }
            route.stop(announce: false)
            ActivityToolReporting.title("Stopped navigation for you")
            return "Navigation stopped."
        case "status", "eta", "remaining":
            ActivityToolReporting.noRow()
            return route.statusSummary()
        default:
            guard let destination = (args["destination"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !destination.isEmpty else {
                return "Where to? Give me a destination."
            }
            let wasGuiding = route.state != .idle
            do {
                let line = try await route.start(destination: destination)
                ActivityToolReporting.title("Started navigation for you")
                return line
            } catch {
                // Starting ends the route that was running, even when the new one can't be found.
                if wasGuiding, route.state == .idle { ActivityToolReporting.title("Stopped navigation for you") }
                return error.localizedDescription
            }
        }
    }
}
