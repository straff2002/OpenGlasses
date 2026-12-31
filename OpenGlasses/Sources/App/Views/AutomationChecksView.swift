import SwiftUI

/// A check that runs once a day without being asked: a ready-made Shortcut with its time inside, made
/// by `Scripts/make-shortcut-checks.py`.
///
/// It finds what is unread and hands it to `ReviewEmailIntent` or `ReviewMessagesIntent`, which run
/// in the background. The app can't do this by itself: it has no access to mail or messages, and iOS
/// lets it open Shortcuts only while it is in front.
enum AutomationCheck: String, CaseIterable, Identifiable {
    case email, messages

    var id: String { rawValue }

    /// Its name in Shortcuts, which is its file's name.
    var shortcutName: String {
        switch self {
        case .email: return "Avenkin Check Email"
        case .messages: return "Avenkin Check Messages"
        }
    }

    var title: String {
        switch self {
        case .email: return String(localized: "Check Email", comment: "A daily check of unread mail.")
        case .messages: return String(localized: "Check Messages", comment: "A daily check of unread text messages.")
        }
    }

    var symbol: String {
        switch self {
        case .email: return "envelope"
        case .messages: return "message"
        }
    }

    var does: String {
        switch self {
        case .email:
            return String(localized: "Once a day, looks at your unread mail from the last day. If an email is urgent, asks you to do something, or comes from a person, you get one silent notification.")
        case .messages:
            return String(localized: "Once a day, looks at your unread messages from the last day. If someone asks you something or needs a reply, you get one silent notification.")
        }
    }

    var leavesOut: String {
        switch self {
        case .email:
            return String(localized: "Junk mail, and anything that looks like a sign-in code, is left out before Avenkin sees it.")
        case .messages:
            return String(localized: "Unknown senders, and anything that looks like a sign-in code, are left out before Avenkin sees them.")
        }
    }

    /// The signed Shortcut in the app; nil when it is missing.
    func file(in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: shortcutName, withExtension: "shortcut")
    }
}

/// Adding the daily checks of mail and messages, and turning them on in Shortcuts.
struct AutomationChecksView: View {
    static var screenTitle: String {
        String(localized: "Email and Message Checks", comment: "Screen title: daily checks of unread mail and messages.")
    }

    @State private var adding = ShortcutAdding()

    var body: some View {
        List {
            Section {
                Text("Avenkin can check your unread mail and messages once a day and tell you only when something needs you. It says nothing when nothing does.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(AutomationCheck.allCases) { check in
                Section {
                    Label {
                        Text(verbatim: check.title)
                    } icon: {
                        Image(systemName: check.symbol)
                    }
                    Text(verbatim: check.does)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Add") { adding.add(check.file()) }
                        .accessibilityLabel(Text("Add \(check.title)", comment: "Button: adds a daily check to Shortcuts."))
                } footer: {
                    Text(verbatim: check.leavesOut)
                }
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
            Text("2. Run it once in Shortcuts. When it asks, choose Always Allow, so that it can run while your iPhone is locked.",
                 comment: "“Always Allow” is a button in Apple's Shortcuts app. Use Apple's own word for it.")
            if #available(iOS 27, *) {
                Text("3. Open it in Shortcuts, set the time you want and turn on Enabled.",
                     comment: "“Enabled” is a switch in Apple's Shortcuts app. Use Apple's own word for it.")
            } else {
                Text("3. In Shortcuts, open Automation and make a Time of Day automation that runs it. Choose Run Immediately.",
                     comment: "“Automation”, “Time of Day” and “Run Immediately” are Apple's own words in Shortcuts.")
            }
        } header: {
            Text("Set Up")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                Text("What it finds goes to the AI model you use in Avenkin, which can only sort it: it can't answer, move or delete anything. A model that runs on your iPhone can't do this in the background. To stop a check, turn it off or delete it in Shortcuts.")
                Text("If you've told Avenkin you're waiting on something, Check Email looks for it too, on your iPhone. When it finds it you get a notification, and only when it was found is kept.")
            }
        }
    }
}

/// One of the app's signed Shortcuts on its way to the Shortcuts app through the share sheet.
struct ShortcutAdding {
    var share: ShareItem?
    var fileMissing = false

    /// `file` is nil when the app doesn't have it, which the wearer is told.
    mutating func add(_ file: URL?) {
        share = file.map { ShareItem(items: [$0]) }
        fileMissing = file == nil
    }
}

extension View {
    /// The share sheet and the missing-file alert behind an Add button.
    func addsShortcuts(_ adding: Binding<ShortcutAdding>) -> some View {
        sheet(item: adding.share) { item in
            ShareSheet(items: item.items, onComplete: item.onComplete)
        }
        .alert("Couldn't open this Shortcut", isPresented: adding.fileMissing) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Its file is missing from this copy of Avenkin.")
        }
    }
}
