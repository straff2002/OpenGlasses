import SwiftUI

/// Plan CT 3a — "Set up with my company", from the welcome page.
///
/// Two ways in, side by side: scan the code on the office screen (or one the organisation sent),
/// or type a key. The field takes the short activation key (grouped in fours as it is typed) or a
/// full licence code; the scanner reads an office's code, an enrolment link, or either key. A key is checked locally and
/// looked up once before this sheet closes; what it resolves to is handed back and acted on only
/// after the sheet has gone, so the organisation's review sheet is never asked to present over it.
struct OrgKeyEntrySheet: View {
    enum Outcome: Equatable {
        /// A licence code, typed or resolved from an activation key.
        case licence(String)
        /// An enrolment link, profile address or office code read by the scanner.
        case scanned(String)
    }

    let service: OrgEnrolmentService
    /// "Set Up with Your Company" on the welcome page; Settings names it for a phone that may
    /// already be with a company.
    var title: LocalizedStringKey = "Set Up with Your Company"
    let finish: (Outcome) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var problem: String?
    @State private var isLookingUp = false
    @State private var scanning = false
    @State private var scannedCode: String?
    @State private var isSigningIn = false
    @State private var companies: [CompanyJoinReply.Choice] = []

    var body: some View {
        NavigationStack {
            List {
                if service.offersWorkAccount {
                    Section {
                        Button {
                            signIn { await service.joinWithWorkAccount() }
                        } label: {
                            if isSigningIn {
                                ProgressView("Signing in…")
                            } else {
                                Label("Sign in with your work account", systemImage: "person.badge.key")
                            }
                        }
                        .disabled(isBusy)
                        ForEach(Array(companies.enumerated()), id: \.offset) { _, choice in
                            Button {
                                signIn { await service.joinCompany(choice.company) }
                            } label: {
                                Text(verbatim: choice.name)
                            }
                            .disabled(isBusy)
                        }
                    } footer: {
                        if companies.isEmpty {
                            Text("For a company that uses Microsoft 365. Your name and work email address go to Avenkin's licence service, so your company can see who holds each phone.")
                        } else {
                            Text("Choose the company this phone is for.")
                        }
                    }
                }

                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan the code on the office screen", systemImage: "qrcode.viewfinder")
                    }
                    .disabled(isBusy)
                } footer: {
                    Text("Avenkin Office shows a code when it adds this phone. A code your organisation sent you scans the same way.")
                }

                Section {
                    TextField("K7Q3-X9PD-M2VA-8RTN", text: $text, axis: .vertical)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .font(.system(.title3, design: .monospaced))
                        .onChange(of: text) { previous, value in
                            let formatted = ActivationKey.formatEntry(value, previous: previous)
                            if formatted != value { text = formatted }
                        }
                        .accessibilityLabel("Licence key")
                } header: {
                    Text("Or type a key")
                } footer: {
                    Text("The activation key your company gave you, or the full licence code. Looking up an activation key needs the internet once.")
                }

                if let problem {
                    Section {
                        Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle") }
                    }
                }

                Section {
                    Button {
                        submit(text)
                    } label: {
                        if isLookingUp {
                            ProgressView("Looking up the key…")
                        } else {
                            Text("Continue")
                        }
                    }
                    .disabled(isBusy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .ogFormStyle()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $scanning, onDismiss: {
                if let code = scannedCode {
                    scannedCode = nil
                    handleScan(code)
                }
            }) {
                OrgCodeScannerView { code in scannedCode = code }
            }
        }
        .interactiveDismissDisabled(isBusy)
    }

    private var isBusy: Bool { isLookingUp || isSigningIn }

    /// One step of joining with a work account: it ends in a licence code, as a looked-up key does.
    private func signIn(_ step: @escaping @MainActor () async -> OrgEnrolmentService.WorkAccountEntry) {
        isSigningIn = true
        problem = nil
        Task { @MainActor in
            let entry = await step()
            isSigningIn = false
            switch entry {
            case .licence(let code):
                finish(.licence(code))
                dismiss()
            case .choose(let choices): companies = choices
            case .cancelled: break
            case .refused(let message):
                companies = []
                problem = message
            }
        }
    }

    private func submit(_ entered: String) {
        isLookingUp = true
        problem = nil
        Task { @MainActor in
            let entry = await service.resolveEntry(entered)
            isLookingUp = false
            switch entry {
            case .licence(let code):
                finish(.licence(code))
                dismiss()
            case .refused(let message):
                problem = message
            }
        }
    }

    /// An office's code, an enrolment link or a profile address goes to the link's path; anything
    /// else is a key or a code — the QR on an activation card is the bare key — put in the field and
    /// looked up as if typed (`OrgEnrolmentService.classifyScan`).
    private func handleScan(_ code: String) {
        switch OrgEnrolmentService.classifyScan(code) {
        case .link(let link):
            finish(.scanned(link))
            dismiss()
        case .key(let key):
            text = ActivationKey.formatEntry(key)
            submit(key)
        }
    }
}

/// Where a first-run phone's organisation setup stands, under "Setting up for …" (Plan CT 3a).
/// Its own `@ObservedObject`, so the page follows the enrolment service's stage.
struct OrgSetupStatus: View {
    @ObservedObject var service: OrgEnrolmentService

    var body: some View {
        switch service.stage {
        case .fetching:
            HStack(spacing: 10) {
                ProgressView()
                Text("Fetching your organisation's settings…")
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .failed(let message):
            OGNotice(text: message, systemImage: "wifi.exclamationmark")
        case .offer, .reviewing, .modelKey:
            Text("Review what your organisation sets, then apply it.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        case .applied:
            Text("Finishing…")
                .foregroundStyle(.secondary)
        case .idle:
            OGNotice(text: "Connect to the internet once to finish setting up this phone, then try again.",
                     systemImage: "wifi")
        }
    }
}
