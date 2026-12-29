import AppIntents

/// "Tell Avenkin About the Car" (Plan PC): the end of the wearer's own Shortcuts automation for
/// CarPlay or their car's Bluetooth, which iOS runs whether or not Avenkin is open. Says the car
/// reminders that are due, and nothing when none are.
struct CarEventIntent: AppIntent {
    static var title: LocalizedStringResource = "Tell Avenkin About the Car"
    static var description = IntentDescription(
        "Use this in an automation for CarPlay or your car's Bluetooth, so Avenkin can remind you of things when you get in or out."
    )

    static var isDiscoverable: Bool { true }
    // Runs in the background: getting out of the car must not open the app.
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Moment")
    var moment: CarMoment

    @MainActor
    func perform() async throws -> some IntentResult {
        await CarReminderService.shared.report(moment.event)
        return .result()
    }
}

enum CarMoment: String, AppEnum {
    case gettingIn
    case gettingOut

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Car Moment")

    static var caseDisplayRepresentations: [CarMoment: DisplayRepresentation] = [
        .gettingIn: "Getting In",
        .gettingOut: "Getting Out",
    ]

    var event: CarEvent { self == .gettingIn ? .gettingIn : .gettingOut }
}
