import Foundation

/// Whether this iPhone's Bluetooth can be used. The raw names are stable: the support report prints them.
enum HeyCyanBluetoothState: String, CaseIterable, Equatable, Sendable {
    case on
    case off
    /// The wearer hasn't allowed this app to use Bluetooth.
    case notAllowed
    case unsupported
    /// Nothing has asked yet, or iOS hasn't said.
    case unknown

    /// Neither a scan nor a connect can work until the wearer changes something.
    var isBlocked: Bool {
        switch self {
        case .on, .unknown: return false
        case .off, .notAllowed, .unsupported: return true
        }
    }

    /// The fixed reason the log gives for a link this state ended or never let start.
    var linkDownReason: String {
        switch self {
        case .off: return "Bluetooth is off"
        case .notAllowed: return "Bluetooth is not allowed"
        case .unsupported: return "Bluetooth is not supported"
        case .on, .unknown: return "Bluetooth went away"
        }
    }
}

/// What the link tells the session. Plain values, so a fake transport can play them back.
enum HeyCyanTransportEvent: Equatable {
    case bluetooth(HeyCyanBluetoothState)
    /// How many of these glasses iOS already held a link to when the scan started, this app's own not
    /// counted. They may not advertise, so the scan alone could miss them.
    case heldByOthers(Int)
    case leftForeground
    case returnedToForeground
    case connecting
    case connected
    /// The serial service was found, the notify characteristic subscribed and discovery settled.
    case serialChannelReady(writeType: HeyCyanWriteQueue.WriteType, maximumWriteLength: Int)
    /// Connected, but no serial service: not this protocol family. The transport has let the device go.
    case serialServiceMissing
    /// Device Information `2A26` / `2A27` / `2A28`, as far as they were readable.
    case deviceInformation(firmware: String?, hardware: String?, software: String?)
    /// The service UUIDs discovered, for the frame log.
    case services([String])
    /// The glasses refused a write: the error's code, never its text. Only writes with a response say.
    case writeFailed(code: Int)
    case disconnected(reason: String?)
}

/// The seam between the HeyCyan session and CoreBluetooth (Plan IG P2). `HeyCyanBLETransport` is the
/// production edge; tests use a recording fake.
///
/// Contract: the transport is passive. It connects and disconnects when told and never tries again by
/// itself; when a lost link is tried again is `HeyCyanReconnect`'s decision, carried out by the session.
/// It says nothing more about a link it was told to drop, however late the goodbye comes. The notify characteristic is subscribed before ``serialChannelReady`` is reported, and nothing is
/// written before it; ``write(frame:)`` takes whole frames and serialises their chunks.
@MainActor
protocol HeyCyanTransport: AnyObject {
    var onEvent: ((HeyCyanTransportEvent) -> Void)? { get set }
    /// One BLE notification from the notify characteristic, exactly as received.
    var onNotify: (([UInt8]) -> Void)? { get set }

    func connect(peripheralID: UUID)
    func disconnect()
    func write(frame: [UInt8])
}
