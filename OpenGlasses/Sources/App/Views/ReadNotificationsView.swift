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

    @State private var adding = ShortcutAdding()

    var body: some View {
        List {
            Section {
                Text("When a notification arrives from an app you choose, Avenkin says it in your glasses or headphones. It is never said through your iPhone's own speaker unless Speaker Mode is on.",
                     comment: "“Speaker Mode” is a setting in this app. Use the same words as there.")
                Text("Avenkin can say it only while it is open or listening for its wake phrase.")
                if #available(iOS 27, *) {
                    Button("Add") { adding.add(ReadNotificationsShortcut.file()) }
                        .accessibilityLabel(Text("Add \(ReadNotificationsShortcut.name)",
                                                 comment: "Button: adds a Shortcut to Apple's Shortcuts app. The name stays in English, as it is there."))
                } else {
                    // Before iOS 27 a file can't bring its own trigger, and run by hand it has nothing to read.
                    Text("This needs iOS 27 or later.")
                }
            }
            if #available(iOS 27, *) { setUp }
        }
        .navigationTitle(Text(verbatim: Self.screenTitle))
        .ogFormStyle()
        .addsShortcuts($adding)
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
            Text("A voice on your iPhone says the words. They are not sent to any AI model or voice service, and nothing is kept. People near you may hear them, so choose apps with that in mind. A notification that looks like a sign-in code is skipped. While Avenkin is asleep, talking or listening to you, a notification is skipped too, and it stays on your iPhone as usual.")
        }
    }
}
