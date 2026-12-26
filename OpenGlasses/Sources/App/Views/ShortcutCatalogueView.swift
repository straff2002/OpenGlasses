import SwiftUI

/// The row in Agentic Features that opens the catalogue.
struct ShortcutCatalogueLink: View {
    @StateObject private var model = ShortcutCatalogueModel()

    var body: some View {
        NavigationLink {
            ShortcutCatalogueView()
        } label: {
            LabeledContent {
                if model.readyCount > 0 {
                    Text("Ready: \(model.readyCount)", comment: "How many ready-made Shortcuts the assistant can use.")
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

/// The ready-made Shortcuts: what each does, and adding and checking it.
struct ShortcutCatalogueView: View {
    @StateObject private var model = ShortcutCatalogueModel()
    @State private var search = ""

    var body: some View {
        let groups = model.groups(matching: search)
        List {
            Section {
                Text("Shortcuts made for Avenkin, for things an app can't do by itself. Add one, check it, and the assistant can use it when you ask.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !Config.isToolEnabled("run_shortcut") {
                    Label("Running Shortcuts is off in Tools, so the assistant can't use these.",
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(OGTheme.warnLabel)
                }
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
        case .addedNotChecked: return "questionmark.circle"
        case .ready: return "checkmark.circle"
        case .updateAvailable: return "arrow.down.circle"
        case .notFound: return "exclamationmark.triangle"
        }
    }

    private var style: Color {
        switch state {
        case .ready: return OGTheme.okLabel
        case .updateAvailable, .notFound: return OGTheme.warnLabel
        case .notAdded, .addedNotChecked: return .secondary
        }
    }
}

/// One entry: what it does, what it touches, its state, and Add, Check and Forget.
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
        }
    }

    private func state(_ row: ShortcutCatalogueModel.Row) -> some View {
        Section {
            ShortcutEntryStateLabel(state: row.state)
            Button(addTitle(row.state)) { add(row.entry) }
            Button {
                Task { await model.check(row.entry) }
            } label: {
                HStack {
                    Text("Check", comment: "Button: asks a ready-made Shortcut whether it is there.")
                    if model.checking == id {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(model.checking != nil)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if model.unanswered == id {
                    Text("The check didn't finish. Tap Check and stay with it until Avenkin is back.")
                        .foregroundStyle(OGTheme.warnLabel)
                }
                Text(verbatim: ShortcutEntryWording.stateHelp(row.state, shortcutName: row.entry.shortcutName))
                Text("A check does none of the Shortcut's work. The first time the assistant uses it, Shortcuts may ask you to allow it.")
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
        case .addedNotChecked, .ready, .notFound: return "Add Again"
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
