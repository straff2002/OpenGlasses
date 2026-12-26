import AVFoundation
import Combine
import UIKit

/// A Bluetooth audio device the phone's audio session can see: its advertised name, and what kind of
/// port it is. Nothing else is read from it.
struct BluetoothAudioPort: Equatable, Hashable, Sendable {
    let name: String
    let type: AVAudioSession.Port

    static func isBluetooth(_ type: AVAudioSession.Port) -> Bool {
        MicRoutePolicy.containsBluetoothMic([type]) || MicRoutePolicy.containsBluetoothOutput([type])
    }
}

/// Glasses that reach the app as a Bluetooth headset and nothing more (Plan MF P0): Google's
/// eyewear, Ray-Ban Meta Audio, and any other pair with no link of its own to us.
///
/// A reading of its own, published beside the Meta link and never into it. Only the link state
/// Meta's SDK reports says "connected" (`GlassesConnectionSnapshot`); a Bluetooth name says that
/// somebody can talk through the glasses, which is all these glasses offer.
enum AudioGlassesPresence: Equatable, Sendable {
    case none
    case audioOnly(portName: String)

    /// - Parameters:
    ///   - ports: the Bluetooth devices the audio session can see.
    ///   - chosenName: the pair the wearer said is theirs, for glasses whose name says nothing.
    ///   - metaLinkConnected: Meta's link is up. Those glasses are audio devices too, and are more
    ///     than voice, so nothing here is said about them.
    static func resolve(ports: [BluetoothAudioPort], chosenName: String?,
                        metaLinkConnected: Bool) -> AudioGlassesPresence {
        guard !metaLinkConnected else { return .none }
        if let chosenName, ports.contains(where: { $0.name == chosenName }) {
            return .audioOnly(portName: chosenName)
        }
        guard let port = ports.first(where: { MicRoutePolicy.looksLikeGlasses(portName: $0.name) }) else {
            return .none
        }
        return .audioOnly(portName: port.name)
    }

    var portName: String? {
        guard case .audioOnly(let name) = self else { return nil }
        return name
    }

    /// The devices to offer as "these are my glasses": each name once, in the order seen, with the
    /// remembered pair kept in the list while it is away so the answer can still be seen.
    static func candidates(ports: [BluetoothAudioPort], chosenName: String?) -> [String] {
        var names: [String] = []
        for name in ports.map(\.name) + [chosenName].compactMap({ $0 }) where !names.contains(name) {
            names.append(name)
        }
        return names
    }
}

/// What a support report says about voice-only glasses: whether a pair is in view, how it was known,
/// and which kinds of port it offers. Fixed words only. The name itself is left out, because people
/// name their devices after themselves.
struct AudioGlassesReportRecord: Equatable, Sendable {
    enum Known: String, Sendable {
        case byName = "known by name"
        case picked = "picked by the wearer"
    }

    enum Port: String, CaseIterable, Sendable {
        case handsFree = "hands-free"
        case leAudio = "LE Audio"
        case playback = "playback only"

        init?(_ type: AVAudioSession.Port) {
            switch type {
            case .bluetoothHFP, .headsetMic: self = .handsFree
            case .bluetoothLE: self = .leAudio
            case .bluetoothA2DP: self = .playback
            default: return nil
            }
        }
    }

    var known: Known?
    var ports: [Port] = []

    /// Nil when there is nothing to say: voice-only glasses aren't chosen and none are in view.
    init?(ports seen: [BluetoothAudioPort], chosenName: String?, familyChosen: Bool, metaLinkConnected: Bool) {
        let presence = AudioGlassesPresence.resolve(ports: seen, chosenName: chosenName,
                                                    metaLinkConnected: metaLinkConnected)
        guard let name = presence.portName else {
            if familyChosen { return }
            return nil
        }
        known = name == chosenName ? .picked : .byName
        let kinds = seen.filter { $0.name == name }.compactMap { Port($0.type) }
        ports = Port.allCases.filter(kinds.contains)
    }

    var line: String {
        guard let known else { return "Voice-only glasses: none in view" }
        return "Voice-only glasses: in view, " + ([known.rawValue] + ports.map(\.rawValue)).joined(separator: ", ")
    }
}

/// The Bluetooth audio devices in view, kept current for the screens that word them.
///
/// Reads both directions. While the app waits on the phone's own mic it doesn't allow hands-free
/// devices, so the glasses aren't among the available inputs then; they are still the output.
@MainActor
final class BluetoothAudioPortMonitor: ObservableObject {
    static let shared = BluetoothAudioPortMonitor()

    @Published private(set) var ports: [BluetoothAudioPort] = []

    private let read: @MainActor () -> [BluetoothAudioPort]
    private var observers: Set<AnyCancellable> = []

    init(center: NotificationCenter = .default, read: (@MainActor () -> [BluetoothAudioPort])? = nil) {
        self.read = read ?? Self.readSession
        center.publisher(for: AVAudioSession.routeChangeNotification)
            .merge(with: center.publisher(for: UIApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            .store(in: &observers)
        refresh()
    }

    func refresh() {
        let next = read()
        if next != ports { ports = next }
    }

    private static func readSession() -> [BluetoothAudioPort] {
        let session = AVAudioSession.sharedInstance()
        var seen: [BluetoothAudioPort] = []
        for port in (session.availableInputs ?? []) + session.currentRoute.outputs
        where BluetoothAudioPort.isBluetooth(port.portType) {
            let entry = BluetoothAudioPort(name: port.portName, type: port.portType)
            if !seen.contains(entry) { seen.append(entry) }
        }
        return seen
    }
}

extension Config {
    /// The Bluetooth name of the pair the wearer picked as their voice-only glasses. Kept on this
    /// phone only; never logged and never in a report, because people name their devices after
    /// themselves.
    static var voiceOnlyGlassesName: String? {
        get { UserDefaults.standard.string(forKey: "voiceOnlyGlassesName") }
        set { UserDefaults.standard.set(newValue, forKey: "voiceOnlyGlassesName") }
    }

    /// The Bluetooth audio name of the wearer's EYEVUE glasses (Plan OZ): the name they were paired by,
    /// or the device the wearer picked where iOS calls them something else. Kept as the name above is.
    static var eyevueGlassesName: String? {
        get { UserDefaults.standard.string(forKey: "eyevueGlassesName") }
        set { UserDefaults.standard.set(newValue, forKey: "eyevueGlassesName") }
    }

    /// The picked pair's audio name, for the chosen glasses whose name doesn't say "glasses". The
    /// microphone route reads this, so such a pair is still the glasses' mic.
    static var chosenGlassesPortName: String? {
        switch GlassesFamily.chosen {
        case .voiceOnly: return voiceOnlyGlassesName
        case .eyevue: return eyevueGlassesName
        case .meta, .heyCyan, .rokid, .even: return nil
        }
    }
}
