import SwiftUI

/// The Shortcut that starts when a notification arrives and hands its words to `ReadNotificationIntent`,
/// made by `Scripts/make-shortcut-notifications.py`. Only Shortcuts can read another app's notification.
enum ReadNotificationsShortcut {
    /// Its name in Shortcuts, which is its file's name.
    static let name = "Avenkin Read Notifications"

    /// The signed Shortcut in the app; nil when it is missing.
    static func file(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: name, withExtension: "shortcut")
    }
}

/// Adding the Shortcut that has notifications said aloud, and turning it on in Shortcuts.
struct ReadNotificationsView: View {
    static var screenTitle: String {
        String(localized: "Read Notifications Aloud",
               comment: "Screen title: has Avenkin say notifications from other apps in the glasses or headphones.")
    }

    @Environment(\.scenePhase) private var scenePhase
    @State private var adding = ShortcutAdding()
    @State private var apps: [NotificationReadoutApp] = []
    @State private var answersQuestions = Config.answerAboutNotifications

    private let store = NotificationReadoutApps()

    var body: some View {
        List {
            Section {
                Text("When a notification arrives from an app you choose, Avenkin says it in your glasses or headphones. It is never said through your iPhone's own speaker unless Speaker Mode is on.",
                     comment: "“Speaker Mode” is a setting in this app. Use the same words as there.")
                if #available(iOS 27, *) {
                    Button("Add") { adding.add(ReadNotificationsShortcut.file()) }
                        .accessibilityLabel(Text("Add \(ReadNotificationsShortcut.name)",
                                                 comment: "Button: adds a Shortcut to Apple's Shortcuts app. The name stays in English, as it is there."))
                } else {
                    // Before iOS 27 a file can't bring its own trigger, and run by hand it has nothing to read.
                    Text("This needs iOS 27 or later.")
                }
            }
            if !apps.isEmpty { appsHeard }
            if #available(iOS 27, *) {
                questions
                setUp
            }
        }
        .onAppear { apps = store.all }
        // One may have been read while Avenkin was in the background.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { apps = store.all }
        }
        .navigationTitle(Text(verbatim: Self.screenTitle))
        .ogFormStyle()
        .addsShortcuts($adding)
    }

    private var appsHeard: some View {
        Section {
            ForEach(apps) { app in
                Toggle(isOn: isOn(app)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: app.name)
                        Text(verbatim: app.lastResultLine)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { [apps] offsets in
                let ids = ListDeletion.ids(at: offsets, in: apps)
                for app in apps where ids.contains(app.id) { store.forget(app) }
                // Only the swiped rows go: a fresh read could bring a new app in the same update.
                self.apps.removeAll { ids.contains($0.id) }
            }
        } header: {
            Text("Apps", comment: "Heading over the apps whose notifications Avenkin says aloud, each with a switch.")
        }
    }

    private func isOn(_ app: NotificationReadoutApp) -> Binding<Bool> {
        Binding {
            app.isOn
        } set: { isOn in
            store.setOn(isOn, for: app)
            if let index = apps.firstIndex(where: { $0.id == app.id }) { apps[index].isOn = isOn }
        }
    }

    private var questions: some View {
        Section {
            Toggle(isOn: $answersQuestions) {
                Text("Answer Questions About Them",
                     comment: "Switch: lets you ask the assistant about a notification it has just said aloud. “Them” is the notifications.")
            }
            .disabled(Config.hipaaMode)
            .onChange(of: answersQuestions) { _, isOn in
                Config.answerAboutNotifications = isOn
                if !isOn { SpokenNotifications.shared.deleteAll() }
            }
        } footer: {
            if Config.hipaaMode {
                Text("Not available while Medical Compliance is on.")
            } else {
                Text("For five minutes after one is said, you can ask about it, such as “What did she say?”. Your AI model then gets the words of the last few, and its answer is kept with your conversation. If you don't ask, the words are not sent, and they are never saved.")
            }
        }
    }

    private var setUp: some View {
        Section {
            Text("1. Tap Add, choose Shortcuts, and add it there.")
            Text("2. In Shortcuts, open Automation, open the new notification automation, choose the app, and turn it on.",
                 comment: "“Automation” is Apple's own word in its Shortcuts app. Use Apple's word in your language.")
            Text("3. The first time it runs, when Shortcuts asks, choose Always Allow.",
                 comment: "“Always Allow” is a button in Apple's Shortcuts app. Use Apple's own word for it.")
        } header: {
            Text("Set Up")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("A voice on your iPhone says the words, and they never go to a voice service. They go to an AI model only if you switch on Answer Questions About Them and then ask. Only the app's name, and when and whether its last notification was said, are saved, on your iPhone. People near you may hear them, so choose apps with that in mind. A notification that looks like a sign-in code is skipped. While Avenkin is asleep, talking or listening to you, a notification is skipped too, and it stays on your iPhone as usual.")
                Text("If you've told Avenkin you're waiting on something, it looks for it in these notifications too, on your iPhone. When it finds it you get a notification, and only when it was found is kept.")
            }
        }
    }
}

extension NotificationReadoutApp {
    /// How its last notification went, and when. A whole sentence each, so it can be translated.
    var lastResultLine: String {
        // With its date once it is no longer today's, so an old result isn't taken for a new one.
        let time = lastAt.formatted(date: Calendar.current.isDateInToday(lastAt) ? .omitted : .abbreviated,
                                    time: .shortened)
        switch lastResult {
        case .said:
            return String(localized: "Said, \(time)",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. The app's last notification was said aloud.")
        case .cutShort:
            return String(localized: "Cut short, \(time)",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Avenkin began to say the app's last notification and was stopped.")
        case .voiceFailed:
            return String(localized: "Not said, \(time): the voice could not start",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        case .asleep:
            return String(localized: "Not said, \(time): Avenkin was asleep",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        case .phoneSpeaker:
            return String(localized: "Not said, \(time): no glasses or headphones connected",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        case .busy:
            return String(localized: "Not said, \(time): Avenkin was in a conversation",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        case .settling:
            return String(localized: "Not said, \(time): the audio was still connecting",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        case .noWordsOrCode:
            return String(localized: "Not said, \(time): no words, or a sign-in code",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        case .appNotRunning:
            return String(localized: "Not said, \(time): Avenkin wasn't running",
                          comment: "“%@” is a time, such as 11:22, with its date when that is not today. Why the app's last notification was not said aloud.")
        }
    }
}
