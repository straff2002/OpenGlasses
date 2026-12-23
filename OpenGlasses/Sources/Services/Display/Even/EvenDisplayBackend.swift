import Foundation

/// Transport seam for the EVEN backend: real CoreBluetooth (`EvenBLETransport`) in
/// production, a packet-recording mock in tests. Mirrored frames go to both lenses
/// (L/R policy decided: same frame both sides — the G2 is a binocular display).
@MainActor
protocol EvenTransporting: AnyObject {
    var isConnected: Bool { get }
    func connect() async throws
    func disconnect()
    /// Write one encoded render packet to the rendering characteristic of both lenses.
    func sendRenderPacket(_ bytes: [UInt8]) async throws
    /// Notify-characteristic traffic (responses, temple-gesture events).
    var onEvent: (([UInt8]) -> Void)? { get set }
    var onDisconnect: ((Error?) -> Void)? { get set }
}

/// Plan AH — the first true second renderer: `HUDScreen`/content → `EvenFrame` →
/// framed packets → BLE. Everything up to the transport is deterministic and tested
/// against a mock.
#if !AVENKIN_PHONE_ONLY
@MainActor
final class EvenDisplayBackend: GlassesDisplayBackend {

    var onItemSelected: ((String) -> Void)?
    var onTransportError: ((Error) -> Void)?

    private let transport: EvenTransporting
    private var sequence: UInt8 = 0
    /// Item ids of the last interactive screen, in rendered (numbered) order — a future
    /// temple-gesture "select N" event resolves through this.
    private(set) var currentItemIds: [String] = []

    /// The page's name on the glasses. Plan OP P1: goes with `push(_:)`, when the session owns the page.
    private let page = EvenHubPage(session: 1)

    init(transport: EvenTransporting? = nil) {
        self.transport = transport ?? EvenBLETransport()
        self.transport.onDisconnect = { [weak self] error in
            self?.onTransportError?(error ?? GlassesDisplayError.sessionUnavailable)
        }
        self.transport.onEvent = { _ in
            // Temple-gesture format is unknown until capture logs exist (Phase 2);
            // events are surfaced for logging only. Selection meanwhile arrives via
            // `selectItem(index:)` (voice grammar / tests).
        }
    }

    // MARK: - GlassesDisplayBackend

    var isAvailable: Bool { Config.evenPairingConfigured }

    /// Plan KV §6: monochrome text cells. A screen's picture is never drawn here; the screen's
    /// text lines are, as before.
    var drawsPictures: Bool { false }

    func showContent(title: String?, body: String, icon: HUDIcon) async throws {
        try await push(EvenScreenRenderer.render(title: title, body: body, icon: icon))
        currentItemIds = []
    }

    func send(screen: HUDScreen) async throws {
        try await push(EvenScreenRenderer.render(screen: screen))
        currentItemIds = screen.items.map(\.id)
    }

    func clear() async throws {
        try await push(EvenScreenRenderer.clearFrame())
        currentItemIds = []
    }

    func shutdown() async {
        transport.disconnect()
        currentItemIds = []
    }

    func resetAfterError() {
        transport.disconnect()
        currentItemIds = []
    }

    /// Select the N-th rendered item (1-based, matching the numbered labels). Voice
    /// ("one", "two") and future temple-gesture parsing both land here.
    func selectItem(index: Int) {
        guard index >= 1, index <= currentItemIds.count else { return }
        onItemSelected?(currentItemIds[index - 1])
    }

    // MARK: - Pipeline

    /// Plan OP P1: replaced by the length the link negotiates.
    private static let assumedWriteLength = 244

    private func push(_ frame: EvenFrame) async throws {
        if !transport.isConnected {
            try await transport.connect()
        }
        // Plan OP P1: hand the text to the session (`EvenSessionMachine.Input.show`), which signs in,
        // creates the page before updating it, and keeps it alive. This builds the right commands and
        // does none of that.
        sequence = sequence == .max ? 1 : sequence + 1
        let text = frame.pageText
        let payload = text.isEmpty ? EvenHubCommands.shutDownPage(magic: sequence)
            : EvenHubCommands.updateText(page, text: text, magic: sequence)
        guard let packets = EvenPacket.fragments(service: EvenService.evenHub, flags: EvenHubCommands.flags,
                                                 sequence: sequence, payload: payload,
                                                 maximumWriteLength: Self.assumedWriteLength) else {
            throw GlassesDisplayError.sessionUnavailable
        }
        for packet in packets {
            try await transport.sendRenderPacket(packet.encoded())
        }
    }
}
#endif

// MARK: - Config

#if !AVENKIN_PHONE_ONLY
/// Which device family renders the HUD (Plan AH). Display only — camera/audio run on
/// their own services, so Meta camera + EVEN HUD is a working hybrid by construction.
enum DisplayBackendChoice: String, CaseIterable {
    case metaRayBan
    case evenG2
    case rokidRV101

    var displayName: String {
        switch self {
        case .metaRayBan: return "Ray-Ban Display"
        case .evenG2: return "EVEN G2"
        case .rokidRV101: return "Rokid RV101"
        }
    }
}
#endif

extension Config {
    #if !AVENKIN_PHONE_ONLY
    /// A new Rokid wearer has a display even before any Meta device has been seen.
    /// Preserve every explicit display choice, including mixed camera/HUD setups.
    static var defaultRokidDisplay: Bool { RokidSession.included && cameraBackend == .rokidRV101 }
    /// The same for Even G2 glasses, which are nothing but a display (Plan OP).
    static var defaultEvenDisplay: Bool { cameraBackend == .evenG2 }

    private static var defaultDisplayBackend: DisplayBackendChoice {
        if defaultRokidDisplay { return .rokidRV101 }
        return defaultEvenDisplay ? .evenG2 : .metaRayBan
    }

    static var displayBackend: DisplayBackendChoice {
        get {
            UserDefaults.standard.string(forKey: "displayBackend")
                .flatMap(DisplayBackendChoice.init(rawValue:)) ?? defaultDisplayBackend
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "displayBackend") }
    }
    #endif

    /// Persisted CoreBluetooth peripheral identifiers — left/right lenses are separate
    /// peripherals and both are paired. Single-lens degraded state: right may be nil.
    static var evenLeftPeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "evenLeftPeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "evenLeftPeripheralID") }
    }

    static var evenRightPeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "evenRightPeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "evenRightPeripheralID") }
    }

    static var evenPairingConfigured: Bool { evenLeftPeripheralID != nil }
}
