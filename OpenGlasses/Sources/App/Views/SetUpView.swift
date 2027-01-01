import SwiftUI

/// Set up (Plan PW): what do you want Avenkin for? Each answer opens a short list of what it needs.
/// Reached from the top of Things to Try and from settings search, and, for the one purpose chosen,
/// after the first run.
struct SetUpView: View {
    @EnvironmentObject var appState: AppState
    /// Read when the page appears and kept: reading the phone goes to the Keychain.
    @State private var purposes: [SetupPurpose] = []

    var body: some View {
        OGScrollPage {
            if !purposes.isEmpty {
                OGSection(header: "What do you want it for?") {
                    ForEach(Array(purposes.enumerated()), id: \.element) { index, purpose in
                        if index > 0 { OGDivider() }
                        NavigationLink {
                            SetupListView(purpose: purpose).environmentObject(appState)
                        } label: {
                            OGRow(purpose.title, icon: purpose.icon, subtitle: purpose.subtitle)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle(Text("Set up", comment: "Screen title: choose what you want Avenkin for, and switch on what it needs."))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { purposes = SetupListState(reading: SetupListStore.reading(appState)).purposes }
    }

    /// Whether this person may open it: wherever Everyday is open to them.
    @MainActor static var isOffered: Bool {
        SettingsIndex.opens(.screen(.setUp), in: .current(simpleMode: Config.simpleModeEnabled))
    }
}

/// The row that leads to Set up.
struct SetUpRow: View {
    var body: some View {
        OGRow(String(localized: "Set up", comment: "Screen title: choose what you want Avenkin for, and switch on what it needs."),
              icon: "checklist",
              subtitle: String(localized: "Choose what you want it for, and switch on what you need"))
    }
}

/// One purpose's list. Opening it writes nothing and asks for nothing.
struct SetupListView: View {
    @EnvironmentObject var appState: AppState
    let purpose: SetupPurpose
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// An organisation's profile can arrive while the list is open.
    @ObservedObject private var adminGate = AdminGate.shared
    @State private var reading: SetupReading?
    /// The permission iOS is asking about now.
    @State private var asking: SetupRowID?

    var body: some View {
        OGScrollPage {
            if let reading {
                let rows = SetupListState(reading: reading).rows(for: purpose)
                if rows.isEmpty {
                    Text("There is nothing to set up here on this iPhone.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                } else {
                    OGCard {
                        ForEach(Array(rows.enumerated()), id: \.element.row.id) { index, item in
                            if index > 0 { OGDivider() }
                            row(item.row, item.state)
                        }
                    }
                }
            }
        }
        .navigationTitle(Text(verbatim: purpose.title))
        .navigationBarTitleDisplayMode(.inline)
        // Also runs on the way back from a row's own screen, where the setting may have changed.
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .onChange(of: adminGate.settingsContext) { _, _ in refresh() }
    }

    private func refresh() { reading = SetupListStore.reading(appState) }

    @ViewBuilder
    private func row(_ row: SetupRow, _ state: SetupListState.RowState) -> some View {
        switch state {
        case .hidden:
            EmptyView()
        case .waiting(let needed):
            OGRow(row.title, icon: row.icon, mutedIcon: true,
                  subtitle: String(localized: "Needs \(SetupListCatalog.row(needed).title)",
                                   comment: "Set up: the setting a dimmed row needs first, e.g. Needs My Day."),
                  value: nil, showsChevron: false)
                .opacity(0.5)
                .accessibilityElement(children: .combine)
        case .off, .blocked, .done:
            active(row, state)
        }
    }

    @ViewBuilder
    private func active(_ row: SetupRow, _ state: SetupListState.RowState) -> some View {
        switch row.kind {
        case .toggle:
            OGRow(row.title, icon: row.icon, subtitle: row.detail, showsChevron: false) {
                OGToggle(label: Text(verbatim: row.title), isOn: binding(row.id))
            }
        case .connect:
            if let entry = SettingsIndex.entry(row.indexID) {
                NavigationLink {
                    SettingsIndexDestinationScreen(appState: appState, entry: entry)
                } label: {
                    OGRow(row.title, icon: row.icon, subtitle: row.detail,
                          value: state == .done ? row.doneWord : nil)
                }
                .buttonStyle(.plain)
            }
        case .permission(let permission):
            if state == .done {
                OGRow(row.title, icon: row.icon, subtitle: row.detail, value: row.doneWord, showsChevron: false)
            } else {
                Button {
                    if state == .blocked { openIOSSettings() } else { ask(permission, for: row.id) }
                } label: {
                    OGRow(row.title, icon: row.icon,
                          subtitle: state == .blocked ? String(localized: "Turned off in iOS Settings") : row.detail,
                          value: state == .blocked ? String(localized: "Open Settings") : String(localized: "Allow"),
                          showsChevron: false)
                }
                .buttonStyle(.plain)
                .disabled(asking != nil)
            }
        }
    }

    private func binding(_ id: SetupRowID) -> Binding<Bool> {
        Binding(get: { reading?.on.contains(id) == true }, set: { on in
            SetupListStore.set(id, to: on, appState)
            refresh()
        })
    }

    private func ask(_ permission: SetupPermission, for id: SetupRowID) {
        asking = id
        Task {
            await SetupListStore.ask(for: permission, appState)
            asking = nil
            refresh()
        }
    }

    private func openIOSSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }
}

/// "What do you want it for first?" on the Ready page, with the advanced list last.
struct SetupPurposeChoice: View {
    @Binding var selection: SetupPurpose

    var body: some View {
        OGSection(header: "What do you want it for first?") {
            ForEach(Array(SetupPurpose.allCases.enumerated()), id: \.element) { index, purpose in
                if index > 0 { OGDivider() }
                OGSelectionRow(title: purpose.title, subtitle: purpose.subtitle,
                               isSelected: selection == purpose) {
                    selection = purpose
                }
                .padding(.horizontal, 16)
            }
        }
    }
}

/// Opens the list the Ready page chose, once, over the Voice tab. Its rows open screens that need the
/// running app, so it waits until setup has closed.
///
/// "Try it now" is the first turn the Ready page used to start. It is stored as the sheet leaves, and
/// the Voice tab takes it from there as it always has: a turn can't open a camera from under a sheet.
struct SetupFirstRunHost: ViewModifier {
    @EnvironmentObject var appState: AppState
    @ObservedObject private var store = ScenarioProgressStore.shared
    @State private var purpose: SetupPurpose?
    @State private var firstTurn: String?

    func body(content: Content) -> some View {
        content
            // `initial` covers a launch that finds one still waiting.
            .onChange(of: store.progress.pendingSetUp, initial: true) { _, _ in open() }
            .sheet(item: $purpose, onDismiss: leave) { purpose in
                SetupFirstRunSheet(purpose: purpose) { turn in
                    firstTurn = turn?.id
                    self.purpose = nil
                }
                .environmentObject(appState)
            }
    }

    private func open() {
        guard store.progress.pendingSetUp != nil, Config.isPastOnboarding else { return }
        // Cleared whatever comes of it: a phone that became managed in between has no list to open.
        guard let chosen = store.takePendingSetUp(), SetUpView.isOffered else { return }
        purpose = chosen
    }

    private func leave() {
        guard let turn = firstTurn else { return }
        firstTurn = nil
        store.setPendingFirstTurn(turn)
    }
}

private struct SetupFirstRunSheet: View {
    @EnvironmentObject var appState: AppState
    let purpose: SetupPurpose
    let leave: (Scenario?) -> Void
    @State private var firstTurn: Scenario?

    var body: some View {
        NavigationStack {
            SetupListView(purpose: purpose)
                .onAppear { firstTurn = turnToTry }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { leave(nil) }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    // Nothing can run as a first turn for some choices, and nothing claims to.
                    if let firstTurn {
                        Button("Try it now") { leave(firstTurn) }
                            .buttonStyle(.ogProminent)
                            .frame(maxWidth: 340)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity)
                            .background(OGTheme.canvas)
                    }
                }
        }
    }

    private var turnToTry: Scenario? {
        guard HomeSurfaceVisibility.showsActionTiles(mode: appState.currentMode) else { return nil }
        return ScenarioFirstRun.firstTurn(settingUp: purpose, in: appState.scenarioContext, scenarios: ScenarioCatalog.all)
    }
}
