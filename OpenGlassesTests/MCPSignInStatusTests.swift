import XCTest
@testable import OpenGlasses

/// Plan OY P2: what a server's row says about signing in, worked out from facts, and every sentence
/// a wearer can read about it.
final class MCPSignInStatusTests: XCTestCase {
    private typealias F = MCPAuthFixture
    private typealias State = MCPSignInState

    private let signedIn = State.SignedIn(signedInAt: F.start, scopes: ["read"], signInHost: "login.example.test")

    private func facts(_ reading: MCPSignInReading? = nil, kept: State.Kept? = nil, header: Bool = false,
                       isUnderWay: Bool = false) -> State.Facts {
        State.Facts(isUnderWay: isUnderWay, kept: kept, reading: reading, hasSavedHeader: header)
    }

    private func kept(expired: Bool = false, renewable: Bool = true) -> State.Kept {
        State.Kept(signedIn: signedIn, hasExpired: expired, canBeRenewed: renewable)
    }

    // MARK: - The state

    func testWithoutASignIn() {
        XCTAssertEqual(State(facts()), State.none)
        XCTAssertEqual(State(facts(header: true)), State.none)
        for reading in [MCPSignInReading.needed(nil), .needed(MCPAuthChallenge(scope: "read")), .refused, .notRenewed] {
            XCTAssertEqual(State(facts(reading)), .notSignedIn(hasSavedHeader: false), "\(reading)")
            XCTAssertEqual(State(facts(reading, header: true)), .notSignedIn(hasSavedHeader: true), "\(reading)")
        }
        XCTAssertEqual(State(facts(.ended)), .signInAgain(.endedByServer))
        XCTAssertEqual(State(facts(.moreAccess(["admin"]))), .signInAgain(.moreAccess(["admin"])))
    }

    func testWithASignIn() {
        var notRenewed = signedIn
        notRenewed.renewalFailed = true
        XCTAssertEqual(State(facts(kept: kept())), .signedIn(signedIn))
        XCTAssertEqual(State(facts(.needed(nil), kept: kept())), .signedIn(signedIn), "asked before this sign-in was made")
        XCTAssertEqual(State(facts(.notRenewed, kept: kept())), .signedIn(notRenewed))
        XCTAssertEqual(State(facts(.refused, kept: kept())), .signInAgain(.refused))
        XCTAssertEqual(State(facts(.ended, kept: kept())), .signInAgain(.endedByServer))
        XCTAssertEqual(State(facts(.moreAccess([]), kept: kept())), .signInAgain(.moreAccess([])))
    }

    func testWithASignInThatHasRunOut() {
        XCTAssertEqual(State(facts(kept: kept(expired: true))), .signedIn(signedIn), "the next request renews it")
        XCTAssertEqual(State(facts(kept: kept(expired: true, renewable: false))), .signInAgain(.ranOut))
        XCTAssertEqual(State(facts(.needed(nil), kept: kept(expired: true, renewable: false))), .signInAgain(.ranOut))
        XCTAssertEqual(State(facts(kept: kept(renewable: false))), .signedIn(signedIn))
        XCTAssertEqual(State(facts(.ended, kept: kept(expired: true))), .signInAgain(.ranOut))
        XCTAssertEqual(State(facts(.refused, kept: kept(expired: true, renewable: false))), .signInAgain(.refused))
    }

    func testASignInUnderWayComesFirst() {
        XCTAssertEqual(State(facts(.ended, isUnderWay: true)), .signingIn)
        XCTAssertEqual(State(facts(.refused, kept: kept(), isUnderWay: true)), .signingIn)
    }

    func testAStoredSignInIsReadWithoutItsTokens() throws {
        var record = try F.record(refresh: nil)
        record.scope = "read \(F.access) write"
        let kept = State.Kept(record, now: F.start.addingTimeInterval(3600))
        XCTAssertEqual(kept.signedIn, State.SignedIn(signedInAt: F.start, scopes: ["read", "write"], signInHost: "login.example.test"))
        XCTAssertTrue(kept.hasExpired)
        XCTAssertFalse(kept.canBeRenewed)
        let renewable = State.Kept(try F.record(), now: F.start)
        XCTAssertFalse(renewable.hasExpired)
        XCTAssertTrue(renewable.canBeRenewed)
    }

    // MARK: - The words

    func testTheLabelAndTheButton() {
        let expected: [(State, String?, String?)] = [
            (.none, nil, nil), (.signingIn, "Signing in…", nil), (.signedIn(signedIn), "Signed in", nil),
            (.notSignedIn(hasSavedHeader: false), "Not signed in", "Sign in"),
            (.signInAgain(.refused), "Sign in again", "Sign in again"),
        ]
        for (state, label, button) in expected {
            XCTAssertEqual(state.label, label)
            XCTAssertEqual(state.button, button)
        }
    }

    func testTheLine() {
        var notRenewed = signedIn
        notRenewed.renewalFailed = true
        XCTAssertNil(State.none.line)
        XCTAssertNil(State.signingIn.line)
        XCTAssertNil(State.signedIn(signedIn).line)
        XCTAssertEqual(State.signedIn(notRenewed).line,
                       "Avenkin could not renew this sign-in the last time it tried. It tries again with the next request.")
        XCTAssertEqual(State.notSignedIn(hasSavedHeader: false).line, "This server asks you to sign in.")
        XCTAssertEqual(State.notSignedIn(hasSavedHeader: true).line,
                       "This server did not accept the saved header value. Check it in the editor, or sign in.")
        XCTAssertEqual(State.signInAgain(.ranOut).line, "The sign-in ran out.")
        XCTAssertEqual(State.signInAgain(.endedByServer).line, "The server ended the sign-in.")
        XCTAssertEqual(State.signInAgain(.refused).line, "The server did not accept the sign-in.")
        XCTAssertEqual(State.signInAgain(.moreAccess([])).line, "The server asks for more access.")
        XCTAssertEqual(State.signInAgain(.moreAccess(["read", "admin"])).line,
                       "The server asks for more access. It names: read, admin.")
    }

    func testTheNoteAfterASignOut() {
        XCTAssertEqual(MCPSignInTexts.line(for: .revoked, serverLabel: "Notes"), "Signed out.")
        XCTAssertEqual(MCPSignInTexts.line(for: .notSignedIn, serverLabel: "Notes"), "Signed out.")
        XCTAssertEqual(MCPSignInTexts.line(for: .onThisPhoneOnly, serverLabel: "Notes"),
                       "Signed out on this phone. Notes may still list Avenkin until you remove it there.")
        XCTAssertEqual(MCPSignInTexts.line(for: .notDeleted, serverLabel: "Notes"),
                       "Avenkin could not delete this sign-in from the phone. Try Sign out again.")
    }

    func testEveryFailureHasASentenceButACancel() {
        for error in MCPAuthError.allCases {
            let line = MCPSignInTexts.line(for: error)
            if error == .notConfirmed {
                XCTAssertNil(line)
            } else {
                XCTAssertFalse((line ?? "").isEmpty, error.rawValue)
                XCTAssertFalse((line ?? "").contains(error.rawValue), "a sentence, not the name of the case")
            }
        }
        XCTAssertEqual(MCPSignInTexts.line(for: MCPAuthError.signInPageClosed), "The sign-in page closed before the sign-in finished.")
        XCTAssertEqual(MCPSignInTexts.line(for: MCPAuthError.stateReused), MCPSignInTexts.line(for: MCPAuthError.stateMismatch))
        XCTAssertEqual(MCPSignInTexts.line(for: MCPAuthError.issuerMissing), MCPSignInTexts.line(for: MCPAuthError.wrongIssuer))
        XCTAssertEqual(MCPSignInTexts.line(for: MCPAuthError.signInEnded), State.signInAgain(.endedByServer).line)
        XCTAssertEqual(MCPSignInTexts.line(for: MCPAuthError.tokenRefused), State.signInAgain(.refused).line)
    }

    /// An error from outside can carry an address or a server's text. None of it is in the sentence.
    func testAnErrorFromOutsideIsSaidInTheAppsWords() {
        let info: [String: Any] = [NSLocalizedDescriptionKey: F.secrets.state,
                                   NSURLErrorFailingURLStringErrorKey: "https://x.test/?code=" + F.code]
        XCTAssertEqual(MCPSignInTexts.line(for: URLError(.timedOut, userInfo: info)), "Avenkin could not reach the server to sign in.")
        XCTAssertEqual(MCPSignInTexts.line(for: NSError(domain: "x", code: 1, userInfo: info)), "The sign-in did not finish.")
        XCTAssertEqual(MCPSignInTexts.line(for: OAuthTokenEndpointError(status: 400, body: Data(F.refresh.utf8))),
                       "The sign-in server refused to finish the sign-in.")
        XCTAssertEqual(MCPSignInTexts.line(for: CloudProcessingRefusal.declined), CloudProcessingRefusal.declined.errorDescription)
    }

    // MARK: - The row

    private func row(_ facts: State.Facts, _ note: MCPSignInRow.Note?) -> MCPSignInRow {
        MCPSignInRow(facts: facts, note: note, serverLabel: "Notes")
    }

    func testAFailureIsSaidUntilThingsMoveOn() {
        let before = State(facts(.needed(nil)))
        let note = MCPSignInRow.Note.failed("It failed.", state: before)
        XCTAssertEqual(row(facts(.needed(nil)), note), MCPSignInRow(state: before, line: "It failed."))
        XCTAssertEqual(row(facts(.ended), note).line, "The server ended the sign-in.")
        XCTAssertEqual(row(facts(kept: kept()), note), MCPSignInRow(state: .signedIn(signedIn), line: nil))
        XCTAssertEqual(row(facts(), .failed("It failed.", state: .none)),
                       MCPSignInRow(state: .notSignedIn(hasSavedHeader: false), line: "It failed."), "said with no other state to say")
    }

    func testASignOutIsSaidWhateverTheServerSaysNext() {
        for reading in [MCPSignInReading?.none, .needed(nil), .ended] {
            XCTAssertEqual(row(facts(reading), .signedOut(.revoked)),
                           MCPSignInRow(state: .notSignedIn(hasSavedHeader: false), line: "Signed out."))
        }
        XCTAssertEqual(row(facts(kept: kept()), .signedOut(.notDeleted)),
                       MCPSignInRow(state: .signedIn(signedIn), line: MCPSignInTexts.line(for: .notDeleted, serverLabel: "Notes")))
        XCTAssertEqual(row(facts(isUnderWay: true), .signedOut(.revoked)), MCPSignInRow(state: .signingIn, line: nil))
    }

    /// The sign-in row and the connection line would otherwise say one refusal twice.
    func testTheConnectionProblemGivesWayToTheSignInRow() {
        func line(_ state: State, saved: String? = nil) -> String? {
            MCPSignInRow.serverLine(state: state, savedServerLine: saved, problem: "problem")
        }
        for state in [State.none, .signingIn, .signedIn(signedIn)] { XCTAssertEqual(line(state), "problem", "\(state)") }
        for state in [State.notSignedIn(hasSavedHeader: true), .signInAgain(.ranOut)] {
            XCTAssertNil(line(state), "\(state)")
            XCTAssertEqual(line(state, saved: "saved"), "saved")
        }
        XCTAssertEqual(line(.none, saved: "saved"), "saved")
        XCTAssertNil(MCPSignInRow.serverLine(state: .none, savedServerLine: nil, problem: nil))
    }

    /// An address that is not secure can never be signed in to, so there is no button for it and the
    /// connection problem is the one thing said.
    func testAServerThatCannotBeSignedInToHasNoRow() {
        XCTAssertTrue(F.server().canSignIn)
        XCTAssertFalse(F.server(url: "http://192.0.2.10:8000/mcp").canSignIn)
        let readings: [MCPSignInReading?] = [nil, .needed(nil), .refused, .ended, .moreAccess(["read"]), .notRenewed]
        for reading in readings {
            var insecure = facts(reading, header: true)
            insecure.canSignIn = false
            XCTAssertEqual(State(insecure), State.none)
            let notes: [MCPSignInRow.Note?] = [nil, .failed("It failed.", state: .none), .signedOut(.revoked)]
            for note in notes { XCTAssertEqual(row(insecure, note), .empty) }
            XCTAssertEqual(MCPSignInRow.serverLine(state: State(insecure), savedServerLine: nil, problem: "problem"), "problem")
        }
        var kept = facts(kept: kept())
        kept.canSignIn = false
        XCTAssertEqual(State(kept), .signedIn(signedIn), "a sign-in on the phone can still be ended")
    }

    // MARK: - The confirmation

    private func question(label: String = "Notes", host: String = "mcp.example.test", at signInHost: String = "login.example.net",
                          different: Bool = true, itself: String? = nil, scopes: [String] = []) -> MCPSignInConfirmation {
        MCPSignInConfirmation(serverLabel: label, serverHost: host, signInHost: signInHost, isDifferentSite: different,
                              serverCallsItself: itself, requestedScopes: scopes)
    }

    private let sheetLine = "The page opens in the system sign-in sheet, which shows the page's address. Avenkin cannot see what you type there."

    func testTheConfirmationForAnotherSite() {
        let text = MCPSignInConfirmationText(question(itself: "Big Bank", scopes: ["read", "write"]))
        XCTAssertEqual(text.lines, [
            "Notes (mcp.example.test) asks you to sign in at login.example.net.",
            "That is a different site from the server.",
            "If you sign in, Notes (mcp.example.test) gets access to your account at login.example.net.",
            "It asks for this access, in the server's words: read, write.",
            "The server calls itself: Big Bank",
            sheetLine,
        ])
        XCTAssertEqual(text.hosts, ["mcp.example.test", "login.example.net"])
    }

    func testTheConfirmationForTheServersOwnSite() {
        let text = MCPSignInConfirmationText(question(host: "xn--e1awd7f.test", at: "xn--e1awd7f.test", different: false))
        XCTAssertEqual(text.lines, [
            "Notes (xn--e1awd7f.test) asks you to sign in at xn--e1awd7f.test.",
            "If you sign in, Notes (xn--e1awd7f.test) gets access to your account at xn--e1awd7f.test.",
            "The server does not name the access it asks for.",
            sheetLine,
        ])
        XCTAssertEqual(text.hosts, ["xn--e1awd7f.test"])
    }

    func testALabelCannotRestructureTheScreen() {
        let text = MCPSignInConfirmationText(question(label: "Notes\n\u{202E}Your \u{200B}bank"))
        XCTAssertEqual(text.lines.first, "Notes Your bank (mcp.example.test) asks you to sign in at login.example.net.")
        for line in text.lines { XCTAssertFalse(line.contains("\n")) }
        XCTAssertEqual(MCPSignInConfirmationText(question(label: "\n\u{200B}")).lines.first,
                       "mcp.example.test (mcp.example.test) asks you to sign in at login.example.net.")
    }

    // MARK: - The sheet

    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

    func testTheSheetIsGivenTheAddressAndTheRedirect() throws {
        let address = try F.request().address
        let page = try MCPSignInPage(address: address, redirect: try url(MCPAuthClient.redirect))
        XCTAssertEqual(page.address, address)
        XCTAssertEqual(page.callbackHost, "avenkin.com")
        XCTAssertEqual(page.callbackPath, "/mcp/signed-in")
    }

    func testTheSheetOpensHTTPSOnly() throws {
        let redirect = try url(MCPAuthClient.redirect)
        for address in ["http://login.example.test/authorize", "avenkin://login", "file:///etc/hosts", "https://user@login.example.test/"] {
            XCTAssertThrowsError(try MCPSignInPage(address: try url(address), redirect: redirect), address) {
                XCTAssertEqual($0 as? MCPAuthError, .addressNotSecure)
            }
        }
        for back in ["http://avenkin.com/mcp/signed-in", "avenkin://signed-in/x", "https://avenkin.com", "https://avenkin.com/"] {
            XCTAssertThrowsError(try MCPSignInPage(address: try url(F.authorize), redirect: try url(back)), back) {
                XCTAssertEqual($0 as? MCPAuthError, .wrongRedirect)
            }
        }
    }

    // MARK: - Every sentence

    private func everySentence() -> [String] {
        let label = "Notes"
        var all: [String?] = MCPAuthError.allCases.map { MCPSignInTexts.line(for: $0) }
        all += [URLError(.timedOut), OAuthTokenEndpointError(status: 400), CocoaError(.fileReadUnknown)].map { (error: Error) in
            MCPSignInTexts.line(for: error)
        }
        for outcome in [MCPSignOut.Outcome.notSignedIn, .revoked, .onThisPhoneOnly, .notDeleted] {
            all.append(MCPSignInTexts.line(for: outcome, serverLabel: label))
        }
        var notRenewed = signedIn
        notRenewed.renewalFailed = true
        let states: [State] = [.signingIn, .signedIn(notRenewed), .notSignedIn(hasSavedHeader: false), .notSignedIn(hasSavedHeader: true),
                               .signInAgain(.ranOut), .signInAgain(.endedByServer), .signInAgain(.refused),
                               .signInAgain(.moreAccess([])), .signInAgain(.moreAccess(["read"]))]
        for state in states { all += [state.label, state.button, state.line] }
        all += MCPSignInConfirmationText(question(itself: "Big Bank", scopes: ["read"])).lines.map(Optional.some)
        all += MCPSignInConfirmationText(question()).lines.map(Optional.some)
        return all.compactMap { $0 }
    }

    func testEverySentenceSaysWhatTheAppDoesToday() {
        let sentences = everySentence()
        XCTAssertGreaterThan(sentences.count, 60)
        for sentence in sentences {
            XCTAssertEqual(MCPWordingGuard.findings(in: sentence), [], sentence)
            XCTAssertFalse(MCPWordingGuard.namesAPlan(sentence), sentence)
            XCTAssertFalse(sentence.contains("\u{2014}"), sentence)
            for secret in [F.access, F.refresh, F.code, F.secrets.verifier, F.secrets.state] {
                XCTAssertFalse(sentence.contains(secret), sentence)
            }
        }
    }
}
