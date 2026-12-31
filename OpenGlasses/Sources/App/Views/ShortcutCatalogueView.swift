import SwiftUI

/// The row in Automation & Agents that opens the catalogue.
struct ShortcutCatalogueLink: View {
    @StateObject private var model = ShortcutCatalogueModel()

    var body: some View {
        NavigationLink {
            ShortcutCatalogueView()
        } label: {
            LabeledContent {
                if model.usableCount > 0 {
                    Text("Added: \(model.usableCount)", comment: "How many ready-made Shortcuts the assistant can use.")
                }
            } label: {
                Label {
                    Text(verbatim: ShortcutEntryWording.screenTitle)
                } icon: {
                    Image(systemName: "square.2.layers.3d")
                }
            }
        }
        .onAppear { model.refresh() }
    }
}

/// The ready-made Shortcuts: what each does, and adding it.
struct ShortcutCatalogueView: View {
    @StateObject private var model = ShortcutCatalogueModel()
    @State private var search = ""

    var body: some View {
        let groups = model.groups(matching: search)
        List {
            Section {
                Text("Shortcuts made for Avenkin, for things an app can't do by itself. Add one, and the assistant can use it when you ask.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !Config.isToolEnabled("run_shortcut") {
                    Label("Running Shortcuts is off in Tools, so the assistant can't use these.",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(OGTheme.warnLabel)
                }
            }
            Section {
                ShortcutRelayLink()
            } footer: {
                Text("Keeps the Shortcuts app from opening each time the assistant runs a Shortcut.")
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { row in
                        NavigationLink {
                            ShortcutCatalogueEntryView(model: model, id: row.id)
                        } label: {
                            ShortcutCatalogueRow(row: row)
                        }
                    }
                } header: {
                    Text(verbatim: group.title)
                }
            }
        }
        .navigationTitle(Text(verbatim: ShortcutEntryWording.screenTitle))
        .ogFormStyle()
        .searchable(text: $search)
        .overlay {
            if groups.isEmpty, !search.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .onAppear { model.refresh() }
    }
}

private struct ShortcutCatalogueRow: View {
    let row: ShortcutCatalogueModel.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: row.wording.title)
            Text(verbatim: row.wording.does)
                .font(.footnote)
                .foregroundStyle(.secondary)
            ShortcutEntryStateLabel(state: row.state)
                .font(.footnote)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The state in words, with a symbol beside it so colour is never the only sign.
private struct ShortcutEntryStateLabel: View {
    let state: ShortcutEntryState

    var body: some View {
        Label {
            Text(verbatim: ShortcutEntryWording.stateTitle(state))
        } icon: {
            Image(systemName: symbol).accessibilityHidden(true)
        }
        .foregroundStyle(style)
    }

    private var symbol: String {
        switch state {
        case .notAdded: return "circle.dashed"
        case .added: return "plus.circle"
        case .ready: return "checkmark.circle"
        case .updateAvailable: return "arrow.down.circle"
        case .didNotRun: return "exclamationmark.triangle"
        }
    }

    private var style: Color {
        switch state {
        case .ready: return OGTheme.okLabel
        case .updateAvailable, .didNotRun: return OGTheme.warnLabel
        case .notAdded, .added: return .secondary
        }
    }
}

/// One entry: what it does, what it touches, its state, and Add, Set Up and Stop Using It.
struct ShortcutCatalogueEntryView: View {
    @ObservedObject var model: ShortcutCatalogueModel
    let id: String
    @Environment(\.openURL) private var openURL
    @State private var share: ShareItem?
    @State private var fileMissing = false

    var body: some View {
        List {
            if let row = model.row(id) {
                about(row)
                state(row)
                if row.state != .notAdded { forget(row) }
            }
        }
        .navigationTitle(Text(verbatim: model.row(id)?.wording.title ?? ""))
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

    private func about(_ row: ShortcutCatalogueModel.Row) -> some View {
        Section {
            Text(verbatim: row.wording.does)
            LabeledContent("What it touches") { Text(verbatim: row.wording.touches) }
            LabeledContent("Name in Shortcuts") { Text(verbatim: row.entry.shortcutName) }
            // The comment at the top of the Shortcut has its date too, so the two can be compared.
            LabeledContent("Version") { Text(verbatim: ShortcutEntryVersion.text(row.entry.version)) }
        }
    }

    private func state(_ row: ShortcutCatalogueModel.Row) -> some View {
        let canSetUp = row.entry.inputForSetUp != nil
        let hasNotWorked = row.state == .added || row.state == .didNotRun
        return Section {
            ShortcutEntryStateLabel(state: row.state)
            Button(addTitle(row.state)) { add(row.entry) }
            if canSetUp, hasNotWorked {
                Button {
                    Task { await model.setUp(row.entry) }
                } label: {
                    HStack {
                        Text("Set Up", comment: "Button: runs a ready-made Shortcut once, so that Shortcuts asks its questions now.")
                        if model.settingUp == id {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(model.settingUp != nil)
            } else if row.state == .didNotRun {
                Button("Use It Again") { model.useAgain(row.entry) }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if model.unfinished == id {
                    Text("That didn't finish. Tap Set Up, answer what Shortcuts asks, and wait until Avenkin is back.")
                        .foregroundStyle(OGTheme.warnLabel)
                }
                if let reason = row.reason {
                    Text("Shortcuts said: “\(reason)”",
                         comment: "Why a ready-made Shortcut failed. “Shortcuts” is Apple's app; the text in quotes is its own error message.")
                        .foregroundStyle(OGTheme.warnLabel)
                        .textSelection(.enabled)
                }
                Text(verbatim: ShortcutEntryWording.stateHelp(row.state, shortcutName: row.entry.shortcutName,
                                                              canSetUp: canSetUp))
                ForEach(Array(ShortcutEntryWording.allowAdvice(row.state, canSetUp: canSetUp).enumerated()),
                        id: \.offset) { _, line in
                    Text(verbatim: line)
                }
            }
        }
    }

    private func forget(_ row: ShortcutCatalogueModel.Row) -> some View {
        Section {
            Button("Stop Using It", role: .destructive) { model.forget(row.entry) }
        } footer: {
            Text("The assistant stops using it. To remove it from your phone, delete “\(row.entry.shortcutName)” in Shortcuts.")
        }
    }

    private func addTitle(_ state: ShortcutEntryState) -> LocalizedStringKey {
        switch state {
        case .notAdded: return "Add"
        case .updateAvailable: return "Add New Version"
        case .added, .ready, .didNotRun: return "Add Again"
        }
    }

    private func add(_ entry: ShortcutEntry) {
        switch ShortcutCatalogueModel.addTarget(for: entry) {
        case .link(let url):
            openURL(url) { accepted in
                if accepted { model.noteAddOpened(entry) }
            }
        case .file(let url):
            share = ShareItem(items: [url]) { completed in
                if completed { model.noteAddOpened(entry) }
            }
        case nil:
            fileMissing = true
        }
    }
}
