import SwiftUI

/// Manage MCP (Model Context Protocol) server connections.
/// Add servers by URL, edit them in place, discover their tools, enable/disable.
///
/// All mutations go through the LIVE `appState.mcpClient` — issue #246: this view used to edit a
/// private copy and write UserDefaults directly, so the running client kept using the old config
/// (deleted servers stayed callable, a rotated token wasn't sent until force-quit).
struct MCPServersView: View {
    @EnvironmentObject var appState: AppState
    @State private var showAddSheet = false
    @State private var editingServer: MCPServerConfig?
    @State private var discoveredCount: Int = 0
    @State private var isDiscovering = false

    var body: some View {
        // Nested ObservableObjects don't propagate through @EnvironmentObject — observe the
        // client directly so the list re-renders on add/edit/delete.
        MCPServersList(
            mcpClient: appState.mcpClient,
            showAddSheet: $showAddSheet,
            editingServer: $editingServer,
            discoveredCount: $discoveredCount,
            isDiscovering: $isDiscovering
        )
    }
}

private struct MCPServersList: View {
    @EnvironmentObject var appState: AppState
    @ObservedObject var mcpClient: MCPClient
    @Binding var showAddSheet: Bool
    @Binding var editingServer: MCPServerConfig?
    @Binding var discoveredCount: Int
    @Binding var isDiscovering: Bool
    /// The one thing that can start a sign-in. This screen owns it.
    @StateObject private var signIns: MCPSignInModel

    init(mcpClient: MCPClient, showAddSheet: Binding<Bool>, editingServer: Binding<MCPServerConfig?>,
         discoveredCount: Binding<Int>, isDiscovering: Binding<Bool>) {
        self.mcpClient = mcpClient
        _showAddSheet = showAddSheet
        _editingServer = editingServer
        _discoveredCount = discoveredCount
        _isDiscovering = isDiscovering
        _signIns = StateObject(wrappedValue: MCPSignInModel(client: mcpClient))
    }

    private var servers: [MCPServerConfig] { mcpClient.servers }

    var body: some View {
        List {
            // MARK: Servers
            Section {
                if servers.isEmpty {
                    Text("No MCP servers configured. Add one to connect external tools.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(servers) { server in
                        HStack {
                            // Tap the row to EDIT (issue #246: rotating a token used to require
                            // delete + re-add).
                            Button {
                                editingServer = server
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(server.label)
                                            .foregroundStyle(Color(.label))
                                            .lineLimit(1)
                                        Circle()
                                            .fill(server.enabled ? OGTheme.ok : OGTheme.inactive)
                                            .frame(width: 8, height: 8)
                                            .accessibilityHidden(true)
                                    }
                                    Text(server.url)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    if let problem = rowLine(for: server) {
                                        Text(problem)
                                            .font(.caption)
                                            .foregroundStyle(OGTheme.warnLabel)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Spacer()
                            Toggle("Enable \(server.label)", isOn: Binding(
                                get: { server.enabled },
                                set: { enabled in
                                    var updated = server
                                    updated.enabled = enabled
                                    mcpClient.updateServer(updated)
                                }
                            ))
                            .labelsHidden()
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(accessibilityLabel(for: server))
                        .accessibilityHint("Double-tap to edit")
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                mcpClient.removeServer(id: server.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                        // A row of its own: the one above reads as a single element with a switch.
                        if signIns.row(for: server).state != .none {
                            MCPSignInRowView(server: server, signIns: signIns)
                        }
                    }
                }
            } header: {
                Text("Tool servers")
            } footer: {
                Text("MCP servers expose tools the AI can call. Tap a server to edit it (URL, token). Popular servers: Home Assistant, Notion, GitHub, Slack, and more.")
            }

            // Google asks for this to be there whenever its Maps server is.
            if servers.contains(where: { GoogleMapsAnswer.isGoogleMaps(serverURL: $0.url) }) {
                Section {
                    Text(GoogleMapsNotice.text)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text(verbatim: GoogleMapsAnswer.name).textCase(nil)
                }
            }

            // MARK: Catalogue (Plan V) — one-tap install of vetted servers
            Section {
                NavigationLink {
                    MCPCatalogView { newServer in
                        signIns.install(newServer)
                    }
                } label: {
                    Label("Browse catalogue", systemImage: "square.grid.2x2")
                }
            } footer: {
                Text("Install a vetted server in one tap — it lands on the safe \"Redact\" data policy and is screened before any tool runs. Or use ＋ above to add one by URL.")
            }

            // MARK: Discover
            if !servers.filter(\.enabled).isEmpty {
                Section {
                    Button {
                        discover()
                    } label: {
                        HStack {
                            if isDiscovering {
                                ProgressView()
                                    .scaleEffect(0.8)
                                Text("Discovering…")
                            } else {
                                Image(systemName: "magnifyingglass")
                                Text("Discover Tools")
                                if discoveredCount > 0 {
                                    Spacer()
                                    Text("\(discoveredCount) tools found")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .disabled(isDiscovering)
                } footer: {
                    Text("Queries all enabled servers for available tools. Discovered tools are automatically available to the AI.")
                }
            }

            // MARK: Safety & Trust (Plan R)
            if !servers.isEmpty {
                Section {
                    NavigationLink {
                        MCPServerTrustView(mcpClient: appState.mcpClient)
                    } label: {
                        Label("Safety & Trust", systemImage: "shield.lefthalf.filled")
                    }
                } footer: {
                    Text("Per-server outbound data policy, tool trust badges, and recent egress decisions.")
                }
            }

            // MARK: Info
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("What is MCP?", systemImage: "info.circle")
                        .font(.footnote.weight(.medium))
                    Text("Model Context Protocol is an open standard for AI tool servers. Any MCP-compatible server can be connected — the app discovers its tools automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Example: connect your Home Assistant MCP server and the AI can control any HA device via voice.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Tool servers it can use")
        .ogFormStyle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAddSheet = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            MCPServerEditorView { newServer in
                mcpClient.addServer(newServer)
            }
        }
        .sheet(item: $editingServer) { server in
            MCPServerEditorView(prefill: server, isEditing: true) { updated in
                mcpClient.updateServer(updated)
            }
        }
        .sheet(item: $signIns.pending) { pending in
            MCPSignInConfirmationView(question: pending.question) {
                signIns.continueSignIn(pending.id)
            }
            .onDisappear { signIns.confirmationClosed(pending.id) }
        }
        .onAppear { signIns.screenAppeared() }
    }

    private func accessibilityLabel(for server: MCPServerConfig) -> String {
        let row = String(localized: "\(server.label), \(server.enabled ? String(localized: "enabled") : String(localized: "disabled")). \(server.url)")
        guard let problem = rowLine(for: server) else { return row }
        return "\(row). \(problem)"
    }

    private func rowLine(for server: MCPServerConfig) -> String? {
        let trouble = MCPSignInRow.serverLine(state: signIns.row(for: server).state,
                                              savedServerLine: server.transport.savedServerLine,
                                              problem: mcpClient.connectionProblems[server.id])
        return MCPServerRowLine.line(for: server, trouble: trouble, status: mcpClient.protocolStatus[server.id])
    }

    private func discover() {
        isDiscovering = true
        Task {
            await mcpClient.discoverAllTools()
            discoveredCount = mcpClient.discoveredTools.count
            isDiscovering = false
        }
    }
}

// MARK: - Editor

struct MCPServerEditorView: View {
    @Environment(\.dismiss) private var dismiss

    let onSave: (MCPServerConfig) -> Void

    @State private var label: String
    @State private var url: String
    @State private var authHeader: String
    @State private var authValue: String
    @State private var authKind: MCPAuthKind

    /// Edit mode (issue #246): preserves the server's identity/enabled/policy so a token rotation
    /// or URL fix is an in-place update, not a delete-and-re-add.
    private let isEditing: Bool
    private let existing: MCPServerConfig?

    /// Not picked by the wearer. A server saved with the retired type keeps it until its address is
    /// changed.
    private var transport: MCPTransportKind {
        (existing?.transport ?? .http).afterAddressChange(from: existing?.url, to: url)
    }

    /// `prefill` seeds the form (catalogue one-tap install lands here with label/url/transport/auth
    /// already set); the user can still edit anything before saving. Defaults to a blank manual add.
    /// With `isEditing: true`, saving keeps the prefilled server's id (and enabled/policy).
    init(prefill: MCPServerConfig? = nil, isEditing: Bool = false, onSave: @escaping (MCPServerConfig) -> Void) {
        self.onSave = onSave
        self.isEditing = isEditing
        self.existing = prefill
        _label      = State(initialValue: prefill?.label ?? "")
        _url        = State(initialValue: prefill?.url ?? "")
        _authKind   = State(initialValue: prefill?.authKind ?? .bearer)
        let existingHeader = prefill?.headers.first
        _authHeader = State(initialValue: existingHeader?.key ?? "Authorization")
        _authValue  = State(initialValue: existingHeader?.value ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Label (e.g. Home Assistant)", text: $label)
                    TextField("Server URL", text: $url)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                } header: {
                    Text("Server")
                } footer: {
                    if !transport.isLive {
                        Text("The MCP endpoint URL. Avenkin does not connect over \(transport.label): the server is saved, but the assistant cannot use its tools.")
                    } else {
                        Text("The MCP endpoint URL, e.g. http://192.168.1.100:8000/mcp")
                    }
                }

                Section {
                    TextField("Header name (e.g. Authorization)", text: $authHeader)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    SecretInputField(placeholder: String(localized: "Header value (e.g. Bearer xxx)"), text: $authValue)
                } header: {
                    Text("Authentication (Optional)")
                } footer: {
                    if authKind == .oauth {
                        Text("You sign in to this server on the Tool servers it can use screen. Leave this empty unless you have a token for it.")
                    } else {
                        Text("Most MCP servers require a Bearer token or API key in the Authorization header.")
                    }
                }
            }
            .navigationTitle(isEditing ? "Edit \(existing?.label ?? String(localized: "Server"))"
                                       : (label.isEmpty ? "Add MCP Server" : "Add \(label)"))
            .navigationBarTitleDisplayMode(.inline)
            .ogFormStyle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "Save" : "Add") {
                        var headers: [String: String] = [:]
                        if !authHeader.isEmpty && !authValue.isEmpty {
                            headers[authHeader] = authValue
                        }
                        let server = MCPServerConfig(
                            id: (isEditing ? existing?.id : nil) ?? UUID().uuidString,
                            label: label.trimmingCharacters(in: .whitespaces),
                            url: url.trimmingCharacters(in: .whitespaces),
                            headers: headers,
                            enabled: (isEditing ? existing?.enabled : nil) ?? true,
                            policy: (isEditing ? existing?.policy : nil) ?? .redact,   // safe default (Plan R)
                            transport: transport,
                            authKind: authKind,
                            catalogueID: isEditing ? existing?.catalogueID : nil
                        )
                        onSave(server)
                        dismiss()
                    }
                    .disabled(label.isEmpty || url.isEmpty)
                }
            }
        }
    }
}
