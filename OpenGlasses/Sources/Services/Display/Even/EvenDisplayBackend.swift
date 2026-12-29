import Foundation
#if !AVENKIN_PHONE_ONLY
import Combine
import UIKit

/// The HUD on Even G2 glasses (Plans AH, OP): a screen becomes lines of text (`EvenScreenRenderer`),
/// and `EvenSession` puts the text on the lens. The link belongs to the session, which the glasses
/// screens and the session card share: nothing here disconnects it.
@MainActor
final class EvenDisplayBackend: GlassesDisplayBackend {

    var onItemSelected: ((LensPressToken) -> Void)?
    var onTransportError: ((Error) -> Void)?
    /// The lens can be drawn again, and nothing of ours is on its way to it.
    var onReady: (() -> Void)?

    private let session: EvenSession
    private let isInForeground: @MainActor () -> Bool
    private var observations = Set<AnyCancellable>()
    /// Sends under way. Their own errors say a lost link.
    private var sending = 0
    /// Something of ours is on the lens.
    private var showing = false
    /// Item ids of the last interactive screen, in rendered (numbered) order: "select N" resolves
    /// through this.
    private(set) var currentItemIds: [String] = []
    /// `HUDScreen.pressRevision` of that screen (Plan NC §2).
    private var currentRevision: UInt64 = 0

    init(session: EvenSession? = nil,
         isInForeground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState != .background }) {
        self.session = session ?? .shared
        self.isInForeground = isInForeground
        self.session.ready.sink { [weak self] in
            guard let self, self.sending == 0 else { return }
            self.onReady?()
        }.store(in: &observations)
        self.session.lost.sink { [weak self] in
            guard let self, self.showing, self.sending == 0 else { return }
            self.resetAfterError()
            self.onTransportError?(GlassesDisplayError.sessionUnavailable)
        }.store(in: &observations)
    }

    // MARK: - GlassesDisplayBackend

    var isAvailable: Bool { session.hasRememberedPair }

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
        currentRevision = screen.pressRevision
    }

    /// Blanks the lens. With no link there is nothing on it, and none is made for this.
    func clear() async throws {
        resetAfterError()
        try await session.show(nil)
    }

    func shutdown() async {
        // The glasses may still be the chosen ones, so the link stays up.
        resetAfterError()
        session.takePageDown()
    }

    /// A failed send leaves the link alone: the session has already ended it if it is broken.
    func resetAfterError() {
        showing = false
        currentItemIds = []
    }

    /// Select the N-th rendered item (1-based, matching the numbered labels).
    func selectItem(index: Int) {
        guard index >= 1, index <= currentItemIds.count else { return }
        onItemSelected?(LensPressToken(revision: currentRevision, itemID: currentItemIds[index - 1]))
    }

    // MARK: - Pipeline

    /// Connects the remembered pair if nothing has tried to since the app started, and returns once
    /// pages can be drawn. After a disconnect, a failure or a drop it throws at once: connecting again
    /// is the wearer's press or the session's own few tries, or every frame would be another attempt.
    func start() async throws {
        guard isAvailable else { throw GlassesDisplayError.noDisplay }
        if session.phase == .idle {
            // Bluetooth answers this app only while it is open, so an attempt now would be wasted.
            guard isInForeground() else { throw GlassesDisplayError.sessionUnavailable }
            session.connectRemembered()
        }
        do {
            try await session.waitUntilReady()
        } catch {
            throw Self.displayError(error)
        }
    }

    private func push(_ frame: EvenFrame) async throws {
        let text = frame.pageText
        guard !text.isEmpty else { return try await clear() }
        sending += 1
        defer { sending -= 1 }
        try await start()
        do {
            try await session.show(text)
        } catch {
            throw Self.displayError(error)
        }
        showing = true
    }

    private static func displayError(_ error: Error) -> GlassesDisplayError {
        switch error as? EvenShowFailure {
        case .notShown?: return .displayDidNotStart
        case .notConnected?, nil: return .sessionUnavailable
        }
    }
}

extension EvenSession {
    /// The one session: a second would open a second link to the same glasses.
    static let shared = EvenSession(
        transport: EvenBLETransport(), store: .app,
        isDisplayInUse: { Config.glassesDisplayChoice == .evenG2 },
        isInForeground: { UIApplication.shared.applicationState != .background })
}

extension EvenPairStore {
    static let app = EvenPairStore(
        load: {
            guard let left = Config.evenLeftPeripheralID.flatMap(UUID.init(uuidString:)),
                  let right = Config.evenRightPeripheralID.flatMap(UUID.init(uuidString:)) else { return nil }
            return EvenRememberedPair(left: left, right: right, serialTail: Config.evenPairSerialTail)
        },
        save: { pair in
            Config.evenLeftPeripheralID = pair?.left.uuidString
            Config.evenRightPeripheralID = pair?.right.uuidString
            Config.evenPairSerialTail = pair?.serialTail
        })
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

    /// The remembered pair: a CoreBluetooth peripheral identifier for each temple, local to this
    /// iPhone. Both are needed.
    static var evenLeftPeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "evenLeftPeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "evenLeftPeripheralID") }
    }

    static var evenRightPeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "evenRightPeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "evenRightPeripheralID") }
    }

    /// The last four characters of the pair's serial number, which is what the wearer picked it by.
    /// The whole of it is never stored.
    static var evenPairSerialTail: String? {
        get { UserDefaults.standard.string(forKey: "evenPairSerialTail") }
        set { UserDefaults.standard.set(newValue, forKey: "evenPairSerialTail") }
    }

    static var evenPairingConfigured: Bool { evenLeftPeripheralID != nil && evenRightPeripheralID != nil }
}
