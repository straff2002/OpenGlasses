import Foundation

/// One page on the lens: a single text container that fills it. Whoever puts a page up
/// keeps a heartbeat going, as the vendor does. We assume the glasses take a page down by themselves
/// when the heartbeat stops; the vendor's material does not say so, or after how long.
struct EvenHubPage: Equatable, Sendable {
    /// Where the text sits on the 576 × 288 panel: the vendor's own one-container page.
    static let panelWidth = 576
    static let panelHeight = 288
    static let x: UInt64 = 24
    static let y: UInt64 = 24
    static let width: UInt64 = 528
    static let height: UInt64 = 240
    static let padding: UInt64 = 8

    static let containerID: UInt64 = 1
    /// The page type the vendor's contract uses for text (`evenhub_text_page.widget_id`).
    static let widgetID: UInt64 = 11_417

    /// Our name for the page. The glasses send it back when the page closes.
    let session: UInt32
    /// 1 to 15 bytes, by the contract.
    var containerName = "answer"
}

/// How brightly the lens draws the text: the vendor's published `textColor`, a level for the text
/// container. The brightness of the panel itself is the glasses' own business.
enum EvenTextBrightness {
    static let levels = 0...4
    /// What the glasses use when a new page names none.
    static let standard = 4

    static func clamped(_ level: Int) -> Int { min(max(level, levels.lowerBound), levels.upperBound) }
}

/// Requests to the Even Hub service, which draws the lens. Pure. Field numbers, limits and success
/// codes are the vendor's published command contract.
///
/// The vendor sends every one of these to the **right** temple only. We take that to mean the glasses
/// put the page on both lenses themselves, which the vendor's material does not say.
enum EvenHubCommands {

    static let side = EvenSide.right
    static let flags = EvenFlags.request

    /// Published as `heartbeatDelayAfterAckMs` and `evenhub_text_page.heartbeat_interval_ms`: counted
    /// from the answer to the page's creation, then from each heartbeat's. Updates do not extend it.
    static let heartbeatInterval: TimeInterval = 5
    /// Published as `commandTimeoutMs`.
    static let commandTimeout: TimeInterval = 3
    /// Published on `textContainer.content`: what a page may be created or rebuilt with, in UTF-8 bytes.
    static let maximumPageTextBytes = 999
    /// Published on `updateText.content`: what one update may hold, in UTF-8 bytes.
    static let maximumUpdateTextBytes = 1_999

    enum Kind: String, CaseIterable, Sendable {
        case createPage, updateText, rebuildPage, shutDownPage, heartbeat

        fileprivate var wire: Wire {
            switch self {
            case .createPage:
                return Wire(command: 0, field: 3, reply: 1, replyField: 4, resultField: 1, success: 0)
            case .updateText:
                return Wire(command: 5, field: 9, reply: 6, replyField: 10, resultField: 1, success: 8)
            case .rebuildPage:
                return Wire(command: 7, field: 7, reply: 8, replyField: 8, resultField: 1, success: 6)
            case .shutDownPage:
                return Wire(command: 9, field: 11, reply: 10, replyField: 12, resultField: 1, success: 10)
            case .heartbeat:
                return Wire(command: 12, field: 14, reply: 13, replyField: 15, resultField: 2, success: 12)
            }
        }
    }

    fileprivate struct Wire {
        let command: UInt64
        let field: UInt64
        let reply: UInt64
        let replyField: UInt64
        let resultField: UInt64
        let success: UInt64
    }

    // MARK: - Requests

    /// Puts a page up. Text past ``maximumPageTextBytes`` is left off; an update can carry more.
    /// - Parameter brightness: an `EvenTextBrightness` level. Nil leaves it to the glasses.
    static func createPage(_ page: EvenHubPage, text: String, brightness: Int? = nil, magic: UInt8) -> [UInt8] {
        let body = container(page, text: text, brightness: brightness) + EvenWire.number(5, EvenHubPage.widgetID)
            + EvenWire.number(7, UInt64(page.session), evenIfZero: true)
        return payload(.createPage, body, magic: magic)
    }

    /// Replaces the page's layout, keeping the page.
    static func rebuildPage(_ page: EvenHubPage, text: String, brightness: Int? = nil, magic: UInt8) -> [UInt8] {
        payload(.rebuildPage, container(page, text: text, brightness: brightness), magic: magic)
    }

    /// Replaces the text. Text past ``maximumUpdateTextBytes`` is left off, and no text is sent as blank.
    /// - Parameter brightness: an `EvenTextBrightness` level. Nil keeps the page's.
    static func updateText(_ page: EvenHubPage, text: String, brightness: Int? = nil, magic: UInt8) -> [UInt8] {
        let fitted = EvenHubText.orBlank(EvenHubText.fitted(text, maximumBytes: maximumUpdateTextBytes))
        var body = EvenWire.number(1, EvenHubPage.containerID)
        body += EvenWire.text(2, page.containerName)
        body += EvenWire.number(4, UInt64(fitted.utf8.count))
        body += EvenWire.text(5, fitted)
        if let brightness { body += EvenWire.number(6, UInt64(EvenTextBrightness.clamped(brightness)), evenIfZero: true) }
        return payload(.updateText, body, magic: magic)
    }

    /// Takes the page down at once (the contract's exit mode 0, which asks the wearer nothing).
    static func shutDownPage(magic: UInt8) -> [UInt8] { payload(.shutDownPage, [], magic: magic) }

    static func heartbeat(magic: UInt8) -> [UInt8] { payload(.heartbeat, [], magic: magic) }

    private static func payload(_ kind: Kind, _ body: [UInt8], magic: UInt8) -> [UInt8] {
        EvenWire.number(1, kind.wire.command, evenIfZero: true) + EvenWire.number(2, UInt64(magic))
            + EvenWire.bytes(kind.wire.field, body)
    }

    /// The container count, then the one text container, which also takes the temple input.
    private static func container(_ page: EvenHubPage, text: String, brightness: Int?) -> [UInt8] {
        var out = EvenWire.number(1, EvenHubPage.x)
        out += EvenWire.number(2, EvenHubPage.y)
        out += EvenWire.number(3, EvenHubPage.width)
        out += EvenWire.number(4, EvenHubPage.height)
        out += EvenWire.number(8, EvenHubPage.padding)
        out += EvenWire.number(9, EvenHubPage.containerID)
        out += EvenWire.text(10, page.containerName)
        out += EvenWire.number(11, 1)
        out += EvenWire.text(12, EvenHubText.fitted(text, maximumBytes: maximumPageTextBytes))
        if let brightness { out += EvenWire.number(14, UInt64(EvenTextBrightness.clamped(brightness)), evenIfZero: true) }
        return EvenWire.number(1, 1) + EvenWire.bytes(3, out)
    }

    // MARK: - Answers

    enum Reply: Equatable, Sendable {
        case accepted
        case refused(code: UInt64)
    }

    /// What the glasses said to one request, or nil for anything that is not its answer.
    static func classify(_ message: EvenMessage, kind: Kind, magic: UInt8) -> Reply? {
        let wire = kind.wire
        guard message.service == EvenService.evenHub, message.resultCode == 0, !message.isNotification,
              let root = EvenWire.Message(message.payload), root.number(2) == .value(UInt64(magic)),
              let command = root.numberOrZero(1),
              // Some firmware answers a heartbeat with the request's own command number. The contract
              // records it, for this command only.
              command == wire.reply || (kind == .heartbeat && command == wire.command),
              root.numbers.filter({ $0 >= 3 }) == [wire.replyField],
              let body = root.message(wire.replyField),
              let result = body.numberOrZero(wire.resultField) else { return nil }
        return result == wire.success ? .accepted : .refused(code: result)
    }
}

/// Text cut to the glasses' limits, which count UTF-8 bytes. A character is never split.
enum EvenHubText {

    /// What a lens with nothing on it shows. Empty text is never sent.
    static let blank = " "

    static func orBlank(_ text: String) -> String { text.isEmpty ? blank : text }

    /// The text as a page takes it: within the most one update may hold, with a space on every empty
    /// row that has another after it. Nil when there is nothing to show. Doing it twice changes nothing.
    static func forLens(_ text: String?) -> String? {
        var padded = ""
        var rowIsEmpty = true
        for character in (text ?? "").replacingOccurrences(of: "\0", with: "") {
            if character.isNewline, rowIsEmpty { padded += blank }
            padded.append(character)
            rowIsEmpty = character.isNewline
        }
        let fitted = Self.fitted(padded, maximumBytes: EvenHubCommands.maximumUpdateTextBytes)
        return fitted.isEmpty ? nil : fitted
    }

    /// The whole text in pieces of at most `maximumBytes`, broken after a line where one ends in the
    /// piece, else after a space, else between characters. Joined, the pieces are the text again,
    /// less any NUL, which the glasses do not take.
    static func split(_ text: String, maximumBytes: Int) -> [String] {
        guard maximumBytes > 0 else { return [] }
        let characters = Array(text.replacingOccurrences(of: "\0", with: ""))
        var pieces: [String] = []
        var start = 0
        while start < characters.count {
            var end = start
            var size = 0
            var afterLine: Int?
            var afterSpace: Int?
            while end < characters.count {
                let character = characters[end]
                let length = character.utf8.count
                if size + length > maximumBytes { break }
                size += length
                end += 1
                if character.isNewline { afterLine = end } else if character == " " { afterSpace = end }
            }
            if end == start {
                // One character longer than the whole limit: nothing can carry it.
                start += 1
                continue
            }
            if end < characters.count { end = afterLine ?? afterSpace ?? end }
            pieces.append(String(characters[start..<end]))
            start = end
        }
        return pieces
    }

    /// As much of the start of the text as fits.
    static func fitted(_ text: String, maximumBytes: Int) -> String {
        split(text, maximumBytes: maximumBytes).first ?? ""
    }
}
