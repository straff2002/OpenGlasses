import SwiftUI
import UniformTypeIdentifiers

/// Manage the reader's own vaults (Plan H). Import a folder containing
/// manifest.json + markdown + procedures/ + documents/, validated before install; list and remove
/// installed packs. Reference documents (OEM manuals) are chunked into the on-device document
/// store after install and shown per vault with their section counts.
@MainActor
struct VaultManagerView: View {
    @EnvironmentObject private var appState: AppState
    @State private var installed: [VaultManifest] = VaultImporter.installedManifests().filter { !$0.isPersonalLibrary }
    /// Vaults swiped away whose uninstall has not finished. Their rows leave the list in the swipe
    /// itself, and a re-read of the disk in the meantime must not bring them back.
    @State private var uninstalling: Set<String> = []
    @State private var ledgers: [String: VaultDocumentLedger] = [:]
    @State private var importing = false
    /// The folder being checked before it is installed (the check runs off the main thread).
    @State private var checkingImport: String?
    @State private var errorMessage: String?
    @State private var successMessage: String?
    /// Beside `successMessage`: what the last index or reading left unread (Plan MA P7).
    @State private var unreadMessage: String?
    @State private var warnings: [String] = []
    /// Indexing progress lives with the app, not with this screen: a tester left the screen while
    /// an import's indexing ran, came back, and found red "not indexed" rows and greyed-out
    /// buttons with no explanation, because the progress had been this view's own state.
    @ObservedObject private var indexing = VaultIndexingMonitor.shared
    @State private var shareItem: ShareItem?
    /// Manual file names each vault's removal journal has an unfinished removal for. Re-read with
    /// the ledgers, because a removal interrupted by a previous launch is a state the list has to
    /// show — the manual is already unreachable and the row must not claim otherwise.
    @State private var pendingRemovals: [String: Set<String>] = [:]
    /// The manual a confirmation is up for.
    @State private var confirmingRemoval: ManualRemovalRequest?
    /// The removal currently running, so the row says so and everything that touches the same
    /// vault stands down until it returns.
    @State private var removalInFlight: ManualRemovalRequest?
    /// What the last removal attempt came to, and — when it can be retried — what to retry.
    @State private var removalOutcome: ManualRemovalOutcome?
    @StateObject private var packs = VaultPackCatalogService()
    /// Receiving a vault from a publisher's link or code (Plan FS PR2). The app has no matching
    /// "send" — there is no share-as-link, no QR to show and no upload anywhere in it.
    @StateObject private var link = VaultLinkService()
    @State private var addingFromLink = false
    @ObservedObject private var store = StoreKitService.shared
    /// Plan LW: a vault of your own, made here, and the screens that build it.
    @State private var creatingVault = false
    @State private var movingManuals = false
    @State private var moveAnswered = MyManualsMove.isAnswered
    @State private var authoring: String?
    @State private var reviewingManual: VaultAuthoringView.ReviewTarget?
    @State private var reviewingVault: String?

    /// One manual of one vault, named the way a removal is addressed: by the manifest's file name,
    /// never by the title a citation might have got wrong.
    private struct ManualRemovalRequest: Identifiable, Equatable {
        let vaultId: String
        let vaultName: String
        let file: String
        let title: String
        /// Finishing a removal that was interrupted rather than starting a new one.
        let isRetry: Bool
        var id: String { "\(vaultId)/\(file)" }
    }

    private struct ManualRemovalOutcome: Equatable {
        let outcome: VaultManualRemovalPresentation.Outcome
        /// Non-nil when the message comes with a Retry.
        let retry: ManualRemovalRequest?
    }

    /// Vaults of your own are a capability, not a tier; the import button says what is missing
    /// instead of failing later, and asks exactly what the importer asks.
    private var ownVaultsGate: CustomVaultGateState { CustomVaultGateState.current() }

    var body: some View {
        Form {
            PhotographedManualSection()
            if MyManualsMove.shouldOffer(hasOwnVaults: ownVaultsGate.allowsImport,
                                         personalManuals: MyManualsMove.personalManualCount, answered: moveAnswered) {
                moveCard
            }
            Section {
                Button {
                    importing = true
                } label: {
                    Label("Import Vault Folder…", systemImage: "square.and.arrow.down")
                }
                .disabled(indexing.isIndexingAny || removalInFlight != nil || checkingImport != nil
                          || !ownVaultsGate.allowsImport)
                if let checkingImport {
                    ProgressView("Checking \(checkingImport)…")
                }
                Button {
                    addingFromLink = true
                } label: {
                    Label("Add from Link or QR…", systemImage: "link")
                }
                .disabled(indexing.isIndexingAny || removalInFlight != nil || !ownVaultsGate.allowsImport)
                if ownVaultsGate.allowsImport {
                    Button {
                        creatingVault = true
                    } label: {
                        Label("New Vault…", systemImage: "plus.rectangle.on.folder")
                    }
                    .disabled(indexing.isIndexingAny || removalInFlight != nil)
                    .accessibilityIdentifier("vaults.newVault")
                }
                if let explanation = ownVaultsGate.explanation {
                    Text(explanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Select a folder containing manifest.json, the listed markdown files, an optional procedures/ directory, and any manuals the manifest lists under documents (PDF, EPUB, Markdown, or text). The pack is validated before it's installed; manuals are indexed on this device for retrieval.")
            }

            packsSection

            if !installed.isEmpty {
                Section {
                    ForEach(installed, id: \.id) { manifest in
                        vaultRow(manifest)
                            // A vault with a removal running is mid-rewrite of the manifest the
                            // uninstall would read; the swipe stands down until it finishes.
                            .deleteDisabled(isBusy(manifest.id))
                    }
                    .onDelete(perform: remove)
                } header: {
                    Text("Installed Vaults")
                } footer: {
                    Text("Swipe a vault to export it as a folder — manifest.json, the markdown with your in-app edits, and procedures/. Manuals stay on this phone: the export still lists the ones the vault needs, and whoever imports it adds those files themselves. Removing one manual leaves the rest of its vault working.")
                }
            }

            ForEach(indexing.runs.values.sorted { $0.vaultId < $1.vaultId }, id: \.vaultId) { run in
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        if run.isRecognising, let done = run.recognitionDone, let total = run.recognitionTotal {
                            Text("Reading \(run.headline) — page \(done + 1) of \(total) by recognition…")
                            ProgressView(value: Double(done), total: Double(max(total, 1)))
                            Text("Scanned pages are read on this phone. Keep the app open; an interrupted read resumes where it stopped.")
                                .font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text("Indexing \(run.headline)")
                            ProgressView(value: Double(run.completed), total: Double(max(run.total, 1)))
                        }
                        Text(VaultManualRowState.backgroundNotice)
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                } header: {
                    Text(installed.first { $0.id == run.vaultId }?.name ?? run.vaultId)
                }
            }

            if let removalInFlight {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Removing \(removalInFlight.title)…")
                        ProgressView()
                        Text("The manual is already unavailable to answers. Keep the app open until this finishes.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }

            if let removalOutcome {
                Section {
                    OGStatusLabel(removalOutcome.outcome.message,
                                  kind: removalOutcome.outcome.isFailure ? .error : .ok)
                    if let retry = removalOutcome.retry {
                        Button("Retry removal") {
                            self.removalOutcome = nil
                            Task { await performRemoval(retry) }
                        }
                        .font(.caption)
                        .buttonStyle(.borderless)
                        .disabled(isBusy(retry.vaultId))
                    }
                }
            }

            if !warnings.isEmpty {
                Section {
                    ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
                        Label(warning, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Warnings")
                }
            }

            if successMessage != nil || unreadMessage != nil {
                Section {
                    if let successMessage { Text(successMessage).font(.caption).foregroundStyle(OGTheme.okLabel) }
                    if let unreadMessage { OGStatusLabel(unreadMessage, kind: .warn) }
                }
            }
        }
        .navigationTitle("Custom Vaults")
        .navigationBarTitleDisplayMode(.inline)
        .ogFormStyle()
        .onAppear {
            reloadLedgers()
            if case .idle = packs.catalogState { Task { await packs.loadCatalog() } }
        }
        // A run started by another copy of this screen finished: read what it indexed.
        .onChange(of: indexing.runs.count) { _, _ in reloadLedgers() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.folder]) { result in
            Task { await handleImport(result) }
        }
        .sheet(isPresented: $addingFromLink) {
            VaultLinkSheet(service: link) {
                reloadLedgers()
                if let manifest = installed.first(where: { VaultImporter.needsDocumentSync(manifest: $0) }),
                   VaultImporter.receipt(for: manifest.id) != nil {
                    Task { await sync(manifest) }
                }
            }
        }
        .alert("Failed", isPresented: .constant(errorMessage != nil)) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        // Destructive and named. The vault's own delete is a swipe on the vault row; this is a
        // button under one manual, and the message says which manual of which vault it is.
        .confirmationDialog(VaultManualRemovalPresentation.confirmationTitle(manual: confirmingRemoval?.title ?? ""),
                            isPresented: Binding(get: { confirmingRemoval != nil },
                                                 set: { if !$0 { confirmingRemoval = nil } }),
                            titleVisibility: .visible,
                            presenting: confirmingRemoval) { request in
            // Two literals rather than one ternary, so both stay in the string catalogue.
            if request.isRetry {
                Button("Finish removing", role: .destructive) { confirm(request) }
            } else {
                Button("Remove manual", role: .destructive) { confirm(request) }
            }
            Button("Keep", role: .cancel) { confirmingRemoval = nil }
        } message: { request in
            Text(VaultManualRemovalPresentation.confirmationMessage(manual: request.title,
                                                                    vault: request.vaultName))
        }
        .sheet(item: $shareItem) { item in
            ShareSheet(items: item.items)
        }
        .sheet(isPresented: $creatingVault) {
            NewVaultSheet { name, template, models in
                let manifest = try VaultAuthoring.createVault(name: name, template: template, models: models)
                reloadLedgers()
                unreadMessage = nil
                successMessage = String(localized: "Made \(manifest.name). Add its first manual.")
                authoring = manifest.id
            }
        }
        .sheet(isPresented: $movingManuals) {
            NewVaultSheet(moving: true, initialName: String(localized: "My manuals")) { name, template, models in
                let manifest = try await MyManualsMove.move(name: name, template: template, models: models,
                                                            documentStore: appState.documentStore)
                moveAnswered = true
                reloadLedgers()
                unreadMessage = nil
                successMessage = String(localized: "Your manuals are in \(manifest.name).")
                Task { await sync(manifest) }
            }
        }
        .navigationDestination(item: $authoring) { id in
            VaultAuthoringView(vaultId: id)
        }
        .navigationDestination(item: $reviewingManual) { target in
            DraftReviewView(vaultId: reviewingVault ?? "", file: target.file, title: target.title)
        }
    }

    // MARK: - My Manuals into a vault (Plan LW §8)

    private var moveCard: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text("Move your manuals into a vault").font(.headline)
                Text("Your plan now includes vaults of your own. Move the manuals from My Manuals into one, and build fault codes, models and symptoms around them.")
                    .font(.footnote)
            }
            Button("Move my manuals…") { movingManuals = true }
                .disabled(indexing.isIndexingAny || removalInFlight != nil)
            Button("Not now") {
                MyManualsMove.isAnswered = true
                moveAnswered = true
            }
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - Packs (Plan EG)

    @ViewBuilder
    private var packsSection: some View {
        Section {
            switch packs.catalogState {
            case .idle, .loading:
                Text("Loading packs…").foregroundStyle(.secondary)
            case .failed(let reason):
                Text(reason).font(.caption).foregroundStyle(.secondary)
                Button("Retry") { Task { await packs.loadCatalog() } }.font(.caption)
            case .loaded(let entries):
                if entries.isEmpty {
                    Text("No packs are published yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entry in packRow(entry) }
                }
            }
        } header: {
            Text("Packs")
        } footer: {
            Text("Authored vaults, signed by the vendor: fault codes, nameplate references, safety rules and procedures for a trade. Packs never include manufacturer manuals; add your own to a pack the same way as to any vault.")
        }
    }

    @ViewBuilder
    private func packRow(_ entry: VaultPackCatalogEntry) -> some View {
        let state = packs.rowState(for: entry)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.name)
                Spacer()
                Text("v\(entry.version)").font(.caption2).foregroundStyle(.secondary)
            }
            if !entry.summary.isEmpty {
                Text(entry.summary).font(.caption).foregroundStyle(.secondary)
            }
            if let author = entry.author, !author.isEmpty {
                Text("By \(author)").font(.caption2).foregroundStyle(.secondary)
            }
            switch packs.installStates[entry.id] {
            case .downloading?: Text("Downloading…").font(.caption)
            case .installing?: Text("Installing…").font(.caption)
            case .failed(let reason)?: Text(reason).font(.caption).foregroundStyle(OGTheme.errorLabel)
            case .installed(let warnings)?:
                if !warnings.isEmpty { Text(warnings.joined(separator: "\n")).font(.caption2).foregroundStyle(.secondary) }
            case nil: EmptyView()
            }
            packAction(entry, state: state)
        }
    }

    @ViewBuilder
    private func packAction(_ entry: VaultPackCatalogEntry, state: VaultPackRowState) -> some View {
        let busy = packs.installStates[entry.id] == .downloading || packs.installStates[entry.id] == .installing
        switch state {
        case .needsNewerApp(let minBuild):
            Text("Needs app build \(minBuild) or newer.").font(.caption).foregroundStyle(.secondary)
        case .needsFieldAssist:
            Text("Unlock Field Assist to use packs.").font(.caption).foregroundStyle(.secondary)
        case .buy(let productId):
            if let product = store.loadedProduct(id: productId) {
                Button {
                    Task { await store.purchase(product) }
                } label: {
                    HStack { Text("Buy"); Spacer(); Text(product.displayPrice).foregroundStyle(.secondary) }
                }
                .disabled(store.isPurchasing)
            } else {
                Text("Price unavailable right now. Check your connection and App Store sign-in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        case .install:
            Button("Install") { Task { await packs.install(entry); reloadLedgers() } }.disabled(busy)
        case .update(let installedVersion):
            Button("Update from v\(installedVersion)") { Task { await packs.install(entry); reloadLedgers() } }.disabled(busy)
        case .installed:
            Label("Installed", systemImage: "checkmark.circle").font(.caption).foregroundStyle(OGTheme.okLabel)
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func vaultRow(_ manifest: VaultManifest) -> some View {
        let ledger = ledgers[manifest.id] ?? VaultDocumentLedger()
        let pack = VaultImporter.installedPack(for: manifest.id)
        VStack(alignment: .leading, spacing: 4) {
            Text(manifest.name)
            Text("\(manifest.id) · v\(manifest.version) · \(manifest.files.count) files")
                .font(.caption).foregroundStyle(.secondary)
            if !manifest.siteFiles.isEmpty {
                // Site documents (Plan HV §7): a count, never their contents.
                Text(manifest.siteFiles.count == 1 ? "1 site system" : "\(manifest.siteFiles.count) site systems")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let pack {
                Text("Pack v\(pack.version)\(pack.author.map { " · by \($0)" } ?? "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            // A company vault's crew experience (Plan NF): a count and a date. Kept in the portal,
            // so nothing here edits it.
            if let experience = CompanyExperienceStore.shared.summaryLine(vaultId: manifest.id) {
                Text(experience)
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("vaults.experience.\(manifest.id)")
            }
            if ownVaultsGate.allowsImport, VaultAuthoring.isOwned(manifest.id) {
                Button("Build this vault") { authoring = manifest.id }
                    .font(.caption)
                    .buttonStyle(.borderless)
                    .disabled(isBusy(manifest.id))
                    .accessibilityIdentifier("vaults.build.\(manifest.id)")
            }
            if let receipt = VaultImporter.receipt(for: manifest.id) {
                if let badge = VaultSourceBadge.forInstalledVault(id: manifest.id) {
                    OGStatusLabel(badge.label, kind: .warn)
                    Text(badge.explanation).font(.caption2).foregroundStyle(.secondary)
                } else if let publisher = receipt.publisherName {
                    OGStatusLabel("Signed by \(publisher)", kind: .ok,
                                  systemImage: "checkmark.seal.fill")
                }
                Text("Received from \(receipt.sourceHost)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if manifest.hasDocuments {
                let rows = manualRows(for: manifest, ledger: ledger)
                ForEach(rows) { row in
                    manualRow(row, manifest: manifest, ledger: ledger)
                }
                // The same sentence for every manual of a signed pack, so it is said once.
                if let reason = rows.compactMap(\.unavailableReason).first {
                    Text(reason).font(.caption2).foregroundStyle(.secondary)
                }
                Button("Re-index manuals") {
                    Task { await reindex(manifest) }
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .disabled(indexing.isIndexingAny || isBusy(manifest.id))
                if let reason = VaultManualRowState.reindexDisabledReason(
                    isIndexing: indexing.run(for: manifest.id) != nil,
                    isVaultBusy: indexing.isIndexingAny || isBusy(manifest.id)) {
                    Text(reason).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .swipeActions(edge: .leading) {
            if VaultExporter.isExportable(manifest) {
                Button {
                    exportVault(manifest)
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .tint(AppAccent.color)
            }
        }
    }

    /// One manual: what it is, what the index has of it, and — for a vault the reader imported —
    /// the action that takes it out. The action sits under the manual it belongs to and nowhere
    /// near the swipe that deletes the whole vault.
    @ViewBuilder
    private func manualRow(_ row: VaultManualRowState, manifest: VaultManifest,
                           ledger: VaultDocumentLedger) -> some View {
        let entry = ledger.entries.first { $0.file == row.file }
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: row.isPendingRemoval ? "doc.badge.ellipsis" : "doc.text")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(row.title)
                    .font(.caption)
                Spacer()
                Text(row.statusText)
                    .font(.caption2)
                    .foregroundStyle(row.isStatusAdverse || (entry?.lowConfidencePages ?? 0) > 0
                                     ? OGTheme.errorLabel : .secondary)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: row.accessibilityLabel))

            // The pages the import could not read, until they are (Plan MA P7). The label above
            // already says it aloud.
            if !row.unreadPages.isEmpty {
                UnreadPagesNotice(title: row.title, pages: row.unreadPages, isSpokenByRow: true,
                                  isBusy: indexing.isIndexingAny || isBusy(manifest.id),
                                  readAgain: readAgainAction(entry, manifest: manifest))
            }

            // The manual's language, and whether it is searched by its words for now (Plan JY P1).
            if let entry, !row.isPendingRemoval {
                ManualLanguageLine(diagnostic: appState.documentStore.languageDiagnostic(documentId: entry.documentId))
            }

            // Tables read from a picture, each with where its check stands (Plan JN P3). Checking is
            // for whoever may import vaults on this phone, the same gate as the import button.
            if let entry, !row.isPendingRemoval {
                PicturedTablesList(vaultId: manifest.id, documentId: entry.documentId,
                                   documentHash: entry.tablesHash,
                                   pdfURL: tablesPDF(manifest: manifest, file: row.file),
                                   documentStore: appState.documentStore,
                                   canCheck: ownVaultsGate.allowsImport)
            }

            if let entry, !row.isPendingRemoval, ownVaultsGate.allowsImport, VaultAuthoring.isOwned(manifest.id) {
                Button("Review drafts") {
                    reviewingVault = manifest.id
                    reviewingManual = .init(file: entry.file, title: row.title)
                }
                .font(.caption2)
                .buttonStyle(.borderless)
            }

            if let action = row.action {
                let request = ManualRemovalRequest(vaultId: manifest.id, vaultName: manifest.name,
                                                   file: row.file, title: row.title,
                                                   isRetry: action == .retryRemoval)
                Group {
                    // Literals rather than the state's `title`, so the two words stay in the
                    // string catalogue; the state keeps them for the tests and for VoiceOver.
                    switch action {
                    case .remove:
                        Button("Remove manual…", role: .destructive) { confirmingRemoval = request }
                    case .retryRemoval:
                        Button("Retry removal", role: .destructive) { confirmingRemoval = request }
                    }
                }
                .font(.caption2)
                .buttonStyle(.borderless)
                .disabled(!row.isActionEnabled)
                .accessibilityLabel(Text(verbatim: "\(action.title.replacingOccurrences(of: "…", with: "")): \(row.title)"))
                .accessibilityHint(Text(verbatim: row.disabledReason ?? row.accessibilityActionHint ?? ""))
                if let reason = row.disabledReason {
                    Text(verbatim: reason).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// The PDF a manual's tables were read from, for the picture beside a table being checked.
    private func tablesPDF(manifest: VaultManifest, file: String) -> URL? {
        guard let document = manifest.documents.first(where: { $0.file == file }),
              let root = VaultTableChecks.baselineRoot(manifest.id) else { return nil }
        return VaultDocumentExtractor.tablesSource(
            document: root.appendingPathComponent(manifest.documentRelativePath(document)),
            original: manifest.documentSourceRelativePath(document).map { root.appendingPathComponent($0) })
    }

    /// Start the removal a confirmation was shown for.
    private func confirm(_ request: ManualRemovalRequest) {
        confirmingRemoval = nil
        Task { await performRemoval(request) }
    }

    /// The rows for one vault's manuals, decided by [[VaultManualRowState]] rather than inline, so
    /// what a row offers is provable without a screen.
    private func manualRows(for manifest: VaultManifest,
                            ledger: VaultDocumentLedger) -> [VaultManualRowState] {
        let eligibility = VaultManualRemoval.eligibility(of: manifest.id)
        let pending = pendingRemovals[manifest.id] ?? []
        let inFlight = removalInFlight?.vaultId == manifest.id ? removalInFlight?.file : nil
        return manifest.documents.map { document in
            let entry = ledger.entries.first { $0.file == document.file }
            return VaultManualRowState.make(document: document, ledgerEntry: entry,
                                            summary: entry.map(Self.entrySummary),
                                            pendingFiles: pending, inFlightFile: inFlight,
                                            eligibility: eligibility,
                                            isVaultBusy: isBusy(manifest.id),
                                            indexingTitle: indexing.run(for: manifest.id)?.title)
        }
    }

    /// Whether an operation owns this vault: a removal this screen started, an index running for
    /// it, or anything else holding the per-vault lock (an uninstall, a launch-time recovery).
    private func isBusy(_ vaultId: String) -> Bool {
        if removalInFlight?.vaultId == vaultId { return true }
        if indexing.run(for: vaultId) != nil { return true }
        return VaultOperationLock.isBusy(vaultId)
    }

    /// "412 sections · 11 diagram pages · 38 pages read by recognition · 3 low confidence".
    static func entrySummary(_ entry: VaultDocumentLedger.Entry) -> String {
        var parts = [String(localized: "\(entry.chunkCount) sections")]
        if let diagrams = entry.diagramPages, diagrams > 0 {
            parts.append(diagrams == 1 ? String(localized: "1 diagram page") : String(localized: "\(diagrams) diagram pages"))
        }
        if let ocr = entry.ocrPages, ocr > 0 {
            parts.append(ocr == 1 ? String(localized: "1 page read by recognition") : String(localized: "\(ocr) pages read by recognition"))
            if let low = entry.lowConfidencePages, low > 0 {
                parts.append(String(localized: "\(low) low confidence"))
            }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Actions

    private func reloadLedgers() {
        installed = Self.listed(VaultImporter.installedManifests().filter { !$0.isPersonalLibrary },
                                uninstalling: uninstalling)
        ledgers = Dictionary(uniqueKeysWithValues: installed.map { ($0.id, VaultImporter.documentLedger(for: $0.id)) })
        pendingRemovals = Dictionary(uniqueKeysWithValues: installed.map {
            ($0.id, VaultManualRemoval.pendingFiles(for: $0.id))
        })
    }

    /// Take one manual out of an installed vault.
    ///
    /// Nothing is reported until the operation returns: a removal is four durable steps behind a
    /// journal, and "removed" printed before they finish is the one message this screen must never
    /// show. Removing installed content is deliberately not gated on the licence — importing
    /// manuals is the paid capability, deleting your own is not, and a lapsed team must still be
    /// able to take a superseded manual out of a vault its technicians are working from
    /// (`VaultManualRemoval.isPermittedByEntitlement`).
    private func performRemoval(_ request: ManualRemovalRequest) async {
        successMessage = nil
        unreadMessage = nil
        removalOutcome = nil
        removalInFlight = request
        // The journal is written before anything durable changes, so the row says "Removing…"
        // from this point whatever happens next.
        defer { removalInFlight = nil; reloadLedgers() }
        do {
            let result = try await VaultManualRemoval.remove(file: request.file,
                                                             fromVault: request.vaultId,
                                                             documentStore: appState.documentStore)
            // The live session reads from this vault and may have the manual's page on screen.
            appState.vaultDidRemoveManual(result)
            removalOutcome = ManualRemovalOutcome(
                outcome: VaultManualRemovalPresentation.success(result, vaultName: request.vaultName),
                retry: nil)
        } catch {
            let outcome = VaultManualRemovalPresentation.outcome(for: error, manual: request.title,
                                                                 vaultName: request.vaultName)
            // "Already gone" means this list was stale, not that anything failed: re-read it and
            // say so plainly rather than raising a failure alert over a manual that has gone.
            if case .alreadyGone = outcome { VaultRegistry.shared.reloadUserManifests() }
            removalOutcome = ManualRemovalOutcome(outcome: outcome,
                                                  retry: outcome.isRetryable ? request : nil)
        }
    }

    private func exportVault(_ manifest: VaultManifest) {
        successMessage = nil
        unreadMessage = nil
        do {
            let url = try VaultExporter.export(id: manifest.id)
            shareItem = ShareItem(items: [url])
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleImport(_ result: Swift.Result<URL, Error>) async {
        successMessage = nil
        unreadMessage = nil
        warnings = []
        switch result {
        case .failure(let error):
            errorMessage = error.localizedDescription
        case .success(let url):
            // Held open across the check and the install, and the learnings read after them.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            checkingImport = url.lastPathComponent
            defer { checkingImport = nil }
            do {
                // The importer's validation and install, the learnings put back and staged: one
                // path with the developer's retrieval run (`VaultFolderImport`).
                let imported = try await VaultFolderImport.importFolder(at: url)
                let report = imported.report
                warnings = report.warnings
                reloadLedgers()
                // Which procedures run with no assistant (Plan MN §6), beside the install itself.
                successMessage = report.procedureSummary.map {
                    String(localized: "Installed \(report.manifest.name). \($0).",
                           comment: "After a vault import: its name, then which of its procedures run with no assistant")
                } ?? String(localized: "Installed \(report.manifest.name).")
                if let line = imported.learningsNote { warnings.append(line) }
                if imported.needsSync {
                    Task { await sync(report.manifest) }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// "Re-index manuals": the sync, then the pages an earlier import could not read — a sync alone
    /// leaves them, because the manual's file has not changed. Pages this sync itself could not read
    /// were tried a moment ago and wait for the button under the manual.
    private func reindex(_ manifest: VaultManifest) async {
        let before = Set(VaultImporter.documentLedger(for: manifest.id).entries.filter { $0.unreadPages != nil }.map(\.documentId))
        guard await sync(manifest), ownVaultsGate.allowsImport else { return }
        let files = (ledgers[manifest.id]?.entries ?? [])
            .filter { before.contains($0.documentId) && UnreadManualPages.canReadAgain($0) }.map(\.file)
        if !files.isEmpty { await readAgain(files, of: manifest) }
    }

    /// What "Read these pages again" does under a manual, or nil where the pages can't be.
    private func readAgainAction(_ entry: VaultDocumentLedger.Entry?, manifest: VaultManifest) -> (() -> Void)? {
        guard let entry, ownVaultsGate.allowsImport, UnreadManualPages.canReadAgain(entry) else { return nil }
        return { Task { await readAgain([entry.file], of: manifest) } }
    }

    /// Read the unread pages of these manuals again, one after another, and say what each came to.
    private func readAgain(_ files: [String], of manifest: VaultManifest) async {
        successMessage = nil
        unreadMessage = nil
        var read: [String] = []
        var unread: [String] = []
        for file in files {
            let title = manifest.documents.first { $0.file == file }?.title ?? file
            do {
                let outcome = try await indexing.readUnreadPages(manifest, file: file, into: appState.documentStore)
                if outcome == .allRead { read.append(outcome.message(title: title)) } else { unread.append(outcome.message(title: title)) }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        ledgers[manifest.id] = VaultImporter.documentLedger(for: manifest.id)
        successMessage = read.isEmpty ? nil : read.joined(separator: "\n")
        unreadMessage = unread.isEmpty ? nil : unread.joined(separator: "\n")
    }

    /// Whether the sync finished.
    @discardableResult
    private func sync(_ manifest: VaultManifest) async -> Bool {
        unreadMessage = nil
        do {
            // The monitor owns the run's progress, so this screen — or another copy of it opened
            // later — shows it however the reader moves around the app.
            let ledger = try await indexing.sync(manifest, into: appState.documentStore)
            ledgers[manifest.id] = ledger
            let sections = ledger.entries.reduce(0) { $0 + $1.chunkCount }
            let manuals = ledger.entries.count
            let vaultName = manifest.name
            successMessage = manuals == 1
                ? String(localized: "Indexed 1 manual for \(vaultName) (\(sections) sections).")
                : String(localized: "Indexed \(manuals) manuals for \(vaultName) (\(sections) sections).")
            unreadMessage = UnreadManualPages.runNote(ledger.entries)
            return true
        } catch {
            ledgers[manifest.id] = VaultImporter.documentLedger(for: manifest.id)
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func remove(at offsets: IndexSet) {
        // The swipe has already taken the rows off the list, so the data loses them here, in the
        // same update. Left until the uninstall below returned, the list would hold rows its data
        // still had, and the later re-read would remove them a second time: UIKit's list asserts on
        // that mismatch.
        let ids = offsets.map { installed[$0].id }
        uninstalling.formUnion(ids)
        installed.remove(atOffsets: offsets)
        // Uninstall is serialised against an in-flight index or manual removal for the same vault,
        // so it awaits rather than running straight through the swipe handler.
        Task {
            for id in ids {
                await VaultImporter.uninstall(id: id, documentStore: appState.documentStore)
            }
            uninstalling.subtract(ids)
            VaultRegistry.shared.reloadUserManifests()
            // Read from the disk, so a vault the uninstall could not remove comes back as a row.
            reloadLedgers()
        }
    }

    /// The vaults the list shows: those installed, less any whose uninstall is still running, and
    /// each id once. Two folders claiming one id would be two rows under one id, and the ledgers
    /// built from this list (`Dictionary(uniqueKeysWithValues:)`) would trap on it.
    nonisolated static func listed(_ manifests: [VaultManifest], uninstalling: Set<String>) -> [VaultManifest] {
        RowIdentity.firstOfEach(manifests.filter { !uninstalling.contains($0.id) }, id: \.id)
    }
}
