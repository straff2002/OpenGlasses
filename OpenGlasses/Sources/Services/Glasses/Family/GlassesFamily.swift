import Foundation

/// Which glasses this person has: the one answer every glasses screen reads (Plan OC P0).
///
/// A family is a way of connecting and a set of abilities, not a model: "Meta" is every pair that
/// reaches the app through Meta AI and its SDK; "HeyCyan" is every pair that speaks the HeyCyan
/// Bluetooth protocol and is connected by this app itself; "EYEVUE" is the same for another maker's
/// protocol (Plan OZ); "Rokid" is the Rokid Glasses (RV101),
/// which uses the optional Hi Rokid integration; "Even" is the Even G2, a display with no camera and
/// no speaker, connected by this app itself; "voice only" is every pair that is a Bluetooth headset to this iPhone and nothing
/// more to us, which is what Google's eyewear and Ray-Ban Meta Audio are today (Plan MF P0). Another
/// family (Google's once it has an iPhone SDK) is one more case and one more descriptor here; the
/// screens read the descriptor, not the case.
///
/// **Storage.** The answer is kept on the existing `cameraBackend` key through
/// `CameraBackendChoice` rather than a key of its own: the camera backend *is* the family today,
/// a tester who flipped the old Developer switch keeps their answer with no migration, and
/// another glasses branch already adds its case to that same key. `GlassesFamily` maps to and
/// from it one to one. Default Meta, so nothing changes for anyone who never chooses.
///
/// **When it applies.** The choice is stored at once and the Meta gates read it at once (choosing
/// HeyCyan stops Meta registration, permission and launch reads from then on). The app's camera
/// does not change until the next launch: `CameraService` holds its backend for the life of the
/// process, and swapping it under a stream claim, a recovery ladder or Meta's shared device
/// session is not safe. `cameraBuiltFor` records which family the camera was built for, and the
/// glasses screens say plainly when the two differ.
enum GlassesFamily: String, CaseIterable, Sendable, Identifiable {
    case meta
    case heyCyan
    case eyevue
    case rokid
    case even
    case voiceOnly

    var id: String { rawValue }

    init(_ choice: CameraBackendChoice) {
        switch choice {
        case .metaRayBan: self = .meta
        case .heyCyan: self = .heyCyan
        case .eyevue: self = .eyevue
        case .rokidRV101: self = .rokid
        case .evenG2: self = .even
        case .voiceOnly: self = .voiceOnly
        }
    }

    /// The stored key's value for this family.
    var cameraBackend: CameraBackendChoice {
        switch self {
        case .meta: return .metaRayBan
        case .heyCyan: return .heyCyan
        case .eyevue: return .eyevue
        case .rokid: return .rokidRV101
        case .even: return .evenG2
        case .voiceOnly: return .voiceOnly
        }
    }

    var descriptor: GlassesFamilyDescriptor { GlassesFamilyDescriptor.of(self) }
}

/// What a family is, as the app needs to know it: how it connects, what it can do, what setting it
/// up takes, and how far we have tested it. Pure, so the screens and the tests read one table.
struct GlassesFamilyDescriptor: Equatable, Sendable {

    /// How the glasses reach the app.
    enum Connection: Equatable, Sendable {
        /// Registered with the app in Meta AI; the link is Meta's SDK's, and comes up by itself.
        case throughMetaAI
        /// Chosen and connected over Bluetooth by this app when the wearer presses Connect, and only
        /// while the app is open.
        case bluetoothFromThisApp
        /// None: the app cannot connect these glasses at all, and the screens say so. Choosing
        /// them stores the answer and stops Meta's side, and nothing else.
        case notAvailableYet
        case throughHiRokid
        /// Paired in the iPhone's Bluetooth settings, like any headset. iOS connects them; this app
        /// only hears and speaks through them.
        case iPhoneBluetooth
    }

    /// Whether any model of the family can draw on a lens.
    enum Lens: Equatable, Sendable {
        case allModels
        case someModels
        case none
    }

    /// One thing setting the glasses up asks of the wearer, in order.
    enum SetupStep: String, CaseIterable, Sendable {
        /// iOS camera permission, which the glasses' video arrives through.
        case cameraPermission
        /// Approve the app in Meta AI, then allow camera access there.
        case registerInMetaAI
        /// Close the glasses maker's own app fully: the glasses talk to one app at a time.
        case closeTheirOwnApp
        /// Pair the glasses' audio in the phone's Bluetooth settings, for sound.
        case pairAudioInBluetoothSettings
        /// Scan, pick the glasses and connect them from this app.
        case scanAndConnect
        /// Take one test photo, to show the camera works.
        case testPhoto
        /// Show one test card on the lens, to show the display works.
        case testLensCard
    }

    let family: GlassesFamily
    let capabilities: CameraCapabilities
    let connection: Connection
    let lens: Lens
    let setupSteps: [SetupStep]
    /// Whether Meta's SDK has any part in this family: configuring it, registration, the camera
    /// permission, Meta's link. False means none of those may run on this family's behalf.
    let usesMetaSDK: Bool
    /// Whether a link that drops comes back without a press. Meta's SDK and iOS keep at it for good. The
    /// links this app makes itself (HeyCyan, EYEVUE, Even G2) are tried five times while the app is open
    /// (`LinkReconnectDelays`), and then wait for Connect.
    let reconnectsByItself: Bool
    /// Whether we have run this family on glasses ourselves. A record for us: the screens offer
    /// every family plainly (owner, 2026-12-20).
    let testedByUs: Bool

    static func of(_ family: GlassesFamily) -> GlassesFamilyDescriptor {
        switch family {
        case .meta:
            return GlassesFamilyDescriptor(
                family: .meta, capabilities: .meta, connection: .throughMetaAI, lens: .someModels,
                setupSteps: [.cameraPermission, .registerInMetaAI],
                usesMetaSDK: true, reconnectsByItself: true, testedByUs: true)
        case .heyCyan:
            // The backend's own declaration, restated here because the backend is compiled out of
            // the phone-only build and this table is not.
            return GlassesFamilyDescriptor(
                family: .heyCyan,
                capabilities: CameraCapabilities(liveFrames: false, stillCapture: true, stillLatency: .seconds,
                                                 concurrentWithMic: false, hardwareEvents: true),
                connection: .bluetoothFromThisApp, lens: .none,
                setupSteps: [.closeTheirOwnApp, .pairAudioInBluetoothSettings, .scanAndConnect, .testPhoto],
                usesMetaSDK: false, reconnectsByItself: true, testedByUs: false)
        case .eyevue:
            return GlassesFamilyDescriptor(
                family: .eyevue,
                capabilities: CameraCapabilities(liveFrames: false, stillCapture: true, stillLatency: .seconds,
                                                 concurrentWithMic: false, hardwareEvents: false),
                connection: .bluetoothFromThisApp, lens: .none,
                setupSteps: [.closeTheirOwnApp, .pairAudioInBluetoothSettings, .scanAndConnect, .testPhoto],
                usesMetaSDK: false, reconnectsByItself: true, testedByUs: false)
        case .rokid:
            return GlassesFamilyDescriptor(
                family: .rokid,
                capabilities: CameraCapabilities(liveFrames: false, stillCapture: true, stillLatency: .seconds,
                                                 concurrentWithMic: true, hardwareEvents: false),
                connection: RokidSession.included ? .throughHiRokid : .notAvailableYet, lens: .allModels, setupSteps: [],
                usesMetaSDK: false, reconnectsByItself: false, testedByUs: false)
        case .even:
            return GlassesFamilyDescriptor(
                family: .even, capabilities: .unavailable, connection: .bluetoothFromThisApp, lens: .allModels,
                setupSteps: [.closeTheirOwnApp, .scanAndConnect, .testLensCard],
                usesMetaSDK: false, reconnectsByItself: true, testedByUs: false)
        case .voiceOnly:
            return GlassesFamilyDescriptor(
                family: .voiceOnly, capabilities: .unavailable, connection: .iPhoneBluetooth, lens: .none,
                setupSteps: [.pairAudioInBluetoothSettings],
                usesMetaSDK: false, reconnectsByItself: true, testedByUs: false)
        }
    }

    var takesPhotos: Bool { capabilities.stillCapture }
    var streamsLiveVideo: Bool { capabilities.liveFrames }
    /// A photo takes seconds rather than a shutter's moment.
    var photosTakeSeconds: Bool { capabilities.stillCapture && capabilities.stillLatency == .seconds }
}

// MARK: - Gates

/// Pure decisions that follow from the family (Plan OC P0).
enum GlassesFamilyGate {

    /// Whether Meta's side may run unattended: configuring the SDK at launch, observing registration
    /// and the device list, the launch registration check, the foreground registration read, the
    /// camera-permission reads, and the wake word's wait for registration. Only on a copy that
    /// offers glasses, and only for a family that uses Meta's SDK.
    ///
    /// A Meta AI callback the wearer brings back, and Meta's own update screens opened by a button,
    /// are not unattended and are not gated here.
    static func metaLinkRuns(family: GlassesFamily, glassesSupported: Bool) -> Bool {
        glassesSupported && family.descriptor.usesMetaSDK
    }

    /// Whether the app's camera is still the one built for another family: the choice changed in
    /// this run, and the camera follows it from the next launch.
    static func cameraWaitsForRelaunch(chosen: GlassesFamily, cameraBuiltFor: GlassesFamily?) -> Bool {
        guard let cameraBuiltFor else { return false }
        return chosen != cameraBuiltFor
    }

    /// Whether the app's camera may be handed to the newly chosen family now, in this run. Only an
    /// idle camera. And to Meta's glasses only if Meta's launch setup (its registration listener)
    /// was not skipped in this run: skipped, it comes at the next launch, and the camera with it.
    static func cameraFollowsNow(to family: GlassesFamily, metaSetupSkipped: Bool, cameraIdle: Bool) -> Bool {
        cameraIdle && (!family.descriptor.usesMetaSDK || !metaSetupSkipped)
    }

    /// Whether the family choice is drawn at all: on a copy that offers glasses, where the glasses'
    /// own settings area is shown (an organisation that hid it hides this with it).
    static func choiceShown(glassesSupported: Bool, glassesAreaShown: Bool) -> Bool {
        glassesSupported && glassesAreaShown
    }

    /// Whether it can be changed, where it is shown: an organisation that draws the glasses area
    /// read-only keeps the choice read-only too.
    static func choiceEditable(glassesSupported: Bool, glassesAreaShown: Bool, glassesAreaEditable: Bool) -> Bool {
        choiceShown(glassesSupported: glassesSupported, glassesAreaShown: glassesAreaShown) && glassesAreaEditable
    }
}

// MARK: - The app's reading

extension GlassesFamily {

    /// The stored answer. Always Meta on the phone-only build, which has no glasses at all.
    static var chosen: GlassesFamily {
        #if AVENKIN_PHONE_ONLY
        return .meta
        #else
        return GlassesFamily(Config.cameraBackend)
        #endif
    }

    /// Store a new answer. Nothing else happens here: each gate reads `chosen` when it next runs,
    /// and `AppState.chooseGlassesFamily(_:)`, which the screens call, hands the camera over when
    /// `GlassesFamilyGate.cameraFollowsNow` allows, else it follows from the next launch.
    static func choose(_ family: GlassesFamily) {
        #if !AVENKIN_PHONE_ONLY
        Config.cameraBackend = family.cameraBackend
        #endif
    }

    /// The family the app's camera was built for in this run, set by `GlassesBackendFactory`.
    /// Nil until a camera has been built.
    @MainActor static var cameraBuiltFor: GlassesFamily?
}

// MARK: - Words

// The phone-only binary must not carry the glasses' product names (check-phone-only-artifact).
#if !AVENKIN_PHONE_ONLY
extension GlassesFamily {
    /// Glasses this app connects by their maker's own protocol or app, marked "(Beta)" wherever they are
    /// chosen (owner decision, 2026-12-26). Not "experimental": that word is for features under test.
    var isBeta: Bool {
        switch self {
        case .heyCyan, .eyevue, .rokid, .even: return true
        case .meta, .voiceOnly: return false
        }
    }

    /// A name with the mark. One phrase, so each language places it once.
    static func beta(_ name: String) -> String { String(localized: "\(name) (Beta)") }

    /// The name in the choice and on the glasses' own section.
    var displayName: String { isBeta ? Self.beta(plainName) : plainName }

    /// The name as the wearer knows the glasses, for use inside a sentence.
    var plainName: String {
        switch self {
        case .meta: return String(localized: "Meta glasses")
        case .heyCyan: return String(localized: "HeyCyan glasses")
        case .eyevue: return String(localized: "EYEVUE glasses")
        case .rokid: return String(localized: "Rokid glasses")
        case .even: return String(localized: "Even G2 glasses")
        case .voiceOnly: return String(localized: "Other Bluetooth glasses")
        }
    }

    /// One line under the name in the choice.
    var choiceSubtitle: String {
        switch self {
        case .meta:
            return String(localized: "Linked through the Meta AI app.")
        case .heyCyan:
            return String(localized: "Glasses that work with the HeyCyan app.")
        case .eyevue:
            return String(localized: "Glasses that work with the EYEVUE app.")
        case .rokid:
            if RokidSession.included { return String(localized: "Authorise through Hi Rokid.") }
            return String(localized: "Rokid Glasses, with the in-lens display. They can't be connected from this app.")
        case .even:
            return String(localized: "Display glasses with no camera, connected from this app.")
        case .voiceOnly:
            return String(localized: "Voice only, for glasses that connect to this iPhone like a headset.")
        }
    }
}

extension GlassesFamilyDescriptor {
    /// What the glasses can do, one plain line each, for the choice and the glasses screen.
    var abilityLines: [String] {
        var lines: [String] = []
        if connection == .throughHiRokid {
            return [String(localized: "Connect through Hi Rokid for photos and the in-lens display. Voice uses Bluetooth. Live video is unavailable.")]
        }
        if connection == .notAvailableYet {
            // What they could do means nothing while they can't connect; say only that.
            return [GlassesFamilyDescriptor.notAvailableYetLine]
        }
        if connection == .iPhoneBluetooth {
            lines.append(String(localized: "You talk and listen through the glasses. Photos and video use this iPhone's camera."))
        }
        if connection == .bluetoothFromThisApp && !takesPhotos {
            lines.append(String(localized: "No camera and no speaker. Photos and video use this iPhone's camera, and you talk and listen through the phone or earbuds."))
        }
        if streamsLiveVideo {
            lines.append(String(localized: "Live video and photos."))
        } else if photosTakeSeconds {
            lines.append(String(localized: "Photos only, and each one takes a few seconds. Photos are small."))
            lines.append(String(localized: "No live video, so live preview, recording and broadcasting use the phone's camera or don't run."))
        }
        switch lens {
        case .allModels:
            lines.append(String(localized: "An in-lens display."))
        case .someModels:
            lines.append(String(localized: "An in-lens display on the models that have one."))
        // Said of glasses we know to have none. "Any other pair" may have a lens this app can't reach.
        case .none where connection == .iPhoneBluetooth:
            break
        case .none:
            lines.append(String(localized: "No in-lens display."))
        }
        switch connection {
        case .throughMetaAI:
            lines.append(String(localized: "Connected through the Meta AI app; they reconnect by themselves."))
        case .bluetoothFromThisApp:
            lines.append(String(localized: "Connected from this app when you press Connect, and only while the app is open."))
        case .notAvailableYet, .throughHiRokid:
            break
        case .iPhoneBluetooth:
            lines.append(String(localized: "Connected in the iPhone's Settings › Bluetooth, not from this app."))
        }
        return lines
    }

    /// Said wherever a family the app cannot connect is offered, in place of what it can do.
    static let notAvailableYetLine = String(localized: "These glasses can't be connected in this version of the app. Photos use your iPhone camera.")
}
#endif
