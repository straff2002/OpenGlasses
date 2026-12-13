import Foundation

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
