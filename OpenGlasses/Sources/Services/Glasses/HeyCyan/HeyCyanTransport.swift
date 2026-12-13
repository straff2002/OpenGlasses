import Foundation

/// What the link tells the session. Plain values, so a fake transport can play them back.
enum HeyCyanTransportEvent: Equatable {
    case connecting
    case connected
    /// The serial service was found, the notify characteristic subscribed and discovery settled.
    case serialChannelReady(writeType: HeyCyanWriteQueue.WriteType, maximumWriteLength: Int)
    /// Connected, but no serial service: not this protocol family.
    case serialServiceMissing
    /// Device Information `2A26` / `2A27` / `2A28`, as far as they were readable.
    case deviceInformation(firmware: String?, hardware: String?, software: String?)
    /// The service UUIDs discovered, for the frame log.
    case services([String])
    case disconnected(reason: String?)
}

/// The seam between the HeyCyan session and CoreBluetooth (Plan IG P2). `HeyCyanBLETransport` is the
/// production edge; tests use a recording fake.
///
/// Contract: connect and disconnect happen only when the wearer asks (no automatic reconnect); the
/// notify characteristic is subscribed before ``serialChannelReady`` is reported, and nothing is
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
