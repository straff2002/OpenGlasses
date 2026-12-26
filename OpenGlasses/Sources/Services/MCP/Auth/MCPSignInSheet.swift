import AuthenticationServices
import Foundation
import UIKit

/// What the system sign-in sheet is given: the address to open, and the one address that ends it
/// (Plan OY P2). Nothing else decides what is opened. The address carries the `state`, so this
/// describes itself as redacted.
struct MCPSignInPage: Equatable, Sendable, MCPAuthRedacted {
    let address: URL
    let callbackHost: String
    let callbackPath: String

    init(address: URL, redirect: URL) throws {
        self.address = try MCPAuthAddress.secure(address)
        guard let back = try? MCPAuthAddress.secure(redirect), let host = MCPAuthAddress.asciiHost(of: back) else {
            throw MCPAuthError.wrongRedirect
        }
        let path = back.path(percentEncoded: true)
        guard !path.isEmpty, path != "/" else { throw MCPAuthError.wrongRedirect }
        callbackHost = host
        callbackPath = path
    }
}

/// Opens a sign-in page and gives back the address it ended at. The app's is the system sheet; a
/// test passes its own.
@MainActor
protocol MCPSignInPresenting: AnyObject {
    func openSignInPage(_ address: URL, redirect: URL) async throws -> URL
}

/// The system's own sign-in sheet, which shows the page's address and keeps what is typed there from
/// the app. It shares the browser's session, so a wearer who is signed in there is signed in here.
///
/// iOS hands the redirect to the app only while the app is associated with its host as a
/// `webcredentials` domain. A failure is always `MCPAuthError.signInPageClosed`: the system's own
/// error can hold the address the page was on, and with it the `state` or the code.
@MainActor
final class SystemMCPSignInSheet: NSObject, MCPSignInPresenting {
    private struct Visit {
        let id: UUID
        let answer: CheckedContinuation<URL, Error>
        /// Held here until it ends: the system does not keep it.
        var session: ASWebAuthenticationSession?
    }
    private var visit: Visit?

    func openSignInPage(_ address: URL, redirect: URL) async throws -> URL {
        let page = try MCPSignInPage(address: address, redirect: redirect)
        guard visit == nil else { throw MCPAuthError.alreadySigningIn }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer in
                visit = Visit(id: id, answer: answer)
                guard !Task.isCancelled else { return finish(id, with: nil) }
                open(page, for: id)
            }
        } onCancel: {
            Task { @MainActor in self.cancel(id) }
        }
    }

    private func open(_ page: MCPSignInPage, for id: UUID) {
        let session = ASWebAuthenticationSession(
            url: page.address, callback: .https(host: page.callbackHost, path: page.callbackPath)
        ) { @Sendable [weak self] address, _ in
            Task { @MainActor [weak self] in self?.finish(id, with: address) }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        visit?.session = session
        if !session.start() { finish(id, with: nil) }
    }

    private func cancel(_ id: UUID) {
        guard let visit, visit.id == id else { return }
        visit.session?.cancel()
        finish(id, with: nil)
    }

    /// Ends one visit, once. A word about a visit that is over changes nothing.
    private func finish(_ id: UUID, with address: URL?) {
        guard let ended = visit, ended.id == id else { return }
        visit = nil
        if let address {
            ended.answer.resume(returning: address)
        } else {
            ended.answer.resume(throwing: MCPAuthError.signInPageClosed)
        }
    }
}

extension SystemMCPSignInSheet: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            // The scene the wearer is looking at, then any window there is.
            if let anchor = scenes.first(where: { $0.activationState == .foregroundActive })?.keyWindow {
                return anchor
            }
            if let anchor = scenes.lazy.compactMap(\.keyWindow).first { return anchor }
            if let anchor = scenes.lazy.flatMap(\.windows).first { return anchor }
            if let scene = scenes.first { return UIWindow(windowScene: scene) }
            // `start()` follows a tap on a screen, so there is a scene.
            preconditionFailure("presentationAnchor requested with no connected UIWindowScene")
        }
    }
}
