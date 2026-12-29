import SwiftUI

#if !AVENKIN_PHONE_ONLY
/// How to have the wake word start again when the glasses connect (Plan PE), and what each run came
/// to. Only the wearer can make the automation: iOS gives an app no way to add one.
struct ListenOnConnectView: View {
    @State private var runs: [ListenAgainLog.Entry] = []
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            Section {
                Text("iOS can stop Avenkin when you haven't used it for a while, and then it no longer hears the wake word. An automation in Shortcuts can start it listening again each time your glasses connect, with your iPhone locked in your pocket.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Text("1. In Shortcuts, open Automation, add a new one and choose Bluetooth.",
                     comment: "“Automation” and “Bluetooth” are Apple's own words in Shortcuts.")
                Text("2. Choose your glasses, leave Is Connected on and choose Run Immediately.",
                     comment: "“Is Connected” and “Run Immediately” are Apple's own words in Shortcuts.")
                Text("3. Add Avenkin's action, Listen for Wake Word.",
                     comment: "“Listen for Wake Word” is the name of this app's action in Shortcuts.")
                Button("Open Shortcuts") {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
            } header: {
                Text("Set Up")
            } footer: {
                Text("It leaves listening off if you switched it off, muted Avenkin or put it to sleep. To stop it, turn the automation off or delete it in Shortcuts.")
            }
            Section {
                if runs.isEmpty {
                    Text("It hasn't run yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(runs) { run in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: run.outcome.text)
                        Text(run.at, format: .dateTime.weekday().day().month().hour().minute())
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Last Runs")
            }
        }
        .navigationTitle("Listening When Glasses Connect")
        .ogFormStyle()
        .onAppear { runs = ListenAgainLog().entries }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { runs = ListenAgainLog().entries }
        }
    }
}
#endif
