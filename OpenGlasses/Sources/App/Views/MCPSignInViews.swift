import SwiftUI

/// A server's sign-in, as a row under the server's own. Nothing when there is nothing to say.
struct MCPSignInRowView: View {
    let server: MCPServerConfig
    @ObservedObject var signIns: MCPSignInModel

    var body: some View {
        let row = signIns.row(for: server)
        switch row.state {
        case .none:
            EmptyView()
        case .signedIn(let signedIn):
            NavigationLink {
                MCPSignInDetailView(server: server, signedIn: signedIn, signIns: signIns)
            } label: {
                text(row)
            }
        case .signingIn:
            HStack(spacing: 10) {
                ProgressView()
                    .accessibilityHidden(true)
                text(row)
            }
        case .notSignedIn, .signInAgain:
            VStack(alignment: .leading, spacing: 8) {
                text(row)
                if let button = row.state.button {
                    Button(button) { signIns.signIn(to: server) }
                        // Only the button is the button, not the whole row.
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text(verbatim: "\(button), \(server.label)"))
                        .accessibilityInputLabels([Text(verbatim: button)])
                }
            }
        }
    }

    private func text(_ row: MCPSignInRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let label = row.state.label {
                Text(verbatim: label)
                    .foregroundStyle(Color(.label))
            }
            if let line = row.line {
                Text(verbatim: line)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spoken(row)))
    }

    /// With the server's name, since the row above is another element.
    private func spoken(_ row: MCPSignInRow) -> String {
        let state = [server.label, row.state.label].compactMap { $0 }.joined(separator: ", ")
        return row.line.map { "\(state). \($0)" } ?? state
    }
}

/// Asks before the sign-in page of a server the wearer added opens. Closing it any way but
/// Continue is a refusal.
struct MCPSignInConfirmationView: View {
    @Environment(\.dismiss) private var dismiss

    let text: MCPSignInConfirmationText
    let onContinue: () -> Void

    init(question: MCPSignInConfirmation, onContinue: @escaping () -> Void) {
        text = MCPSignInConfirmationText(question)
        self.onContinue = onContinue
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Array(text.lines.enumerated()), id: \.offset) { _, line in
                        Text(withHostsSetApart(line))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .ogFormStyle()
            .navigationTitle("Sign in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue", action: onContinue)
                }
            }
        }
    }

    /// Hosts in a fixed-width face, where letters that look alike are easier to tell apart.
    private func withHostsSetApart(_ line: String) -> AttributedString {
        var styled = AttributedString(line)
        for host in text.hosts {
            var rest = styled.startIndex..<styled.endIndex
            while let found = styled[rest].range(of: host) {
                styled[found].font = .body.monospaced()
                rest = found.upperBound..<styled.endIndex
            }
        }
        return styled
    }
}

/// One server's sign-in: when, where, what was granted, and Sign out.
struct MCPSignInDetailView: View {
    @Environment(\.dismiss) private var dismiss

    let server: MCPServerConfig
    /// As it was when the screen opened, so the screen does not change under a sign-out.
    let signedIn: MCPSignInState.SignedIn
    let signIns: MCPSignInModel

    @State private var isSigningOut = false

    var body: some View {
        Form {
            Section {
                row(Text("Signed in"), signedIn.signedInAt.formatted(date: .abbreviated, time: .shortened))
                if let host = signedIn.signInHost {
                    row(Text("Sign-in server"), host)
                }
                if signedIn.scopes.isEmpty {
                    Text("The server did not name the access it granted.")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    row(Text("Access granted, in the server's words"), signedIn.scopes.joined(separator: ", "))
                }
            }
            Section {
                Button("Sign out", role: .destructive) {
                    isSigningOut = true
                    Task {
                        await signIns.signOut(server)
                        dismiss()
                    }
                }
                .disabled(isSigningOut)
            } footer: {
                Text("Sign out deletes the sign-in from this phone first, then asks the sign-in server to end it.")
            }
        }
        .ogFormStyle()
        .navigationTitle(Text(verbatim: server.label))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: Text, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            title
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
