import Foundation

/// What the link tells the session. Plain values, so a fake transport can play them back.
enum EyevueTransportEvent: Equatable {
    case bluetooth(EyevueBluetoothState)
    /// How many of these glasses iOS already held a link to when the scan started.
    case heldByOthers(Int)
    case leftForeground
    case returnedToForeground
    case connecting
    case connected
    /// The service UUIDs found, for the frame log and for naming another family.
    case services([String])
    /// The service is there and its notifications are on.
    case channelReady(photos: Bool)
    /// Connected, but not these glasses. The transport has let the device go.
    case serviceMissing
    /// The glasses refused a write: the error's code, never its text.
    case writeFailed(code: Int)
    case disconnected(reason: String?)
}

/// The seam between the EYEVUE session and CoreBluetooth. `EyevueBLETransport` is the production edge;
/// tests use a recording fake. The transport is passive, as `HeyCyanTransport` is: it connects and lets go
/// when told, and never tries again by itself.
@MainActor
protocol EyevueTransport: AnyObject {
    var onEvent: ((EyevueTransportEvent) -> Void)? { get set }
    /// One notification, exactly as received, and the channel it came on.
    var onNotify: ((EyevueChannel, [UInt8]) -> Void)? { get set }

    func connect(peripheralID: UUID)
    func disconnect()
    func write(frame: [UInt8])
}

/// Which glasses a connected device is, by its services. For the wearer who picked the wrong maker.
enum GlassesServiceHint {
    static func family(for services: [String]) -> GlassesFamily? {
        let found = Set(services.map { $0.uppercased() })
        if found.contains(EyevueGATT.service) { return .eyevue }
        if found.contains(HeyCyanDiscovery.serialService) { return .heyCyan }
        return nil
    }
}
