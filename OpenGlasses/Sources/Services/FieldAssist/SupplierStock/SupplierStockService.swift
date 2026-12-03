import Foundation
import Combine
import CoreLocation

/// Plan NS — the suppliers this phone reads, their sheets, and the copies kept of them.
///
/// The suppliers come from the company's profile (at most ten; each sheet's link sealed under the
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
        /// Places a branch's address (the owner's change of 2026-12-03).
        var geocoder: SupplierBranchGeocoding = AppleSupplierBranchGeocoder()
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
            .sink { [weak self] _ in
                self?.reconcile()
                Task { await self?.placeBranches() }
            }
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
            tabTitles = tabTitles.filter { !$0.key.hasPrefix(gone + "/") }
        }
        store.retain(only: ids)
        sheetDigests = [:]
        for supplier in resolved.suppliers {
            guard let digest = digest(for: supplier) else { continue }
            sheetDigests[supplier.id] = digest
            // The links now name other sheets, or the company's branches changed: the old copy is
            // not this one's.
            if let copy = store.snapshot(for: supplier.id), copy.sheet != digest {
                store.retire(supplier.id)
                reads.forget(supplier.id)
                tabTitles = tabTitles.filter { !$0.key.hasPrefix(supplier.id + "/") }
            }
        }
        if resolved.suppliers != suppliers { suppliers = resolved.suppliers }
        if resolved.dropped != dropped { dropped = resolved.dropped }
        store.retainPlaces(Set(resolved.suppliers.flatMap(\.addresses)))
    }

    // MARK: - Branch places (the owner's change of 2026-12-03)

    private var placing = false

    /// Place every branch address not yet placed, once; an address placed before is never sent
    /// again. Only the address goes to Apple's geocoder. Launch and foreground only.
    func placeBranches() async {
        guard !placing else { return }
        placing = true
        defer { placing = false }
        let wanted = Set(suppliers.flatMap(\.addresses)).subtracting(store.places.keys)
        for address in wanted.sorted() {
            guard let coordinate = await seams.geocoder.coordinate(of: address), CLLocationCoordinate2DIsValid(coordinate),
                  suppliers.contains(where: { $0.addresses.contains(address) }) else { continue }
            store.setPlace(.init(latitude: coordinate.latitude, longitude: coordinate.longitude), for: address)
        }
    }

    /// Where a supplier's branch is, when its address was given and placed.
    func location(of branch: String, of supplier: SupplierDefinition) -> CLLocation? {
        guard let address = supplier.address(of: branch), let place = store.place(of: address) else { return nil }
        return CLLocation(latitude: place.latitude, longitude: place.longitude)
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
        await placeBranches()
        for supplier in suppliers {
            _ = await reads.refreshIfStale(supplier.id) { [weak self] in
                guard let self else { return .failure(.unreachable) }
                return await self.read(supplier)
            }
        }
    }

    func copy(for supplierId: String) -> SupplierStockSnapshot? { savedCopy(supplierId) }

    /// One read of the supplier: every sheet it has, at once, merged, and only the rows for the
    /// company's branches kept. Every sheet must read, or the copy stays as it was: a list missing
    /// one region's file would say "none" where the part is.
    func read(_ supplier: SupplierDefinition) async -> Result<SupplierStockSnapshot, SupplierStockReadFailure> {
        guard suppliers.contains(supplier) else { return .failure(.noLink) }
        let linked = links(for: supplier)
        guard linked.count == supplier.sheets.count, !linked.isEmpty else { return .failure(.noLink) }
        var references: [(SupplierContract.Sheet, SupplierSheetReference)] = []
        for (sheet, link) in linked {
            guard let reference = SupplierSheetReference(link: link) else { return .failure(.badLink) }
            references.append((sheet, reference))
        }
        let results = await withTaskGroup(of: (Int, Result<SupplierStockSheetReader.Read, SupplierStockReadFailure>).self) { group in
            for (index, (sheet, reference)) in references.enumerated() {
                group.addTask { @MainActor in (index, await self.readSheet(sheet, reference, of: supplier)) }
            }
            var collected: [Int: Result<SupplierStockSheetReader.Read, SupplierStockReadFailure>] = [:]
            for await (index, result) in group { collected[index] = result }
            return collected
        }
        var lines: [SupplierStockSnapshot.Line] = []
        var columns: SupplierStockSnapshot.Columns?
        for index in references.indices {
            switch results[index] ?? .failure(.unreachable) {
            case .failure(let failure): return .failure(failure)
            case .success(let read):
                lines += supplier.companyRows(read.lines)
                columns = columns ?? read.columns
            }
        }
        // The supplier left while the read was out: keep nothing.
        guard suppliers.contains(where: { $0.id == supplier.id }), let columns,
              let digest = SupplierSheetIdentity.digest(references.map { ($0.1, $0.0.tab) }, branches: supplier.branches)
        else { return .failure(.noLink) }
        return .success(SupplierStockSnapshot(supplierId: supplier.id, supplierName: supplier.name, sheet: digest,
                                              readAt: seams.now(), lines: lines, columns: columns))
    }

    /// One sheet, by the supplier's way in.
    private func readSheet(_ sheet: SupplierContract.Sheet, _ reference: SupplierSheetReference,
                           of supplier: SupplierDefinition) async -> Result<SupplierStockSheetReader.Read, SupplierStockReadFailure> {
        switch supplier.access {
        case .link:
            guard let request = SupplierSheetRequest.csv(reference) else { return .failure(.badLink) }
            switch await seams.transport.get(request) {
            case .failure(let failure): return .failure(failure)
            case .success(let data):
                return SupplierStockSheetReader.read(csv: data, names: supplier.columns).mapError(SupplierStockReadFailure.init)
            }
        case .serviceAccount:
            guard reference.readableByAPI else { return .failure(.badLink) }
            let token: String
            switch await tokens.token(for: supplier.id, connection: sheet.connection) {
            case .failure(let failure): return .failure(failure)
            case .success(let held): token = held
            }
            let titleKey = "\(supplier.id)/\(sheet.slot)"
            let tab: String
            if let named = sheet.tab ?? tabTitles[titleKey] {
                tab = named
            } else {
                guard let request = SupplierSheetRequest.tabs(reference, token: token) else { return .failure(.badLink) }
                switch await seams.transport.get(request) {
                case .failure(let failure):
                    if failure == .refused { tokens.discard(supplier.id, connection: sheet.connection) }
                    return .failure(failure)
                case .success(let data):
                    guard let title = SupplierSheetRequest.tabTitle(fromTabs: data, gid: reference.gid) else {
                        return .failure(.notFound)
                    }
                    tabTitles[titleKey] = title
                    tab = title
                }
            }
            guard let request = SupplierSheetRequest.values(reference, tab: tab, token: token) else { return .failure(.badLink) }
            switch await seams.transport.get(request) {
            case .failure(let failure):
                if failure == .refused { tokens.discard(supplier.id, connection: sheet.connection) }
                if failure == .notFound { tabTitles[titleKey] = nil }
                return .failure(failure)
            case .success(let data):
                return SupplierStockSheetReader.read(sheetsValues: data, names: supplier.columns).mapError(SupplierStockReadFailure.init)
            }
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

    /// Each of the supplier's sheets with its link: sealed in the profile under the sheet's slot, or
    /// pasted. A sheet whose link this phone can't open is left out. Never shown or logged.
    private func links(for supplier: SupplierDefinition) -> [(SupplierContract.Sheet, String)] {
        switch supplier.origin {
        case .company:
            guard let profile = seams.profile() else { return [] }
            return supplier.sheets.compactMap { sheet in
                OrgCredentialSeal.supplierLink(slot: sheet.slot, in: profile, secrets: seams.secrets).map { (sheet, $0) }
            }
        case .personal:
            return seams.personal.load().map { [(supplier.sheets.first ?? .init(slot: 0), $0.link)] } ?? []
        }
    }

    /// Which sheets, tabs and branches a copy is of, without the links.
    private func digest(for supplier: SupplierDefinition) -> String? {
        let linked = links(for: supplier)
        guard linked.count == supplier.sheets.count else { return nil }
        let references = linked.compactMap { sheet, link in SupplierSheetReference(link: link).map { ($0, sheet.tab) } }
        guard references.count == linked.count else { return nil }
        return SupplierSheetIdentity.digest(references, branches: supplier.branches)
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
