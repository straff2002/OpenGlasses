#if DEBUG
import SwiftUI

/// Plan NN P1: a subscriber's phone with no vault, for the UI test that sets one up.
///
/// **This whole file is behind `#if DEBUG`, so a Release binary contains none of it.** The rows, the
/// setup and the vault it makes are the shipping ones. Only the phone's starting state is stated: no
/// vault, no choice, no reference vaults, and access to vaults of its own.
struct UITestVaultSetup: View {
    /// What the test names its vault. Invented, so a vault with a suggested name is never removed.
    static let vaultName = "Fixture Setup Vault"

    @ObservedObject private var jobVaults = JobVaults.shared
    @State private var sheet: JobVaultSheet?
    @State private var ready = false

    var body: some View {
        NavigationStack {
            List {
                if ready {
                    Section { JobVaultStatusRows(sheet: $sheet) }
                    if let id = jobVaults.settledVaultId {
                        Text(verbatim: jobVaults.name(id))
                            .accessibilityIdentifier("vaultSetup.settled")
                    }
                }
            }
            .ogFormStyle()
            .jobVaultSheets($sheet)
        }
        .background(OGTheme.canvas.ignoresSafeArea())
        .task { prepare() }
    }

    /// Nothing on the phone is removed or changed but a vault an earlier run of this test made:
    /// the vaults already here are left out of the list in memory, and nothing is stored.
    private func prepare() {
        guard !ready else { return }
        for manifest in VaultImporter.installedManifests() where manifest.name == Self.vaultName {
            VaultImporter.uninstall(id: manifest.id)
        }
        VaultRegistry.shared.reloadUserManifests()
        let alreadyHere = Set(VaultImporter.installedManifests().map(\.id))
        var seams = JobVaults.Seams()
        seams.manifests = { VaultRegistry.shared.allManifests.filter { !alreadyHere.contains($0.id) } }
        seams.isUnlocked = { _ in true }
        seams.storedChoice = { nil }
        seams.storeChoice = { _ in }
        seams.licence = { .none }
        seams.choiceIsLocked = { false }
        seams.loadFallback = { .notKept }
        seams.saveFallback = { _ in }
        seams.loadReferenceVaults = { [] }
        seams.saveReferenceVaults = { _ in }
        seams.canMakeVault = { true }
        jobVaults.seams = seams
        ready = true
    }
}
#endif
