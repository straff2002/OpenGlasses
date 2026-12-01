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
