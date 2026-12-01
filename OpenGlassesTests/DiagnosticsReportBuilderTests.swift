import XCTest
@testable import OpenGlasses

final class DiagnosticsReportBuilderTests: XCTestCase {

    private func snapshot(
        selfTest: [String] = [],
        connected: Bool = true,
        provider: String? = LLMProvider.gemini.displayName
    ) -> DiagnosticsSnapshot {
        DiagnosticsSnapshot(
            appVersion: "2026.7",
            buildNumber: "306",
            systemName: "iOS",
            systemVersion: "26.1",
            deviceModel: "iPhone17,1",
            localeIdentifier: "en_NZ",
            glassesConnected: connected,
            glassesBatteryPercent: connected ? 82 : nil,
            hasDisplayCapability: connected,
            providerName: provider,
            selfTestSummary: selfTest
        )
    }

    // MARK: - Context

    func testBodyCarriesDeviceAndAppContext() {
        let report = DiagnosticsReportBuilder.build(snapshot())

        XCTAssertTrue(report.body.contains("2026.7 (306)"))
        XCTAssertTrue(report.body.contains("iOS 26.1"))
        XCTAssertTrue(report.body.contains("iPhone17,1"))
        XCTAssertTrue(report.body.contains("en_NZ"))
        if GlassesSupportPolicy.isSupported {
            XCTAssertTrue(report.body.contains("| Glasses | Connected · 82% |"))
            XCTAssertTrue(report.body.contains("| Display | Available |"))
        }
        XCTAssertEqual(report.title, "Bug report — Avenkin 2026.7 (306)")
    }

    /// The provider is a name the app defines. The model's name and id are the person's.
    func testTheProviderRowIsAFixedName() {
        for provider in LLMProvider.allCases {
            let body = DiagnosticsReportBuilder.build(snapshot(provider: provider.displayName)).body
            XCTAssertTrue(body.contains("| AI provider | \(provider.displayName) |"))
        }
        let none = DiagnosticsReportBuilder.build(snapshot(provider: nil)).body
        XCTAssertTrue(none.contains("| AI provider | None configured |"))
        XCTAssertFalse(none.contains("| Model |"))
    }

    func testDisconnectedGlassesReportedAsSuch() {
        let report = DiagnosticsReportBuilder.build(snapshot(connected: false))

        #if AVENKIN_PHONE_ONLY
        XCTAssertFalse(report.body.lowercased().contains("glasses"))
        #else
        XCTAssertTrue(report.body.contains("| Glasses | Not connected |"))
        XCTAssertTrue(report.body.contains("| Display | None |"))
        #endif
        XCTAssertFalse(report.body.contains("82%"))
    }

    func testSelfTestSectionOnlyAppearsWhenProbesRan() {
        let without = DiagnosticsReportBuilder.build(snapshot())
        XCTAssertFalse(without.body.contains("## Self-test"))

        let with = DiagnosticsReportBuilder.build(snapshot(selfTest: ["PASS — Text to Speech (0.1s)"]))
        XCTAssertTrue(with.body.contains("## Self-test"))
        XCTAssertTrue(with.body.contains("- PASS — Text to Speech (0.1s)"))
    }

    // MARK: - What can't be in it

    /// The snapshot is everything a report is built from. A field that could hold a name, a log or
    /// anything a person typed has to be argued for here before it can be added.
    func testTheSnapshotHasExactlyTheAllowedFields() {
        XCTAssertEqual(Mirror(reflecting: snapshot()).children.compactMap(\.label), [
            "appVersion", "buildNumber", "systemName", "systemVersion", "deviceModel", "localeIdentifier",
            "glassesConnected", "glassesBatteryPercent", "hasDisplayCapability", "providerName",
            "selfTestSummary",
        ])
    }

    /// A report is only ever these sections — the guard against a future field
    /// quietly adding conversation, location, or memory content to it.
    func testSectionsAreExactlyTheDeclaredOnes() {
        let report = DiagnosticsReportBuilder.build(snapshot(selfTest: ["PASS — Text to Speech (0.1s)"]))
        let headings = report.body.split(separator: "\n").filter { $0.hasPrefix("## ") }.map(String.init)

        XCTAssertEqual(headings, [
            "## What happened?", "## Steps to reproduce", "## Device & app", "## Self-test",
        ])
        XCTAssertFalse(report.body.contains("```"), "no log block")
    }

    func testDeviceTableCarriesExactlyTheDeclaredFacts() {
        let report = DiagnosticsReportBuilder.build(snapshot())
        let labels = report.body.split(separator: "\n").compactMap { line -> String? in
            guard line.hasPrefix("| "), line != "| | |" else { return nil }
            return line.split(separator: "|").first?.trimmingCharacters(in: .whitespaces)
        }

        XCTAssertEqual(labels, ["App", "System", "Device", "Locale"]
                       + (GlassesSupportPolicy.isSupported ? ["Glasses", "Display"] : []) + ["AI provider"])
    }

    func testItSaysWhatItLeavesOutAndThatItHasTheRegion() {
        let body = DiagnosticsReportBuilder.build(snapshot()).body
        for absent in ["no conversations", "jobs", "documents", "contacts", "location", "saved memories",
                       "debug log", "no names"] {
            XCTAssertTrue(body.contains(absent), absent)
        }
        XCTAssertTrue(body.contains("language and region"))
        XCTAssertFalse(body.contains("personal identifiers"))
    }

    // MARK: - Redaction, over the whole report

    func testPlantedSecretLookalikesNeverReachTheReport() {
        let planted: [(line: String, secret: String)] = [
            ("[10:00:00] auth header sk-proj-AbCdEfGhIjKlMnOp0123456789", "sk-proj-AbCdEfGhIjKlMnOp0123456789"),
            ("[10:00:01] pushing with ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345", "ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ012345"),
            ("[10:00:02] gemini AIzaSyA12345678901234567890123456789012", "AIzaSyA12345678901234567890123456789012"),
            ("[10:00:03] Authorization: Bearer abcdefghijklmnopqrstuvwxyz", "abcdefghijklmnopqrstuvwxyz"),
            ("[10:00:04] request api_key=HUNTER2HUNTER2HUNTER2", "HUNTER2HUNTER2HUNTER2"),
            ("[10:00:05] Stream key: live-9f2b-7c41-abcd", "live-9f2b-7c41-abcd"),
            ("[10:00:06] contact wearer@example.com about it", "wearer@example.com"),
        ]

        let report = DiagnosticsReportBuilder.build(snapshot(selfTest: planted.map(\.line)))

        for entry in planted {
            XCTAssertFalse(report.body.contains(entry.secret), "leaked \(entry.secret) into the body")
        }
        XCTAssertTrue(report.body.contains(SecretPatterns.redactionPlaceholder))
        XCTAssertFalse(report.redactionHits.isEmpty)
    }

    func testEveryFieldGoesThroughTheRedaction() {
        var planted = snapshot()
        planted.providerName = "plain-looking-provider-secret"
        planted.localeIdentifier = "plain-looking-locale-secret"
        let report = DiagnosticsReportBuilder.build(
            planted, redacting: ["plain-looking-provider-secret", "plain-looking-locale-secret"])
        XCTAssertFalse(report.body.contains("plain-looking"))
        XCTAssertEqual(report.redactionHits, ["configured_secret"])
    }

    func testConfiguredSecretsAreScrubbedByLiteralMatch() {
        // A key with no recognisable shape — only the caller knows it is a secret.
        let key = "zq7-plain-looking-value"
        let report = DiagnosticsReportBuilder.build(
            snapshot(selfTest: ["broadcasting to rtmp://example/\(key)"]),
            redacting: [key]
        )

        XCTAssertFalse(report.body.contains(key))
        XCTAssertTrue(report.redactionHits.contains("configured_secret"))
    }

    func testShortConfiguredValuesAreNotUsedAsRedactionMasks() {
        // An unset or trivially short secret must not blanket-mask ordinary text.
        let report = DiagnosticsReportBuilder.build(
            snapshot(selfTest: ["PASS — ok"]),
            redacting: ["", "ok"]
        )

        XCTAssertTrue(report.body.contains("PASS — ok"))
        XCTAssertFalse(report.redactionHits.contains("configured_secret"))
    }

    func testRedactionKeepsTheLabelSoTheReaderSeesWhatWasMasked() {
        let report = DiagnosticsReportBuilder.build(snapshot(selfTest: ["token = SUPERSECRETVALUE123"]))

        XCTAssertTrue(report.body.contains("token = "))
        XCTAssertFalse(report.body.contains("SUPERSECRETVALUE123"))
    }

    func testAnOrdinaryReportSurvivesRedactionUnchanged() {
        let line = "FAIL — AI Query (1.2s, timedOut(URLError)#-1001)"
        let report = DiagnosticsReportBuilder.build(snapshot(selfTest: [line]))

        XCTAssertTrue(report.body.contains(line))
        XCTAssertTrue(report.redactionHits.isEmpty, "\(report.redactionHits)")
    }

    func testRedactorIsIdempotent() {
        let once = DiagnosticsRedactor.redact("api_key=ABCDEFGHIJKL").redacted
        let twice = DiagnosticsRedactor.redact(once).redacted
        XCTAssertEqual(once, twice)
    }

    // MARK: - Determinism

    func testBuildIsDeterministic() {
        let input = snapshot(selfTest: ["PASS — Text to Speech (0.1s)"])
        XCTAssertEqual(
            DiagnosticsReportBuilder.build(input),
            DiagnosticsReportBuilder.build(input)
        )
    }

    // MARK: - Copying it (a source check: it reads the screen's code)

    /// Copy Report in Settings opens the report; the only copying is inside the sheet that shows it.
    func testTheOnlyCopyIsFromThePreview() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("OpenGlasses/Sources/App/Views/DiagnosticsSupportView.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let sheet = try XCTUnwrap(source.range(of: "private struct DiagnosticsReportSheet: View"))
        let settings = source[..<sheet.lowerBound]
        XCTAssertFalse(settings.contains("UIPasteboard"), "nothing is copied before it's been shown")
        XCTAssertEqual(source[sheet.lowerBound...].components(separatedBy: "UIPasteboard.general.string = report.body").count, 2)
        let row = try XCTUnwrap(settings.range(of: #"OGRow("Copy Report""#))
        let button = try XCTUnwrap(settings.range(of: "Button {", options: .backwards,
                                                  range: settings.startIndex..<row.lowerBound))
        XCTAssertTrue(settings[button.lowerBound..<row.lowerBound].contains("presentReport()"))
    }
}
