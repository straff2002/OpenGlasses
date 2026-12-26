import Foundation

/// One photo attempt, from Glasses check or the app's camera.
struct EyevueCaptureAttempt: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case photo(bytes: Int)
        /// An `EyevueCaptureError` case name, never an error's text.
        case failed(reason: String)
    }

    let blocks: Int
    let seconds: Double
    let outcome: Outcome
}

/// Everything the support report says about EYEVUE glasses, read off the session in one go (Plan OZ). We own no
/// pair, so this is how a hardware run comes back to us. Readings, counts, typed reasons and the frame log: never
/// the glasses' name, their identifier or a Bluetooth address. Kept in memory only.
struct EyevueReportRecord: Equatable, Sendable {
    /// False: chosen, but the camera follows at the next launch.
    var cameraIsTheseGlasses: Bool
    var phase = EyevueLinkPhase.idle
    var lastConnect: EyevueConnectOutcome?
    var bluetooth = EyevueBluetoothState.unknown
    var connectsPressed = 0
    var ownAttempts = 0
    var heldByOthers: Int?
    var openingSent = 0
    var openingAnswered = 0
    var versions: EyevueVersions?
    var project: String?
    var abilities: UInt32?
    var battery: EyevueBattery?
    var photoChannel: Bool?
    var failedWrites = 0
    var lastWriteError: Int?
    var microphonePackets = 0
    var microphoneDecoded = 0
    var captures: [EyevueCaptureAttempt] = []
    var frameLog: [HeyCyanFrameLog.Entry] = []
}

enum EyevueReport {
    static let frameLogLines = 80

    static func lines(for record: EyevueReportRecord?) -> [String] {
        guard let record else { return [] }
        var lines = ["EYEVUE glasses:"]
        lines.append("Camera in this run: " + (record.cameraIsTheseGlasses ? "these glasses" : "another, until the next launch"))
        lines.append("Link: \(record.phase.rawValue), last connect \(record.lastConnect?.rawValue ?? "none")")
        lines.append("Bluetooth: \(record.bluetooth.rawValue)")
        lines.append("Connects: \(record.connectsPressed) pressed, \(record.ownAttempts) by the app")
        if let held = record.heldByOthers { lines.append("Held by another app at the last scan: \(held)") }
        lines.append("Opening requests: \(record.openingAnswered) of \(record.openingSent) answered")
        if let versions = record.versions {
            lines.append("Versions: Bluetooth \(versions.bluetooth), camera \(versions.cameraProcessor), device \(versions.device)")
        } else {
            lines.append("Versions: not read")
        }
        lines.append("Project: \(record.project ?? "not read")")
        lines.append("Abilities: " + (record.abilities.map { String(format: "%08x", $0) } ?? "not read"))
        if let battery = record.battery {
            lines.append("Battery: \(battery.level)" + (battery.isCharging ? ", charging" : ""))
        }
        lines.append("Photo channel: " + (record.photoChannel.map { $0 ? "open" : "missing" } ?? "not reached"))
        lines.append("Failed writes: \(record.failedWrites)" + (record.lastWriteError.map { ", last error \($0)" } ?? ""))
        lines.append("Microphone check: \(record.microphonePackets) packets, \(record.microphoneDecoded) decoded")
        lines.append("Photo attempts (\(record.captures.count)):")
        for attempt in record.captures {
            let detail = "\(attempt.blocks) blocks, " + String(format: "%.1f s", attempt.seconds)
            switch attempt.outcome {
            case .photo(let bytes): lines.append("- \(bytes) bytes, \(detail)")
            case .failed(let reason): lines.append("- failed \(reason), \(detail)")
            }
        }
        let log = record.frameLog.suffix(frameLogLines)
        lines.append("Frame log (last \(log.count)):")
        lines += log.map { String(format: "%.2f ", $0.at) + $0.direction.rawValue + " " + $0.text }
        return lines.map(HeyCyanReport.withholdIdentifiers)
    }
}
