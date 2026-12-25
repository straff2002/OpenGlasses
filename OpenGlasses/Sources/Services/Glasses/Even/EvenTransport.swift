import Foundation

/// Whether this iPhone's Bluetooth can be used, as the screens and the support report say it.
enum EvenBluetoothState: String, CaseIterable, Equatable, Sendable {
    /// Nothing has asked yet. Asking is what makes iOS put its permission question up, so it waits
    /// for the first scan or connect.
    case notAsked
    case ready
    case off
    /// The wearer hasn't allowed this app to use Bluetooth.
    case notAllowed
    case unsupported

    /// Neither a scan nor a connect can work until the wearer changes something.
    var isBlocked: Bool {
        switch self {
        case .notAsked, .ready: return false
        case .off, .notAllowed, .unsupported: return true
        }
    }
}

/// How packets are written, decided by what the glasses' write characteristic offers. The raw names
/// are stable: the support report prints them.
enum EvenWriteType: String, Equatable, Sendable {
    /// One packet at a time, each acknowledged by the link before the next.
    case withResponse
    /// Paced by CoreBluetooth's own flow control; nothing is acknowledged.
    case withoutResponse
}

/// What the Bluetooth edge tells the session. It knows characteristics and bytes, never what they mean.
enum EvenTransportEvent: Equatable, Sendable {
    case bluetooth(EvenBluetoothState)
    /// Something seen in the scan, whatever it is. Never logged: it carries a name and maybe a serial.
    case sighted(peripheral: UUID, name: String?, manufacturerData: [UInt8]?)
    /// The scan ended without being asked to: the app left the foreground.
    case scanStopped
    /// How many temples iOS already held a link to when the scan started, this app's own not counted.
    /// They don't advertise, so the scan can't find them.
    case heldByOthers(Int)
    case leftForeground
    case returnedToForeground
    /// What a temple's writes will use. Comes before its `serviceFound`.
    case writeType(EvenSide, EvenWriteType)
    case temple(EvenSide, EvenSessionMachine.TempleEvent, generation: Int)
}

/// The Bluetooth edge of an Even G2 session, so that tests can stand in for it.
///
/// A temple event carries the generation its link was opened with, and never one from a link that has
/// been closed.
@MainActor
protocol EvenTransport: AnyObject {
    var onEvent: ((EvenTransportEvent) -> Void)? { get set }

    func startScan()
    func stopScan()
    /// Connect one temple. Any link that side already had is dropped first.
    func connect(_ side: EvenSide, peripheral: UUID, generation: Int)
    func discover(_ side: EvenSide)
    func subscribe(_ side: EvenSide)
    /// Write the packets in order, then say `written` once, or `writeFailed` at the first that fails.
    func write(_ write: EvenWrite, generation: Int)
    /// Drop the link. Nothing more is said about it.
    func disconnect(_ side: EvenSide)
}
