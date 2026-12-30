import SwiftUI

/// Settings › Automation & Agents › The whole path (Plan PL): what the page can do, from the
/// simplest up. The page itself is settings in the order they are used; this is where the order a
/// wearer walks up in is written down, for one who wants to read it.
struct AutomationPathView: View {
    @ObservedObject var appState: AppState
    /// "Let Avenkin work on its own" is on.
    let switchOn: Bool
    /// The rows that need the switch are drawn on the page (`AutomationRowsPolicy`).
    let switchShown: Bool
    @ObservedObject private var computers: PairedComputerStore
    @AppStorage(AutomationGuide.passedKey) private var guidePassed = 0

    init(appState: AppState, switchOn: Bool, switchShown: Bool) {
        self.appState = appState
        self.switchOn = switchOn
        self.switchShown = switchShown
        computers = appState.agentRelayWiring.computers
    }

    var body: some View {
        List {
            Section {
                Text("Avenkin looks at your unread email and messages once a day and tells you only what needs you. It runs from the Shortcuts app, with nothing to switch on.")
                NavigationLink {
                    AutomationChecksView()
                } label: {
                    Text(AutomationChecksView.screenTitle)
                }
            } header: {
                Text("1. Hear what needs you")
            }

            if switchShown {
                Section {
                    Text("Tasks on a schedule, check-ins on your goals, and jobs of more than one step, without asking you each time. Risky actions still wait for your yes.")
                    LabeledContent {
                        Text(switchOn ? "On" : "Off")
                    } label: {
                        Text("Let Avenkin work on its own")
                    }
                    if !switchOn {
                        Text("The switch is at the top of Automation & Agents.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("2. Let Avenkin work on its own")
                }

                Section {
                    Text("Run Avenkin Desk on your Mac, Windows or Linux computer and scan the code it shows. Then send it a picture, or ask Claude Code on it, by voice. A coding agent in the cloud can take a job the same way.")
                    NavigationLink {
                        YourComputerView(store: appState.agentRelayWiring.computers,
                                         client: appState.agentRelayWiring.computerClient,
                                         push: appState.agentRelayWiring.computerPush)
                    } label: {
                        LabeledContent {
                            Text(computers.computers.isEmpty ? "Not paired" : "Paired")
                        } label: {
                            Text(verbatim: YourComputerView.screenTitle)
                        }
                    }
                    .disabled(!switchOn)
                } header: {
                    Text("3. Connect your computer")
                } footer: {
                    if !switchOn {
                        Text("Needs Let Avenkin work on its own.")
                    }
                }
            }

            Section {
                Text("If you run an agent server or tool servers of your own, add them under Connected. Tools made for you are under Tools and skills.")
            } header: {
                Text("4. Run your own")
            }

            if guidePassed > 0 {
                Section {
                    Button("Start the suggestions again") { guidePassed = 0 }
                } footer: {
                    Text("Automation & Agents suggests one thing to try next, at the top. This brings back the ones you said not now to.")
                }
            }
        }
        .navigationTitle("The whole path")
        .ogFormStyle()
    }
}
