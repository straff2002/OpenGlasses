import Foundation

/// Everything a bug report is allowed to know about this device, captured once at
/// the moment the wearer asks for one. Plain values only: the builder is pure, so a
/// report is fully reproducible from this struct and nothing else reaches into a
/// service to fetch more. What is *absent* is deliberate — no conversations, jobs,
/// documents, contacts, location or saved memories, no debug log, and no names: not
/// the glasses', and not the AI model's, which people name themselves.
struct DiagnosticsSnapshot: Equatable {
    var appVersion: String
    var buildNumber: String
    /// "iOS" / "iPadOS" — whatever the system calls itself.
    var systemName: String
    var systemVersion: String
    /// Hardware identifier ("iPhone17,1"), not the wearer's name for the device.
    var deviceModel: String
    var localeIdentifier: String
    var glassesConnected: Bool
    var glassesBatteryPercent: Int?
    var hasDisplayCapability: Bool
    /// `LLMProvider.displayName`, which the app defines. Nil when no model is set up.
    var providerName: String?
    /// One line per completed self-test probe, if the wearer ran them
    /// (`SubsystemTestRunner.reportLines`). Empty is fine.
    var selfTestSummary: [String]

    init(
        appVersion: String,
        buildNumber: String,
        systemName: String,
        systemVersion: String,
        deviceModel: String,
        localeIdentifier: String,
        glassesConnected: Bool,
        glassesBatteryPercent: Int? = nil,
        hasDisplayCapability: Bool = false,
        providerName: String? = nil,
        selfTestSummary: [String] = []
    ) {
        self.appVersion = appVersion
        self.buildNumber = buildNumber
        self.systemName = systemName
        self.systemVersion = systemVersion
        self.deviceModel = deviceModel
        self.localeIdentifier = localeIdentifier
        self.glassesConnected = glassesConnected
        self.glassesBatteryPercent = glassesBatteryPercent
        self.hasDisplayCapability = hasDisplayCapability
        self.providerName = providerName
        self.selfTestSummary = selfTestSummary
    }
}

/// A composed, already-redacted bug report. `body` is the whole thing: what the sheet shows, and
/// what email, copy and share hand over.
struct DiagnosticsReport: Equatable {
    let title: String
    /// Full markdown body — redacted, untruncated.
    let body: String
    /// Names of the redaction patterns that fired, in pattern order — surfaced so
    /// the wearer can see that masking happened rather than having to trust it.
    let redactionHits: [String]
}

/// Composes a bug report out of injected device facts.
///
/// Pure and deterministic: no `Bundle`, no `UIDevice`, no clock. The live edge
/// (gathering the snapshot, driving Mail and the share sheet) lives in the view, which
/// keeps every rule that matters here unit-testable. The whole report still goes through
/// the redaction, but as the last check: nothing it's given can hold a name or free text.
enum DiagnosticsReportBuilder {

    /// Where an emailed report goes — the published support and privacy address. Defined once so
    /// the composer, the share-sheet note and the tests cannot drift apart. Whether an address is
    /// the developer's is `DeveloperContact`'s question, never a comparison with this one.
    static let supportEmail = "g@skunkworks.kiwi"

    static func build(
        _ snapshot: DiagnosticsSnapshot,
        redacting extraSecrets: [String] = []
    ) -> DiagnosticsReport {
        let body = markdown(context: contextTable(snapshot), selfTest: snapshot.selfTestSummary)
        let masked = DiagnosticsRedactor.redact(body, extraSecrets: extraSecrets)
        return DiagnosticsReport(
            title: "Bug report — Avenkin \(snapshot.appVersion) (\(snapshot.buildNumber))",
            body: masked.redacted,
            redactionHits: masked.hits
        )
    }

    // MARK: - Markdown

    private static func contextTable(_ snapshot: DiagnosticsSnapshot) -> [String] {
        let glasses = snapshot.glassesConnected
            ? "Connected" + (snapshot.glassesBatteryPercent.map { " · \($0)%" } ?? "")
            : "Not connected"
        let hardware = GlassesSupportPolicy.isSupported
            ? [row("Glasses", glasses), row("Display", snapshot.hasDisplayCapability ? "Available" : "None")]
            : []
        return [
            row("App", "\(snapshot.appVersion) (\(snapshot.buildNumber))"),
            row("System", "\(snapshot.systemName) \(snapshot.systemVersion)"),
            row("Device", snapshot.deviceModel),
            row("Locale", snapshot.localeIdentifier),
        ] + hardware + [
            row("AI provider", snapshot.providerName ?? "None configured"),
        ]
    }

    private static func row(_ label: String, _ value: String) -> String {
        "| \(label) | \(value) |"
    }

    private static func markdown(context: [String], selfTest: [String]) -> String {
        var parts: [String] = []

        parts.append("""
        ## What happened?

        <!-- What did you expect, and what happened instead? -->

        ## Steps to reproduce

        1.
        2.

        ## Device & app

        | | |
        |---|---|
        \(context.joined(separator: "\n"))
        """)

        if !selfTest.isEmpty {
            parts.append("""
            ## Self-test

            \(selfTest.map { "- \($0)" }.joined(separator: "\n"))
            """)
        }

        parts.append(
            "_Collected on this device when you asked for it. This report contains no conversations, "
            + "jobs, documents, contacts, location, saved memories or debug log, and no names. Its "
            + "locale is the phone's language and region. Anything that looked like a key or token "
            + "was masked._"
        )

        return parts.joined(separator: "\n\n")
    }
}

/// Scrubs credentials out of report text.
///
/// Three layers, most specific first: literal values the caller knows are secret
/// (the configured API keys and stream key — those have no recognisable shape once
/// they're someone else's), then the shared `SecretPatterns` set already used by the
/// outbound egress screen, then labelled `key: value` pairs as the catch-all.
/// Overlapping by design: a log line has to get past all three to keep a secret.
///
/// Order matters. The labelled sweep is the blunt one — it masks the first token
/// after a credential label — so it runs *last*, after the shaped patterns have had
/// their go at the whole credential. Ahead of them it would eat `Bearer` out of
/// `Authorization: Bearer …` and leave the token itself in the clear.
enum DiagnosticsRedactor {

    static let placeholder = SecretPatterns.redactionPlaceholder

    /// A credential introduced by its own label — `api_key=…`, `token: …`,
    /// `Stream key = …`. Group 1 keeps the label and separator so the reader can
    /// still see *what* was masked.
    private static let labelled: NSRegularExpression = {
        // The trailing lookahead skips a value an earlier layer already masked, so the
        // pass is genuinely idempotent and doesn't claim a hit it didn't make.
        let raw = #"(?i)\b((?:api[ _-]?key|apikey|key|token|secret|password|passwd|pwd|authorization|access[ _-]?token|refresh[ _-]?token|client[ _-]?secret|stream[ _-]?key|credential)\b\s*[:=]\s*["']?)(?!‹)[^\s"',;]{6,}"#
        guard let regex = try? NSRegularExpression(pattern: raw) else {
            fatalError("DiagnosticsRedactor: invalid labelled-secret regex")
        }
        return regex
    }()

    /// Shortest literal worth masking. Below this a "secret" is more likely an empty
    /// or placeholder setting, and blanket-replacing a 3-character string would chew
    /// through ordinary log text.
    private static let minimumLiteralLength = 6

    static func redact(_ text: String, extraSecrets: [String] = []) -> (redacted: String, hits: [String]) {
        guard !text.isEmpty else { return (text, []) }
        var result = text
        var hits: [String] = []

        for secret in extraSecrets where secret.count >= minimumLiteralLength {
            guard result.contains(secret) else { continue }
            result = result.replacingOccurrences(of: secret, with: placeholder)
            if !hits.contains("configured_secret") { hits.append("configured_secret") }
        }

        let patterned = SecretPatterns.redact(result, placeholder: placeholder)
        result = patterned.redacted
        hits.append(contentsOf: patterned.hits)

        let range = NSRange(result.startIndex..<result.endIndex, in: result)
        if labelled.firstMatch(in: result, options: [], range: range) != nil {
            result = labelled.stringByReplacingMatches(
                in: result, options: [],
                range: range,
                withTemplate: "$1" + NSRegularExpression.escapedTemplate(for: placeholder)
            )
            if !hits.contains("labelled_secret") { hits.append("labelled_secret") }
        }

        return (result, hits)
    }
}
