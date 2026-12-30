import Combine
import Foundation

/// Signs the wearer in to their MCP servers and out of them, for the Tool servers screen (Plan OY P2).
///
/// This is the only thing in the app that can start a sign-in, and only a tap on that screen calls
/// it. The screen owns it. The client, the transport and the tool router do not know it, so nothing
/// a server or the assistant says can reach it. One tap opens the page at most once: a sign-in that
/// fails says why and waits.
@MainActor
final class MCPSignInModel: ObservableObject {
    /// A question waiting for the wearer.
    struct Pending: Identifiable, Equatable {
        let id: UUID
        let question: MCPSignInConfirmation
    }

    /// What each server's row shows, by server id.
    @Published private(set) var rows: [String: MCPSignInRow] = [:]
    /// The confirmation on screen. Nil closes it, which is a refusal unless `continueSignIn` came first.
    @Published var pending: Pending?

    private let client: MCPClient
    private let catalogue: MCPCatalog?
    private let ending: MCPSignOut
    private let now: @MainActor () -> Date
    private var coordinator: MCPSignInCoordinator!

    /// The server a sign-in is under way for.
    private var signingIn: String?
    private var signingOut: Set<String> = []
    /// By server id, each with the address it was made at. A server at another address is another
    /// server, so neither these nor the issuers below outlive a change of it.
    private var notes: [String: (url: String, note: MCPSignInRow.Note)] = [:]
    /// Where the page failed last time, by server id. A sign-in server that has forgotten the app
    /// says so on its page and not to the app, so the next try registers again.
    private var issuerOfFailedPage: [String: (url: String, issuer: String)] = [:]
    private var answer: (id: UUID, isYes: Bool, waiting: CheckedContinuation<Bool, Never>)?
    private var changes: AnyCancellable?
    /// The reading of the tool list that a sign-out started.
    private(set) var readingAfterSignOut: Task<Void, Never>?

    /// The store, the network and the renewals are those of `signOut`, so signing in and signing out
    /// cannot differ in them. `ask` and `makeSecrets` are a test's.
    init(client: MCPClient, catalogue: MCPCatalog? = .bundled(), signOut: MCPSignOut = MCPSignOut(),
         sheet: (any MCPSignInPresenting)? = nil,
         ask: (@MainActor (MCPServerConfig) async throws -> MCPAuthChallenge)? = nil,
         makeSecrets: (@MainActor () -> MCPAuthSecrets)? = nil,
         now: @escaping @MainActor () -> Date = { Date() }) {
        self.client = client
        self.catalogue = catalogue
        ending = signOut
        self.now = now
        let sheet: any MCPSignInPresenting = sheet ?? SystemMCPSignInSheet()
        var seams = MCPSignInCoordinator.Seams(
            confirm: { [weak self] question in await self?.confirm(question) ?? false },
            openSignInPage: { address, redirect in try await sheet.openSignInPage(address, redirect: redirect) },
            // `==` compares the id alone. A changed address is another server.
            isUnchanged: { server in client.server(id: server.id)?.url == server.url })
        if let ask { seams.ask = ask }
        if let makeSecrets { seams.makeSecrets = makeSecrets }
        seams.now = now
        coordinator = MCPSignInCoordinator(seams: seams, store: signOut.store, network: signOut.network,
                                           flights: signOut.flights)
    }

    // MARK: - What the rows show

    func row(for server: MCPServerConfig) -> MCPSignInRow { rows[server.id] ?? .empty }

    /// The screen is showing: work the rows out now, and again whenever the client reports a change.
    func screenAppeared() {
        guard changes == nil else { return refresh() }
        // Both publishers speak before the client's own values change, so what they say is used.
        changes = client.$servers.combineLatest(client.$signInReadings).sink { [weak self] servers, readings in
            self?.refresh(servers, readings)
        }
    }

    private func refresh() { refresh(client.servers, client.signInReadings) }

    private func refresh(_ servers: [MCPServerConfig], _ readings: [String: MCPSignInReading]) {
        let addresses = Dictionary(servers.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })
        notes = notes.filter { addresses[$0.key] == $0.value.url }
        issuerOfFailedPage = issuerOfFailedPage.filter { addresses[$0.key] == $0.value.url }
        var next: [String: MCPSignInRow] = [:]
        for server in servers {
            next[server.id] = MCPSignInRow(facts: facts(server, readings[server.id]), note: notes[server.id]?.note,
                                           serverLabel: MCPServerWords.line(server.label) ?? server.label)
        }
        if rows != next { rows = next }
    }

    private func facts(_ server: MCPServerConfig, _ reading: MCPSignInReading?) -> MCPSignInState.Facts {
        let date = now()
        return MCPSignInState.Facts(
            isUnderWay: signingIn == server.id,
            kept: ending.store.record(for: server).map { MCPSignInState.Kept($0, now: date) },
            reading: reading,
            hasSavedHeader: server.hasSavedHeader,
            canSignIn: server.canSignIn)
    }

    // MARK: - Signing in

    /// The wearer's tap on an entry's Install. Adds the server and, where the entry signs in, starts
    /// the sign-in with the same tap. A server already kept at that address is signed in to instead
    /// of being added a second time: two with one name would offer the assistant each tool twice.
    @discardableResult
    func install(_ server: MCPServerConfig) -> Task<Void, Never>? {
        guard catalogue?.signInEntry(for: server) != nil else {
            client.addServer(server)
            return nil
        }
        guard var kept = client.servers.first(where: { $0.url == server.url }) else {
            client.addServer(server)
            return signIn(to: server)
        }
        kept.enabled = true
        kept.authKind = server.authKind
        kept.catalogueID = server.catalogueID
        client.updateServer(kept)
        return signIn(to: kept)
    }

    /// The wearer's tap. The task ends when the sign-in has, and the server's tools have been read.
    @discardableResult
    func signIn(to server: MCPServerConfig) -> Task<Void, Never>? {
        guard signingIn == nil else {
            if signingIn != server.id { note(MCPAuthError.alreadySigningIn, for: server) }
            return nil
        }
        guard !signingOut.contains(server.id) else { return nil }

        // What the server asked for, when that is why the wearer signs in again. The access granted
        // before goes with it, or the new sign-in would lose it. What the server needs now is
        // first, so a limit on how many are asked for never drops it.
        var scope: String?
        let current = facts(server, client.signInReadings[server.id])
        if case .signInAgain(.moreAccess(let names)) = MCPSignInState(current), !names.isEmpty {
            let granted = current.kept?.signedIn.scopes ?? []
            // Too long together, the names alone.
            scope = MCPAuthScope.joined(names + granted) ?? MCPAuthScope.joined(names)
        }
        if let failed = issuerOfFailedPage.removeValue(forKey: server.id), failed.url == server.url {
            ending.store.forgetRegistration(issuer: failed.issuer)
        }
        let earlier = notes.removeValue(forKey: server.id)?.note
        signingIn = server.id
        refresh()

        // An entry's own hosts take the place of the confirmation; anything else asks first.
        let entry = catalogue?.signInEntry(for: server)
        let origin = entry.map { MCPSignInOrigin.catalogue(signInHosts: Set($0.signInHosts)) } ?? .addedByWearer
        let supplied = entry?.clientID.map { MCPSuppliedClientID(clientID: $0) }

        // Not held by the task: a screen that has gone cannot ask, and its question is then a refusal.
        return Task { [weak self, coordinator = coordinator!, client] in
            do {
                try await coordinator.signIn(to: server, origin: origin, supplied: supplied, scope: scope)
            } catch {
                self?.ended(server, with: error, earlier: earlier)
                return
            }
            self?.ended(server, with: nil, earlier: nil)
            await client.readToolsAgain(of: server)
        }
    }

    private func ended(_ server: MCPServerConfig, with error: Error?, earlier: MCPSignInRow.Note?) {
        signingIn = nil
        client.refreshSignInReading(of: server)
        guard let error else { return refresh() }
        if error as? MCPAuthError == .signInPageClosed {
            issuerOfFailedPage[server.id] = coordinator.lastIssuer.map { (server.url, $0) }
        }
        if let earlier, case .signedOut = earlier, error as? MCPAuthError == .notConfirmed {
            // The wearer changed nothing, so what was last said still holds.
            notes[server.id] = (server.url, earlier)
            refresh()
        } else {
            note(error, for: server)
        }
    }

    private func note(_ error: Error, for server: MCPServerConfig) {
        if let sentence = MCPSignInTexts.line(for: error) {
            // As it is set up now, which is what the row is worked out from.
            let current = client.server(id: server.id) ?? server
            let state = MCPSignInState(facts(current, client.signInReadings[server.id]))
            notes[server.id] = (current.url, .failed(sentence, state: state))
        }
        refresh()
    }

    // MARK: - The confirmation

    private func confirm(_ question: MCPSignInConfirmation) async -> Bool {
        let id = UUID()
        return await withCheckedContinuation { waiting in
            answer = (id, false, waiting)
            pending = Pending(id: id, question: question)
        }
    }

    /// The wearer agreed. The sign-in goes on once the question has left the screen, because the
    /// system's sheet cannot come up while another is going away.
    func continueSignIn(_ id: UUID) {
        guard answer?.id == id else { return }
        answer?.isYes = true
        pending = nil
    }

    /// The question has left the screen, however that happened. Answers it once: a refusal, unless
    /// the wearer agreed.
    func confirmationClosed(_ id: UUID) {
        guard let answer, answer.id == id else { return }
        self.answer = nil
        if pending?.id == id { pending = nil }
        answer.waiting.resume(returning: answer.isYes)
    }

    // MARK: - Signing out

    /// Deletes the sign-in, then tells the sign-in server. Returns once the row says how it went.
    func signOut(_ server: MCPServerConfig) async {
        guard signingIn != server.id, signingOut.insert(server.id).inserted else { return }
        let outcome = await ending.signOut(server)
        signingOut.remove(server.id)
        notes[server.id] = (server.url, .signedOut(outcome))
        client.refreshSignInReading(of: server)
        refresh()
        guard outcome != .notDeleted else { return }
        // What was listed for a signed-in caller goes at once. What the server lists for anyone
        // else is read again, and a refusal leaves nothing.
        client.dropTools(ofServer: server.id)
        readingAfterSignOut = Task { [client] in await client.readToolsAgain(of: server) }
    }
}
