import XCTest
import AVFoundation
@testable import OpenGlasses

final class MicRoutePolicyTests: XCTestCase {

    // MARK: - Category options

    func testPhoneRouteExcludesHandsFreeButKeepsBluetoothOutput() {
        // With the hands-free option present, iOS re-routes input to the glasses or AirPods on
        // its own — "phone mic" must mean phone mic. A2DP is output only, so it stays: a reply
        // recorded on the phone mic still plays in the wearer's AirPods.
        for mix in [true, false] {
            let options = MicRoutePolicy.categoryOptions(for: .phone, mixWithOthers: mix)
            XCTAssertFalse(options.contains(.allowBluetoothHFP))
            XCTAssertTrue(options.contains(.allowBluetoothA2DP))
            XCTAssertTrue(options.contains(.defaultToSpeaker))
            XCTAssertEqual(options.contains(.mixWithOthers), mix)
        }
    }

    func testLoudspeakerIsForcedOnlyOverTheEarpiece() {
        XCTAssertTrue(MicRoutePolicy.shouldOverrideToSpeaker(outputs: []))
        XCTAssertTrue(MicRoutePolicy.shouldOverrideToSpeaker(outputs: [.builtInReceiver]))
        XCTAssertFalse(MicRoutePolicy.shouldOverrideToSpeaker(outputs: [.builtInSpeaker]))
        for external: AVAudioSession.Port in [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE,
                                              .headphones, .carAudio, .airPlay, .usbAudio] {
            XCTAssertFalse(MicRoutePolicy.shouldOverrideToSpeaker(outputs: [external]),
                           "a reply must stay on \(external.rawValue), glasses connected or not")
        }
    }

    func testBluetoothRoutesAllowBluetooth() {
        for route in [MicRoute.glasses, .headset] {
            let options = MicRoutePolicy.categoryOptions(for: route, mixWithOthers: true)
            XCTAssertTrue(options.contains(.allowBluetoothHFP))
            XCTAssertTrue(options.contains(.allowBluetoothA2DP))
            XCTAssertTrue(options.contains(.mixWithOthers))
        }
    }

    // MARK: - Preferred input

    private let mixedPorts: [(name: String, type: AVAudioSession.Port)] = [
        ("iPhone Microphone", .builtInMic),
        ("Ray-Ban Meta Glasses", .bluetoothHFP),
        ("AirPods Pro", .bluetoothHFP),
    ]

    func testGlassesRoutePicksGlassesPort() {
        XCTAssertEqual(MicRoutePolicy.preferredInputIndex(for: .glasses, ports: mixedPorts), 1)
    }

    func testHeadsetRoutePicksNonGlassesBluetoothPort() {
        XCTAssertEqual(MicRoutePolicy.preferredInputIndex(for: .headset, ports: mixedPorts), 2)
    }

    #if !AVENKIN_PHONE_ONLY
    func testHeadsetRouteNeverFallsBackToGlasses() {
        // Only the glasses are around: preferring them would put the call
        // screen over the HUD this mode exists to keep — so prefer nothing.
        let onlyGlasses: [(name: String, type: AVAudioSession.Port)] = [
            ("iPhone Microphone", .builtInMic),
            ("Oakley Meta HSTN", .bluetoothLE),
        ]
        XCTAssertNil(MicRoutePolicy.preferredInputIndex(for: .headset, ports: onlyGlasses))
    }
    #endif

    func testPhoneRoutePrefersNothing() {
        XCTAssertNil(MicRoutePolicy.preferredInputIndex(for: .phone, ports: mixedPorts))
    }

    #if !AVENKIN_PHONE_ONLY
    func testGlassesRouteMatchesLEAudioAndAllMarkerNames() {
        // iOS 26: glasses audio may ride Bluetooth LE (LC3), not classic HFP.
        for name in ["Ray-Ban Meta", "rayban display", "Oakley Vanguard", "Meta Glasses"] {
            let ports: [(name: String, type: AVAudioSession.Port)] = [(name, .bluetoothLE)]
            XCTAssertEqual(
                MicRoutePolicy.preferredInputIndex(for: .glasses, ports: ports), 0,
                "expected \(name) to be recognised as glasses"
            )
        }
    }
    #endif

    func testNonBluetoothPortsAreNeverPreferred() {
        // A wired "glasses" accessory name on a non-Bluetooth port is not a mic route.
        let ports: [(name: String, type: AVAudioSession.Port)] = [
            ("Meta USB Dock", .usbAudio)
        ]
        XCTAssertNil(MicRoutePolicy.preferredInputIndex(for: .glasses, ports: ports))
        XCTAssertNil(MicRoutePolicy.preferredInputIndex(for: .headset, ports: ports))
    }

    // MARK: - Voice-only glasses (Plan MF P0)

    private func input(_ route: MicRoute, _ names: [String], chosen: String? = nil, offered: Bool) -> Int? {
        MicRoutePolicy.preferredInputIndex(for: route, ports: names.map { ($0, .bluetoothHFP) },
                                           chosenGlassesName: chosen, glassesRouteOffered: offered)
    }

    /// The pair the wearer picked is the glasses' mic whatever it is called, and stops being a headset.
    func testThePickedPairIsTheGlassesMic() {
        let names = ["AirPods Pro", "XR-1042"]
        XCTAssertNil(input(.glasses, names, offered: true))
        XCTAssertEqual(input(.glasses, names, chosen: "XR-1042", offered: true), 1)
        XCTAssertEqual(input(.headset, names, chosen: "XR-1042", offered: true), 0)
        XCTAssertNil(input(.headset, ["XR-1042"], chosen: "XR-1042", offered: true))
        XCTAssertEqual(input(.glasses, ["Old Glasses", "XR-1042"], chosen: "XR-1042", offered: true), 1,
                       "before a pair known only by its name")
        XCTAssertNil(input(.phone, names, chosen: "XR-1042", offered: true))
    }

    /// Where no glasses route is offered, Headset is the only way in for a pair named "glasses". Any
    /// other Bluetooth mic still comes first.
    func testHeadsetTakesGlassesOnlyWhereNoGlassesRouteExistsAndNothingElseIsThere() {
        XCTAssertNil(input(.headset, ["Sam's Glasses"], offered: true))
        XCTAssertEqual(input(.headset, ["Sam's Glasses"], offered: false), 0)
        XCTAssertEqual(input(.headset, ["Sam's Glasses", "AirPods Pro"], offered: false), 1)
        XCTAssertNil(input(.headset, [], offered: false))
    }

    /// The route read back must be the route that was asked for, or every turn repairs it again.
    func testTheRouteReadBackAgreesWithTheRouteThatTookIt() {
        func resolved(_ names: [String], chosen: String? = nil, offered: Bool) -> MicRoute? {
            MicRoutePolicy.resolvedRoute(from: names.map { ($0, .bluetoothHFP) }, chosenGlassesName: chosen,
                                         glassesRouteOffered: offered)
        }
        XCTAssertEqual(resolved(["Sam's Glasses"], offered: false), .headset)
        XCTAssertEqual(resolved(["Sam's Glasses"], offered: true), .glasses)
        XCTAssertEqual(resolved(["XR-1042"], offered: true), .headset)
        XCTAssertEqual(resolved(["XR-1042"], chosen: "XR-1042", offered: true), .glasses)
        XCTAssertNil(resolved([], offered: true))
    }

    // MARK: - Config migration

    func testMicRouteMigratesFromLegacyBoolean() {
        let defaults = UserDefaults.standard
        let savedRoute = defaults.string(forKey: "micRoute")
        let savedLegacy = defaults.object(forKey: "useGlassesMicForWakeWord")
        defer {
            defaults.set(savedRoute, forKey: "micRoute")
            defaults.set(savedLegacy, forKey: "useGlassesMicForWakeWord")
        }

        // Unset route + legacy default (true) → glasses.
        defaults.removeObject(forKey: "micRoute")
        defaults.removeObject(forKey: "useGlassesMicForWakeWord")
        XCTAssertEqual(Config.micRoute, GlassesSupportPolicy.isSupported ? .glasses : .phone)

        // Legacy explicitly off → phone.
        defaults.set(false, forKey: "useGlassesMicForWakeWord")
        XCTAssertEqual(Config.micRoute, .phone)

        // Setting headset keeps the legacy boolean honest (not glasses).
        Config.setMicRoute(.headset)
        XCTAssertEqual(Config.micRoute, .headset)
        XCTAssertFalse(Config.useGlassesMicForWakeWord)

        // Legacy setter round-trips through the route.
        Config.setUseGlassesMicForWakeWord(true)
        XCTAssertEqual(Config.micRoute, .glasses)
        XCTAssertTrue(Config.useGlassesMicForWakeWord)
    }
}

/// The route tests that decide whether the glasses are still there.
///
/// `WakeWordService` asked this four times with an inline `portType == .bluetoothHFP`, which is
/// this list minus everything iOS 26 added. On a device whose glasses negotiate LC3 that reads as
/// "the glasses are gone" on any route flip — and one of those four reports a disconnect that
/// latches the app's cached connection flag off for the rest of the launch.
final class BluetoothRouteRecognitionTests: XCTestCase {

    func testTheLC3MicCountsAsBluetooth() {
        XCTAssertTrue(MicRoutePolicy.containsBluetoothMic([.bluetoothLE]),
                      "iOS 26 surfaces the glasses mic as bluetoothLE, not HFP")
    }

    func testTheClassicHandsFreeMicStillCounts() {
        XCTAssertTrue(MicRoutePolicy.containsBluetoothMic([.bluetoothHFP]))
        XCTAssertTrue(MicRoutePolicy.containsBluetoothMic([.headsetMic]))
    }

    func testTheBuiltInMicIsNotBluetooth() {
        XCTAssertFalse(MicRoutePolicy.containsBluetoothMic([.builtInMic]))
        XCTAssertFalse(MicRoutePolicy.containsBluetoothMic([]))
    }

    func testAMixedRouteIsRecognisedByItsBluetoothPort() {
        XCTAssertTrue(MicRoutePolicy.containsBluetoothMic([.builtInMic, .bluetoothLE]))
    }

    /// The mic list and the output list are not the same question: A2DP carries no microphone, so
    /// it proves the link is up without proving anything can be heard.
    func testA2DPIsAnOutputOnly() {
        XCTAssertTrue(MicRoutePolicy.containsBluetoothOutput([.bluetoothA2DP]))
        XCTAssertFalse(MicRoutePolicy.containsBluetoothMic([.bluetoothA2DP]))
    }

    func testTheBuiltInSpeakerIsNotBluetooth() {
        XCTAssertFalse(MicRoutePolicy.containsBluetoothOutput([.builtInSpeaker]))
    }

    /// Whatever the selection rules prefer, the recognition test has to agree it is Bluetooth —
    /// otherwise a route the app chose can read as a route the app has lost.
    func testEveryPreferredMicPortIsRecognised() {
        for port in MicRoutePolicy.bluetoothMicPorts {
            XCTAssertTrue(MicRoutePolicy.containsBluetoothMic([port]), port.rawValue)
        }
    }

    // MARK: - Plan GU: idle and conversation options

    func testIdleIsA2DPWithoutHFPForEveryRoute() {
        for route in MicRoute.allCases {
            let options = MicRoutePolicy.idleCategoryOptions(for: route)
            XCTAssertTrue(options.contains(.allowBluetoothA2DP), "\(route)")
            XCTAssertFalse(options.contains(.allowBluetoothHFP), "never the call link while idle (\(route))")
            XCTAssertFalse(options.contains(.bluetoothHighQualityRecording))
            XCTAssertTrue(options.contains(.mixWithOthers), "waiting must not pause anybody's podcast")
            XCTAssertTrue(options.contains(.defaultToSpeaker))
        }
    }

    func testConversationOptionsAddHighQualityRecordingOnBluetoothRoutes() {
        for route in [MicRoute.glasses, .headset] {
            let options = MicRoutePolicy.conversationCategoryOptions(for: route)
            XCTAssertTrue(options.contains(.bluetoothHighQualityRecording), "\(route)")
            XCTAssertTrue(options.contains(.allowBluetoothHFP), "HFP stays the fallback")
            XCTAssertTrue(options.contains(.allowBluetoothA2DP))
            XCTAssertFalse(options.contains(.mixWithOthers), "a conversation pauses other audio")
        }
        let phone = MicRoutePolicy.conversationCategoryOptions(for: .phone)
        XCTAssertEqual(phone, MicRoutePolicy.categoryOptions(for: .phone, mixWithOthers: false))
        XCTAssertFalse(phone.contains(.bluetoothHighQualityRecording))
    }

    // MARK: - Backgrounded conversation switch

    /// A non-mixable activation is refused in the background (cannotInterruptOthers). The retry
    /// keeps the route's hands-free option — the turn must stay on the glasses — and is mixable,
    /// the shape the idle Bluetooth hold already activates in the background.
    func testARefusedConversationSwitchIsRetriedMixableOnTheSameRoute() {
        for route in [MicRoute.glasses, .headset] {
            let failed = MicRoutePolicy.conversationCategoryOptions(for: route)
            let retry = MicRoutePolicy.conversationRetryOptions(for: route, failed: failed)
            XCTAssertNotNil(retry, "\(route)")
            XCTAssertTrue(retry?.contains(.allowBluetoothHFP) == true, "the glasses mic stays allowed (\(route))")
            XCTAssertTrue(retry?.contains(.mixWithOthers) == true)
            XCTAssertTrue(retry?.contains(.allowBluetoothA2DP) == true)
            XCTAssertEqual(retry, IdleAudioPlan(listen: .bluetooth(route), speechGate: false,
                                                strictGate: false).categoryOptions,
                           "the background-proven idle hold shape")
        }
        let phone = MicRoutePolicy.conversationRetryOptions(
            for: .phone, failed: MicRoutePolicy.conversationCategoryOptions(for: .phone))
        XCTAssertEqual(phone, MicRoutePolicy.categoryOptions(for: .phone, mixWithOthers: true))
        XCTAssertFalse(phone?.contains(.allowBluetoothHFP) == true, "phone still means phone mic")
    }

    func testAnAlreadyMixableFailureIsNotRetried() {
        let mixable = MicRoutePolicy.categoryOptions(for: .glasses, mixWithOthers: true)
        XCTAssertNil(MicRoutePolicy.conversationRetryOptions(for: .glasses, failed: mixable),
                     "one retry: nothing gentler is left to ask for")
    }
}
