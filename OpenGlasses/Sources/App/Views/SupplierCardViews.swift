import SwiftUI

/// Plan NS P5 — adding a supplier's stock list from the supplier's in-store code (§8, decision 12).
///
/// The code is a page on the licence host; the app reads the signed card behind it and shows what it
/// is before anything is kept. A card that passes the app's check is shown as checked, with the
/// supplier's branches to choose from (all to start with, nearest first where the phone knows); one
/// that doesn't is refused outright. A plain Google Sheet link is no card: it stays the paste flow
/// of a phone with no company, under the unverified warning (`SupplierCardViews.plainLinkWarning`).
@MainActor
struct SupplierCardReviewSheet: View {
    @ObservedObject var intake: SupplierCardIntake
    /// Opened from Settings: the sheet starts with the scanner up, and offers a pasted address too.
    /// From the app's link: the review only.
    var startsScanning = false
    /// Whether this phone may keep a plain sheet link (a phone with no company), for what a scanned
    /// sheet link is told.
    var plainLinksAllowed = false
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false
    @State private var pasted = ""
    @State private var entryProblem: String?

    var body: some View {
        NavigationStack {
            Form {
                switch intake.stage {
                case .idle:
                    entrySection
                case .fetching:
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Reading the supplier's card…")
                        }
                    }
                case .review(let review):
                    SupplierCardReviewSections(review: review, intake: intake)
                case .refused(let message):
                    Section {
                        OGStatusLabel(message, kind: .error)
                            .accessibilityIdentifier("supplierCard.refused")
                    }
                case .added(let name):
                    Section {
                        OGStatusLabel(String(localized: "\(name)'s stock list is on this phone.",
                                             comment: "Supplier card review: the supplier was added. The argument is its name."),
                                      kind: .ok)
                        Text("Ask what the supplier's branch has, by part number or what the part is.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .ogFormStyle()
            .navigationTitle("Supplier's code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isDone ? "Done" : "Cancel") {
                        intake.dismiss()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $scanning) {
                VaultLinkScannerSheet(title: "Scan a supplier's code") { code in
                    scanning = false
                    take(code)
                }
            }
            .onAppear { if startsScanning, intake.stage == .idle { scanning = true } }
        }
    }

    private var isDone: Bool {
        if case .added = intake.stage { return true }
        return false
    }

    @ViewBuilder
    private var entrySection: some View {
        Section {
            Button {
                scanning = true
            } label: {
                Label("Scan a supplier's code", systemImage: "qrcode.viewfinder")
            }
            .accessibilityIdentifier("supplierCard.scan")
            TextField("Or paste the code's address", text: $pasted)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("supplierCard.address")
            Button("Review") { take(pasted) }
                .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let entryProblem {
                OGStatusLabel(entryProblem, kind: .error)
            }
        } footer: {
            Text("A supplier's in-store code adds its stock list to this phone after you review it. The card is fetched from Avenkin's licence service by the code alone: nothing about you or this phone is sent, and the service keeps only a count of how often each card is fetched each day.")
        }
    }

    /// A scanned or pasted code: a supplier's card goes to its review; anything else is named.
    private func take(_ code: String) {
        entryProblem = nil
        if intake.open(code) {
            pasted = ""
            return
        }
        if SupplierSheetReference(link: code) != nil {
            entryProblem = plainLinksAllowed
                ? String(localized: "That's a Google Sheet link, not a supplier's card. Paste it under Your supplier, with the name you want it called.",
                         comment: "Supplier card review: a plain sheet link was scanned on a phone with no company.")
                : String(localized: "That's a Google Sheet link, not a supplier's card. This phone reads its company's suppliers and suppliers' cards only.",
                         comment: "Supplier card review: a plain sheet link was scanned on a company phone.")
        } else {
            entryProblem = String(localized: "That isn't a supplier's code.",
                                  comment: "Supplier card review: the scanned or pasted text is not a supplier card's address.")
        }
    }
}

/// The review itself: what the card is, its branches to choose from, and the one button that keeps it.
@MainActor
struct SupplierCardReviewSections: View {
    let review: SupplierCardIntake.Review
    @ObservedObject var intake: SupplierCardIntake

    var body: some View {
        Section {
            Text("Add \(review.card.name)'s stock list?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let supplies = review.card.supplies {
                LabeledContent("Supplies") { Text(verbatim: supplies) }
            }
            OGStatusLabel(String(localized: "Supplier card checked: it was issued through Avenkin and hasn't been altered.",
                                 comment: "Supplier card review: the card's signature verified."),
                          kind: .ok, systemImage: "checkmark.seal.fill")
                .accessibilityIdentifier("supplierCard.verified")
            if review.alreadyAdded {
                Text("This supplier is already on this phone. Adding it again keeps the branches you choose here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }

        if !review.card.branches.isEmpty {
            let regions = SupplierCardBranchOrder.regions(review.branches)
            if regions.count > 1 {
                Section {
                    ForEach(regions) { region in
                        Toggle(isOn: regionBinding(region.names)) {
                            Text(verbatim: Self.regionTitle(region.region, country: region.country))
                        }
                    }
                } header: {
                    Text("Your region")
                } footer: {
                    Text("Choose the regions you work in, or leave them all on.")
                }
            }
            Section {
                ForEach(review.branches, id: \.name) { branch in
                    Toggle(isOn: branchBinding(branch.name)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: branch.name)
                            Text(verbatim: SupplierStockSettingsView.branchLine(branch, includingName: false))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("supplierCard.branch")
                }
            } header: {
                Text(String(localized: "Branches (of a supplier)", defaultValue: "Branches", comment: "A supplier's shops. The English is only the word Branches."))
            } footer: {
                Text("Answers name only the branches you keep on. Where this phone knows where you are, the nearest are listed first.")
            }
        }

        Section {
            Button {
                intake.add()
            } label: {
                Text(review.alreadyAdded ? "Update stock list" : "Add stock list")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(!review.card.branches.isEmpty && intake.chosen.isEmpty)
            .accessibilityIdentifier("supplierCard.add")
        } footer: {
            Text("The list's links stay on this phone and are never shown. Every question reads the supplier's list live, and the card is checked again about once a day; if the supplier withdraws it, this phone removes the list and says so once. Fetching the card sends nothing about you or this phone.")
        }
    }

    /// "Province: Lakeland".
    static func regionTitle(_ region: String, country: String?) -> String {
        "\(SupplierStockSettingsView.regionLabel(SupplierContract.RegionLabel.forCountry(country))): \(region)"
    }

    private func branchBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { intake.chosen.contains(name) },
                set: { on in if on { intake.chosen.insert(name) } else { intake.chosen.remove(name) } })
    }

    private func regionBinding(_ names: [String]) -> Binding<Bool> {
        Binding(get: { names.allSatisfy(intake.chosen.contains) },
                set: { on in
                    if on { intake.chosen.formUnion(names) } else { intake.chosen.subtract(names) }
                })
    }
}

enum SupplierCardViews {
    /// The warning a plain sheet link carries: no card vouches for it, so it is named only by what
    /// the person types (a CSV export carries no title to name it by).
    static let plainLinkWarning = [
        String(localized: "This is a sheet link, not a supplier's checked card.",
               comment: "Supplier stock settings: the unverified warning on a pasted sheet link."),
        String(localized: "The app can't tell whose sheet it is, so it goes by the name you give it.",
               comment: "Supplier stock settings: the unverified warning on a pasted sheet link."),
        String(localized: "Only add it if you know and trust where the link came from.",
               comment: "Supplier stock settings: the unverified warning on a pasted sheet link."),
    ]
}

/// The review raised by the app's link, over whatever screen is up.
@MainActor
struct SupplierCardIntakeHost: View {
    @ObservedObject var intake: SupplierCardIntake

    var body: some View {
        Color.clear
            .sheet(isPresented: Binding(get: { intake.stage != .idle },
                                        set: { if !$0 { intake.dismiss() } })) {
                SupplierCardReviewSheet(intake: intake)
            }
    }
}

/// "Scan a supplier's code": one tap to the scanner, wherever a technician looks for stock —
/// Settings › Field Assist › Supplier stock (first, while it is empty) and the Stock screen. Hidden
/// where the company turns adding suppliers off.
@MainActor
struct SupplierCodeSection: View {
    @ObservedObject var service: SupplierStockService
    /// Nothing is set up yet: say what the code is for.
    var emptyState = false
    @StateObject private var intake = SupplierCardIntake()
    @State private var adding = false

    var body: some View {
        if service.cardsAllowedHere {
            Section {
                Button {
                    adding = true
                } label: {
                    Label("Scan a supplier's code", systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("supplierStock.scan")
            } header: {
                if emptyState { Text("Supplier's stock list") }
            } footer: {
                if emptyState {
                    Text("Scan the code at your supplier's counter to see what its branches have, from here or by asking. Fetching the card sends nothing about you or this phone; Avenkin's licence service keeps only a count of how often each card is fetched each day.")
                } else {
                    Text("A supplier's in-store code adds its stock list to this phone, after you review it. Fetching the card sends nothing about you or this phone; Avenkin's licence service keeps only a count of how often each card is fetched each day.")
                }
            }
            .sheet(isPresented: $adding, onDismiss: { intake.dismiss() }) {
                SupplierCardReviewSheet(intake: intake, startsScanning: true, plainLinksAllowed: !service.isCompanyPhone)
            }
        }
    }
}
