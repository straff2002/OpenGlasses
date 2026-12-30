import SwiftUI
import StoreKit

/// Paywall for Medical Compliance subscription.
/// Shows subscription benefits, pricing, and purchase options.
/// If already subscribed, passes through to HIPAASettingsView.
struct MedicalCompliancePaywallView: View {
    @ObservedObject var storeKit = StoreKitService.shared
    @ObservedObject var hipaaService: HIPAAComplianceService
    @ObservedObject var exportService: MedicalExportService
    @State private var selectedProduct: Product?
    @State private var showRestoreAlert = false
    @State private var showingStandard = false
    /// Standard, or a plan that includes it. Read here so a purchase, which changes `storeKit`, redraws.
    private var hasBasePlan: Bool { AllowanceService.shared.hasBasePlan }
    @ScaledMetric(relativeTo: .largeTitle) private var heroGlyph: CGFloat = 56
    @Environment(\.appAccent) private var accent

    var body: some View {
        if storeKit.canAccessMedicalCompliance {
            HIPAASettingsView(hipaaService: hipaaService, exportService: exportService, hasBasePlan: hasBasePlan)
        } else {
            paywallContent
        }
    }

    private var paywallContent: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Hero
                VStack(spacing: 12) {
                    Image(systemName: "cross.case.fill")
                        .font(.system(size: heroGlyph))
                        .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                        .padding(.top, 20)

                    Text("Medical Compliance")
                        .font(.title.bold())

                    Text("Privacy controls for clinical recordings")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }

                // Features
                OGCard {
                    featureRow(icon: "lock.doc.fill", title: "File Protection",
                               detail: "Recordings, transcripts, audit log and exports unreadable while the phone is locked")
                    OGDivider()
                    featureRow(icon: "faceid", title: "Biometric App Lock",
                               detail: "Face ID / Touch ID required every time the app opens")
                    OGDivider()
                    featureRow(icon: "list.clipboard.fill", title: "Audit Logging",
                               detail: "Supported clinical data events recorded with timestamps; exportable")
                    OGDivider()
                    featureRow(icon: "arrow.up.doc.fill", title: "Medical Export",
                               detail: "Prepare FHIR R4, HL7 and PDF files for your receiving system")
                    OGDivider()
                    featureRow(icon: "calendar.badge.clock", title: "Data Retention",
                               detail: "Automatically delete clinical files after your chosen retention period")
                    OGDivider()
                    featureRow(icon: "icloud.slash.fill", title: "Prevent Data Leakage",
                               detail: "Cloud tools disabled, iCloud backup excluded")
                    OGDivider()
                    featureRow(icon: "globe", title: "Policy Presets",
                               detail: "Configure safeguards for your organisation’s privacy requirements")
                }
                .padding(.horizontal, 24)

                Text("These controls support your organisation’s policies. A subscription does not certify legal compliance or clinical accuracy. Verify exports with your receiving system.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 24)

                // Subscription Options
                VStack(spacing: 12) {
                    if storeKit.isLoadingProducts {
                        ProgressView("Loading plans...")
                            .padding()
                    }
                    ForEach(storeKit.medicalProducts, id: \.id) { product in
                        subscriptionCard(product: product)
                    }
                    if !storeKit.isLoadingProducts, let error = storeKit.medicalCatalogError {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Retry Loading Plans") { Task { await storeKit.loadProducts() } }
                    }
                }
                .padding(.horizontal, 20)

                // Purchase Button
                if !hasBasePlan {
                    Text(MedicalModePlanPolicy.purchaseNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 24)
                    Button("See Standard") { showingStandard = true }
                        .buttonStyle(.ogProminent)
                        .padding(.horizontal, 24)
                        .sheet(isPresented: $showingStandard) { StandardSubscriptionSheet() }
                } else if let product = selectedProduct ?? storeKit.annualProduct ?? storeKit.monthlyProduct {
                    Button {
                        Task { await storeKit.purchase(product) }
                    } label: {
                        HStack {
                            if storeKit.isPurchasing {
                                ProgressView()
                                    .tint(OGTheme.onAccentLabel(accent))
                            }
                            Text("Subscribe")
                        }
                    }
                    .buttonStyle(.ogProminent)
                    .disabled(storeKit.isPurchasing || storeKit.isRestoring)
                    .padding(.horizontal, 24)
                }

                if let error = storeKit.purchaseError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(OGTheme.errorLabel)
                        .padding(.horizontal)
                }

                // Restore / Legal
                VStack(spacing: 8) {
                    Button("Restore Purchases") {
                        Task {
                            let restored = await storeKit.restorePurchases()
                            if restored && !storeKit.isMedicalComplianceActive {
                                showRestoreAlert = true
                            }
                        }
                    }
                    .font(.subheadline)
                    .disabled(storeKit.isRestoring || storeKit.isPurchasing)

                    Text("Subscription renews automatically. Cancel anytime in iPhone Settings → [your name] → Subscriptions.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                    Link("Privacy Policy", destination: PublicSite.privacy)
                    Link("Terms of Use", destination: PublicSite.termsOfUse)
                }
                .padding(.bottom, 24)
            }
        }
        .background(OGTheme.canvas.ignoresSafeArea())
        .navigationTitle("Medical Compliance")
        .navigationBarTitleDisplayMode(.inline)
        .task { await storeKit.loadProducts() }
        .alert("No Subscription Found", isPresented: $showRestoreAlert) {
            Button("OK") {}
        } message: {
            Text("No active Medical Compliance subscription was found for this Apple ID.")
        }
    }

    // MARK: - Subviews

    private func featureRow(icon: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        OGRow(title, icon: icon, subtitle: detail, showsChevron: false) { EmptyView() }
    }

    private func subscriptionCard(product: Product) -> some View {
        let isSelected = (selectedProduct?.id ?? storeKit.annualProduct?.id) == product.id
        let isAnnual = product.id == StoreKitService.medicalAnnualId

        return Button {
            selectedProduct = product
        } label: {
            OGCard {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(isAnnual ? "Annual" : "Monthly")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            if isAnnual {
                                OGBadge(text: "Best Value", prominent: true)
                            }
                        }
                        Text(product.displayPrice + (isAnnual ? String(localized: "/year") : String(localized: "/month")))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let terms = storeKit.offerTerms(for: product) {
                            Text(terms.line())
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        if isAnnual, let monthly = storeKit.monthlyProduct {
                            let monthlyAnnualized = monthly.price * 12
                            let savings = monthlyAnnualized - product.price
                            if savings > 0 {
                                Text("Save \(savings.formatted(product.priceFormatStyle))/year")
                                    .font(.caption)
                                    .foregroundStyle(OGTheme.tintedAccentLabel(accent))
                            }
                        }
                    }
                    Spacer()
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isSelected ? OGTheme.tintedAccentLabel(accent) : .secondary)
                        .font(.title2)
                        .accessibilityHidden(true)
                }
                .padding()
            }
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(isSelected ? accent : OGTheme.hairline, lineWidth: isSelected ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
