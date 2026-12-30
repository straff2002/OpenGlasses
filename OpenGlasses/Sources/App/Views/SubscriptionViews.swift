import StoreKit
import SwiftUI

// Plan NH — the Standard subscription: its paywall, opened from the exhausted line, the Home line
// and the notification; and Settings › Subscription, with the current plan, today's minutes and the
// add-on and plan beside it. Laid out like the My Manuals paywall.

/// What the Standard paywall says it includes.
enum StandardPaywallCopy {
    static var headline: String { String(localized: "No daily limit") }
    static var summary: String {
        String(localized: "Standard removes the 5-minute daily limit on the assistant, on every model you use. Without a subscription, 5 minutes a day are free and come back at midnight. Field Assist includes no daily limit too. My Manuals and Medical Compliance are separate add-ons.")
    }
    /// Quick help seeing is free for everyone, so nobody subscribes to get it.
    static var alwaysFree: String {
        String(localized: "Quick help stays free for everyone: reading something aloud, describing what's in front of you, naming a color or banknote, and finding your things. Live conversations count towards the 5 minutes.")
    }
    /// The AI company's own bill, said before anyone subscribes.
    static var ownAccount: String {
        String(localized: "If you use your own account with an AI company, it may charge you as well.")
    }
    static var renewal: String {
        String(localized: "Subscriptions renew automatically at the displayed price unless cancelled in your Apple Account subscription settings. Any introductory offer applies only to eligible subscribers.")
    }
    static var noneFound: String {
        String(localized: "No active subscription was found for this App Store account.")
    }
}

/// The plan rows: each product's price and period from StoreKit, its offer line where the account
/// is eligible, then the renewal terms and the Privacy Policy and Terms of Use links.
struct StandardPlanButtons: View {
    @ObservedObject var store: StoreKitService
    var onPurchased: (() -> Void)? = nil

    var body: some View {
        if store.isLoadingProducts { ProgressView("Loading in-app plans…") }
        ForEach(store.standardProducts, id: \.id) { product in
            Button {
                Task {
                    await store.purchase(product)
                    if store.standardSubscription != nil { onPurchased?() }
                }
            } label: {
                Text(product.id == StoreKitService.standardAnnualId
                     ? "Subscribe annually · \(Self.pricePerPeriod(product))"
                     : "Subscribe monthly · \(Self.pricePerPeriod(product))")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.ogProminent)
            .disabled(store.isPurchasing || store.isRestoring)
            if let terms = store.offerTerms(for: product) {
                Text(terms.line())
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
        }
        if let error = store.standardCatalogError { Text(error).font(.caption).foregroundStyle(.secondary) }
        if !store.isLoadingProducts, store.standardProducts.count < StoreKitService.standardCatalogProductIds.count {
            Button("Retry loading in-app plans") { Task { await store.loadProducts() } }
        }
        Text(StandardPaywallCopy.renewal).font(.footnote)
        Link("Privacy Policy", destination: PublicSite.privacy)
        Link("Terms of Use", destination: PublicSite.termsOfUse)
    }

    /// "$3.99/month", from the product's own price and period.
    static func pricePerPeriod(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return product.displayPrice }
        let unit: SubscriptionOfferTerms.Unit
        switch period.unit {
        case .day: unit = .day
        case .week: unit = .week
        case .month: unit = .month
        case .year: unit = .year
        @unknown default: unit = .month
        }
        return SubscriptionOfferTerms.pricePerPeriod(product.displayPrice, .init(value: period.value, unit: unit))
    }
}

/// The paywall's content: what Standard includes, the plans, Restore.
struct StandardPaywallSection: View {
    @ObservedObject var store: StoreKitService
    var onAccess: (() -> Void)? = nil
    @State private var restoreNotice: String?

    var body: some View {
        Section {
            Label(StandardPaywallCopy.headline, systemImage: "infinity")
                .font(.headline)
            Text(StandardPaywallCopy.summary)
            Text(StandardPaywallCopy.alwaysFree)
            Text(StandardPaywallCopy.ownAccount)
            StandardPlanButtons(store: store) { onAccess?() }
            Button("Restore purchases") {
                Task {
                    await store.restorePurchases()
                    AllowanceService.shared.refresh()
                    if store.standardSubscription != nil { onAccess?() }
                    restoreNotice = store.purchaseError
                        ?? (store.hasUnlimitedPlan || store.hasAddOn
                            ? store.restoreMessage : StandardPaywallCopy.noneFound)
                }
            }
            .disabled(store.isRestoring)
            if let notice = restoreNotice ?? store.purchaseError { Text(notice).font(.caption) }
        }
    }
}

/// The subscription sheet: the paywall with a Close.
struct StandardSubscriptionSheet: View {
    @ObservedObject var store: StoreKitService = .shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                StandardPaywallSection(store: store) { dismiss() }
            }
            .ogFormStyle()
            .navigationTitle("Standard")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task { if store.standardProducts.isEmpty { await store.loadProducts() } }
        }
    }
}

/// Settings › Subscription: the current plan, today's minutes, the add-ons and Field Assist.
struct SubscriptionSettingsView: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var store = StoreKitService.shared
    @ObservedObject private var allowance = AllowanceService.shared

    var body: some View {
        Form {
            Section("Your plan") {
                LabeledContent("Plan", value: currentPlan)
                if allowance.isExempt {
                    Text(exemptNote).font(.footnote).foregroundStyle(.secondary)
                } else {
                    LabeledContent("Used today",
                                   value: String(localized: "\(allowance.usedTodaySeconds / 60) of 5 min"))
                    if let status = allowance.homeStatus {
                        Text(status.text)
                            .font(.footnote)
                            .foregroundStyle(status.isLow ? OGTheme.warnLabel : Color.secondary)
                    }
                }
                if store.standardSubscription != nil || store.hasAddOn {
                    Button("Manage subscription") { Task { await store.showManageSubscription() } }
                }
            }
            if !store.hasUnlimitedPlan {
                StandardPaywallSection(store: store)
            }
            Section {
                NavigationLink {
                    SettingsCategoryScreen(appState: appState, id: .myManuals)
                } label: {
                    SettingsLinkLabel(.myManuals)
                }
                NavigationLink {
                    MedicalCompliancePaywallView(hipaaService: appState.hipaaService,
                                                 exportService: appState.medicalExportService)
                } label: {
                    Label("Medical Compliance", systemImage: "cross.case.fill")
                }
            } header: {
                Text("Add-ons")
            } footer: {
                Text("Separate subscriptions. They need Standard, and don't remove the daily limit themselves.")
            }
            Section {
                NavigationLink {
                    SettingsCategoryScreen(appState: appState, id: .fieldAssist)
                } label: {
                    SettingsLinkLabel(.fieldAssist)
                }
            } header: {
                Text("Plans above Standard")
            } footer: {
                Text("Includes no daily limit.")
            }
        }
        .ogFormStyle()
        .navigationTitle("Subscription")
        .onAppear { allowance.refresh() }
        .task { if store.standardProducts.isEmpty { await store.loadProducts() } }
    }

    /// The plan, then the add-ons held beside it.
    private var currentPlan: String {
        var addOns: [String] = []
        if store.myManualsSubscription != nil { addOns.append(String(localized: "My Manuals")) }
        if store.isMedicalComplianceActive { addOns.append(String(localized: "Medical Compliance")) }
        if let basePlan { return ListFormatter.localizedString(byJoining: [basePlan] + addOns) }
        guard !addOns.isEmpty else { return String(localized: "Free · 5 minutes a day") }
        return String(localized: "\(ListFormatter.localizedString(byJoining: addOns)) · 5 free minutes a day")
    }

    /// The plan that lifts the daily limit, if any.
    private var basePlan: String? {
        let fieldAssist = FieldAssistEntitlement.shared.decision()
        if fieldAssist.isGranted, let tier = fieldAssist.tier, tier >= .solo {
            return String(localized: "Field Assist · \(tier.label)")
        }
        if let standard = store.standardSubscription {
            // "Standard and My Manuals", without the period in the middle.
            return store.hasAddOn ? String(localized: "Standard")
                : String(localized: "Standard · \(standard.planName)")
        }
        if let organisation = PolicyEnvelope.organizationName {
            return String(localized: "Provided by \(organisation)")
        }
        return nil
    }

    private var exemptNote: String {
        let reasons = AllowanceExemption.reasons(allowance.exemptionInputs(utterance: nil))
        if reasons.contains(.paidTier) { return String(localized: "Your plan includes no daily limit.") }
        if reasons.contains(.unmeteredBuild) {
            return String(localized: "No daily limit on this test build. The Developer panel can meter it as a store build.")
        }
        return String(localized: "No daily limit right now.")
    }
}

/// The Home card's line: "n min left today", amber below three minutes, a tap away from the sheet.
/// Hidden for an exempt user and before any turn has run today.
struct AllowanceHomeLine: View {
    @ObservedObject var allowance: AllowanceService
    let open: () -> Void

    var body: some View {
        if let status = allowance.homeStatus {
            Button(action: open) {
                Text(status.text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(status.isLow ? OGTheme.warnLabel : OGTheme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the subscription plans")
            .padding(.horizontal, 16)
            .padding(.top, 4)
        }
    }
}

extension StoreKitService {
    /// My Manuals or Medical Compliance: held beside a plan, and neither lifts the daily limit.
    var hasAddOn: Bool { myManualsSubscription != nil || isMedicalComplianceActive }

    /// Any store subscription that includes no daily limit (Plan NH decision 6). Licences
    /// and organisation profiles are read by `AllowanceExemption`.
    var hasUnlimitedPlan: Bool {
        standardSubscription != nil || isFieldAssistPurchased
    }
}
