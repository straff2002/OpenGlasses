import AVFoundation

/// Where voice is captured (Plan CL P3). On Bluetooth this also moves TTS —
/// a hands-free (HFP) link is bidirectional, so the chosen device's speakers
/// carry the reply too.
///
/// The third option exists because on Display glasses the firmware puts its
/// call screen over the lens HUD whenever the GLASSES' hands-free link is the
/// active mic — mic and HUD fight. A headset's hands-free link does not touch
/// the lens: mic + voice in the ear, HUD free. The pocket setup.
enum MicRoute: String, CaseIterable, Identifiable {
    case phone
    case glasses
    case headset

    var id: String { rawValue }

    /// The routes this build can offer in the Microphone picker.
    static var available: [MicRoute] {
        GlassesSupportPolicy.isSupported ? allCases : allCases.filter { $0 != .glasses }
    }

    var label: String {
        switch self {
        case .phone: return String(localized: "iPhone Mic")
        case .glasses: return String(localized: "Glasses Mic")
        case .headset: return String(localized: "Headset Mic (AirPods etc.)")
        }
    }

    /// Compact form for row values, where the caveat doesn't fit.
    var shortLabel: String {
        switch self {
        case .phone: return "iPhone"
        case .glasses: return "Glasses"
        case .headset: return "Headset"
        }
    }
}

/// Pure route → audio-session decisions, so the selection rules are unit-
/// testable without an `AVAudioSession`. `WakeWordService` applies them.
enum MicRoutePolicy {
    /// Port-name markers that identify a pair of glasses rather than earbuds.
    ///
    /// Plan CQ P0: this list is deliberately **data-only** so a newly supported device is a
    /// one-line addition, and deliberately **conservative** so it never claims a headset.
    /// A false positive here is not cosmetic — the `.headset` route skips anything that looks
    /// like glasses, so a mismatched pair of earbuds would silently stop being selectable, and
    /// the `.glasses` route would grab them instead. That is why the entries are distinctive
    /// brand or product tokens ("even g", "camera glasses") and never bare fragments like
    /// "even", "g2" or "cyan", which appear inside ordinary headset names.
    ///
    /// Non-Meta entries are **unverified against hardware** — they are the advertised names
    /// these devices are reported to use, and matching them only affects which route label the
    /// user sees and which port the route prefers.
    static let glassesNameMarkers = vendorNameMarkers + [
        // Plan CQ Track B — the OEM capture-to-storage class, sold under many badges.
        // (Products literally named "Camera Glasses" are already caught by "glasses".)
        "anko", "heycyan",
        // Plan CQ Track A — developer camera glasses.
        "mentra",
        // Display-tier glasses (Plan AH and the wider display class).
        "even g", "vuzix",
        // Plan MF: Google's eyewear goes here once a real pair has shown the name it advertises. It
        // isn't guessed; until then the wearer picks their pair (`Config.voiceOnlyGlassesName`).
    ]

    // Apart from the list above because `#if` cannot sit inside an array literal.
    #if AVENKIN_PHONE_ONLY
    private static let vendorNameMarkers = ["glasses"]
    #else
    private static let vendorNameMarkers = [
        // Meta's lineup.
        "meta", "ray-ban", "rayban", "oakley", "glasses",
    ]
    #endif

    static func looksLikeGlasses(portName: String) -> Bool {
        let name = portName.lowercased()
        return glassesNameMarkers.contains { name.contains($0) }
    }

    /// Whether a port is the wearer's glasses: the pair they picked as theirs, or one whose name says so.
    static func isGlasses(portName: String, chosenName: String?) -> Bool {
        portName == chosenName || looksLikeGlasses(portName: portName)
    }

    /// Bluetooth-capable port types a mic can ride. On iOS 26 the glasses may
    /// surface as `.bluetoothLE` (LC3) rather than classic HFP, and some
    /// headsets report `.headsetMic`.
    static let bluetoothMicPorts: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothLE, .headsetMic]

    /// Whether any of these ports is a mic the glasses could be on.
    ///
    /// The route-change and interruption handlers in `WakeWordService` each used to ask this with
    /// an inline `portType == .bluetoothHFP`, which is the same list minus everything iOS 26 added
    /// to it. On a device whose glasses negotiate LC3 that reads as "the glasses are gone" on
    /// every route flip — and one of those handlers reports a disconnect that latches the app's
    /// cached connection flag off. Same question, one answer.
    static func containsBluetoothMic(_ ports: [AVAudioSession.Port]) -> Bool {
        ports.contains { bluetoothMicPorts.contains($0) }
    }

    /// Bluetooth output port types, for "is the link still there" checks that look at both
    /// directions. A2DP appears here and not in `bluetoothMicPorts` because it carries no mic.
    static let bluetoothOutputPorts: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothLE, .bluetoothA2DP]

    static func containsBluetoothOutput(_ ports: [AVAudioSession.Port]) -> Bool {
        ports.contains { bluetoothOutputPorts.contains($0) }
    }

    /// Whether playback is coming out of the phone's own loudspeaker — the output the phone's
    /// microphone hears loudest, with no echo cancellation on the wake-word path. The earpiece
    /// (`builtInReceiver`) is not included: it is quiet and held away from the bottom mic.
    static func isOpenSpeaker(_ outputs: [AVAudioSession.Port]) -> Bool {
        outputs.contains(.builtInSpeaker)
    }

    /// Outputs the phone's own microphone does not hear its playback from: the earpiece, held
    /// away from the bottom mic, and wired headphones, which are in or over the ears. Everything
    /// else plays into the room the phone is in — and A2DP glasses play from open-ear speakers.
    static let closeToEarOutputs: [AVAudioSession.Port] = [.builtInReceiver, .headphones]

    /// Whether the microphone hears playback with nothing cancelling it — so a transcript heard
    /// over the reply is no evidence of the wearer.
    ///
    /// Echo cancellation needs the mic and the speaker on one device: a hands-free (HFP) link
    /// carries both and the glasses or headset cancel their own playback; a wired headset does the
    /// same. The phone's built-in mic with playback on *another* device has none of that. Build 581
    /// on the glasses: phone mic chosen, the reply on the glasses' A2DP speakers near full volume,
    /// and the recogniser twice delivered the assistant's own words back as a question. So this is
    /// the loudspeaker (`isOpenSpeaker`) **or** the built-in mic with any output that is not close
    /// to the ear — Bluetooth A2DP or LE, AirPlay, CarPlay, USB, HDMI, line out. With no inputs
    /// reported only the loudspeaker can be judged, as before.
    ///
    /// `echoCancelledInput` is iOS saying it takes the loudspeaker out of the built-in mic
    /// (`EchoCancelledInputPolicy`); it counts for that pair alone.
    static func hasNoEchoPath(inputs: [AVAudioSession.Port], outputs: [AVAudioSession.Port],
                              echoCancelledInput: Bool = false) -> Bool {
        if EchoCancelledInputPolicy.covers(enabled: echoCancelledInput, inputs: inputs, outputs: outputs) {
            return false
        }
        if isOpenSpeaker(outputs) { return true }
        guard inputs.contains(.builtInMic) else { return false }
        return outputs.contains { !closeToEarOutputs.contains($0) }
    }

    /// Category options per route. The phone route excludes the hands-free option
    /// (`.allowBluetoothHFP`) — with it present, iOS re-routes input to the glasses or AirPods on
    /// its own and the "phone mic" choice silently stops being true. It keeps
    /// `.allowBluetoothA2DP`: A2DP is output only, so it can never move the mic, and without it a
    /// conversation recorded on the phone mic pulled the reply off the wearer's AirPods onto the
    /// loudspeaker.
    static func categoryOptions(for route: MicRoute, mixWithOthers: Bool) -> AVAudioSession.CategoryOptions {
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothA2DP]
        if route != .phone {
            options.insert(.allowBluetoothHFP)
        }
        if mixWithOthers {
            options.insert(.mixWithOthers)
        }
        return options
    }

    /// Whether output has to be forced to the loudspeaker: only when the system would otherwise
    /// play through the earpiece (the receiver) or has no output at all. Headphones, AirPods,
    /// glasses, a car or an AirPlay speaker are where the person is listening — forcing the
    /// loudspeaker over them is what sent replies out of the phone while AirPods were in.
    static func shouldOverrideToSpeaker(outputs: [AVAudioSession.Port]) -> Bool {
        outputs.isEmpty || outputs.allSatisfy { $0 == .builtInReceiver }
    }

    /// Plan GU §1 — the idle listener on the **phone** mic, whatever the conversation route is.
    ///
    /// A2DP output and no hands-free option: with `.playAndRecord` this lets a paired Bluetooth
    /// device stay the *output* in full quality while capture comes from the phone's own mic, and
    /// — the point of it — nothing asks iOS to move the glasses (or AirPods) onto the narrowband
    /// call link while the app is only waiting. Mixable, because waiting must not pause anybody's
    /// podcast. Phone-only setups get the same set: A2DP output is harmless with no Bluetooth
    /// device, and the old phone options gave the system no Bluetooth output at all, which can
    /// pull a headphone podcast onto the loudspeaker while the listener runs.
    static func idleCategoryOptions(for route: MicRoute) -> AVAudioSession.CategoryOptions {
        [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]
    }

    /// Plan MO §6–§7 — the idle phone-mic shape while a live-hints session runs: the idle set with
    /// other audio ducked (`.duckOthers`, which implies mixing) instead of mixed at full level, so a
    /// hint in the ear is heard over a podcast without pausing it. A2DP and never `.allowBluetoothHFP`:
    /// the glasses stay on full-quality playback and their hands-free mic is never opened.
    /// `.defaultToSpeaker` stays for the assistant's own replies; a hint is never spoken on the
    /// phone speaker (`HintSpeechPolicy`).
    static let liveHintsCategoryOptions: AVAudioSession.CategoryOptions =
        [.defaultToSpeaker, .allowBluetoothA2DP, .duckOthers]

    /// Plan GU §2 — the session for a conversation on `route`: non-mixable (it pauses other
    /// audio, as before), the route's Bluetooth options, and on a Bluetooth route
    /// `.bluetoothHighQualityRecording`, which keeps a route that supports it (some AirPods) in
    /// full bandwidth both ways and falls back to HFP where it does not. That option needs mode
    /// `.default`, which is the mode conversations already use.
    static func conversationCategoryOptions(for route: MicRoute) -> AVAudioSession.CategoryOptions {
        var options = categoryOptions(for: route, mixWithOthers: false)
        if route != .phone {
            options.insert(.bluetoothHighQualityRecording)
        }
        return options
    }

    /// The one retry when the conversation session could not be made active with `failed`: the
    /// same route **mixable** (`categoryOptions(for:mixWithOthers: true)`, hands-free still
    /// allowed — the idle Bluetooth hold's shape), at the cost of not pausing other audio. Nil when
    /// `failed` was already mixable — there is nothing gentler left to ask for.
    ///
    /// It was added for the backgrounded wake-word turn (`cannotInterruptOthers` with the phone in
    /// a pocket), and device logs from build 497 show it does not rescue that turn: re-tuning the
    /// already-active session from the background is refused whatever the options, and the
    /// hands-free port then drops out of the list. That turn now keeps the live idle session
    /// instead (`TurnMicHandoff.sessionSwitch`); this retry is what is left for a refusal the
    /// keep does not cover.
    static func conversationRetryOptions(for route: MicRoute,
                                         failed: AVAudioSession.CategoryOptions) -> AVAudioSession.CategoryOptions? {
        guard !failed.contains(.mixWithOthers) else { return nil }
        return categoryOptions(for: route, mixWithOthers: true)
    }

    /// Which of the session's available inputs to prefer, as an index into
    /// `ports` (nil = leave the system default alone).
    ///
    /// - glasses: the pair the wearer picked as theirs, else the first Bluetooth port that looks like
    ///   the glasses.
    /// - headset: the first Bluetooth port that does NOT look like the
    ///   glasses — and **never** the glasses as a fallback, since putting
    ///   their hands-free link live is exactly what resurfaces the call
    ///   screen this mode exists to avoid. The one exception is a build that offers no glasses route
    ///   (Plan MF P0): it has no lens to protect, and its headset route is the only one that could
    ///   ever take a pair named "glasses", so it does when no other Bluetooth mic is there.
    /// - phone: nothing.
    static func preferredInputIndex(
        for route: MicRoute,
        ports: [(name: String, type: AVAudioSession.Port)],
        chosenGlassesName: String? = Config.chosenGlassesPortName,
        glassesRouteOffered: Bool = MicRoute.available.contains(.glasses)
    ) -> Int? {
        let mics = ports.indices.filter { bluetoothMicPorts.contains(ports[$0].type) }
        switch route {
        case .phone:
            return nil
        case .glasses:
            return mics.first { ports[$0].name == chosenGlassesName }
                ?? mics.first { looksLikeGlasses(portName: ports[$0].name) }
        case .headset:
            return mics.first { !isGlasses(portName: ports[$0].name, chosenName: chosenGlassesName) }
                ?? (glassesRouteOffered ? nil : mics.first)
        }
    }

    /// Which route the session's **live** input is on, given the ports it is currently routed to.
    ///
    /// The inverse of `preferredInputIndex`, and it exists because the two answers diverge
    /// routinely: `preferredInputIndex` returns nil when the preferred port isn't there, and
    /// `WakeWordService` then leaves capture on the phone while `Config.micRoute` still says
    /// `.glasses`. A preference is not an observation — glasses go flat, sleep, or wander out of
    /// range mid-session — and anything measuring the audio (Plan CU's cohorts, P2's acoustic
    /// thresholds) must be told which mic actually carried the words, or an 8 kHz HFP population
    /// and a 48 kHz phone-mic one end up in one bucket whose average describes neither.
    ///
    /// Classification mirrors `preferredInputIndex` exactly: a Bluetooth mic port whose name looks
    /// like glasses is `.glasses`, any other Bluetooth mic port is `.headset`, anything else is the
    /// phone. Where no glasses route is offered a glasses port is `.headset` too, the route that took
    /// it; called `.glasses`, it would look like a route that had slipped and be repaired forever.
    /// `nil` only for an empty list — a session with no input port has not been observed at
    /// all, and the caller should fall back rather than assert a route nobody saw.
    static func resolvedRoute(
        from ports: [(name: String, type: AVAudioSession.Port)],
        chosenGlassesName: String? = Config.chosenGlassesPortName,
        glassesRouteOffered: Bool = MicRoute.available.contains(.glasses)
    ) -> MicRoute? {
        guard !ports.isEmpty else { return nil }
        func has(_ route: MicRoute) -> Bool {
            preferredInputIndex(for: route, ports: ports, chosenGlassesName: chosenGlassesName,
                                glassesRouteOffered: glassesRouteOffered) != nil
        }
        if glassesRouteOffered, has(.glasses) { return .glasses }
        if has(.headset) { return .headset }
        return .phone
    }
}
