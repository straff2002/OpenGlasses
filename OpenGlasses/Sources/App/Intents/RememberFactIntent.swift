import AppIntents

/// "Remember Something": saves the wearer's words to memory without waiting for a model.
///
/// It has no App Shortcut phrase, because all ten are used. By voice it is an action of
/// `RunGlassesActionIntent` ("Remember Something with Avenkin"). This one is for Shortcuts, where it
/// runs in the background and can be given any name.
struct RememberFactIntent: AppIntent {
    static let actionID = "remember_fact"

    static var title: LocalizedStringResource = "Remember Something"
    static var description = IntentDescription("Save a fact to Avenkin's memory in your own words")

    static var isDiscoverable: Bool { true }
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Fact", description: "What to remember, such as where you put something",
               requestValueDialog: "What should I remember?")
    var fact: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        try IntentSupport.requireEnabled(Self.actionID)
        let appState = try await IntentSupport.awaitConnectedAppState()
        let result = DirectFactWriter(store: appState.userMemory).save(fact)
        return .result(value: result, dialog: IntentDialog(stringLiteral: result))
    }
}
