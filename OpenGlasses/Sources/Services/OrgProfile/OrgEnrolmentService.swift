import Foundation

/// Plan CT PR 2 — `openglasses://enrol?url=https://…`: an organisation profile arriving by link.
///
/// The first ingress path to ship. Its shape follows the vault link (Plan FS §3), and for
/// the same reasons:
///
/// 1. **Policy.** The route carries one parameter, an `https` address with no credentials or
///    fragment. The host is the only part of it the app ever shows.
/// 2. **Offer.** Nothing is fetched until the person has seen the host and agreed.
/// 3. **Fetch** under a small byte cap — a profile is a few kilobytes of signed text.
/// 4. **Review.** The document is verified (signature, key, both clocks) and the person is shown
///    who it is from, what it locks, what it sets and what this version of the app could not use.
///    A document that fails verification stops here with the reason and no apply button.
/// 5. **Confirm**, and `OrgProfileManager` applies it: licence, settings, ceiling.
///
/// Not `DeepLinkTrust`-gated — a scanned code cannot carry the app-group token — with the same
/// compensating control as the other scanned routes: the link itself never acts.
///
/// **A link that arrives before onboarding has finished is held**, and offered once it has.
/// Applying settings mid-onboarding is the flag-desync hazard Plan CD P1 recorded; holding the link
/// means the first-run path is untouched until PR 3 builds a proper branch for it.
@MainActor
final class OrgEnrolmentService: ObservableObject {

    enum Stage: Equatable {
        case idle
        case offer(host: String)
        case fetching(host: String)
        case reviewing(OrgProfileReview)
        /// Applied, and the profile names an AI model that needs its key or sign-in (Plan CT 3a).
        case modelKey(OrgAIModel, organization: String)
        case applied(String)
        case failed(String)

        var isBusy: Bool {
            if case .fetching = self { return true }
            return false
        }
    }

    enum LinkRefusal: Error, Equatable {
        case notAnEnrolmentLink
        case missingURL
        case insecureSource

        var message: String {
            switch self {
            case .notAnEnrolmentLink, .missingURL: return String(localized: "That isn't an organisation enrolment link.")
            case .insecureSource: return String(localized: "Organisation profiles are only fetched over a secure (https) connection.")
            }
        }
    }

    @Published private(set) var stage: Stage = .idle

    /// How the profile being offered arrived — recorded with it once applied.
    private(set) var source: ProfileSource = .link

    private let manager: OrgProfileManager
    private let fetch: (URL) async throws -> Data
    private let isPastOnboarding: () -> Bool
    private var pendingURL: URL?
    private var heldURL: URL?
    private var activeFetch: Task<Data, Error>?
    /// The licence key that started this enrolment, when one did (Plan CT 3a).
    private var enteredLicence: String?
    private let licenceKey: String
    private let profileKeys: [String: String]
    private let now: () -> Date
    private let activationResolver: ActivationKeyResolver
    /// The company secret a version 2 activation file carried, with the licence code it came with.
    /// Kept (`OrgCredentialSync.keep`) only when the enrolment that code starts is applied.
    private var resolvedSecret: (licenceCode: String, secret: Data)?
    private let credentials: OrgCredentialSync
    /// Plan QB: joining by signing in with a work account.
    private let companySignIn: CompanySignInService
    private let join: @MainActor (_ token: String, _ company: String?) async -> DeviceSeatService.JoinOutcome
    private let checkSeat: @MainActor (_ enrolment: DeviceSeatEnrolment?, _ replaceMine: Bool) async -> Void
    /// The sign-in under way, and the licence it was joined with once there is one. Kept on the phone
    /// (`CompanySignInService.keep`) only when that licence's enrolment is applied.
    private var pendingSignIn: (licenceCode: String?, signIn: CompanySignInService.SignIn)?
    /// Tells the app the active model changed, so what it shows follows.
    private let modelDidChange: @MainActor () -> Void

    /// The organisation a licence key named, while its profile is being fetched — the sheet says
    /// "Setting up this phone for …" rather than naming a host.
    @Published private(set) var settingUpFor: String?

    init(manager: OrgProfileManager,
         fetch: @escaping (URL) async throws -> Data = OrgEnrolmentService.boundedFetch,
         isPastOnboarding: @escaping () -> Bool = { Config.isPastOnboarding },
         licenceKey: String = LicenseService.productionPublicKeyBase64,
         profileKeys: [String: String] = ProfileVerification.productionKeys,
         now: @escaping () -> Date = Date.init,
         activationResolver: ActivationKeyResolver = ActivationKeyResolver(),
         credentials: OrgCredentialSync = .shared,
         companySignIn: CompanySignInService = .shared,
         join: @escaping @MainActor (String, String?) async -> DeviceSeatService.JoinOutcome = {
             await DeviceSeatService.shared.join(token: $0, company: $1)
         },
         checkSeat: @escaping @MainActor (DeviceSeatEnrolment?, Bool) async -> Void = {
             await DeviceSeatService.shared.checkIn($0, force: true, replaceMine: $1)
         },
         modelDidChange: @escaping @MainActor () -> Void = {}) {
        self.credentials = credentials
        self.companySignIn = companySignIn
        self.join = join
        self.checkSeat = checkSeat
        self.manager = manager
        self.licenceKey = licenceKey
        self.profileKeys = profileKeys
        self.now = now
        self.activationResolver = activationResolver
        self.modelDidChange = modelDidChange
        self.fetch = fetch
        self.isPastOnboarding = isPastOnboarding
    }

    // MARK: - Parsing

    /// Parse `openglasses://enrol?url=…` (or `avenkin://enrol?url=…`). HTTPS only; no
    /// credentials, no fragment.
    static func parse(_ url: URL) -> Result<URL, LinkRefusal> {
        guard DeepLinkScheme.isApp(url), url.host == "enrol" else { return .failure(.notAnEnrolmentLink) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let raw = items.first(where: { $0.name == "url" })?.value,
              let target = URL(string: raw) else {
            return .failure(.missingURL)
        }
        guard target.scheme?.lowercased() == "https", target.host != nil,
              target.user == nil, target.password == nil, target.fragment == nil else {
            return .failure(.insecureSource)
        }
        return .success(target)
    }

    static func displayHost(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? "unknown"
        guard let port = url.port, port != 443 else { return host }
        return "\(host):\(port)"
    }

    // MARK: - A link arrives

    func open(_ url: URL) {
        reset()
        source = .link
        switch Self.parse(url) {
        case .failure(let refusal):
            stage = .failed(refusal.message)
        case .success(let target):
            guard isPastOnboarding() else {
                heldURL = target
                stage = .idle
                return
            }
            offer(target)
        }
    }

    /// A code read by the in-app scanner (Plan CT PR 3). It carries either the enrolment link or
    /// the profile's own `https` address, and either way it goes through the link's policy. Unlike a
    /// link arriving from outside, a scan is never held for onboarding: the person asked for it —
    /// the welcome page is one of the two places the scanner opens from — and applying a profile
    /// writes no API key and no onboarding flag, which is what made mid-onboarding writes hazardous
    /// (Plan CD P1).
    func openScanned(_ text: String) {
        reset()
        source = .scan
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else {
            stage = .failed(LinkRefusal.notAnEnrolmentLink.message)
            return
        }
        let link: URL
        if url.scheme?.lowercased() == "https" {
            var components = URLComponents()
            components.scheme = DeepLinkScheme.generated
            components.host = "enrol"
            components.queryItems = [URLQueryItem(name: "url", value: trimmed)]
            guard let wrapped = components.url else {
                stage = .failed(LinkRefusal.notAnEnrolmentLink.message)
                return
            }
            link = wrapped
        } else {
            link = url
        }
        switch Self.parse(link) {
        case .failure(let refusal): stage = .failed(refusal.message)
        case .success(let target): offer(target)
        }
    }

    /// What a code read by the in-app scanner is, wherever the scanner opened from: the welcome
    /// page's "Set up with my company" and Settings › Field Assist both decide it here.
    enum ScannedCode: Equatable {
        /// An office's code (passed on exactly as scanned: the office transport checks the text), an
        /// enrolment link or a profile address. `AppState.openScannedOrganisationCode` takes it.
        case link(String)
        /// Anything else is an activation key — the QR on a company's activation card is the bare
        /// key — or a full licence code: looked up with `resolveEntry` as if typed, then opened
        /// with `openLicence`.
        case key(String)
    }

    static func classifyScan(_ code: String) -> ScannedCode {
        if OfficeCommissioning.isCommissioningCode(code) { return .link(code) }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("openglasses:") || lowered.hasPrefix("avenkin:") || lowered.hasPrefix("https:") {
            return .link(trimmed)
        }
        return .key(trimmed)
    }

    /// What entering a licence key should do (Plan CT 3a).
    enum LicenceRoute: Equatable {
        /// No `profile` claim, or not a readable licence: activate it the way a licence always has
        /// (and let `LicenseService` explain a bad one).
        case plain
        /// The licence names its organisation's profile, which is now being fetched for review.
        case enrolling(licensee: String)
        /// The licence names a profile address the link policy refuses.
        case refused(String)
        /// An Avenkin Office company's licence: it names the company's identifiers and no profile
        /// address, because the company's profile and licence reach its phones from the Office.
        /// Typing it would leave the phone licensed but not set up for the company, so it is not
        /// activated; the message says to add the phone from the Office instead.
        case office(String)
    }

    /// What a technician is told when they type an Office company's key.
    static func officeKeyMessage(licensee: String) -> String {
        String(localized: "This key is for \(licensee), which uses Avenkin Office. Ask the office to add this phone, then scan the code Avenkin Office shows.")
    }

    /// A licence key entered by hand. When its signed `profile` claim names an address, the phone
    /// enrols from it: there is no host offer, because the vendor signed that address — the
    /// licensee's name is what is shown — and the rest is the link's path (the bounded fetch,
    /// verification, the review, one confirmation). Never held for onboarding: the person typed it.
    func openLicence(_ code: String) -> LicenceRoute {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let payload = try? LicenseService.decode(code: trimmed, publicKeyBase64: licenceKey) else {
            return .plain
        }
        guard let address = payload.profile else {
            if payload.organizationID != nil, payload.profileID != nil {
                return .office(Self.officeKeyMessage(licensee: payload.licensee))
            }
            return .plain
        }
        reset()
        source = .licence
        var components = URLComponents()
        components.scheme = DeepLinkScheme.generated
        components.host = "enrol"
        components.queryItems = [URLQueryItem(name: "url", value: address)]
        guard let link = components.url, case .success(let target) = Self.parse(link) else {
            let message = LinkRefusal.insecureSource.message
            stage = .failed(message)
            return .refused(message)
        }
        enteredLicence = trimmed
        settingUpFor = payload.licensee
        Task { await fetchAndReview(target, host: Self.displayHost(target)) }
        return .enrolling(licensee: payload.licensee)
    }

    /// Inline desktop delivery never dereferences a profile URL or activation directory. It
    /// verifies both vendor signatures and their stable-ID association before offering the same
    /// human profile review as existing enrolment. No settings or licence are applied here.
    func openOfficePackage(profileDocument: String, licenceCode: String) {
        reset()
        source = .office
        do {
            let pair = try OfficeInlineEntitlement.verify(
                profileDocument: profileDocument, licenceCode: licenceCode,
                profileKeys: profileKeys, licenceKey: licenceKey, now: now())
            settingUpFor = pair.licence.licensee
            switch manager.review(document: profileDocument, source: .office,
                                  enteredLicence: licenceCode, allowingMove: true) {
            case .success(let review): stage = .reviewing(review)
            case .failure(let refusal): stage = .failed(refusal.errorDescription ?? "")
            }
        } catch {
            stage = .failed(String(localized: "This office setup package failed verification. Ask your organisation for a new package."))
        }
    }

    /// A file imported from the desktop is only a carrier. Parsing it never applies settings or
    /// creates a peer; the signed pair still goes through verification and the owner's review.
    func openOfficePackageFile(_ data: Data) {
        do {
            let contents = try OfficeSetupPackage.decode(data)
            openOfficePackage(profileDocument: contents.profileDocument, licenceCode: contents.licenceCode)
        } catch {
            reset()
            source = .office
            stage = .failed(String(localized: "This Avenkin Office setup file is invalid. Ask your organisation for a new file."))
        }
    }

    /// A setup file the system handed over (AirDrop, Files, Mail): read it once, bounded, let go
    /// of the system's copy, then treat it exactly as an imported file.
    func openOfficePackageFile(at url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let bytes: Data? = {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            return try? handle.read(upToCount: OfficeSetupPackage.maximumBytes + 1) ?? Data()
        }()
        OpenedFileCopy.discard(url)
        guard let bytes else {
            reset()
            source = .office
            stage = .failed(String(localized: "Couldn't read the Avenkin Office setup file. Ask your organisation to send it again."))
            return
        }
        openOfficePackageFile(bytes)
    }

    /// What typed text comes to before the licence path sees it (Plan CT 3a).
    enum KeyEntry: Equatable {
        /// A licence code — typed as one, or the one an activation key resolved to. It goes on to
        /// `openLicence` and activation exactly as if it had been typed.
        case licence(String)
        /// An activation key that is mistyped, unknown, or could not be looked up.
        case refused(String)
    }

    /// A short activation key is checked locally — a typo never reaches the network — then looked
    /// up once on the static host and opened. Anything that is not an attempt at a key is passed
    /// through untouched.
    func resolveEntry(_ text: String) async -> KeyEntry {
        switch ActivationKey.read(text) {
        case .notAKey:
            return .licence(text)
        case .invalid(let problem):
            return .refused(problem.errorDescription ?? "")
        case .key(let key):
            do {
                let contents = try await activationResolver.resolveContents(key)
                resolvedSecret = contents.companySecret.map {
                    (contents.licenceCode.trimmingCharacters(in: .whitespacesAndNewlines), $0)
                }
                return .licence(contents.licenceCode)
            } catch {
                return .refused((error as? LocalizedError)?.errorDescription ?? "")
            }
        }
    }

    // MARK: - A work account (Plan QB)

    /// Whether this build can offer "Sign in with your work account".
    var offersWorkAccount: Bool { companySignIn.isAvailable }

    enum WorkAccountEntry: Equatable {
        /// The company's licence code: it goes on exactly as one an activation key resolved to.
        case licence(String)
        case choose([CompanyJoinReply.Choice])
        case cancelled
        case refused(String)
    }

    func joinWithWorkAccount() async -> WorkAccountEntry {
        pendingSignIn = nil
        switch await companySignIn.signIn() {
        case .cancelled: return .cancelled
        case .failed(let message): return .refused(message)
        case .signedIn(let signIn):
            pendingSignIn = (nil, signIn)
            return await joinCompany(nil)
        }
    }

    /// The person chose one of the companies their directory belongs to.
    func joinCompany(_ company: String?) async -> WorkAccountEntry {
        guard let signIn = pendingSignIn?.signIn else { return .refused(CompanySignInService.unfinished) }
        switch await join(signIn.credentials.accessToken, company) {
        case .joined(let grant):
            let code = grant.licenceCode.trimmingCharacters(in: .whitespacesAndNewlines)
            pendingSignIn = (code, signIn)
            resolvedSecret = grant.companySecret.flatMap { Data(base64Encoded: $0) }.map { (code, $0) }
            return .licence(code)
        case .choose(let choices): return .choose(choices)
        case .refused(let refusal): return .refused(Self.joinSentence(refusal))
        case .unreachable: return .refused(CompanySignInService.unfinished)
        }
    }

    static func joinSentence(_ refusal: CompanyJoinRefusal) -> String {
        switch refusal {
        case .signInRefused: return DeviceSeatHold.accountRefused
        case .licenceLapsed: return FieldAssistPaywallCopy.renewLicense
        case .notConnected, .officeCompany, .notSeatChecked:
            return String(localized: "Your company isn't set up for signing in with a work account. Use the activation key or code it gave you.")
        case .badNonce, .badRequest: return CompanySignInService.unfinished
        }
    }

    /// Sign in again on a phone already with the company, then check its seat. What went wrong, or nil.
    func signInAgain() async -> String? {
        switch await companySignIn.signIn() {
        case .cancelled: return nil
        case .failed(let message): return message
        case .signedIn(let signIn):
            guard let enrolment = manager.seatEnrolment else { return nil }
            companySignIn.keep(signIn)
            await checkSeat(enrolment, false)
            return nil
        }
    }

    /// The person asked for their seat on another phone to come to this one.
    func moveSeatHere() async { await checkSeat(manager.seatEnrolment, true) }

    /// Onboarding has just finished: offer the link that arrived during it.
    func releaseHeldLink() {
        guard let held = heldURL, isPastOnboarding() else { return }
        heldURL = nil
        source = .link
        offer(held)
    }

    var hasHeldLink: Bool { heldURL != nil }

    private func offer(_ target: URL) {
        pendingURL = target
        stage = .offer(host: Self.displayHost(target))
    }

    // MARK: - Fetch and review

    func approveFetch() async {
        guard case .offer(let host) = stage, let target = pendingURL else { return }
        pendingURL = nil
        await fetchAndReview(target, host: host)
    }

    private func fetchAndReview(_ target: URL, host: String) async {
        stage = .fetching(host: host)
        let request = Task { [fetch] in try await fetch(target) }
        activeFetch = request
        let data: Data
        do {
            data = try await request.value
        } catch {
            guard case .fetching = stage else { return }
            activeFetch = nil
            if let licensee = settingUpFor {
                stage = .failed(String(localized: "Setting this phone up for \(licensee) needs the internet once. Connect, then enter the licence key again."))
            } else {
                stage = .failed(String(localized: "Couldn't fetch the profile from \(host). Check the connection and open the link again."))
            }
            return
        }
        activeFetch = nil
        guard case .fetching = stage else { return }
        guard let document = String(data: data, encoding: .utf8) else {
            stage = .failed(ProfileVerification.Failure.malformed.errorDescription ?? "")
            return
        }
        switch manager.review(document: document, source: source, sourceURL: target,
                              enteredLicence: enteredLicence, allowingMove: true) {
        case .success(let review): stage = .reviewing(review)
        case .failure(let refusal): stage = .failed(refusal.errorDescription ?? "")
        }
    }

    func confirm() {
        guard case .reviewing(let review) = stage else { return }
        switch manager.apply(review) {
        case .success:
            // The activation key's company secret, now that its enrolment is in force; then the
            // profile's sealed credentials, which the apply could not open without it.
            if let resolved = resolvedSecret, resolved.licenceCode == enteredLicence {
                credentials.keep(resolved.secret)
                if let profile = manager.profile { credentials.apply(profile) }
                // Plan ND decision 9: the key the company sealed for its model opens now too.
                manager.reconcileOrganizationModel()
            }
            resolvedSecret = nil
            // After the apply: leaving another company forgets its sign-in, and this one's seat is
            // claimed in a task that runs after this.
            if let pending = pendingSignIn, pending.licenceCode == enteredLicence { companySignIn.keep(pending.signIn) }
            pendingSignIn = nil
            if manager.needsModelSetup, let model = manager.organizationModel {
                stage = .modelKey(model, organization: review.organizationName)
            } else {
                stage = .applied(review.organizationName)
                modelDidChange()
            }
            // Step 3 of the enrolment sequence: the pack, if the profile names one, then the
            // company's vaults and manuals (Plan LR). It does not hold up the sheet — the profile's
            // bounds are already in force, and the company secret was kept above.
            Task { [manager] in await manager.completeEnrolment() }
        case .failure(let refusal): stage = .failed(refusal.errorDescription ?? "")
        }
    }

    /// The key page's Save: the key is checked, saved as the organisation's model, and made the
    /// active model. Returns what is wrong with it, or nil once it is saved. A sign-in provider
    /// passes no key, once its sign-in has connected.
    func submitModelKey(_ key: String) -> String? {
        guard case .modelKey(let model, let organization) = stage else { return nil }
        if model.access == .key, let problem = model.keyProblem(key) { return problem }
        guard manager.completeModelSetup(apiKey: key) else {
            return String(localized: "Couldn't save the key. Try again.")
        }
        modelDidChange()
        stage = .applied(organization)
        return nil
    }

    /// "My administrator will add this": the phone stays in the administrator-needs-to-finish state.
    func deferModelKey() {
        guard case .modelKey(_, let organization) = stage else { return }
        stage = .applied(organization)
    }

    func dismiss() {
        reset()
        resolvedSecret = nil
        pendingSignIn = nil
        stage = .idle
    }

    /// An approval the person cannot see is not an approval — the rule the other link routes follow.
    func handleBackground() {
        if case .fetching = stage { activeFetch?.cancel() }
        if stage != .idle { dismiss() }
    }

    private func reset() {
        activeFetch?.cancel()
        activeFetch = nil
        pendingURL = nil
        enteredLicence = nil
        settingUpFor = nil
    }

    // MARK: - Production seam

    /// Bounded GET through the client every attacker-selected URL goes through: one resolved
    /// address per hop, TLS verified against the original hostname, and the profile's byte cap
    /// enforced as bytes arrive.
    nonisolated static func boundedFetch(_ url: URL) async throws -> Data {
        let (data, response) = try await BoundedHTTPClient().fetchData(url, profile: .orgProfile)
        guard (200...299).contains(response.statusCode) else { throw URLError(.badServerResponse) }
        return data
    }

    /// Plan ND — the same client, one hop, asking whether the copy at `url` is still `generation`
    /// (`If-None-Match`). A `304` is the cheap answer; a `200` is a document to verify; anything else,
    /// a redirect included, is `.unavailable`, and the daily full fetch follows redirects as before.
    nonisolated static func boundedConditionalFetch(_ url: URL, generation: Int) async -> ProfileConditionalFetch {
        var body = Data()
        let request = BoundedHTTPClient.OutboundRequest(
            url: url, headers: ["If-None-Match": ProfileRefreshPolicy.entityTag(for: generation)])
        guard let response = try? await BoundedHTTPClient().send(request, profile: .orgProfile, bodySink: { body.append($0) }) else {
            return .unavailable
        }
        switch response.statusCode {
        case 304: return .notModified
        case 200...299: return .document(body)
        default: return .unavailable
        }
    }
}
