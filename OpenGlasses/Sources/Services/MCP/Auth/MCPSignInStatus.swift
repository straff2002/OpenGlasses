import Foundation

/// What a server's row says about signing in to it (Plan OY P2). Worked out from facts alone: no
/// Keychain and no network in here.
enum MCPSignInState: Equatable, Sendable {
    /// There is no sign-in, and the server has not asked for one.
    case none
    case signingIn
    case signedIn(SignedIn)
    /// The server asks for a sign-in and there is none on this phone.
    case notSignedIn(hasSavedHeader: Bool)
    /// Only a new sign-in helps.
    case signInAgain(Reason)

    struct SignedIn: Equatable, Sendable {
        let signedInAt: Date
        /// The access granted, in the server's own words, already fit to show.
        let scopes: [String]
        /// The host of the sign-in server, in plain ASCII.
        let signInHost: String?
        /// The last try to renew it did not work. The sign-in is kept.
        var renewalFailed = false
    }

    enum Reason: Equatable, Sendable {
        case ranOut
        case endedByServer
        case refused
        /// The server's own names for what it asks for, already fit to show.
        case moreAccess([String])
    }

    /// What the row is worked out from.
    struct Facts: Equatable, Sendable {
        var isUnderWay = false
        var kept: Kept?
        var reading: MCPSignInReading?
        var hasSavedHeader = false
        /// Whether a sign-in could ever work at the server's address.
        var canSignIn = true

        /// No sign-in to show, and none that could be made: the server has no sign-in row.
        var hasNothingToOffer: Bool { !canSignIn && kept == nil }
    }

    /// What a row needs to know of a stored sign-in. No token is in it.
    struct Kept: Equatable, Sendable {
        var signedIn: SignedIn
        var hasExpired: Bool
        var canBeRenewed: Bool

        init(signedIn: SignedIn, hasExpired: Bool, canBeRenewed: Bool) {
            self.signedIn = signedIn
            self.hasExpired = hasExpired
            self.canBeRenewed = canBeRenewed
        }

        init(_ record: MCPTokenRecord, now: Date) {
            let tokens = [record.accessToken, record.refreshToken].compactMap { $0 }.filter { !$0.isEmpty }
            signedIn = SignedIn(signedInAt: record.signedInAt,
                                scopes: MCPAuthScope.fitToShow(record.scope, without: tokens),
                                signInHost: URL(string: record.issuer).flatMap(MCPAuthAddress.asciiHost(of:)))
            hasExpired = record.hasExpired(now: now)
            canBeRenewed = record.refreshToken != nil
        }
    }

    init(_ facts: Facts) {
        if facts.hasNothingToOffer {
            self = .none
        } else if facts.isUnderWay {
            self = .signingIn
        } else if let kept = facts.kept {
            self = Self.withSignIn(kept, reading: facts.reading)
        } else {
            self = Self.withoutSignIn(facts)
        }
    }

    private static func withSignIn(_ kept: Kept, reading: MCPSignInReading?) -> MCPSignInState {
        switch reading {
        case .moreAccess(let names)?: return .signInAgain(.moreAccess(names))
        case .refused?: return .signInAgain(.refused)
        case .ended?: return .signInAgain(kept.hasExpired ? .ranOut : .endedByServer)
        // A server that asked for a sign-in did so before this one was made.
        case .needed?, .notRenewed?, nil:
            if kept.hasExpired, !kept.canBeRenewed { return .signInAgain(.ranOut) }
            var signedIn = kept.signedIn
            signedIn.renewalFailed = reading == .notRenewed
            return .signedIn(signedIn)
        }
    }

    private static func withoutSignIn(_ facts: Facts) -> MCPSignInState {
        switch facts.reading {
        case .ended?: return .signInAgain(.endedByServer)
        case .moreAccess(let names)?: return .signInAgain(.moreAccess(names))
        case .needed?, .refused?, .notRenewed?: return .notSignedIn(hasSavedHeader: facts.hasSavedHeader)
        case nil: return .none
        }
    }
}

extension MCPSignInState {
    /// What the state is called. Nil when the row says nothing.
    var label: String? {
        switch self {
        case .none:
            return nil
        case .signingIn:
            return String(localized: "Signing in…", comment: "State of a tool server's sign-in: it is under way.")
        case .signedIn:
            return String(localized: "Signed in", comment: "State of a tool server's sign-in, and the label of the date it was made.")
        case .notSignedIn:
            return String(localized: "Not signed in", comment: "State of a tool server's sign-in: the server asks for one and there is none.")
        case .signInAgain:
            return Self.signInAgain
        }
    }

    /// What the row's button says. Nil when it has none.
    var button: String? {
        switch self {
        case .none, .signingIn, .signedIn: return nil
        case .notSignedIn: return String(localized: "Sign in", comment: "Button that starts signing in to a tool server, and the title of the screen that asks first.")
        case .signInAgain: return Self.signInAgain
        }
    }

    private static var signInAgain: String {
        String(localized: "Sign in again", comment: "State of a tool server's sign-in that is over, and the button that starts a new one.")
    }

    /// The one line under the label. Nil when the label says it all.
    var line: String? {
        switch self {
        case .none, .signingIn:
            return nil
        case .signedIn(let signedIn):
            return signedIn.renewalFailed ? MCPSignInTexts.renewalFailed : nil
        case .notSignedIn(let hasSavedHeader):
            return hasSavedHeader
                ? String(localized: "This server did not accept the saved header value. Check it in the editor, or sign in.",
                         comment: "Shown under a tool server that refused the token or key saved with it. The editor is the screen where the server's address and header are edited.")
                : String(localized: "This server asks you to sign in.",
                         comment: "Shown under a tool server that needs a sign-in, beside a Sign in button.")
        case .signInAgain(let reason):
            return reason.line
        }
    }
}

extension MCPSignInState.Reason {
    var line: String {
        switch self {
        case .ranOut:
            return String(localized: "The sign-in ran out.", comment: "Why the wearer has to sign in to a tool server again: its time was up.")
        case .endedByServer:
            return MCPSignInTexts.endedByServer
        case .refused:
            return MCPSignInTexts.refused
        case .moreAccess(let names):
            guard !names.isEmpty else { return MCPSignInTexts.moreAccess }
            let list = names.joined(separator: ", ")
            return String(localized: "The server asks for more access. It names: \(list).",
                          comment: "Why the wearer has to sign in to a tool server again. %@ is a list of technical names in the server's own words, such as read, write.")
        }
    }
}

extension MCPServerConfig {
    /// The wearer saved a header for this server, with a token or key in it.
    var hasSavedHeader: Bool { headers.contains { !$0.key.isEmpty && !$0.value.isEmpty } }

    /// A sign-in needs a secure address, and its first step refuses any other.
    var canSignIn: Bool { (try? MCPAuthAddress.secure(url)) != nil }
}

/// What a server's row shows about signing in: a state, and one line.
struct MCPSignInRow: Equatable, Sendable {
    /// The last thing the wearer did about this server's sign-in, kept until they do another.
    enum Note: Equatable, Sendable {
        /// A sign-in stopped. `state` is how things stood then.
        case failed(String, state: MCPSignInState)
        case signedOut(MCPSignOut.Outcome)
    }

    let state: MCPSignInState
    let line: String?

    static let empty = MCPSignInRow(state: .none, line: nil)

    init(state: MCPSignInState, line: String?) {
        self.state = state
        self.line = line
    }

    /// The most recent event wins: a note is newer than the state it was made in. A failure is
    /// dropped once the state has moved on from there.
    init(facts: MCPSignInState.Facts, note: Note?, serverLabel: String) {
        let state = MCPSignInState(facts)
        guard !facts.hasNothingToOffer else {
            self.init(state: state, line: nil)
            return
        }
        switch note {
        case .failed(let sentence, let before)? where before == state:
            // A failure is said even where the state alone says nothing.
            self.init(state: state == .none ? .notSignedIn(hasSavedHeader: facts.hasSavedHeader) : state, line: sentence)
        case .signedOut(let outcome)? where !facts.isUnderWay:
            let line = MCPSignInTexts.line(for: outcome, serverLabel: serverLabel)
            // Nothing is on the phone after a sign-out, unless the phone would not delete it.
            let isGone = outcome != .notDeleted && facts.kept == nil
            self.init(state: isGone ? .notSignedIn(hasSavedHeader: facts.hasSavedHeader) : state, line: line)
        default:
            self.init(state: state, line: state.line)
        }
    }

    /// The line under the server itself. A refusal for want of a sign-in is said by the sign-in row,
    /// so it is not said here a second time.
    static func serverLine(state: MCPSignInState, savedServerLine: String?, problem: String?) -> String? {
        if let savedServerLine { return savedServerLine }
        switch state {
        case .notSignedIn, .signInAgain: return nil
        case .none, .signedIn, .signingIn: return problem
        }
    }
}

/// The app's own sentences about signing in to a tool server. None holds a server's text, a system
/// error's text, or an address.
enum MCPSignInTexts {
    static var renewalFailed: String {
        String(localized: "Avenkin could not renew this sign-in the last time it tried. It tries again with the next request.",
               comment: "Shown under a tool server the wearer is signed in to.")
    }
    static var endedByServer: String {
        String(localized: "The server ended the sign-in.", comment: "Why the wearer has to sign in to a tool server again.")
    }
    static var refused: String {
        String(localized: "The server did not accept the sign-in.", comment: "Why the wearer has to sign in to a tool server again.")
    }
    static var moreAccess: String {
        String(localized: "The server asks for more access.", comment: "Why the wearer has to sign in to a tool server again: it wants permission for more things.")
    }

    static func line(for outcome: MCPSignOut.Outcome, serverLabel: String) -> String {
        switch outcome {
        case .revoked, .notSignedIn:
            return String(localized: "Signed out.", comment: "Shown under a tool server after the wearer signed out of it.")
        case .onThisPhoneOnly:
            return String(localized: "Signed out on this phone. \(serverLabel) may still list Avenkin until you remove it there.",
                          comment: "Shown after signing out of a tool server that did not confirm it. %@ is the server's name.")
        case .notDeleted:
            return String(localized: "Avenkin could not delete this sign-in from the phone. Try Sign out again.",
                          comment: "Shown when signing out of a tool server did not work. 'Sign out' is the name of a button.")
        }
    }

    /// Which step of a sign-in failed. Nil when there is nothing to say: the wearer cancelled.
    static func line(for error: Error) -> String? {
        switch error {
        case let known as MCPAuthError:
            return line(for: known)
        case is OAuthTokenEndpointError:
            return String(localized: "The sign-in server refused to finish the sign-in.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case is URLError:
            return String(localized: "Avenkin could not reach the server to sign in.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case let refusal as CloudProcessingRefusal:
            return refusal.errorDescription
        default:
            return String(localized: "The sign-in did not finish.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        }
    }

    /// No `default`, so a new case has to be given its sentence here.
    private static func line(for error: MCPAuthError) -> String? {
        switch error {
        case .signInNotAsked:
            return String(localized: "This server did not ask for a sign-in, so there is nothing to sign in to.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .noMetadata:
            return String(localized: "This server does not say where to sign in.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .metadataOnAnotherHost:
            return String(localized: "This server pointed to sign-in details on another host, so Avenkin stopped.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .metadataUnavailable:
            return String(localized: "Avenkin could not read this server's sign-in details.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .metadataTooLarge:
            return String(localized: "This server's sign-in details are larger than Avenkin reads.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .metadataNotJSON:
            return String(localized: "This server's sign-in details are not in a form Avenkin can read.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .redirected:
            return String(localized: "The server sent Avenkin to another address, which it does not follow while signing in.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .resourceMismatch:
            return String(localized: "The sign-in details this server gave describe a different server, so Avenkin stopped.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .noSignInServer:
            return String(localized: "This server names no sign-in server with a secure address.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .addressNotSecure:
            return String(localized: "A sign-in address this server gave is not a secure https address, so Avenkin stopped.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .privateSignInAddress:
            return String(localized: "This server pointed to a sign-in address on a private network, so Avenkin stopped.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .unexpectedSignInHost:
            return String(localized: "This server pointed somewhere unexpected to sign in, so Avenkin stopped.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .issuerMismatch:
            return String(localized: "The sign-in server's details name a different sign-in server, so Avenkin stopped.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .noS256:
            return String(localized: "The sign-in server does not offer the protection Avenkin requires for a sign-in.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .endpointMissing:
            return String(localized: "The sign-in server's details leave out an address Avenkin needs.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .endpointOnAnotherHost:
            return String(localized: "The sign-in server spreads its sign-in over more than one host, which Avenkin does not accept for a server you added.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .reservedQueryItem:
            return String(localized: "The sign-in page's address is written in a way Avenkin does not accept.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .clientIDNeeded:
            return String(localized: "This sign-in server only accepts apps it already knows, and Avenkin is not one of them.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .registrationRefused:
            return String(localized: "The sign-in server did not let Avenkin register.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .notConfirmed:
            return nil
        case .signInPageClosed:
            return String(localized: "The sign-in page closed before the sign-in finished.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .wrongRedirect:
            return String(localized: "The sign-in page came back to an address Avenkin did not expect, so nothing from it was used.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .stateMismatch, .stateReused:
            return String(localized: "The answer from the sign-in page did not match this sign-in, so nothing from it was used.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .issuerMissing, .wrongIssuer:
            return String(localized: "The answer did not come from the sign-in server Avenkin opened, so nothing from it was used.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .accessDenied:
            return String(localized: "The sign-in page reported that access was not granted.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .authorizationRefused:
            return String(localized: "The sign-in server refused the request.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .codeMissing:
            return String(localized: "The sign-in page came back without what Avenkin needs to finish.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .alreadySigningIn:
            return String(localized: "A sign-in is already under way.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .serverChanged:
            return String(localized: "This server was changed or removed during the sign-in, so nothing was kept.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .tokenAnswerUnreadable:
            return String(localized: "Avenkin could not read the sign-in server's final answer.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .couldNotStore:
            return String(localized: "Avenkin could not save the sign-in on this phone.",
                          comment: "Shown under a tool server when signing in to it did not work.")
        case .signInEnded: return endedByServer
        case .renewalFailed: return renewalFailed
        case .tokenRefused: return refused
        case .moreAccessNeeded: return moreAccess
        }
    }
}
