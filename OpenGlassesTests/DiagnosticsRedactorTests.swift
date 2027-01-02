import XCTest
@testable import OpenGlasses

/// The masking every report goes through. `ReportFileTests` checks that the whole file is masked.
final class DiagnosticsRedactorTests: XCTestCase {

    func testPlantedSecretLookalikesAreMasked() {
        // Built at run time, so a secret scanner doesn't find these two in the source.
        let streamKey = "live-" + "9f2b-7c41-abcd"
        let apiKey = String(repeating: "HUNTER2", count: 3)
        let planted: [(line: String, secret: String)] = [
            ("[10:00:00] auth header sk-proj-AbCdEfGhIjKlMnOp0123456789", "sk-proj-AbCdEfGhIjKlMnOp0123456789"),
            ("[10:00:01] pushing with ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345", "ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345"),
            ("[10:00:02] gemini AIzaSyA12345678901234567890123456789012", "AIzaSyA12345678901234567890123456789012"),
            ("[10:00:03] Authorization: Bearer abcdefghijklmnopqrstuvwxyz", "abcdefghijklmnopqrstuvwxyz"),
            ("[10:00:04] request api_key=\(apiKey)", apiKey),
            ("[10:00:05] Stream key: \(streamKey)", streamKey),
            ("[10:00:06] contact wearer@example.com about it", "wearer@example.com"),
        ]

        let masked = DiagnosticsRedactor.redact(planted.map(\.line).joined(separator: "\n"))

        for entry in planted {
            XCTAssertFalse(masked.redacted.contains(entry.secret), "leaked \(entry.secret)")
        }
        XCTAssertTrue(masked.redacted.contains(SecretPatterns.redactionPlaceholder))
        XCTAssertFalse(masked.hits.isEmpty)
    }

    /// The forms a server's answer or a request header puts a credential in. Each value is built at
    /// run time, so a secret scanner doesn't find one in the source.
    func testCredentialsAreMaskedInEveryFormTheyTravelIn() {
        let body = ["Zq8Rk2Lm9X", "v4Tn7Bw1Yc"].joined()
        let forms: [String] = [
            "id_token=" + body,
            "session_token=" + body + "&state=1",
            "sessionToken: " + body,
            "callback?id_token%3D" + body,
            #"{"access_token":""# + body + #"","expires_in":3600}"#,
            #"{"refresh_token": ""# + body + #""}"#,
            #"{"api_key":""# + body + #""}"#,
            #"{"password":"two words "# + body + #""}"#,
            #"{\"access_token\":\""# + body + #"\"}"#,
            "{'client_secret': '" + body + "'}",
            #"{"access_token":"ab\/cd+"# + body + #"=="}"#,
            "Authorization: Bearer AbCdEfGhIjKlMnOpQr+" + body + "/x==",
            "Authorization: Bearer Ab/" + body,
            #"Authorization: Bearer Ab\/"# + body,
            "Bearer%20" + body,
            "Authorization: Basic " + body,
            "Authorization: token " + body,
            "using github_pat_" + body + "_" + body,
        ]
        for line in forms {
            let once = DiagnosticsRedactor.redact(line)
            XCTAssertFalse(once.redacted.contains(body), "leaked in \(once.redacted)")
            XCTAssertFalse(once.hits.isEmpty, line)
            XCTAssertEqual(DiagnosticsRedactor.redact(once.redacted).redacted, once.redacted, "masked twice: \(line)")
        }
    }

    func testMaskingAFieldKeepsItsNameAndEverythingAfterIt() {
        let body = ["Zq8Rk2Lm9X", "v4Tn7Bw1Yc"].joined()
        let masked = DiagnosticsRedactor.redact(#"{"access_token":""# + body + #"","expires_in":3600}"#).redacted
        XCTAssertEqual(masked, #"{"access_token":"‹redacted›","expires_in":3600}"#)
    }

    func testTextThatOnlyMentionsACredentialSurvives() {
        for line in [
            "maxTokens: 128000, promptTokens: 4096",
            #"{"max_tokens":4096,"token_type":"Bearer","key":"wifi_status"}"#,
            "sessionToken: missing",
            "refresh failed: no id_token in the answer",
            "swapped the bearer plates/brackets on the north side",
            "Authorization: none",
        ] {
            let masked = DiagnosticsRedactor.redact(line)
            XCTAssertEqual(masked.redacted, line)
        }
    }

    /// A day's log goes through this on the phone, so a long run with no credential in it must not
    /// make a pattern start over at every character.
    func testALongRunIsMaskedInLinearTime() {
        let run = String(repeating: "a_b-c", count: 20_000)
        let started = Date()
        XCTAssertEqual(DiagnosticsRedactor.redact(run).redacted, run)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }

    func testConfiguredSecretsAreScrubbedByLiteralMatch() {
        // A key with no recognisable shape — only the caller knows it is a secret.
        let key = "zq7-plain-looking-value"
        let masked = DiagnosticsRedactor.redact("broadcasting to rtmp://example/\(key)", extraSecrets: [key])

        XCTAssertFalse(masked.redacted.contains(key))
        XCTAssertTrue(masked.hits.contains("configured_secret"))
    }

    func testShortConfiguredValuesAreNotUsedAsRedactionMasks() {
        // An unset or trivially short secret must not blanket-mask ordinary text.
        let masked = DiagnosticsRedactor.redact("PASS — ok", extraSecrets: ["", "ok"])

        XCTAssertEqual(masked.redacted, "PASS — ok")
        XCTAssertFalse(masked.hits.contains("configured_secret"))
    }

    func testRedactionKeepsTheLabelSoTheReaderSeesWhatWasMasked() {
        let masked = DiagnosticsRedactor.redact("token = SUPERSECRETVALUE123").redacted

        XCTAssertTrue(masked.contains("token = "))
        XCTAssertFalse(masked.contains("SUPERSECRETVALUE123"))
    }

    func testOrdinaryTextSurvivesUnchanged() {
        let line = "FAIL — AI Query (1.2s, timedOut(URLError)#-1001)"
        let masked = DiagnosticsRedactor.redact(line)

        XCTAssertEqual(masked.redacted, line)
        XCTAssertTrue(masked.hits.isEmpty, "\(masked.hits)")
    }

    func testRedactorIsIdempotent() {
        let once = DiagnosticsRedactor.redact("api_key=ABCDEFGHIJKL").redacted
        let twice = DiagnosticsRedactor.redact(once).redacted
        XCTAssertEqual(once, twice)
    }
}
