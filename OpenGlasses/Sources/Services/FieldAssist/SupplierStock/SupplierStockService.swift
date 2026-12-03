import Foundation
import Combine

/// Plan NS — the suppliers this phone reads, their sheets, and the copies kept of them.
///
/// The suppliers come from the company's profile (at most three; the link of each sealed under the
/// company secret and opened only when read) or, on a phone with no company, the one link its owner
/// pasted. A link supplier's tab is read as CSV; a service-account supplier's through the Sheets API
/// with a token from the licence service. The phone reads Google directly: no sheet data passes
/// through a server of ours. Reads follow §4 (`SupplierStockReadCoordinator`): live on every
/// question within three seconds, else the saved copy with its time; at launch and on foreground
/// when the copy is over an hour old; never in the background.
@MainActor
final class SupplierStockService: ObservableObject {

    struct Seams {
        var profile: @MainActor () -> ConfigProfile? = { OrgProfileManager.shared.profile }
        var profileChanges: @MainActor () -> AnyPublisher<ConfigProfile?, Never> = {
            OrgProfileManager.shared.$profile.eraseToAnyPublisher()
        }
        var personal: SupplierPersonalLinkStore = .device
        var secrets: CompanySecretStore = .device
        var transport: SupplierSheetTransport = URLSessionSupplierSheetTransport()
        var now: () -> Date = Date.init
        /// Where the copies are kept; nil for the app's own folder.
        var directory: URL? = nil
    }

    static let shared = SupplierStockService()

    /// The suppliers in force, in the profile's order.
    @Published private(set) var suppliers: [SupplierDefinition] = []
    /// Profile entries this phone dropped, with why.
    @Published private(set) var dropped: [String] = []
    /// How the last read of each supplier went, this run of the app.
    @Published private(set) var outcomes: [String: SupplierReadOutcome] = [:]

    let store: SupplierStockSnapshotStore
    let tokens = SupplierTokenClient()
    private(set) lazy var reads: SupplierStockReadCoordinator = {
        let coordinator = SupplierStockReadCoordinator(saved: { [weak self] id in self?.savedCopy(id) },
                                                       keep: { [weak self] snapshot in self?.store.replace(snapshot) })
        coordinator.now = seams.now
        coordinator.noted = { [weak self] id, outcome in self?.outcomes[id] = outcome }
        return coordinator
    }()

    private var seams: Seams
    /// The sheet each supplier's link names now, by digest: a copy of another sheet is not used.
    private var sheetDigests: [String: String] = [:]
    /// A service-account tab's title, found once per sheet.
    private var tabTitles: [String: String] = [:]
    private var watching: AnyCancellable?

    init(seams: Seams = Seams()) {
        self.seams = seams
        self.store = SupplierStockSnapshotStore(directory: seams.directory)
        tokens.now = seams.now
    }

    /// Follow the profile from now on, and settle what is in force. Called once at launch.
    func start() {
        guard watching == nil else { return }
        watching = seams.profileChanges()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
        reconcile()
    }

    /// Whether `supplier_stock` is offered: a supplier is set.
    var isOffered: Bool { !suppliers.isEmpty }

    /// Whether this phone is in a company (and so reads only the company's suppliers).
    var isCompanyPhone: Bool { seams.profile() != nil }

    // MARK: - What is in force

    /// Work out the suppliers from the profile (or the pasted link), and delete the copy, read time
    /// and token of any supplier no longer among them.
    func reconcile() {
        let resolved = SupplierStockSetup.resolve(profile: seams.profile(), personal: seams.personal.load())
        let ids = Set(resolved.suppliers.map(\.id))
        for gone in Set(suppliers.map(\.id)).union(store.snapshots.keys).subtracting(ids) {
            reads.forget(gone)
            tokens.forget(gone)
            outcomes[gone] = nil
            tabTitles[gone] = nil
        }
        store.retain(only: ids)
        sheetDigests = [:]
        for supplier in resolved.suppliers {
            guard let reference = link(for: supplier).flatMap(SupplierSheetReference.init(link:)) else { continue }
            let digest = SupplierSheetIdentity.digest(reference, tab: supplier.tab)
            sheetDigests[supplier.id] = digest
            // The link now names another sheet: its old copy is not this one's.
            if let copy = store.snapshot(for: supplier.id), copy.sheet != digest {
                store.retire(supplier.id)
                reads.forget(supplier.id)
                tabTitles[supplier.id] = nil
            }
        }
        if resolved.suppliers != suppliers { suppliers = resolved.suppliers }
        if resolved.dropped != dropped { dropped = resolved.dropped }
    }

    /// The supplier `named`, the only one, or the one the words mention; nil to ask which.
    func supplier(named: String?, words: String) -> SupplierDefinition? {
        SupplierStockSetup.pick(suppliers, named: named, words: words)
    }

    // MARK: - Reading

    /// The copy a question is answered from (§4).
    func forQuestion(_ supplier: SupplierDefinition) async -> SupplierStockReadCoordinator.Answerable {
        await reads.forQuestion(supplier.id) { [weak self] in
            guard let self else { return .failure(.unreachable) }
            return await self.read(supplier)
        }
    }

    /// Settings' Test: one read, waited on to the end.
    func test(_ supplier: SupplierDefinition) async -> Result<SupplierStockSnapshot, SupplierStockReadFailure> {
        await reads.readNow(supplier.id) { [weak self] in
            guard let self else { return .failure(.unreachable) }
            return await self.read(supplier)
        }
    }

    /// Launch and foreground (never the background): each supplier whose copy is missing or over an
    /// hour old is read once.
    func appBecameActive() async {
        reconcile()
        for supplier in suppliers {
            _ = await reads.refreshIfStale(supplier.id) { [weak self] in
                guard let self else { return .failure(.unreachable) }
                return await self.read(supplier)
            }
        }
    }

    func copy(for supplierId: String) -> SupplierStockSnapshot? { savedCopy(supplierId) }

    /// One read of the supplier's sheet, by its way in.
    func read(_ supplier: SupplierDefinition) async -> Result<SupplierStockSnapshot, SupplierStockReadFailure> {
        guard suppliers.contains(supplier), let link = link(for: supplier) else { return .failure(.noLink) }
        guard let reference = SupplierSheetReference(link: link) else { return .failure(.badLink) }
        let digest = SupplierSheetIdentity.digest(reference, tab: supplier.tab)
        let parsed: Result<SupplierStockSheetReader.Read, SupplierStockReadFailure>
        switch supplier.access {
        case .link:
            guard let request = SupplierSheetRequest.csv(reference) else { return .failure(.badLink) }
            switch await seams.transport.get(request) {
            case .failure(let failure): return .failure(failure)
            case .success(let data):
                parsed = SupplierStockSheetReader.read(csv: data, names: supplier.columns).mapError(SupplierStockReadFailure.init)
            }
        case .serviceAccount:
            guard reference.readableByAPI else { return .failure(.badLink) }
            let token: String
            switch await tokens.token(for: supplier.id) {
            case .failure(let failure): return .failure(failure)
            case .success(let held): token = held
            }
            let tab: String
            if let named = supplier.tab ?? tabTitles[supplier.id] {
                tab = named
            } else {
                guard let request = SupplierSheetRequest.tabs(reference, token: token) else { return .failure(.badLink) }
                switch await seams.transport.get(request) {
                case .failure(let failure):
                    if failure == .refused { tokens.discard(supplier.id) }
                    return .failure(failure)
                case .success(let data):
                    guard let title = SupplierSheetRequest.tabTitle(fromTabs: data, gid: reference.gid) else {
                        return .failure(.notFound)
                    }
                    tabTitles[supplier.id] = title
                    tab = title
                }
            }
            guard let request = SupplierSheetRequest.values(reference, tab: tab, token: token) else { return .failure(.badLink) }
            switch await seams.transport.get(request) {
            case .failure(let failure):
                if failure == .refused { tokens.discard(supplier.id) }
                if failure == .notFound { tabTitles[supplier.id] = nil }
                return .failure(failure)
            case .success(let data):
                parsed = SupplierStockSheetReader.read(sheetsValues: data, names: supplier.columns)
                    .mapError(SupplierStockReadFailure.init)
            }
        }
        // The supplier left while the read was out: keep nothing.
        guard suppliers.contains(where: { $0.id == supplier.id }) else { return .failure(.noLink) }
        return parsed.map { read in
            SupplierStockSnapshot(supplierId: supplier.id, supplierName: supplier.name, sheet: digest, readAt: seams.now(),
                                  lines: read.lines, columns: read.columns)
        }
    }

    // MARK: - A phone with no company (decision 6)

    var personalSupplier: PersonalSupplier? { seams.personal.load() }

    /// Keep a pasted supplier. Refused on a company phone: its suppliers are the company's.
    func savePersonal(_ supplier: PersonalSupplier) throws {
        guard !isCompanyPhone else { throw PersonalSupplierError.companyPhone }
        if let problem = supplier.problem { throw PersonalSupplierError.invalid(problem) }
        try seams.personal.save(supplier)
        store.retire(PersonalSupplier.id)
        reads.forget(PersonalSupplier.id)
        reconcile()
    }

    func removePersonal() {
        seams.personal.erase()
        reconcile()
    }

    // MARK: - Private

    /// The supplier's link: sealed in the profile under its slot, or pasted. Never shown or logged.
    private func link(for supplier: SupplierDefinition) -> String? {
        switch supplier.origin {
        case .company(let slot):
            guard let profile = seams.profile() else { return nil }
            return OrgCredentialSeal.supplierLink(slot: slot, in: profile, secrets: seams.secrets)
        case .personal:
            return seams.personal.load()?.link
        }
    }

    private func savedCopy(_ supplierId: String) -> SupplierStockSnapshot? {
        guard let copy = store.snapshot(for: supplierId) else { return nil }
        if let digest = sheetDigests[supplierId], copy.sheet != digest { return nil }
        return copy
    }
}

enum PersonalSupplierError: Error, Equatable {
    case companyPhone
    case invalid(String)
}
