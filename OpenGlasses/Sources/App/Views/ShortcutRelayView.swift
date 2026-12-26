import SwiftUI

/// The row in Ready-made Shortcuts that opens the relay's setup.
struct ShortcutRelayLink: View {
    @StateObject private var model = ShortcutRelaySetupModel()

    var body: some View {
        NavigationLink {
            ShortcutRelayView()
        } label: {
            LabeledContent {
                Text(verbatim: ShortcutRelayWording.standing(model.standing))
            } label: {
                Text(verbatim: ShortcutRelayWording.screenTitle)
            }
        }
        .onAppear { model.refresh() }
    }
}

/// Setting up the relay: add the Shortcut, turn on its automation, test it.
struct ShortcutRelayView: View {
    @StateObject private var model = ShortcutRelaySetupModel()
    @State private var share: ShareItem?
    @State private var fileMissing = false

    var body: some View {
        List {
            status
            setup
            if model.standing != .notSetUp { stop }
        }
        .navigationTitle(Text(verbatim: ShortcutRelayWording.screenTitle))
        .ogFormStyle()
        .onAppear { model.refresh() }
        .sheet(item: $share) { item in
            ShareSheet(items: item.items, onComplete: item.onComplete)
        }
        .alert("Couldn't open this Shortcut", isPresented: $fileMissing) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Its file is missing from this copy of Avenkin.")
        }
    }

    private var status: some View {
        Section {
            Text("When the assistant runs a Shortcut, the Shortcuts app normally opens and closes again. Set this up once and it stays in the background. This works for your own Shortcuts too.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            LabeledContent("Status") { Text(verbatim: ShortcutRelayWording.standing(model.standing)) }
            if let lastAsked = model.lastAsked {
                LabeledContent("Last Used") { Text(lastAsked, format: .relative(presentation: .named)) }
            }
            if model.updateAvailable {
                Label("There is a new version. Delete “\(AutomationShortcutRelay.shortcutName)” in Shortcuts, then add it again here.",
                      systemImage: "arrow.down.circle")
                    .font(.footnote)
                    .foregroundStyle(OGTheme.warnLabel)
            }
        }
    }

    private var setup: some View {
        Section {
            Button("Add the Relay Shortcut", action: add)
            Text("In Shortcuts, open “\(AutomationShortcutRelay.shortcutName)” and turn on Enabled.")
            Button {
                Task { await model.runTest() }
            } label: {
                HStack {
                    Text("Test the Relay")
                    if model.isTesting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.isTesting)
            if let outcome = model.outcome {
                Label {
                    Text(verbatim: ShortcutRelayWording.outcome(outcome))
                } icon: {
                    Image(systemName: passed(outcome) ? "checkmark.circle" : "exclamationmark.triangle")
                        .accessibilityHidden(true)
                }
                .foregroundStyle(passed(outcome) ? OGTheme.okLabel : OGTheme.warnLabel)
            }
        } header: {
            Text("Set Up")
        } footer: {
            Text("The test opens Shortcuts once. If it asks something, choose Always Allow. Each run leaves a quiet notification while it works. A Shortcut that opens an app still waits for you to unlock your iPhone.")
        }
    }

    private var stop: some View {
        Section {
            Button("Stop Using It", role: .destructive) { model.stopUsing() }
        } footer: {
            Text("Shortcuts opens again for each run. To remove the relay from your phone, delete “\(AutomationShortcutRelay.shortcutName)” in Shortcuts.")
        }
    }

    private func passed(_ outcome: ShortcutRelayTestOutcome) -> Bool {
        if case .passed = outcome { return true }
        return false
    }

    private func add() {
        guard let url = ShortcutRelaySetupModel.file() else {
            fileMissing = true
            return
        }
        share = ShareItem(items: [url]) { completed in
            if completed { model.noteAddOpened() }
        }
    }
}
