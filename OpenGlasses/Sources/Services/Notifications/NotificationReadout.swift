import Foundation

/// What Avenkin says for a notification from an app the wearer chose, and when it says nothing. Pure;
/// `ReadNotificationRun` does the speaking.
///
/// The words are another app's: they are said as they came and never read as an instruction. They go to
/// a model only if the wearer switched that on and then asks about one (`SpokenNotificationTool`).
enum NotificationReadout {
    /// About 20 seconds when read out.
    static let maxCharacters = 300

    // MARK: - Sign-in codes

    // The pattern the Shortcut leaves codes out with, `CODE` in `Scripts/make-shortcut-entries.py`: 4 to 8
    // digits near a word for a code. `NotificationReadoutTests` keeps the two the same.
    static let codeWord = #"(?:code|passwor[dt]|passwort|(?<!\p{L})(?:otp|pin|tan|2fa|kod)(?!\p{L})|verif|c[oó]digo|codice|κωδικ|код|пароль|コード|認証|验证码|驗證碼|確認碼|校验码|인증|비밀번호|رمز|קוד|कोड|ओटीपी|รหัส|mã xác)"#
    static let codeDigits = #"(?<![\d.,])\d(?:[ -]?\d){3,7}(?!\d)"#
    private static let code = codeWord + #"[\s\S]{0,60}?"# + codeDigits + "|" + codeDigits + #"[\s\S]{0,60}?"# + codeWord

    static func looksLikeACode(_ text: String) -> Bool {
        text.range(of: code, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - The line

    /// The line to say, on one line and cut to length; nil when there is nothing to say or it looks like
    /// a sign-in code. `app` goes first, unless the words already begin with it.
    static func spoken(text: String, app: String?) -> String? {
        let words = oneLine(text)
        guard !words.isEmpty, !looksLikeACode(words) else { return nil }
        let name = oneLine(app ?? "")
        return cut(name.isEmpty || begins(words, with: name) ? words : "\(name). \(words)")
    }

    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// As a whole word: "Xavier wrote" doesn't begin with the app X.
    private static func begins(_ words: String, with name: String) -> Bool {
        guard let start = words.range(of: name, options: [.anchored, .caseInsensitive]) else { return false }
        guard let next = words[start.upperBound...].first else { return true }
        return !next.isLetter && !next.isNumber
    }

    /// At the last space, where one is near the end: some languages write none.
    private static func cut(_ line: String) -> String {
        guard line.count > maxCharacters else { return line }
        let start = line.prefix(maxCharacters)
        if line[start.endIndex] == " " { return String(start) }
        guard let space = start.suffix(40).lastIndex(of: " ") else { return String(start) }
        return String(start[..<space])
    }

    // MARK: - Whether it may be said now

    /// Why a notification is not said.
    enum Refusal: CaseIterable {
        case asleep, phoneSpeaker, sayingAnother, busy, settling

        var result: NotificationReadoutResult {
            switch self {
            case .asleep: return .asleep
            case .phoneSpeaker: return .phoneSpeaker
            case .sayingAnother, .busy: return .busy
            case .settling: return .settling
            }
        }
    }

    /// nil means say it. Whether Avenkin is in front or listening is not asked: a notification mostly
    /// comes when it is neither.
    static func refusal(asleep: Bool, routeAllowsSpeech: Bool, sayingAnother: Bool, busy: Bool,
                        settling: Bool) -> Refusal? {
        if asleep { return .asleep }
        if !routeAllowsSpeech { return .phoneSpeaker }
        if sayingAnother { return .sayingAnother }
        if busy { return .busy }
        if settling { return .settling }
        return nil
    }

    // MARK: - Repeats

    /// Drops a line said again within half a minute: a trigger can run several times for one event.
    /// Remembers when, and only a hash of what.
    struct RepeatFilter {
        static let window: TimeInterval = 30
        private var accepted: [Int: Date] = [:]

        /// Whether to say `line`. A line that is dropped doesn't start the half minute again.
        mutating func accept(_ line: String, at now: Date) -> Bool {
            accepted = accepted.filter { abs(now.timeIntervalSince($0.value)) < Self.window }
            guard accepted[line.hashValue] == nil else { return false }
            accepted[line.hashValue] = now
            return true
        }
    }
}
