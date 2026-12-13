import XCTest
import StoreKit
@testable import OpenGlasses

@MainActor
final class StoreKitRecoveryTests: XCTestCase {
    private var previousEvidence: [FieldAssistEntitlementEvidence] = []
    private var previousPacks: Set<String> = []
    private var previousMirror: Any?

    override func setUp() {
        super.setUp()
        previousEvidence = VerifiedStorePurchaseRecorder.shared.allEvidence
        previousPacks = VerifiedStorePurchaseRecorder.shared.packProductIds
        previousMirror = UserDefaults.standard.object(forKey: "fieldAssistPurchased")
    }

    override func tearDown() {
        VerifiedStorePurchaseRecorder.shared.record(products: previousEvidence.compactMap {
            if case .verifiedStoreProduct(let id, let expiration) = $0 { return (id, expiration) }
            return nil
        })
        VerifiedStorePurchaseRecorder.shared.recordPackProducts(previousPacks)
        if let previousMirror { UserDefaults.standard.set(previousMirror, forKey: "fieldAssistPurchased") }
        else { UserDefaults.standard.removeObject(forKey: "fieldAssistPurchased") }
        super.tearDown()
    }

    /// A live Field Assist monthly subscription, a month out.
    private let monthly = StoreKitService.Entitlement(productID: StoreKitService.fieldAssistMonthlyId,
                                                      expiration: Date().addingTimeInterval(30 * 24 * 3600))

    /// The product ids the shared recorder holds as Field Assist evidence.
    private var recordedProducts: [String] {
        VerifiedStorePurchaseRecorder.shared.allEvidence.compactMap {
            if case .verifiedStoreProduct(let id, _) = $0 { return id }
            return nil
        }
    }

    private enum Offline: LocalizedError {
        case unavailable
        var errorDescription: String? { "Test connection unavailable" }
    }

    func testCatalogFailureCanBeRetriedAndEmptyResultIsExplained() async {
        var attempts = 0
        let store = StoreKitService(startAutomatically: false, productLoader: { _ in
            attempts += 1
            if attempts == 1 { throw Offline.unavailable }
            return []
        }, entitlementLoader: { [] })
        await store.loadProducts()
        XCTAssertTrue(store.catalogError?.contains("Test connection unavailable") == true)
        XCTAssertTrue(store.medicalCatalogError?.contains("Test connection unavailable") == true)
        XCTAssertFalse(store.isLoadingProducts)
        await store.loadProducts()
        XCTAssertEqual(attempts, 2)
        XCTAssertTrue(store.catalogError?.contains("plans are unavailable") == true)
        XCTAssertTrue(store.catalogError?.contains("Field Assist") == true)
        XCTAssertTrue(store.medicalCatalogError?.contains("Medical Compliance") == true)
        XCTAssertFalse(store.catalogError?.contains("Test connection unavailable") == true)
        XCTAssertFalse(store.isLoadingProducts)
    }

    func testConcurrentCatalogRequestsShareOneLoadAndClearErrorsWhileRetrying() async {
        var attempts = 0
        var finishLoading: CheckedContinuation<[Product], Error>?
        let store = StoreKitService(startAutomatically: false, productLoader: { ids in
            XCTAssertTrue(ids.contains(StoreKitService.fieldAssistMonthlyId))
            XCTAssertFalse(ids.contains(StoreKitService.fieldAssistAnnualId), "Annual is no longer offered")
            XCTAssertFalse(ids.contains("com.openglasses.field_assist"), "The retired one-time unlock is never offered")
            attempts += 1
            if attempts == 1 { throw Offline.unavailable }
            return try await withCheckedThrowingContinuation { finishLoading = $0 }
        }, entitlementLoader: { [] })
        await store.loadProducts()
        let retry = Task { await store.loadProducts() }
        while finishLoading == nil { await Task.yield() }
        XCTAssertTrue(store.isLoadingProducts)
        XCTAssertNil(store.catalogError)
        XCTAssertNil(store.medicalCatalogError)
        await store.loadProducts()
        XCTAssertEqual(attempts, 2)
        finishLoading?.resume(returning: [])
        await retry.value
        XCTAssertFalse(store.isLoadingProducts)
        XCTAssertNotNil(store.catalogError)
        XCTAssertNotNil(store.medicalCatalogError)
    }

    func testSubscriptionUnlocksWhileCatalogIsStillLoading() async {
        var finishLoading: CheckedContinuation<[Product], Error>?
        let subscription = monthly
        let store = StoreKitService(startAutomatically: false, productLoader: { _ in
            try await withCheckedThrowingContinuation { finishLoading = $0 }
        }, entitlementLoader: { [subscription] })
        XCTAssertFalse(store.hasCheckedEntitlements, "Unknown must not be treated as a confirmed missing purchase")
        let loading = Task { await store.loadProducts() }
        while finishLoading == nil { await Task.yield() }
        await store.checkSubscriptionStatus()
        XCTAssertTrue(store.isLoadingProducts)
        XCTAssertTrue(store.hasCheckedEntitlements)
        XCTAssertTrue(store.isFieldAssistPurchased)
        XCTAssertEqual(recordedProducts, [StoreKitService.fieldAssistMonthlyId])
        let decision = FieldAssistEntitlementEvaluator.decide(
            LiveFieldAssistEntitlementProvider(licenseCode: { nil }).evidence())
        XCTAssertTrue(decision.isGranted)
        XCTAssertEqual(decision.expiresAt, subscription.expiration)
        finishLoading?.resume(returning: [])
        await loading.value
    }

    func testRetiredAnnualSubscriptionStillRestoresAccessWithoutCatalog() async {
        let expiration = Date().addingTimeInterval(30 * 24 * 3600)
        let store = StoreKitService(startAutomatically: false,
            productLoader: { _ in throw Offline.unavailable }, synchronize: {}, entitlementLoader: {
                [.init(productID: StoreKitService.fieldAssistAnnualId, expiration: expiration)]
            })
        await store.loadProducts()
        let restored = await store.restorePurchases()
        XCTAssertTrue(restored)
        XCTAssertTrue(store.isFieldAssistPurchased)
        XCTAssertEqual(store.fieldAssistSubscription?.productId, StoreKitService.fieldAssistAnnualId)
        XCTAssertEqual(store.fieldAssistSubscription?.expirationDate, expiration)
        let decision = FieldAssistEntitlementEvaluator.decide(
            LiveFieldAssistEntitlementProvider(licenseCode: { nil }).evidence())
        XCTAssertTrue(decision.isGranted)
        XCTAssertEqual(decision.expiresAt, expiration)
    }

    func testFailedRestoreReportsErrorWithoutClearingVerifiedPurchase() async {
        let subscription = monthly
        let store = StoreKitService(startAutomatically: false,
            synchronize: { throw Offline.unavailable }, entitlementLoader: { [subscription] })
        await store.checkSubscriptionStatus()
        let restored = await store.restorePurchases()
        XCTAssertFalse(restored)
        XCTAssertTrue(store.purchaseError?.contains("Restore failed") == true)
        XCTAssertTrue(store.isFieldAssistPurchased)
        XCTAssertEqual(recordedProducts, [StoreKitService.fieldAssistMonthlyId])
        XCTAssertNil(store.restoreMessage)
        XCTAssertFalse(store.isRestoring)
    }

    func testSuccessfulRestoreRefreshesAccessAndClearsPreviousError() async {
        var failSync = true
        var entitlements: [StoreKitService.Entitlement] = []
        let subscription = monthly
        let store = StoreKitService(startAutomatically: false, synchronize: {
            if failSync { throw Offline.unavailable }
            entitlements = [subscription]
        }, entitlementLoader: { entitlements })
        _ = await store.restorePurchases()
        failSync = false
        let restored = await store.restorePurchases()
        XCTAssertTrue(restored)
        XCTAssertNil(store.purchaseError)
        XCTAssertTrue(store.isFieldAssistPurchased)
        XCTAssertEqual(store.restoreMessage, "Field Assist purchases restored.")
        XCTAssertFalse(store.isRestoring)
    }

    func testEmptyRestoreIsDistinctFromFailure() async {
        let store = StoreKitService(startAutomatically: false, synchronize: {}, entitlementLoader: { [] })
        let restored = await store.restorePurchases()
        XCTAssertTrue(restored)
        XCTAssertTrue(store.hasCheckedEntitlements)
        XCTAssertFalse(store.isFieldAssistPurchased)
        XCTAssertNil(store.purchaseError)
        XCTAssertTrue(store.restoreMessage?.contains("No active Field Assist purchase") == true)
    }

    func testAbsentEntitlementClearsPreviouslyVerifiedPurchase() async {
        var entitlements: [StoreKitService.Entitlement] = [monthly]
        let store = StoreKitService(startAutomatically: false, entitlementLoader: { entitlements })
        await store.checkSubscriptionStatus()
        XCTAssertEqual(recordedProducts, [StoreKitService.fieldAssistMonthlyId])
        entitlements = []
        await store.checkSubscriptionStatus()
        XCTAssertFalse(store.isFieldAssistPurchased)
        XCTAssertEqual(recordedProducts, [])
        XCTAssertTrue(store.hasCheckedEntitlements)
    }

    func testRepeatedRestoreDoesNotStartAnotherSync() async {
        var finishSync: CheckedContinuation<Void, Never>?
        var syncCount = 0
        let store = StoreKitService(startAutomatically: false, synchronize: {
            syncCount += 1
            await withCheckedContinuation { finishSync = $0 }
        }, entitlementLoader: { [] })
        let first = Task { await store.restorePurchases() }
        while finishSync == nil { await Task.yield() }
        XCTAssertTrue(store.isRestoring)
        let second = await store.restorePurchases()
        XCTAssertFalse(second)
        XCTAssertEqual(syncCount, 1)
        finishSync?.resume()
        let restored = await first.value
        XCTAssertTrue(restored)
        XCTAssertFalse(store.isRestoring)
    }

    func testOlderEntitlementReadCannotOverwriteNewerPurchase() async {
        var finishFirstRead: CheckedContinuation<[StoreKitService.Entitlement], Never>?
        var reads = 0
        let subscription = monthly
        let store = StoreKitService(startAutomatically: false, entitlementLoader: {
            reads += 1
            if reads == 1 {
                return await withCheckedContinuation { finishFirstRead = $0 }
            }
            return [subscription]
        })
        let first = Task { await store.checkSubscriptionStatus() }
        while finishFirstRead == nil { await Task.yield() }
        await store.checkSubscriptionStatus()
        finishFirstRead?.resume(returning: [])
        await first.value
        XCTAssertTrue(store.isFieldAssistPurchased)
        XCTAssertEqual(recordedProducts, [StoreKitService.fieldAssistMonthlyId])
    }

    /// The one-time unlock was retired before release and never sold (2026-12-03). A receipt that
    /// still carries its id is not a Field Assist purchase: nothing is recorded, nothing granted,
    /// and a restore says no purchase was found.
    func testRetiredOneTimeUnlockReceiptGrantsNothing() async {
        let store = StoreKitService(startAutomatically: false, synchronize: {}, entitlementLoader: {
            [.init(productID: "com.openglasses.field_assist", expiration: nil)]
        })
        let restored = await store.restorePurchases()
        XCTAssertTrue(restored)
        XCTAssertTrue(store.hasCheckedEntitlements)
        XCTAssertFalse(store.isFieldAssistPurchased)
        XCTAssertNil(store.fieldAssistSubscription)
        XCTAssertEqual(recordedProducts, [])
        XCTAssertTrue(store.restoreMessage?.contains("No active Field Assist purchase") == true)
        let decision = FieldAssistEntitlementEvaluator.decide(
            LiveFieldAssistEntitlementProvider(licenseCode: { nil }).evidence())
        XCTAssertEqual(decision.denial, .noEvidence)
    }
}
