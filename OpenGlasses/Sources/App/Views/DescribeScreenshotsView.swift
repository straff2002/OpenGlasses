import SwiftUI
import UserNotifications

/// The Shortcut that starts when the wearer takes a screenshot and hands it to `DescribePictureIntent`,
/// made by `Scripts/make-shortcut-describe.py`. Only Shortcuts can start something on a screenshot.
enum DescribeScreenshotShortcut {
    /// Its name in Shortcuts, which is its file's name.
    static let name = "Avenkin Describe Screenshot"

    /// The signed Shortcut in the app; nil when it is missing.
    static func file(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: name, withExtension: "shortcut")
    }
}

/// Adding the Shortcut that describes screenshots, and turning it on in Shortcuts.
struct DescribeScreenshotsView: View {
    static var screenTitle: String {
        BetaMark.name(String(localized: "Describe Screenshots",
                             comment: "Screen title: has Avenkin say what is on a screenshot, for someone who can't see the screen."))
    }

    @State private var adding = ShortcutAdding()

    var body: some View {
        List {
            Section {
                Text("Take a screenshot in any app, and Avenkin tells you what is on the screen: aloud when it can speak through your glasses or headphones, and in a notification when it can't.")
                Button("Add") { add() }
                    .accessibilityLabel(Text("Add \(DescribeScreenshotShortcut.name)",
                                             comment: "Button: adds a Shortcut to Apple's Shortcuts app. The name stays in English, as it is there."))
            }
            setUp
        }
        .navigationTitle(Text(verbatim: Self.screenTitle))
        .ogFormStyle()
        .addsShortcuts($adding)
    }

    private var setUp: some View {
        Section {
            Text("1. Tap Add, choose Shortcuts, and add it there.")
            if #available(iOS 27, *) {
                Text("2. In Shortcuts, open Automation and turn on “When a screenshot is saved”.",
                     comment: "“Automation” and “When a screenshot is saved” are Apple's own words in its Shortcuts app. Use Apple's words in your language.")
                Text("3. Take a screenshot. The first time, when Shortcuts asks, choose Always Allow.",
                     comment: "“Always Allow” is a button in Apple's Shortcuts app. Use Apple's own word for it.")
            } else {
                // Before iOS 27 a file can't bring its own trigger.
                Text("2. Take a screenshot, then run \(DescribeScreenshotShortcut.name) in Shortcuts. The first time, when Shortcuts asks, choose Always Allow. From iOS 27, it can start by itself.",
                     comment: "The Shortcut's name stays in English. “Always Allow” is a button in Apple's Shortcuts app. Use Apple's own word for it.")
            }
            Text("You can also run it by hand, or from a VoiceOver gesture, to describe your latest screenshot.",
                 comment: "“It” is the Shortcut. VoiceOver is Apple's screen reader, and a gesture can be set to run a Shortcut.")
        } header: {
            Text("Set Up")
        } footer: {
            Text("Every screenshot you take while this is on goes to the AI model you use in Avenkin, with everything on that screen. Turn it off in Shortcuts before a screen you want to keep private. A model that runs on your iPhone can't do this in the background.")
        }
    }

    /// Without glasses or headphones a notification is the only answer, so iOS is asked to allow them.
    private func add() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            adding.add(DescribeScreenshotShortcut.file())
        }
    }
}
