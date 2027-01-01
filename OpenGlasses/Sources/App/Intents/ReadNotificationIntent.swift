import AppIntents

/// "Read Notification with Avenkin": the end of the Avenkin Read Notifications Shortcut, which starts
/// when a notification arrives from an app the wearer chose. Its words are said in the wearer's glasses
/// or headphones, or nothing happens (`ReadNotificationRun`). No model is involved in saying it.
///
/// `AudioPlaybackIntent` tells iOS that it plays sound with the app in the background. Not
/// `AudioRecordingIntent`: it opens no microphone, and iOS ends an app whose recording action returns
/// with audio running and no Live Activity.
struct ReadNotificationIntent: AudioPlaybackIntent {
    static var title: LocalizedStringResource = "Read Notification with Avenkin"
    static var description = IntentDescription(
        "Give Avenkin a notification's words to say in your glasses or headphones. When it can't, it stays silent."
    )

    static var isDiscoverable: Bool { true }
    // It runs whenever a notification arrives, whatever the wearer is doing.
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Notification", description: "The notification's words")
    var text: String

    @Parameter(title: "App", description: "The name of the app it came from, said first")
    var app: String?

    /// Whether Avenkin began to say it.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value: await ReadNotificationRun.run(text, from: app))
    }
}
