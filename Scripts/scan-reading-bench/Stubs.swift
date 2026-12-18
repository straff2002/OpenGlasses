import Foundation

// The app types the reader sources reach that a command-line build doesn't need. Logging is a
// no-op: the harness prints counts of its own and nothing else. `SecretPatterns` is reached only by
// `PersonalManualPageReader`, which the bench never uses; the stub returns the text unchanged.

struct PrivacyToken { init(_ value: String) {} }

struct SafeErrorSummary { init(_ error: Error) {} }

struct PrivacyEvent {}

enum PrivacyLog {
    enum VisionChannel { case ocr }
    enum VisionEvent { case recognitionFailed }
    @discardableResult
    static func vision(_ channel: VisionChannel, _ event: VisionEvent, error: SafeErrorSummary? = nil) -> PrivacyEvent { PrivacyEvent() }
}

enum SecretPatterns {
    struct Redaction { let redacted: String }
    static func redact(_ text: String) -> Redaction { Redaction(redacted: text) }
}
