import SwiftUI

/// Plan NN §5: *Set up your first vault*, one step at a time (`VaultSetupModel`).
@MainActor
struct VaultSetupView: View {
    @StateObject private var model = VaultSetupModel()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                switch model.step {
                case .trade: tradeStep
                case .name: nameStep
                case .equipment: equipmentStep
                case .manual:
                    if let vault = model.vault { FirstManualSections(vaultId: vault.id) }
                }
                if let errorMessage = model.errorMessage {
                    Section { OGStatusLabel(errorMessage, kind: .error) }
                }
            }
            .ogFormStyle()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
        }
    }

    private var title: Text {
        switch model.step {
        case .trade: return Text("Choose a trade")
        case .name: return Text("Name the vault")
        case .equipment: return Text("Add equipment")
        case .manual: return Text("Add your first manual")
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if model.canGoBack {
                Button("Back") { model.back() }
                    .accessibilityIdentifier("vaultSetup.back")
            } else if model.vault == nil {
                Button("Cancel") { dismiss() }
                    .accessibilityIdentifier("vaultSetup.cancel")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            switch model.step {
            case .trade, .name:
                Button("Next") { model.next() }
                    .disabled(!model.canContinue)
                    .accessibilityIdentifier("vaultSetup.next")
            case .equipment:
                Button("Create") { model.next() }
                    .disabled(!model.canContinue)
                    .accessibilityIdentifier("vaultSetup.create")
            case .manual:
                FirstManualDoneButton(vaultId: model.vault?.id) { dismiss() }
            }
        }
    }

    private var tradeStep: some View {
        Section {
            ForEach(TradeTemplate.all, id: \.id) { template in
                Button {
                    model.choose(template.id)
                } label: {
                    HStack {
                        // The template's own name, which is data.
                        Text(verbatim: template.name).foregroundStyle(Color.primary)
                        Spacer()
                        if model.trade == template.id {
                            Image(systemName: "checkmark")
                                .foregroundStyle(AppAccent.color)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(minHeight: OGMetrics.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(model.trade == template.id ? .isSelected : [])
                .accessibilityIdentifier("vaultSetup.trade.\(template.id.rawValue)")
            }
        } footer: {
            Text("The vault starts with general safety reminders for the trade, which you edit for your site, and empty files for models, fault codes and symptoms. Choose General if your trade isn't listed.")
        }
    }

    private var nameStep: some View {
        Section {
            // Grows with the name, so it can be read whole at the largest text sizes. A name is one
            // line, so Return adds nothing to it.
            TextField("Vault name", text: $model.name, axis: .vertical)
                .onChange(of: model.name) { _, name in
                    guard name.contains(where: \.isNewline) else { return }
                    model.name = name.split(whereSeparator: \.isNewline).joined(separator: " ")
                }
                .accessibilityIdentifier("vaultSetup.name")
        }
    }

    @ViewBuilder
    private var equipmentStep: some View {
        NameplateScanSections(
            template: { model.template },
            isPicked: { token in model.models.contains { VaultModelIndex.key($0.name) == VaultModelIndex.key(token) } },
            onPick: { model.addModel($0) })
        Section {
            TextField("Models (optional)", text: $model.modelsText, axis: .vertical)
                .lineLimit(2...6)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .accessibilityIdentifier("vaultSetup.models")
            if !model.models.isEmpty {
                Text("Models to add: \(model.models.map(\.name).joined(separator: ", "))")
                    .font(.footnote)
            }
        } footer: {
            Text("One per line, or separated by commas. Put other spellings in brackets, such as QX-100 (QX100). You can add models later.")
        }
    }
}

/// *Not now* until the vault has a manual, then *Done*. Either way the vault stays.
@MainActor
private struct FirstManualDoneButton: View {
    let vaultId: String?
    let onDone: () -> Void

    @ObservedObject private var jobVaults = JobVaults.shared

    var body: some View {
        let hasManual = vaultId.flatMap { VaultImporter.installedManifest(id: $0) }?.hasDocuments ?? false
        Button { onDone() } label: { if hasManual { Text("Done") } else { Text("Not now") } }
            .accessibilityIdentifier("vaultSetup.finish")
    }
}

/// The first manual for a vault made on this phone, added and indexed as on its own screen.
@MainActor
private struct FirstManualSections: View {
    let vaultId: String

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var indexing = VaultIndexingMonitor.shared
    @State private var manifest: VaultManifest?
    @State private var message: String?
    @State private var errorMessage: String?

    var body: some View {
        Section {
            ForEach(manifest?.documents ?? [], id: \.file) { document in
                Text(verbatim: document.title)
            }
            AddManualControls(vaultId: vaultId, onAdded: { added in
                manifest = added
                Task { await index(added) }
            }, disabled: indexing.isIndexingAny)
            if let run = indexing.run(for: vaultId) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Indexing \(run.headline)")
                    ProgressView(value: Double(run.completed), total: Double(max(run.total, 1)))
                }
            }
            if let message { OGStatusLabel(message, kind: .ok) }
            if let errorMessage { OGStatusLabel(errorMessage, kind: .error) }
        } footer: {
            Text("Your vault is ready. Until it has a manual for a unit, questions about that model are answered only with a reminder to add one.")
        }
        .onAppear { manifest = VaultImporter.installedManifest(id: vaultId) }
    }

    private func index(_ added: VaultManifest) async {
        message = nil
        errorMessage = nil
        do {
            _ = try await indexing.sync(added, into: appState.documentStore)
            message = String(localized: "Manual ready.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// *Add your first manual*, from the Field Assist tab, for a vault kept with *Not now*.
@MainActor
struct FirstManualSheet: View {
    let vaultId: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { FirstManualSections(vaultId: vaultId) }
                .ogFormStyle()
                .navigationTitle("Add your first manual")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        FirstManualDoneButton(vaultId: vaultId) { dismiss() }
                    }
                }
        }
    }
}

/// The built-in vaults, each shown for jobs or not (Plan NN §6).
@MainActor
struct ReferenceVaultsView: View {
    @ObservedObject private var jobVaults = JobVaults.shared

    var body: some View {
        let decision = jobVaults.decision()
        Form {
            Section {
                ForEach(jobVaults.referenceManifests(), id: \.id) { manifest in
                    row(manifest, decision)
                }
            } footer: {
                Text("General reference files that come with the app. Hiding a vault keeps your edits to it, and the jobs done in it.")
            }
        }
        .ogFormStyle()
        .navigationTitle("Reference vaults")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ manifest: VaultManifest, _ decision: JobVaultPolicy.Decision) -> some View {
        let shown = decision.listed.contains(manifest.id)
        let inUse = decision.choice == manifest.id
        let unlocked = VaultRegistry.shared.isUnlocked(manifest)
        return Toggle(isOn: Binding(get: { shown },
                                    set: { jobVaults.setReferenceVault(manifest.id, shown: $0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: manifest.name)
                if inUse {
                    Text("Used for new jobs. Choose another vault for new jobs before hiding this one.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !unlocked {
                    Text("Locked").font(.caption).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(inUse || (!unlocked && !shown))
        .accessibilityIdentifier("referenceVaults.\(manifest.id)")
    }
}
