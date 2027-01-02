import Foundation

/// What a tester's support report says about Even G2 glasses. We own no pair, so this section is how a
/// hardware run comes back to us.
///
/// Every value is something the app produced: phases, typed outcomes, counts, timings, and the frame
/// log, which withholds page text itself (`EvenFrameLog`). Never the advertised name, a peripheral
/// identifier, a serial number or a Bluetooth address, and `EvenReport.lines(for:)` withholds anything
/// shaped like one anyway. Kept in memory only.

/// How the last connect ended.
enum EvenConnectOutcome: Equatable, Sendable {
    case none
    case inProgress
    case connected
    case disconnectedByWearer
    case failed(EvenFailure)

    var name: String {
        switch self {
        case .none: return "none"
        case .inProgress: return "inProgress"
        case .connected: return "connected"
        case .disconnectedByWearer: return "disconnectedByWearer"
        case .failed(let failure): return "\(failure.reason.rawValue), \(failure.side.rawValue) temple"
        }
    }
}

/// Everything the section prints, read off the session in one go.
struct EvenReportRecord: Equatable, Sendable {
    struct Temple: Equatable, Sendable {
        var phase: EvenTemplePhase
        var signIn: EvenSignInOutcome
        /// What one write may hold, once the service was found.
        var maximumWriteLength: Int?
        /// How its writes go out, once the service was found.
        var writeType: EvenWriteType? = nil
    }

    var phase: EvenLinkPhase
    var left: Temple
    var right: Temple
    /// Every attempt, the app's own included.
    var attempts: Int
    /// Those the app made by itself after a loss.
    var ownAttempts = 0
    var lastConnect: EvenConnectOutcome
    var isPageUp: Bool
    /// The chosen level, and whether the glasses refused to be given one.
    var textBrightness = EvenTextBrightness.standard
    var brightnessRefused = false
    /// The latest commands after sign-in, oldest first.
    var commands: [EvenCommandRecord]
    var frameLog: [EvenFrameLog.Entry]
    var bluetooth: EvenBluetoothState? = nil
    /// Temples iOS already held when the last scan started. Nil before a scan.
    var heldByOthers: Int? = nil
}

extension EvenReportRecord {
    init(machine: EvenSessionMachine, frameLog: EvenFrameLog) {
        func temple(_ side: EvenSide) -> Temple {
            let reading = machine.temple(side)
            return Temple(phase: reading.phase, signIn: reading.signIn, maximumWriteLength: reading.maximumWriteLength)
        }
        let outcome: EvenConnectOutcome
        switch machine.phase {
        case .idle: outcome = .none
        case .connecting, .preparing: outcome = .inProgress
        case .ready: outcome = .connected
        case .oneSideConnected, .disconnected:
            outcome = machine.failure.map(EvenConnectOutcome.failed) ?? .disconnectedByWearer
        }
        self.init(phase: machine.phase, left: temple(.left), right: temple(.right), attempts: machine.attempt,
                  lastConnect: outcome, isPageUp: machine.isPageUp, commands: machine.records,
                  frameLog: frameLog.entries)
        textBrightness = machine.brightness
        brightnessRefused = machine.brightnessRefused
    }
}

enum EvenReport {

    /// How many frame log lines the report carries, newest last.
    static let frameLogLines = 80

    static func lines(for record: EvenReportRecord?) -> [String] {
        guard let record else { return [] }
        var lines = ["Even G2 glasses"]
        lines.append("Link: \(record.phase.name); connects pressed: \(record.attempts - record.ownAttempts); last connect: \(record.lastConnect.name)")
        lines.append("Reconnects tried by the app: \(record.ownAttempts)")
        if let bluetooth = record.bluetooth { lines.append("Bluetooth: \(bluetooth.rawValue)") }
        if let held = record.heldByOthers {
            lines.append("Temples already connected to this iPhone outside this app when the last scan started: \(held), counted by the service ending 5450")
        }
        lines.append(line("Left", record.left))
        lines.append(line("Right", record.right))
        lines.append("Page up: " + (record.isPageUp ? "yes" : "no"))
        lines.append("Text brightness: \(record.textBrightness + 1) of \(EvenTextBrightness.levels.count)"
            + (record.brightnessRefused ? "; refused by the glasses" : ""))
        lines.append("Commands (last \(record.commands.count)):")
        for command in record.commands {
            lines.append("- \(command.kind.name): \(command.outcome.name), " + String(format: "%.2f s", command.seconds))
        }
        let log = record.frameLog.suffix(frameLogLines)
        lines.append("Frame log (last \(log.count)):")
        for entry in log {
            lines.append(String(format: "%.2f ", entry.at) + entry.direction.rawValue + " " + entry.text)
        }
        return lines.map(withholdIdentifiers)
    }

    private static func line(_ name: String, _ temple: EvenReportRecord.Temple) -> String {
        "\(name) temple: \(temple.phase.rawValue); sign-in: \(temple.signIn.rawValue); write length: "
            + (temple.maximumWriteLength.map { "\($0) bytes" } ?? "not known")
            + (temple.writeType.map { "; write type: \($0.rawValue)" } ?? "")
    }

    // MARK: - Identifiers

    private static let patterns: [NSRegularExpression] = [
        // A UUID, as a peripheral identifier or a 128-bit service is printed.
        #"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#,
        // A Bluetooth address: six bytes joined by colons or dashes.
        #"\b[0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5}\b"#,
        // A pair's serial number: 14 capitals and digits.
        #"\b[0-9A-Z]{14}\b"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// The line with anything shaped like an identifier replaced.
    static func withholdIdentifiers(_ line: String) -> String {
        var result = line
        for pattern in patterns {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                      withTemplate: "[withheld]")
        }
        return result
    }

    /// Whether a line still holds something shaped like an identifier. The tests' check.
    static func holdsIdentifier(_ line: String) -> Bool {
        patterns.contains { $0.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil }
    }
}
