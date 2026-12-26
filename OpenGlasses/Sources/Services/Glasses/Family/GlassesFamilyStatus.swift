import Foundation

/// What the HeyCyan session says about its link, read off it in one go so the presentation below
/// stays pure (Plan OC P0). Nothing here is Meta's: `AppState.isConnected` and `glassesPhase`
/// describe Meta's link only, by rule, and are never fed from this.
struct HeyCyanLinkReading: Equatable, Sendable {
    /// A pair has been chosen on this phone (a remembered peripheral).
    var hasChosenGlasses: Bool
    var phase: HeyCyanLinkPhase
    var lock: HeyCyanLockState
    /// The glasses' own microphone stream is open; their camera waits until it is closed.
    var microphoneOpen: Bool
    var batteryLevel: Int?
    var bluetooth = HeyCyanBluetoothState.unknown
    /// The family the connected device belongs to instead, when it isn't HeyCyan's and the app knows it.
    var otherFamily: GlassesFamily?

    static let nothingChosen = HeyCyanLinkReading(hasChosenGlasses: false, phase: .idle, lock: .unknown,
                                                  microphoneOpen: false, batteryLevel: nil)
}

/// What the EYEVUE session says about its link, read off it in one go (Plan OZ). Nothing here is Meta's.
struct EyevueLinkReading: Equatable, Sendable {
    /// A pair has been chosen on this phone.
    var hasChosenGlasses: Bool
    var phase: EyevueLinkPhase
    var batteryLevel: Int?
    var bluetooth = EyevueBluetoothState.unknown
    /// The family the connected device belongs to instead, when the app knows it.
    var otherFamily: GlassesFamily?

    static let nothingChosen = EyevueLinkReading(hasChosenGlasses: false, phase: .idle)
}

/// What the Even G2 session says about its link, read off it in one go (Plan OP). Like the HeyCyan
/// reading, nothing here is Meta's.
struct EvenLinkReading: Equatable, Sendable {
    /// A pair has been chosen on this phone.
    var hasChosenGlasses: Bool
    var phase: EvenLinkPhase

    static let nothingChosen = EvenLinkReading(hasChosenGlasses: false, phase: .idle)
}

/// The glasses' status as the main screen and the glasses settings say it, for whichever family is
/// chosen (Plan OC P0). Pure: given the family, Meta's phase and the HeyCyan reading, it gives the
/// words, the tone and what a press does.
///
/// For Meta it changes nothing: the card keeps `SessionCardGlassesPill` and the settings keep
/// `GlassesConnectRow`, both read from Meta's own link. Only the other families are worded here.
enum GlassesFamilyStatus {

    enum Tone: Equatable, Sendable {
        case ok, warn, quiet
    }

    /// What a press on the card's glasses pill does.
    enum PillAction: Equatable, Sendable {
        /// Ask to disconnect (the card's confirmation).
        case disconnect
        /// Connect to the remembered pair: one attempt, which the pill then shows.
        case connect
        /// Say what is wrong and where to fix it; nothing else.
        case hint
        /// Nothing to do but wait.
        case none
    }

    /// The card's pill, for a family the card does not already know.
    struct Pill: Equatable, Sendable {
        let word: String
        let tone: Tone
        let showsLiveDot: Bool
        let action: PillAction
        let accessibilityHint: String
        /// What `.hint` says.
        let hint: String?
    }

    /// What the glasses settings show above everything else for the family.
    struct Row: Equatable, Sendable {
        enum Action: Equatable, Sendable {
            /// Open the pairing flow: nothing chosen yet, or the chosen pair is not this family.
            case pair
            /// Connect the remembered pair, once.
            case connect
            /// Ask the glasses once more whether they are still locked.
            case checkAgain
            /// Disconnect, at the wearer's request.
            case disconnect
        }

        /// Short status: "Connected", "Locked"…
        let status: String
        /// Why, and what to do about it.
        let detail: String?
        let action: Action?
        let tone: Tone
    }

    // MARK: HeyCyan

    /// The pill for HeyCyan glasses, or nil while no pair has been chosen (the card then says
    /// nothing about glasses, as it does for Meta glasses nobody has added).
    static func heyCyanPill(_ reading: HeyCyanLinkReading, glassesSupported: Bool) -> Pill? {
        guard glassesSupported, reading.hasChosenGlasses else { return nil }
        switch reading.phase {
        case .ready:
            if reading.lock == .locked {
                return Pill(word: String(localized: "Glasses locked"), tone: .warn, showsLiveDot: false,
                            action: .hint,
                            accessibilityHint: String(localized: "Double-tap for how to unlock the glasses."),
                            hint: HeyCyanLockState.instruction)
            }
            return Pill(word: String(localized: "Glasses attached"), tone: .ok, showsLiveDot: true,
                        action: .disconnect,
                        accessibilityHint: String(localized: "Double-tap to disconnect the glasses."),
                        hint: nil)
        case .connecting, .discovering, .opening:
            return Pill(word: String(localized: "Connecting…"), tone: .warn, showsLiveDot: false,
                        action: .none,
                        accessibilityHint: String(localized: "Glasses are linking up."), hint: nil)
        case .notThisFamily:
            return Pill(word: String(localized: "Glasses not recognised"), tone: .quiet, showsLiveDot: false,
                        action: .hint,
                        accessibilityHint: String(localized: "Double-tap for what to do."),
                        hint: notThisFamilyDetail(chosen: .heyCyan, found: reading.otherFamily))
        case .idle, .disconnected:
            // A connect can't work, so a press says why instead.
            if let problem = bluetoothProblem(reading.bluetooth) {
                return Pill(word: String(localized: "Glasses away"), tone: .quiet, showsLiveDot: false,
                            action: .hint, accessibilityHint: String(localized: "Double-tap for what to do."),
                            hint: problem)
            }
            return Pill(word: String(localized: "Glasses away"), tone: .quiet, showsLiveDot: false,
                        action: .connect,
                        accessibilityHint: String(localized: "Double-tap to connect the glasses."), hint: nil)
        }
    }

    /// What stops Bluetooth from working, or nil while nothing does. The same words as the Even G2
    /// screens (`EvenWords`), which the phone-only build leaves out.
    static func bluetoothProblem(_ state: HeyCyanBluetoothState) -> String? {
        switch state {
        case .on, .unknown:
            return nil
        case .off:
            return String(localized: "Bluetooth is off. Turn it on in the iPhone's Settings, then try again.")
        case .notAllowed:
            return String(localized: "This app isn't allowed to use Bluetooth. Allow it in the iPhone's Settings › Privacy & Security › Bluetooth, then try again.")
        case .unsupported:
            return String(localized: "This device can't connect to glasses over Bluetooth.")
        }
    }

    /// The glasses settings' top row for HeyCyan glasses.
    static func heyCyanRow(_ reading: HeyCyanLinkReading) -> Row {
        guard reading.hasChosenGlasses else {
            return Row(status: String(localized: "Not set up"),
                       detail: String(localized: "Pair your glasses from this app. It takes a minute, and ends with a test photo."),
                       action: .pair, tone: .quiet)
        }
        switch reading.phase {
        case .ready:
            if reading.lock == .locked {
                return Row(status: String(localized: "Locked"), detail: HeyCyanLockState.instruction,
                           action: .checkAgain, tone: .warn)
            }
            if reading.microphoneOpen {
                return Row(status: String(localized: "Connected"),
                           detail: String(localized: "The glasses' microphone is on, so photos wait until it's off."),
                           action: .disconnect, tone: .ok)
            }
            let battery = reading.batteryLevel.map { level -> String in
                let percent = (Double(level) / 100).formatted(.percent)
                return String(localized: "Battery \(percent).")
            }
            let unknownLock = reading.lock == .unknown
                ? String(localized: "The first photo shows whether the glasses are locked.") : nil
            let detail = [battery, unknownLock].compactMap { $0 }.joined(separator: " ")
            return Row(status: String(localized: "Connected"), detail: detail.isEmpty ? nil : detail,
                       action: .disconnect, tone: .ok)
        case .connecting, .discovering, .opening:
            return Row(status: String(localized: "Connecting…"), detail: nil, action: nil, tone: .warn)
        case .notThisFamily:
            return Row(status: String(localized: "Not recognised"),
                       detail: notThisFamilyDetail(chosen: .heyCyan, found: reading.otherFamily),
                       action: .pair, tone: .quiet)
        case .idle, .disconnected:
            return Row(status: String(localized: "Not connected"),
                       detail: bluetoothProblem(reading.bluetooth) ?? notConnectedDetail,
                       action: .connect, tone: .quiet)
        }
    }

    /// The short status the Devices & Privacy row shows beside "Glasses".
    static func rowStatus(family: GlassesFamily, metaPhase: GlassesConnectionPhase, metaPaused: Bool,
                          heyCyan: HeyCyanLinkReading, audioGlasses: AudioGlassesPresence,
                          even: EvenLinkReading = .nothingChosen,
                          eyevue: EyevueLinkReading = .nothingChosen,
                          rokidStatus: String = String(localized: "Can't connect")) -> String {
        switch family {
        case .meta:
            if metaPaused { return String(localized: "Paused") }
            switch metaPhase {
            case .connected: return String(localized: "Connected")
            case .connecting: return String(localized: "Connecting…")
            case .addedDisconnected: return String(localized: "Not connected")
            case .noGlassesAdded: return String(localized: "Not added")
            }
        case .heyCyan:
            return heyCyanRow(heyCyan).status
        case .rokid:
            return rokidStatus
        case .even:
            return evenRow(even).status
        case .eyevue:
            return eyevueRow(eyevue).status
        case .voiceOnly:
            return voiceOnlyRow(audioGlasses).status
        }
    }

    // MARK: EYEVUE

    /// The pill for EYEVUE glasses, or nil while no pair has been chosen.
    static func eyevuePill(_ reading: EyevueLinkReading, glassesSupported: Bool) -> Pill? {
        guard glassesSupported, reading.hasChosenGlasses else { return nil }
        switch reading.phase {
        case .ready:
            return Pill(word: String(localized: "Glasses attached"), tone: .ok, showsLiveDot: true,
                        action: .disconnect,
                        accessibilityHint: String(localized: "Double-tap to disconnect the glasses."), hint: nil)
        case .connecting, .discovering, .opening:
            return Pill(word: String(localized: "Connecting…"), tone: .warn, showsLiveDot: false, action: .none,
                        accessibilityHint: String(localized: "Glasses are linking up."), hint: nil)
        case .notThisFamily:
            return Pill(word: String(localized: "Glasses not recognised"), tone: .quiet, showsLiveDot: false,
                        action: .hint, accessibilityHint: String(localized: "Double-tap for what to do."),
                        hint: notThisFamilyDetail(chosen: .eyevue, found: reading.otherFamily))
        case .idle, .disconnected:
            // A connect can't work with Bluetooth off, so a press says why instead.
            let problem = bluetoothProblem(reading.bluetooth)
            return Pill(word: String(localized: "Glasses away"), tone: .quiet, showsLiveDot: false,
                        action: problem == nil ? .connect : .hint,
                        accessibilityHint: problem == nil
                            ? String(localized: "Double-tap to connect the glasses.")
                            : String(localized: "Double-tap for what to do."),
                        hint: problem)
        }
    }

    /// The glasses settings' top row for EYEVUE glasses.
    static func eyevueRow(_ reading: EyevueLinkReading) -> Row {
        guard reading.hasChosenGlasses else {
            return Row(status: String(localized: "Not set up"),
                       detail: String(localized: "Pair your glasses from this app. It takes a minute, and ends with a test photo."),
                       action: .pair, tone: .quiet)
        }
        switch reading.phase {
        case .ready:
            let battery = reading.batteryLevel.map { level -> String in
                let percent = (Double(level) / 100).formatted(.percent)
                return String(localized: "Battery \(percent).")
            }
            return Row(status: String(localized: "Connected"), detail: battery, action: .disconnect, tone: .ok)
        case .connecting, .discovering, .opening:
            return Row(status: String(localized: "Connecting…"), detail: nil, action: nil, tone: .warn)
        case .notThisFamily:
            return Row(status: String(localized: "Not recognised"),
                       detail: notThisFamilyDetail(chosen: .eyevue, found: reading.otherFamily),
                       action: .pair, tone: .quiet)
        case .idle, .disconnected:
            return Row(status: String(localized: "Not connected"),
                       detail: bluetoothProblem(reading.bluetooth) ?? eyevueNotConnectedDetail,
                       action: .connect, tone: .quiet)
        }
    }

    static let eyevueNotConnectedDetail = String(localized: "These glasses connect only when you press Connect, while the app is open. If they don't, close the EYEVUE app fully: the glasses talk to one app at a time.")

    // MARK: Even G2

    /// The pill for Even G2 glasses, or nil while no pair has been chosen.
    static func evenPill(_ reading: EvenLinkReading, glassesSupported: Bool) -> Pill? {
        guard glassesSupported, reading.hasChosenGlasses else { return nil }
        switch reading.phase {
        case .preparing, .ready:
            return Pill(word: String(localized: "Glasses attached"), tone: .ok, showsLiveDot: true,
                        action: .disconnect,
                        accessibilityHint: String(localized: "Double-tap to disconnect the glasses."), hint: nil)
        case .connecting:
            return Pill(word: String(localized: "Connecting…"), tone: .warn, showsLiveDot: false, action: .none,
                        accessibilityHint: String(localized: "Glasses are linking up."), hint: nil)
        case .oneSideConnected:
            return Pill(word: String(localized: "One side connected"), tone: .warn, showsLiveDot: false,
                        action: .connect,
                        accessibilityHint: String(localized: "Double-tap to connect the other side."), hint: nil)
        case .idle, .disconnected:
            return Pill(word: String(localized: "Glasses away"), tone: .quiet, showsLiveDot: false,
                        action: .connect,
                        accessibilityHint: String(localized: "Double-tap to connect the glasses."), hint: nil)
        }
    }

    /// The glasses settings' top row for Even G2 glasses. Connected means both temples.
    static func evenRow(_ reading: EvenLinkReading) -> Row {
        guard reading.hasChosenGlasses else {
            return Row(status: String(localized: "Not set up"),
                       detail: String(localized: "Pair your glasses from this app. It takes a minute, and ends with a test card on the lens."),
                       action: .pair, tone: .quiet)
        }
        switch reading.phase {
        case .preparing, .ready:
            return Row(status: String(localized: "Connected"), detail: nil, action: .disconnect, tone: .ok)
        case .connecting:
            return Row(status: String(localized: "Connecting…"), detail: nil, action: nil, tone: .warn)
        case .oneSideConnected(let missing):
            let detail = missing == .left
                ? String(localized: "The left temple is missing, so nothing is shown on the lens. Bring both temples close to the phone, then press Connect.")
                : String(localized: "The right temple is missing, so nothing is shown on the lens. Bring both temples close to the phone, then press Connect.")
            return Row(status: String(localized: "One side connected"), detail: detail, action: .connect, tone: .warn)
        case .idle, .disconnected:
            return Row(status: String(localized: "Not connected"), detail: evenNotConnectedDetail,
                       action: .connect, tone: .quiet)
        }
    }

    static let evenNotConnectedDetail = String(localized: "These glasses connect when you press Connect, or once by themselves when the app first has something to show. Keep the app open. If they don't, close the Even app fully: the glasses talk to one app at a time.")

    // MARK: Voice only

    /// The pill for glasses that are a Bluetooth headset to us, or nil while none can be seen. Not
    /// seen isn't the same as away: the audio session names the device playing now, so glasses
    /// connected behind a pair of earbuds aren't in view, and the card doesn't guess.
    ///
    /// - Parameter couldDoMore: Meta's glasses are the chosen ones, so a pair heard over Bluetooth may
    ///   have a camera that connecting it would reach.
    static func voiceOnlyPill(_ presence: AudioGlassesPresence, couldDoMore: Bool,
                              glassesSupported: Bool) -> Pill? {
        guard glassesSupported, presence != .none else { return nil }
        return Pill(word: String(localized: "Voice-only glasses"), tone: .ok, showsLiveDot: true, action: .hint,
                    accessibilityHint: String(localized: "Double-tap for what these glasses can do."),
                    hint: couldDoMore
                        ? String(localized: "Your glasses are connected for voice. To use a glasses camera, connect them in Settings › Devices & Privacy › Glasses.")
                        : String(localized: "You can talk and listen through these glasses. Photos and video use this iPhone's camera."))
    }

    /// The glasses settings' top row for voice-only glasses. Nothing to press: iOS connects them.
    static func voiceOnlyRow(_ presence: AudioGlassesPresence) -> Row {
        switch presence {
        case .audioOnly(let portName):
            return Row(status: String(localized: "Connected for voice"), detail: portName, action: nil, tone: .ok)
        case .none:
            return Row(status: String(localized: "Not in view"), detail: voiceOnlyNotSeenDetail, action: nil,
                       tone: .quiet)
        }
    }

    static let voiceOnlyNotSeenDetail = String(localized: "Turn the glasses on and connect them in the iPhone's Settings › Bluetooth. If other earbuds or a speaker are playing, the glasses show here once the sound moves to them.")

    /// What to say while the microphone setting isn't the glasses', or nil when it is. Choosing the
    /// glasses doesn't change that setting: it may be on the iPhone for a reason.
    static func voiceOnlyMicrophoneNote(_ route: MicRoute) -> String? {
        guard route != .glasses else { return nil }
        return String(localized: "Microphone is set to \(route.label), so the app doesn't hear you through the glasses. To change that, choose Glasses Mic in Devices & Privacy › Hardware & Privacy.")
    }

    /// Why HeyCyan glasses are not connected. They come back by themselves only within a few
    /// tries of a drop, so the first thing to say is that a press is needed.
    static let notConnectedDetail = String(localized: "These glasses connect only when you press Connect, while the app is open. If they don't, close the HeyCyan app fully: the glasses talk to one app at a time.")

    /// The chosen device connected and turned out to be something else. Said on the main screen too, so
    /// it says where to go. `found` is what the device is, when its services give it away.
    static func notThisFamilyDetail(chosen: GlassesFamily, found: GlassesFamily?) -> String {
        switch (chosen, found) {
        case (_, .eyevue?):
            return String(localized: "These are EYEVUE glasses. In Settings › Devices & Privacy › Glasses, choose EYEVUE glasses, then pair them there.")
        case (_, .heyCyan?):
            return String(localized: "These are HeyCyan glasses. In Settings › Devices & Privacy › Glasses, choose HeyCyan glasses, then pair them there.")
        case (.eyevue, _):
            return String(localized: "The chosen device doesn't answer the way EYEVUE glasses do. If you picked the wrong one, pair again. If your glasses are another make, choose it in Settings › Devices & Privacy › Glasses. If the make isn't listed, choose Other Bluetooth glasses to use them for voice.")
        default:
            return String(localized: "The chosen device doesn't answer the way HeyCyan glasses do. If you picked the wrong one, pair again. If your glasses are another make, choose it in Settings › Devices & Privacy › Glasses. If the make isn't listed, choose Other Bluetooth glasses to use them for voice.")
        }
    }
}
