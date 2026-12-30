import Foundation
import StoreKit

/// Manages in-app purchases using StoreKit 2.
///
/// Products:
/// - `medical_compliance_monthly` — Medical Compliance monthly subscription
/// - `medical_compliance_annual` — Medical Compliance annual subscription (discounted)
///
/// Uses auto-renewable subscriptions because compliance frameworks (HIPAA, GDPR,
/// AU Privacy Act, etc.) change over time — ongoing updates require ongoing revenue.
/// The subscription funds continuous compliance audits, framework updates, and
/// platform-specific export maintenance.
@MainActor
class StoreKitService: ObservableObject {
    static let shared = StoreKitService()

    // MARK: - Product Identifiers
    //
    // **Store identifiers, not product names.** Each id below is registered in App Store Connect,
    // where a product id can never be renamed. **Never change these values** (including in a
    // rename): subscribers and past purchasers would lose Field Assist or Medical Compliance,
    // because their transactions carry the old id. Pinned by `StorageIdentifierGuardTests`.

    nonisolated static let medicalMonthlyId = "com.openglasses.medical_compliance_monthly"
    nonisolated static let medicalAnnualId = "com.openglasses.medical_compliance_annual"

    /// Field Assist (solo) monthly and annual auto-renewing subscriptions.
    nonisolated static let fieldAssistMonthlyId = "com.openglasses.field_assist_monthly"
    nonisolated static let fieldAssistAnnualId = "com.openglasses.field_assist_annual"

    /// My Manuals is an add-on, held beside Standard (owner 2026-12-30), so it needs a subscription
    /// group of its own. A product cannot change group in App Store Connect and the first one shares
    /// a group with Standard, so the add-on is a new product.
    nonisolated static let myManualsAddOnMonthlyId = "com.openglasses.my_manuals_addon_monthly"
    /// No longer offered; still recognised for restore.
    nonisolated static let myManualsMonthlyId = "com.openglasses.my_manuals_monthly"
    nonisolated static let myManualsAnnualId = "com.openglasses.my_manuals_annual"
    nonisolated static let myManualsSubscriptionIds: Set<String> = [myManualsAddOnMonthlyId, myManualsMonthlyId,
                                                                    myManualsAnnualId]
    nonisolated static let myManualsCatalogProductIds: Set<String> = [myManualsAddOnMonthlyId]

    /// Standard (Plan NH): no daily limit on the assistant. Both periods are offered,
    /// each with a free first week from the App Store (decisions 12 and 13). Field Assist
    /// includes unlimited too; the add-ons, My Manuals and Medical Compliance, do not.
    nonisolated static let standardMonthlyId = "com.openglasses.standard_monthly"
    nonisolated static let standardAnnualId = "com.openglasses.standard_annual"
    nonisolated static let standardSubscriptionIds: Set<String> = [standardMonthlyId, standardAnnualId]
    nonisolated static let standardCatalogProductIds: Set<String> = standardSubscriptionIds

    /// Every store product that grants Field Assist: the solo subscriptions. Teams use signed
    /// licences. There is no one-time unlock: one was set up before release, never sold and retired
    /// (2026-12-03), so a receipt carrying its id grants nothing.
    nonisolated static let fieldAssistSubscriptionIds: Set<String> = [fieldAssistMonthlyId, fieldAssistAnnualId]
    /// Both are offered (annual was withdrawn 2026-09-29 and is back by owner decision 2026-12-30).
    nonisolated static let fieldAssistCatalogProductIds: Set<String> = fieldAssistSubscriptionIds

    /// Medical Compliance subscription products.
    private static let medicalProductIds: Set<String> = [medicalMonthlyId, medicalAnnualId]

    /// All known product identifiers (loaded from the App Store / .storekit).
    private static let allProductIds: Set<String> = medicalProductIds.union(fieldAssistCatalogProductIds)
        .union(myManualsCatalogProductIds).union(standardCatalogProductIds)

    /// Subscription group name (must match App Store Connect).
    static let subscriptionGroupId = "medical_compliance"

    // MARK: - Published State

    /// Loaded products from the App Store.
    @Published private(set) var products: [Product] = []

    @Published private(set) var isLoadingProducts = false
    @Published private(set) var catalogError: String?
    @Published private(set) var medicalCatalogError: String?
    @Published private(set) var myManualsCatalogError: String?
    @Published private(set) var standardCatalogError: String?
    /// Products whose introductory offer this Apple Account can still take. A paywall states the
    /// offer (`SubscriptionOfferTerms`) only for these; empty until StoreKit has answered.
    @Published private(set) var introOfferEligibleIds: Set<String> = []
    @Published private(set) var isRestoring = false
    /// False means unknown, not an absent purchase. Set only after recording verified evidence.
    @Published private(set) var hasCheckedEntitlements = false
    @Published private(set) var restoreMessage: String?

    /// Whether the user has an active Medical Compliance subscription.
    @Published private(set) var isMedicalComplianceActive = false

    /// Whether a live Field Assist subscription entitles Field Assist.
    @Published private(set) var isFieldAssistPurchased = false

    /// The Field Assist subscription's renewal state, when the entitlement comes from one.
    @Published private(set) var fieldAssistSubscription: SubscriptionInfo?
    @Published private(set) var myManualsSubscription: SubscriptionInfo?
    /// The Standard subscription's renewal state, while one is active (Plan NH).
    @Published private(set) var standardSubscription: SubscriptionInfo?

    /// The user's current subscription status (for UI display).
    @Published private(set) var subscriptionStatus: SubscriptionInfo?

    /// True while a purchase is in progress.
    @Published var isPurchasing = false

    /// Last purchase error message (if any).
    @Published var purchaseError: String?

    /// Transaction listener task — kept alive for the app's lifetime.
    private var transactionListener: Task<Void, Never>?

    /// Only the StoreKit adapter constructs these from verified, unrevoked transactions.
    struct Entitlement {
        let productID: String
        let expiration: Date?
        /// The subscription's original transaction id; keys the new-manual allowance (Plan JK §8).
        var originalTransactionID: UInt64? = nil
    }

    private let productLoader: @MainActor (Set<String>) async throws -> [Product]
    private let synchronize: @MainActor () async throws -> Void
    private let entitlementLoader: @MainActor () async -> [Entitlement]
    private var entitlementGeneration = 0

    struct SubscriptionInfo {
        let productId: String
        let expirationDate: Date?
        let isInGracePeriod: Bool
        let willAutoRenew: Bool

        var planName: String {
            productId.hasSuffix("annual") ? String(localized: "Annual") : String(localized: "Monthly")
        }
    }

    // MARK: - Init

    init(startAutomatically: Bool = true,
         productLoader: @escaping @MainActor (Set<String>) async throws -> [Product] = { try await Product.products(for: $0) },
         synchronize: @escaping @MainActor () async throws -> Void = { try await AppStore.sync() },
         entitlementLoader: @escaping @MainActor () async -> [Entitlement] = { await StoreKitService.currentEntitlements() }) {
        self.productLoader = productLoader
        self.synchronize = synchronize
        self.entitlementLoader = entitlementLoader
        if startAutomatically { start() }
    }

    private func start() {
        transactionListener = listenForTransactions()
        // An unavailable catalog must never delay restoring an existing customer's access.
        Task { await checkSubscriptionStatus() }
        Task { await loadProducts() }
    }

    /// An active subscription as Apple signed it (Plan OB P2): the proof the agent relay checks.
    struct SignedSubscription {
        let originalTransactionID: UInt64
        let expiration: Date
        /// The signed transaction. Never logged.
        let signedTransaction: String
    }

    /// The active subscription that lasts longest, whichever product it is. nil without one; a vault
    /// pack is a purchase, not a subscription.
    static func longestActiveSubscription() async -> SignedSubscription? {
        let subscriptions = medicalProductIds.union(fieldAssistSubscriptionIds)
            .union(myManualsSubscriptionIds).union(standardSubscriptionIds)
        var longest: SignedSubscription?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, transaction.revocationDate == nil,
                  subscriptions.contains(transaction.productID), let expiration = transaction.expirationDate,
                  expiration > (longest?.expiration ?? .distantPast) else { continue }
            longest = SignedSubscription(originalTransactionID: transaction.originalID, expiration: expiration,
                                         signedTransaction: result.jwsRepresentation)
        }
        return longest
    }

    private static func currentEntitlements() async -> [Entitlement] {
        var entitlements: [Entitlement] = []
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil {
                entitlements.append(Entitlement(productID: transaction.productID,
                                                expiration: transaction.expirationDate,
                                                originalTransactionID: transaction.originalID))
            }
        }
        return entitlements
    }

    // MARK: - Load Products

    /// Fetch product metadata from the App Store.
    func loadProducts() async {
        guard !isLoadingProducts else { return }
        isLoadingProducts = true
        catalogError = nil
        medicalCatalogError = nil
        myManualsCatalogError = nil
        standardCatalogError = nil
        defer { isLoadingProducts = false }
        do {
            let loaded = try await productLoader(Self.allProductIds)
            // Keep separately loaded vault products when retrying the feature catalog.
            products = (products.filter { !Self.allProductIds.contains($0.id) } + loaded)
                .sorted { $0.id < $1.id }
            if !Self.fieldAssistCatalogProductIds.isSubset(of: Set(loaded.map(\.id))) {
                catalogError = String(localized: "Some Field Assist plans are unavailable. Check your connection and App Store sign-in, then retry.")
            }
            if !Self.medicalProductIds.isSubset(of: Set(loaded.map(\.id))) {
                medicalCatalogError = String(localized: "Some Medical Compliance plans are unavailable. Check your connection and App Store sign-in, then retry.")
            }
            if !Self.myManualsCatalogProductIds.isSubset(of: Set(loaded.map(\.id))) {
                myManualsCatalogError = String(localized: "My Manuals plans are unavailable. Check your connection and App Store sign-in, then retry.")
            }
            if !Self.standardCatalogProductIds.isSubset(of: Set(loaded.map(\.id))) {
                standardCatalogError = String(localized: "Some subscription plans are unavailable. Check your connection and App Store sign-in, then retry.")
            }
            PrivacyLog.purchase(.catalogLoaded, count: loaded.count)
            let generation = entitlementGeneration
            Task { await refreshRenewalInformation(generation: generation) }
            Task { await refreshIntroOfferEligibility() }
        } catch {
            catalogError = String(localized: "Unable to load purchases: \(error.localizedDescription)")
            medicalCatalogError = catalogError
            myManualsCatalogError = String(localized: "Unable to load My Manuals plans. Check your connection and App Store sign-in, then retry.")
            standardCatalogError = String(localized: "Unable to load subscription plans. Check your connection and App Store sign-in, then retry.")
            PrivacyLog.purchase(.catalogFailed, error: SafeErrorSummary(error))
        }
    }

    /// The introductory offer a paywall should state for `product`: nil when it has none, or when
    /// this account has already used the offer in that subscription group.
    func offerTerms(for product: Product) -> SubscriptionOfferTerms? {
        guard introOfferEligibleIds.contains(product.id) else { return nil }
        return SubscriptionOfferTerms(product: product)
    }

    /// Asks StoreKit which loaded subscriptions still offer their introductory price to this
    /// account. A product that cannot be checked is treated as ineligible, so the paywall never
    /// promises a trial StoreKit would not give.
    private func refreshIntroOfferEligibility() async {
        var eligible: Set<String> = []
        for product in products {
            guard let subscription = product.subscription, subscription.introductoryOffer != nil else { continue }
            if await subscription.isEligibleForIntroOffer { eligible.insert(product.id) }
        }
        introOfferEligibleIds = eligible
    }

    var myManualsProducts: [Product] {
        products.filter { Self.myManualsCatalogProductIds.contains($0.id) }
    }

    /// The Standard plans, monthly first (Plan NH).
    var standardProducts: [Product] {
        products.filter { Self.standardCatalogProductIds.contains($0.id) }.sorted {
            ($0.id == Self.standardMonthlyId ? 0 : 1) < ($1.id == Self.standardMonthlyId ? 0 : 1)
        }
    }

    // MARK: - Purchase

    /// Purchase any product in the catalog (a Medical Compliance, Field Assist, My Manuals or
    /// Standard subscription, or a vault pack); entitlement is re-derived from the receipt afterwards.
    func purchase(_ product: Product) async {
        guard !isPurchasing && !isRestoring else { return }
        isPurchasing = true
        purchaseError = nil
        restoreMessage = nil

        do {
            let result = try await product.purchase()

            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await checkSubscriptionStatus()
                await refreshIntroOfferEligibility()
                PrivacyLog.purchase(.activated, product: PrivacyToken(product.id))

            case .userCancelled:
                PrivacyLog.purchase(.cancelled, product: PrivacyToken(product.id))

            case .pending:
                PrivacyLog.purchase(.pending, product: PrivacyToken(product.id))
                purchaseError = String(localized: "Purchase is pending approval.")

            @unknown default:
                PrivacyLog.purchase(.resultUnknown, product: PrivacyToken(product.id))
            }
        } catch {
            purchaseError = String(localized: "Purchase failed: \(error.localizedDescription)")
            PrivacyLog.purchase(.failed, product: PrivacyToken(product.id),
                                error: SafeErrorSummary(error))
        }

        isPurchasing = false
    }

    // MARK: - Subscription Status

    /// Check current entitlements for both the Medical Compliance subscription and Field Assist.
    ///
    /// The Field Assist result is recorded as entitlement *evidence* in `VerifiedStorePurchaseRecorder`
    /// — a process-local record of a verified, unrevoked transaction. `Config.fieldAssistPurchased` is
    /// still written, but only as a display mirror. This runs at launch and on every transaction
    /// update, and resolves against the on-device receipt, so it holds offline.
    func checkSubscriptionStatus() async {
        entitlementGeneration += 1
        let generation = entitlementGeneration
        let entitlements = await entitlementLoader()
        // A slower, older read must not overwrite the result of a purchase or restore.
        guard generation == entitlementGeneration else { return }
        let field = entitlements.filter { Self.fieldAssistSubscriptionIds.contains($0.productID) }
        let personal = entitlements.filter { Self.myManualsSubscriptionIds.contains($0.productID) }
        let standard = entitlements.filter { Self.standardSubscriptionIds.contains($0.productID) }
        let medical = entitlements.first { Self.medicalProductIds.contains($0.productID) }
        let packs = Set(entitlements.map(\.productID).filter { VaultPackManifest.isPackProductId($0) })

        // Commit evidence before publishing UI changes. A missing catalog is not a missing receipt.
        // The allowance key first, so no addition sees personal evidence filed under the fallback key.
        VerifiedStorePurchaseRecorder.shared.recordPersonalSubscription(
            originalTransactionID: personal.compactMap(\.originalTransactionID).min())
        VerifiedStorePurchaseRecorder.shared.record(products: (field + personal).map { ($0.productID, $0.expiration) })
        VerifiedStorePurchaseRecorder.shared.recordPackProducts(packs)
        Config.setFieldAssistPurchased(!field.isEmpty)
        isFieldAssistPurchased = !field.isEmpty
        isMedicalComplianceActive = medical != nil
        subscriptionStatus = medical.map { subscriptionInfo(for: $0) }
        fieldAssistSubscription = field
            .max { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }
            .map { subscriptionInfo(for: $0) }
        myManualsSubscription = personal
            .max { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }
            .map { subscriptionInfo(for: $0) }
        standardSubscription = standard
            .max { ($0.expiration ?? .distantFuture) < ($1.expiration ?? .distantFuture) }
            .map { subscriptionInfo(for: $0) }
        hasCheckedEntitlements = true
        Task { await refreshRenewalInformation(generation: generation) }
    }

    private func subscriptionInfo(for entitlement: Entitlement) -> SubscriptionInfo {
        SubscriptionInfo(productId: entitlement.productID, expirationDate: entitlement.expiration,
                         isInGracePeriod: false, willAutoRenew: true)
    }

    /// Renewal metadata can require a network request; access is already available before it runs.
    private func refreshRenewalInformation(generation: Int) async {
        for info in [subscriptionStatus, fieldAssistSubscription, myManualsSubscription,
                     standardSubscription].compactMap({ $0 }) {
            guard let statuses = try? await product(for: info.productId)?.subscription?.status,
                  let status = statuses.first(where: {
                      if case .verified(let transaction) = $0.transaction { return transaction.productID == info.productId }
                      return false
                  }), case .verified(let renewal) = status.renewalInfo else { continue }
            guard generation == entitlementGeneration else { return }
            let updated = SubscriptionInfo(productId: info.productId, expirationDate: info.expirationDate,
                                           isInGracePeriod: status.state == .inGracePeriod,
                                           willAutoRenew: renewal.willAutoRenew)
            if Self.medicalProductIds.contains(info.productId) { subscriptionStatus = updated }
            else if Self.myManualsSubscriptionIds.contains(info.productId) { myManualsSubscription = updated }
            else if Self.standardSubscriptionIds.contains(info.productId) { standardSubscription = updated }
            else { fieldAssistSubscription = updated }
        }
    }

    /// Fetch store metadata for vault packs the catalog lists, so a pack row can show a price and
    /// be bought. Ids come from the signed catalog, never from a hard-coded set.
    func loadPackProducts(ids: Set<String>) async {
        let wanted = ids.filter { VaultPackManifest.isPackProductId($0) }.subtracting(products.map(\.id))
        guard !wanted.isEmpty else { return }
        do {
            let loaded = try await Product.products(for: wanted)
            products.append(contentsOf: loaded)
        } catch {
            PrivacyLog.purchase(.catalogFailed, error: SafeErrorSummary(error))
        }
    }

    /// A loaded product by id (any kind).
    func loadedProduct(id: String) -> Product? {
        products.first { $0.id == id }
    }

    /// Restore purchases (triggers App Store sign-in if needed).
    @discardableResult
    func restorePurchases() async -> Bool {
        guard !isRestoring && !isPurchasing else { return false }
        isRestoring = true
        purchaseError = nil
        restoreMessage = nil
        defer { isRestoring = false }
        do {
            try await synchronize()
            await checkSubscriptionStatus()
            restoreMessage = restoredSummary
            return true
        } catch {
            purchaseError = String(localized: "Restore failed: \(error.localizedDescription)")
            return false
        }
    }

    /// What Restore found, named by what is held now.
    private var restoredSummary: String {
        var held: [String] = []
        if isFieldAssistPurchased { held.append(String(localized: "Field Assist")) }
        if standardSubscription != nil { held.append(String(localized: "Standard")) }
        if myManualsSubscription != nil { held.append(String(localized: "My Manuals")) }
        if isMedicalComplianceActive { held.append(String(localized: "Medical Compliance")) }
        guard !held.isEmpty else {
            return String(localized: "No active Field Assist purchase was found for this App Store account.")
        }
        return String(localized: "\(ListFormatter.localizedString(byJoining: held)) purchases restored.")
    }

    // MARK: - Transaction Listener

    /// Listen for transaction updates (renewals, expirations, revocations).
    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.checkSubscriptionStatus()
                }
            }
        }
    }

    // MARK: - Verification

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error):
            throw error
        case .verified(let safe):
            return safe
        }
    }

    // MARK: - Helpers

    private func product(for id: String) -> Product? {
        products.first { $0.id == id }
    }

    /// The monthly subscription product.
    var monthlyProduct: Product? {
        products.first { $0.id == Self.medicalMonthlyId }
    }

    /// The annual subscription product.
    var annualProduct: Product? {
        products.first { $0.id == Self.medicalAnnualId }
    }

    /// The Medical Compliance plans only, annual first. `products` holds every product the app
    /// sells, so a paywall that lists it directly shows Field Assist and pack products too.
    var medicalProducts: [Product] {
        let medical = products.filter { Self.medicalProductIds.contains($0.id) }
        return medical.sorted { lhs, _ in lhs.id == Self.medicalAnnualId }
    }

    /// The Field Assist monthly subscription product.
    var fieldAssistMonthlyProduct: Product? {
        products.first { $0.id == Self.fieldAssistMonthlyId }
    }

    /// The Field Assist annual subscription product.
    var fieldAssistAnnualProduct: Product? {
        products.first { $0.id == Self.fieldAssistAnnualId }
    }

    /// Whether the user can access Medical Compliance features. Turning the mode on also needs a plan
    /// that includes Standard (`MedicalModePlanPolicy`).
    /// Requires an active verified subscription in every build configuration.
    var canAccessMedicalCompliance: Bool {
        return isMedicalComplianceActive
    }

    /// Manage subscription in the App Store (opens subscription management).
    func showManageSubscription() async {
        guard let windowScene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else { return }
        try? await AppStore.showManageSubscriptions(in: windowScene)
    }
}
