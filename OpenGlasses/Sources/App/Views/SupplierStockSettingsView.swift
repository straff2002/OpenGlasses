import SwiftUI

/// Settings › Field Assist › Supplier stock (Plan NS §6): each supplier this phone reads, its branch,
/// the last read and how it went, and a Test that reads once and shows the columns it found. On a
/// company phone nothing here is editable: the suppliers, branches and the link come with the
/// company's profile, and no link is ever shown. A phone with no company may paste one supplier's
/// link (decision 6), kept device-only, under the unverified warning. Either may add a supplier from
/// its in-store code (Plan NS P5), unless a company turns that off; those are marked "Added on this
/// phone" and can be removed here.
struct SupplierStockSettingsView: View {
    @ObservedObject var service: SupplierStockService
    @StateObject private var cardIntake = SupplierCardIntake()
    @State private var addingFromCode = false
    /// Withdrawals said here, once.
    @State private var notices: [String] = []
    @State private var testing: Set<String> = []
    @State private var tested: [String: TestResult] = [:]
    @State private var name = ""
    @State private var link = ""
    @State private var branch = ""
    @State private var problem: String?

    struct TestResult: Equatable {
        let lines: Int
        let columns: SupplierStockSnapshot.Columns?
        let failure: SupplierStockReadFailure?
    }

    var body: some View {
        Form {
            if !notices.isEmpty {
                Section {
                    ForEach(notices, id: \.self) { notice in
                        OGStatusLabel(notice, kind: .warn)
                    }
                }
                .accessibilityIdentifier("supplierStock.withdrawn")
            }
            if service.isCompanyPhone {
                if service.suppliers.isEmpty, service.cardSuppliers.isEmpty {
                    Section {
                        Text("Your company hasn't set up a supplier's stock list.")
                    } footer: {
                        Text("When it does, the supplier's name appears here, and you can ask what the supplier's branch has.")
                    }
                }
            } else if service.personalSupplier == nil {
                pasteSection
            }
            if service.cardsAllowedHere {
                Section {
                    Button {
                        addingFromCode = true
                    } label: {
                        Label("Scan a supplier's code", systemImage: "qrcode.viewfinder")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .accessibilityIdentifier("supplierStock.scan")
                } footer: {
                    Text("A supplier's in-store code adds its stock list to this phone, after you review it. Fetching the card sends nothing about you or this phone; Avenkin's licence service keeps only a count of how often each card is fetched each day.")
                }
            }
            ForEach(service.suppliers) { supplier in
                supplierSection(supplier)
            }
            if !service.dropped.isEmpty {
                Section {
                    Text(verbatim: service.dropped.joined(separator: "\n")).font(.footnote)
                } header: {
                    Text("Not used on this phone")
                }
            }
        }
        .ogFormStyle()
        .navigationTitle("Supplier stock")
        .onAppear {
            service.reconcile()
            notices += service.takeWithdrawalNotices()
        }
        .onDisappear { link = "" }
        .sheet(isPresented: $addingFromCode, onDismiss: { cardIntake.dismiss() }) {
            SupplierCardReviewSheet(intake: cardIntake, startsScanning: true, plainLinksAllowed: !service.isCompanyPhone)
        }
    }

    // MARK: - One supplier

    @ViewBuilder
    private func supplierSection(_ supplier: SupplierDefinition) -> some View {
        let copy = service.copy(for: supplier.id)
        Section {
            LabeledContent("Supplier") { Text(verbatim: supplier.name) }
            if supplier.cardId != nil {
                OGStatusLabel(String(localized: "Added on this phone", comment: "Supplier stock settings: a supplier added from its in-store code."),
                              kind: .ok, systemImage: "qrcode")
                    .accessibilityIdentifier("supplierStock.addedOnPhone")
            }
            if let supplies = supplier.supplies {
                LabeledContent("Supplies") { Text(verbatim: supplies) }
            }
            LabeledContent("Branch") {
                if let branch = supplier.defaultBranch { Text(verbatim: branch) } else { Text("Not set") }
            }
            if !supplier.branches.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your company's branches of this supplier")
                    Text(verbatim: supplier.branches.map(Self.branchLine).joined(separator: "\n"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            LabeledContent("Read by") {
                supplier.access == .link ? Text("The sheet's link") : Text("The supplier's Google account")
            }
            if let copy {
                LabeledContent("Copy on this phone") {
                    Text("\(copy.lines.count) lines, read \(copy.readAt.formatted(date: .abbreviated, time: .shortened))")
                }
            } else {
                LabeledContent("Copy on this phone") { Text("None yet") }
            }
            if let outcome = service.outcomes[supplier.id], let failure = outcome.failure {
                Text("Last read \(outcome.at.formatted(date: .omitted, time: .shortened)): \(failure.reason)")
                    .font(.footnote)
                    .foregroundStyle(OGTheme.errorLabel)
                    .accessibilityIdentifier("supplierStock.lastFailure")
            }
            Button {
                Task { await test(supplier) }
            } label: {
                Text(testing.contains(supplier.id) ? "Reading…" : "Test")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(testing.contains(supplier.id))
            .accessibilityIdentifier("supplierStock.test")
            if let result = tested[supplier.id] { testResult(result) }
            if !supplier.isCompany {
                Button(role: .destructive) {
                    if let cardId = supplier.cardId {
                        service.removeCard(cardId)
                    } else {
                        service.removePersonal()
                    }
                    tested[supplier.id] = nil
                } label: {
                    Text("Remove supplier").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(OGTheme.errorLabel)
                .accessibilityIdentifier("supplierStock.remove")
            }
        } header: {
            Text(verbatim: supplier.name)
        } footer: {
            if supplier.cardId != nil {
                Text("Added from the supplier's code. Every question reads the supplier's list live; without signal, the answer comes from the copy on this phone and says when it was read. Their figures are never a hold. The card is checked again about once a day, and if the supplier withdraws it this phone removes the list and says so once. Remove supplier erases its links and the copy.")
            } else if supplier.isCompany {
                Text("Set by your company. Every question reads the supplier's list live; without signal, the answer comes from the copy on this phone and says when it was read. Their figures are never a hold. When this phone knows where you are, branches with the part are named nearest first, by straight-line distance; your location stays on this phone, and only the branches' addresses are looked up with Apple Maps.")
            } else {
                Text("Every question reads the supplier's list live; without signal, the answer comes from the copy on this phone and says when it was read. Remove supplier erases the link and the copy.")
            }
        }
    }

    /// "Eastgate · Harbourton · Province: Lakeland": the region under the label its country takes.
    static func branchLine(_ branch: SupplierContract.Branch, includingName: Bool = true) -> String {
        let label = regionLabel(SupplierContract.RegionLabel.forCountry(branch.country))
        return ((includingName ? [branch.name] : []) + [branch.city].compactMap { $0 } + ["\(label): \(branch.region)"])
            .joined(separator: " · ")
    }

    /// The region's label in the phone's language.
    static func regionLabel(_ label: SupplierContract.RegionLabel) -> String {
        switch label {
        case .province: return String(localized: "Province", comment: "Supplier stock settings: what a branch's region is called in Canada.")
        case .state: return String(localized: "State", comment: "Supplier stock settings: what a branch's region is called in the US and Australia.")
        case .region: return String(localized: "Region", comment: "Supplier stock settings: what a branch's region is called in New Zealand.")
        case .stateOrRegion: return String(localized: "State or region", comment: "Supplier stock settings: a branch's region where the country is not known.")
        }
    }

    @ViewBuilder
    private func testResult(_ result: TestResult) -> some View {
        if let failure = result.failure {
            Text("Couldn't read the list: \(failure.reason).")
                .font(.footnote)
                .foregroundStyle(OGTheme.errorLabel)
                .accessibilityIdentifier("supplierStock.testResult")
        } else if let columns = result.columns {
            let found = [columns.part, columns.description, columns.branch, Optional(columns.quantity)]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            Text("Read \(result.lines) lines. Columns found: \(found)")
                .font(.footnote)
                .accessibilityIdentifier("supplierStock.testResult")
        }
    }

    private func test(_ supplier: SupplierDefinition) async {
        testing.insert(supplier.id)
        defer { testing.remove(supplier.id) }
        switch await service.test(supplier) {
        case .success(let snapshot):
            tested[supplier.id] = TestResult(lines: snapshot.lines.count, columns: snapshot.columns, failure: nil)
        case .failure(let failure):
            tested[supplier.id] = TestResult(lines: 0, columns: nil, failure: failure)
        }
    }

    // MARK: - A phone with no company

    private var pasteSection: some View {
        Section {
            TextField("Supplier's name", text: $name)
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier("supplierStock.name")
            TextField("Link to the sheet", text: $link)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("supplierStock.link")
            TextField("Your branch (optional)", text: $branch)
                .textInputAutocapitalization(.words)
                .accessibilityIdentifier("supplierStock.branch")
            if !link.trimmingCharacters(in: .whitespaces).isEmpty {
                VaultLinkWarningBlock(lines: SupplierCardViews.plainLinkWarning)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                    .accessibilityIdentifier("supplierStock.unverified")
            }
            Button("Save") { save() }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || link.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("supplierStock.save")
            if let problem {
                Text(verbatim: problem).font(.footnote).foregroundStyle(OGTheme.errorLabel)
            }
        } header: {
            Text("Your supplier")
        } footer: {
            Text("Paste the link to the supplier's stock tab, shared so anyone with the link can view it. A plain link isn't checked, so the supplier goes by the name you type. The link stays on this phone, and only that name is shown after it's saved.")
        }
    }

    private func save() {
        let trimmedBranch = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let supplier = PersonalSupplier(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                        link: link.trimmingCharacters(in: .whitespacesAndNewlines),
                                        branch: trimmedBranch.isEmpty ? nil : trimmedBranch)
        do {
            try service.savePersonal(supplier)
            name = ""; link = ""; branch = ""; problem = nil
        } catch PersonalSupplierError.invalid(let reason) {
            problem = reason
        } catch {
            problem = String(localized: "The link couldn't be saved on this phone.",
                             comment: "Supplier stock settings: the Keychain refused the pasted link.")
        }
    }
}
