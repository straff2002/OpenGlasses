import SwiftUI

/// Settings › Field Assist › Supplier stock (Plan NS §6): each supplier this phone reads, its branch,
/// the last read and how it went, and a Test that reads once and shows the columns it found. On a
/// company phone nothing here is editable: the suppliers, branches and the link come with the
/// company's profile, and no link is ever shown. A phone with no company may paste one supplier's
/// link (decision 6), kept device-only.
struct SupplierStockSettingsView: View {
    @ObservedObject var service: SupplierStockService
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
            if service.isCompanyPhone {
                if service.suppliers.isEmpty {
                    Section {
                        Text("Your company hasn't set up a supplier's stock list.")
                    } footer: {
                        Text("When it does, the supplier's name appears here, and you can ask what the supplier's branch has.")
                    }
                }
            } else if service.personalSupplier == nil {
                pasteSection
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
        .onAppear { service.reconcile() }
        .onDisappear { link = "" }
    }

    // MARK: - One supplier

    @ViewBuilder
    private func supplierSection(_ supplier: SupplierDefinition) -> some View {
        let copy = service.copy(for: supplier.id)
        Section {
            LabeledContent("Supplier") { Text(verbatim: supplier.name) }
            LabeledContent("Branch") {
                if let branch = supplier.defaultBranch { Text(verbatim: branch) } else { Text("Not set") }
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
                    service.removePersonal()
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
            if supplier.isCompany {
                Text("Set by your company. Every question reads the supplier's list live; without signal, the answer comes from the copy on this phone and says when it was read. Their figures are never a hold.")
            } else {
                Text("Every question reads the supplier's list live; without signal, the answer comes from the copy on this phone and says when it was read. Remove supplier erases the link and the copy.")
            }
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
            Button("Save") { save() }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || link.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("supplierStock.save")
            if let problem {
                Text(verbatim: problem).font(.footnote).foregroundStyle(OGTheme.errorLabel)
            }
        } header: {
            Text("Your supplier")
        } footer: {
            Text("Paste the link to the supplier's stock tab, shared so anyone with the link can view it. The link stays on this phone, and only the supplier's name is shown after it's saved.")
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
