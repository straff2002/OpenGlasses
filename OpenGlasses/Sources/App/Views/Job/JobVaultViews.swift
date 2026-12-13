import SwiftUI

/// What `JobVaultStatusRows` opens.
enum JobVaultSheet: String, Identifiable {
    case addVault, setUpVault, referenceVaults
    var id: String { rawValue }
}

/// Why no vault is ready for new jobs, and what to do about it (Plan NN §1–§2): rows for a `List`
/// or `Form` section. Draws nothing once a vault is settled, or when the job itself asks which.
///
/// Its sheets belong to the list around it (`jobVaultSheets`): these rows go as soon as a vault
/// arrives, and would take an import still running in their own sheet with them.
struct JobVaultStatusRows: View {
    @Binding var sheet: JobVaultSheet?
    /// Open the picker. Nil where the list around these rows already is the choice.
    var onChooseAnother: (() -> Void)?

    @ObservedObject private var jobVaults = JobVaults.shared
    @ObservedObject private var orgProfile = OrgProfileManager.shared
    @ObservedObject private var adminGate = AdminGate.shared
    @State private var checking = false

    /// Custom Vaults is in Tools & Actions. Where the organisation locked that, these rows don't
    /// open it either.
    private var managerIsLocked: Bool { adminGate.lock(.tools).isLocked }

    var body: some View {
        let decision = jobVaults.decision()
        switch decision.selection {
        case .use, .choose:
            EmptyView()
        case .waiting, .unavailable, .none:
            Text(jobVaults.message(for: decision.selection))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("jobVault.status")
            ForEach(JobVaultAction.actions(for: decision, managerIsLocked: managerIsLocked,
                                           canMakeVault: jobVaults.canMakeVault)) { action in
                row(action)
            }
        }
    }

    @ViewBuilder
    private func row(_ action: JobVaultAction) -> some View {
        switch action {
        case .chooseAnother:
            if let onChooseAnother {
                Button("Choose another vault", action: onChooseAnother)
                    .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                    .accessibilityIdentifier("jobVault.chooseAnother")
            }
        case .addVault:
            Button("Add a vault") { sheet = .addVault }
                .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                .accessibilityIdentifier("jobVault.add")
        case .makeVault:
            Button("Make a vault") { sheet = .setUpVault }
                .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                .accessibilityIdentifier("jobVault.make")
        case .setUpFirstVault:
            Button("Set up your first vault") { sheet = .setUpVault }
                .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                .accessibilityIdentifier("jobVault.setUp")
        case .referenceVaults:
            Button("Reference vaults") { sheet = .referenceVaults }
                .frame(minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                .accessibilityIdentifier("jobVault.reference")
        case .checkForUpdates:
            Button {
                guard !checking else { return }
                checking = true
                Task {
                    await orgProfile.checkForUpdates()
                    checking = false
                }
            } label: {
                HStack {
                    Text("Check for Updates")
                    Spacer()
                    if checking { ProgressView() }
                }
                .frame(minHeight: OGMetrics.minTouchTarget)
            }
            .disabled(checking)
            .accessibilityIdentifier("jobVault.checkForUpdates")
        }
    }
}

/// The vaults a new job may start in. A row is for this job; *Make this the default* is a separate
/// switch, and isn't offered where the organisation holds the choice.
private struct JobVaultPickerSheet: View {
    let onChoose: (String) -> Void

    @ObservedObject private var jobVaults = JobVaults.shared
    @Environment(\.dismiss) private var dismiss
    @State private var makeDefault = false
    @State private var vaultSheet: JobVaultSheet?

    var body: some View {
        let decision = jobVaults.decision()
        NavigationStack {
            List {
                if decision.selection.isBlocked {
                    Section { JobVaultStatusRows(sheet: $vaultSheet) }
                }
                if !decision.usable.isEmpty {
                    if !decision.choiceIsLocked {
                        Section {
                            Toggle("Make this the default", isOn: $makeDefault)
                                .accessibilityIdentifier("jobVault.makeDefault")
                        } footer: {
                            Text("Off, the vault you choose is used for this job only.")
                        }
                    }
                    Section {
                        ForEach(jobVaults.jobVaults(), id: \.id) { manifest in
                            Button {
                                if makeDefault { jobVaults.choose(manifest.id) }
                                onChoose(manifest.id)
                            } label: {
                                Text(verbatim: manifest.name)
                                    .foregroundStyle(Color.primary)
                                    .frame(maxWidth: .infinity, minHeight: OGMetrics.minTouchTarget, alignment: .leading)
                            }
                            .accessibilityIdentifier("jobVault.choice.\(manifest.id)")
                        }
                    }
                }
            }
            .ogFormStyle()
            .jobVaultSheets($vaultSheet)
            .navigationTitle("Choose a vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

extension View {
    /// What the status rows open: the vault manager, the setup, or the reference vaults.
    func jobVaultSheets(_ sheet: Binding<JobVaultSheet?>) -> some View {
        self.sheet(item: sheet) { item in
            switch item {
            case .addVault:
                NavigationStack {
                    VaultManagerView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { sheet.wrappedValue = nil }
                            }
                        }
                }
            case .setUpVault:
                VaultSetupView()
            case .referenceVaults:
                NavigationStack {
                    ReferenceVaultsView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { sheet.wrappedValue = nil }
                                    .accessibilityIdentifier("referenceVaults.done")
                            }
                        }
                }
            }
        }
    }

    /// Ask which vault a job uses, then carry on with it. `onChoose` runs once the sheet has gone,
    /// so what it raises is never presented over it. Cancelling starts nothing.
    func jobVaultPicker(isPresented: Binding<Bool>, onChoose: @escaping (String) -> Void) -> some View {
        modifier(JobVaultPickerModifier(isPresented: isPresented, onChoose: onChoose))
    }
}

private struct JobVaultPickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let onChoose: (String) -> Void
    @State private var chosen: String?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            guard let id = chosen else { return }
            chosen = nil
            onChoose(id)
        }) {
            JobVaultPickerSheet { id in
                chosen = id
                isPresented = false
            }
        }
    }
}
