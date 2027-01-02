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
    /// still see *what* was masked. An `Authorization` header's `Basic` or `Token` is part of what
    /// is kept: taken as the value, it was the word that got masked and the credential that stayed.
    private static let labelled = compile(
        // The trailing lookahead skips a value an earlier layer already masked, so the
        // pass is genuinely idempotent and doesn't claim a hit it didn't make.
        #"(?i)\b((?:api[ _-]?key|apikey|key|token|secret|password|passwd|pwd|authorization|access[ _-]?token|refresh[ _-]?token|client[ _-]?secret|stream[ _-]?key|credential)\b\s*[:=]\s*["']?(?:(?:basic|token)\s+)?)(?!‹)[^\s"',;]{6,}"#)

    /// A quoted field whose name ends in a credential word — `"access_token": "…"` — also when the
    /// JSON sits escaped inside another string. `labelled` can't see these: the name's closing quote
    /// stands between the label and its colon. The value runs to its own closing quote, so a
    /// password with spaces goes whole, and so does a token whose `/` JSON wrote as `\/`.
    private static let quotedField = compile(
        #"(?i)(\\{0,8}(["'])[A-Za-z0-9_.-]{0,40}(?:token|jwt|secret|password|passwd|pwd|authorization|credential|(?:api|access|private|stream)[_-]?key)\\{0,8}\2\s{0,4}:\s{0,4}\\{0,8}\2)(?!‹)(?:(?!\2)[^\\]|\\+(?!["'\\])){6,}"#)

    /// A longer name ending in a credential word — `id_token=…`, `sessionToken: …` — which the
    /// word boundary in front of `labelled` leaves out. Longer names turn up in ordinary text too, so
    /// this one asks for a value as long as a token.
    private static let compoundLabel = compile(
        #"(?i)((?<![A-Za-z0-9_-])[A-Za-z0-9_-]{1,40}(?:token|jwt|secret|password|(?:api|access|private|stream)[_-]?key)\s{0,4}(?:[:=]|%3D)\s{0,4})(?!‹)[^\s"'\\,;&<>(){}\[\]]{16,}"#)

    private static func compile(_ raw: String) -> NSRegularExpression {
        guard let regex = try? NSRegularExpression(pattern: raw) else {
            fatalError("DiagnosticsRedactor: invalid labelled-secret regex")
        }
        return regex
    }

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

        for regex in [quotedField, compoundLabel, labelled] {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            guard regex.firstMatch(in: result, options: [], range: range) != nil else { continue }
            result = regex.stringByReplacingMatches(
                in: result, options: [],
                range: range,
                withTemplate: "$1" + NSRegularExpression.escapedTemplate(for: placeholder)
            )
            if !hits.contains("labelled_secret") { hits.append("labelled_secret") }
        }

        return (result, hits)
    }
}
