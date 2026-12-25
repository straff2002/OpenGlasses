import Foundation

/// What a tester's support report says about HeyCyan glasses (Plan OC P2). We own no pair, so this
/// section is how a hardware run comes back to us.
///
/// Every value is something the glasses or the app produced: version and hardware strings the
/// glasses report about themselves, readings, counts, timings, typed failure reasons, and the frame
/// log, which is hex and fixed notes with photo, audio and hotspot contents already withheld
/// (`HeyCyanFrameLog`). Never the advertised name, the peripheral identifier, a serial number or a
/// Bluetooth address, and `HeyCyanReport.lines(for:)` withholds anything shaped like one anyway.
/// Kept in memory only.

/// How the last connect ended, the wearer's or the app's own.
enum HeyCyanConnectOutcome: String, Equatable, Sendable {
    case inProgress
    case ready
    case notThisFamily
    /// The link went down before the opening requests finished.
    case droppedBeforeReady
    /// The wearer disconnected.
    case disconnectedByWearer
    /// The link went down after it was ready.
    case droppedAfterReady
}

/// How the lock state was learnt.
enum HeyCyanLockSource: String, Equatable, Sendable {
    /// No control reply yet: the lock is not known.
    case notYet
    /// From the glasses' reply to an ordinary request (the opening sequence or a photo).
    case reply
    /// From the reply to a "Check again".
    case checkAgain
}

/// One photo attempt, from the check screen or the app's camera.
struct HeyCyanCaptureAttempt: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case photo(bytes: Int)
        /// A typed reason: a `HeyCyanCaptureError` case name, never an error's text.
        case failed(reason: String)
    }

    let quality: UInt8
    let strategy: String
    /// Photo blocks the glasses announced, when any block arrived.
    let blocks: Int?
    let seconds: Double
    let outcome: Outcome
}

/// The last attempts, oldest first, capped.
struct HeyCyanCaptureAttemptLog: Equatable, Sendable {
    static let capacity = 10
    private(set) var attempts: [HeyCyanCaptureAttempt] = []

    mutating func record(_ attempt: HeyCyanCaptureAttempt) {
        attempts.append(attempt)
        if attempts.count > Self.capacity { attempts.removeFirst(attempts.count - Self.capacity) }
    }
}

/// Everything the section prints, read off the session in one go.
struct HeyCyanReportRecord: Equatable, Sendable {
    /// The camera in this run is these glasses' (false: chosen, but the camera follows at the next
    /// launch).
    var cameraIsTheseGlasses: Bool
    var phase: HeyCyanLinkPhase
    var lock: HeyCyanLockState
    var lockSource: HeyCyanLockSource
    var lockChecks: Int
    var version: HeyCyanVersion?
    var deviceInformation: String?
    var battery: HeyCyanBattery?
    var modelByte: UInt8?
    var maximumWriteLength: Int?
    var writeType: String?
    var lastConnect: HeyCyanConnectOutcome?
    var captures: [HeyCyanCaptureAttempt]
    var frameLog: [HeyCyanFrameLog.Entry]
    var bluetooth = HeyCyanBluetoothState.unknown
    /// Attempts the wearer pressed, and those the app made by itself after a loss.
    var connectsPressed = 0
    var ownAttempts = 0
    /// Of the opening requests sent on the last link that opened, how many got any reply.
    var openingSent = 0
    var openingAnswered = 0
    /// Writes the glasses refused since the app started, and the last one's error code.
    var failedWrites = 0
    var lastWriteError: Int? = nil
    /// These glasses held by iOS outside this app when the last scan started. Nil before a scan.
    var heldByOthers: Int? = nil
}

enum HeyCyanReport {

    /// How many frame log lines the report carries, newest last.
    static let frameLogLines = 80

    static func lines(for record: HeyCyanReportRecord?) -> [String] {
        guard let record else { return [] }
        var lines = ["HeyCyan glasses"]
        lines.append("Camera in this run: " + (record.cameraIsTheseGlasses ? "these glasses" : "not these glasses until the next launch"))
        lines.append("Link: \(record.phase.rawValue); last connect: \(record.lastConnect?.rawValue ?? "none")")
        lines.append("Connects pressed: \(record.connectsPressed); reconnects tried by the app: \(record.ownAttempts)")
        lines.append("Bluetooth: \(record.bluetooth.rawValue)")
        if let held = record.heldByOthers {
            lines.append("Glasses already connected to this iPhone outside this app when the last scan started: \(held)")
        }
        lines.append("Opening requests answered: "
                     + (record.openingSent == 0 ? "none sent" : "\(record.openingAnswered) of \(record.openingSent)"))
        lines.append("Lock: \(record.lock.rawValue), learnt from: \(record.lockSource.rawValue); checks pressed: \(record.lockChecks)")
        if let version = record.version {
            lines.append("Bluetooth firmware: \(version.bluetoothFirmware); hardware: \(version.bluetoothHardware)")
            lines.append("Wi-Fi firmware: \(version.wiFiFirmware); hardware: \(version.wiFiHardware)"
                         + (version.isTruncated ? " (truncated)" : ""))
        } else {
            lines.append("Version: not read")
        }
        if let info = record.deviceInformation, !info.isEmpty {
            lines.append("Device information: \(info)")
        }
        if let battery = record.battery {
            lines.append("Battery: \(battery.level)" + (battery.isCharging == true ? ", charging" : "")
                         + (battery.isPlausible ? "" : " (implausible)"))
        }
        lines.append("Model byte: " + (record.modelByte.map { String(format: "%02x", $0) } ?? "not read"))
        if let length = record.maximumWriteLength {
            lines.append("Write length: \(length) bytes, \(record.writeType ?? "unknown type")")
        } else {
            lines.append("Write length: not negotiated")
        }
        lines.append("Failed writes: \(record.failedWrites)" + (record.lastWriteError.map { ", last error \($0)" } ?? ""))
        lines.append("Photo attempts (\(record.captures.count)):")
        for attempt in record.captures {
            let seconds = String(format: "%.1f s", attempt.seconds)
            let blocks = attempt.blocks.map { "\($0) blocks" } ?? "no blocks"
            switch attempt.outcome {
            case .photo(let bytes):
                lines.append("- quality \(attempt.quality), \(attempt.strategy): \(bytes) bytes, \(blocks), \(seconds)")
            case .failed(let reason):
                lines.append("- quality \(attempt.quality), \(attempt.strategy): failed \(reason), \(blocks), \(seconds)")
            }
        }
        let log = record.frameLog.suffix(frameLogLines)
        lines.append("Frame log (last \(log.count)):")
        for entry in log {
            lines.append(String(format: "%.2f ", entry.at) + entry.direction.rawValue + " " + entry.text)
        }
        return lines.map(withholdIdentifiers)
    }

    // MARK: - Identifiers

    private static let patterns: [NSRegularExpression] = [
        // A UUID, as a peripheral identifier or a 128-bit service is printed.
        #"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#,
        // A Bluetooth or Wi-Fi address: six bytes joined by colons or dashes.
        // Not an IPv4 pattern: firmware versions are often four dotted numbers, and the glasses'
        // address only ever arrives in the long control replies the frame log already withholds.
        #"\b[0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5}\b"#,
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
