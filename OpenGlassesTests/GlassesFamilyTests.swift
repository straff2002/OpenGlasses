import Foundation
import XCTest
@testable import OpenGlasses

/// Plan OC P0 — the glasses family: the descriptor table, the storage mapping, the gates that keep
/// Meta quiet for another family, where the choice is drawn, and the family-aware status words.
final class GlassesFamilyTests: XCTestCase {

    // MARK: - Descriptor

    func testMetaIsWhatTheAppWasWrittenAgainst() {
        let meta = GlassesFamily.meta.descriptor
        XCTAssertEqual(meta.capabilities, .meta)
        XCTAssertEqual(meta.connection, .throughMetaAI)
        XCTAssertTrue(meta.usesMetaSDK)
        XCTAssertTrue(meta.reconnectsByItself)
        XCTAssertTrue(meta.testedByUs)
        XCTAssertTrue(meta.streamsLiveVideo)
        XCTAssertEqual(meta.setupSteps, [.cameraPermission, .registerInMetaAI])
    }

    func testHeyCyanIsStillsOnlySlowNoLensAndUntested() {
        let heyCyan = GlassesFamily.heyCyan.descriptor
        XCTAssertFalse(heyCyan.streamsLiveVideo)
        XCTAssertTrue(heyCyan.takesPhotos)
        XCTAssertTrue(heyCyan.photosTakeSeconds)
        XCTAssertFalse(heyCyan.capabilities.concurrentWithMic)
        XCTAssertEqual(heyCyan.lens, .none)
        XCTAssertEqual(heyCyan.connection, .bluetoothFromThisApp)
        XCTAssertFalse(heyCyan.usesMetaSDK)
        XCTAssertTrue(heyCyan.reconnectsByItself, "five tries after a drop, then a press")
        XCTAssertFalse(heyCyan.testedByUs)
        XCTAssertEqual(heyCyan.setupSteps, [.closeTheirOwnApp, .pairAudioInBluetoothSettings, .scanAndConnect, .testPhoto])
        // Nothing that needs live frames can run on it; a photo runs, announced as slow.
        for feature in CameraDependentFeature.allCases where feature.requiresLiveFrames {
            XCTAssertFalse(CameraFeatureGate.availability(of: feature, given: heyCyan.capabilities).isUsable,
                           feature.rawValue)
        }
        XCTAssertEqual(CameraFeatureGate.availability(of: .photoCapture, given: heyCyan.capabilities),
                       .degraded(String(localized: "Captures from these glasses take several seconds — they're fetched from the glasses rather than streamed.")))
    }

    /// Plan OZ: photos over Bluetooth, connected by this app, and nothing claimed that needs their Wi-Fi.
    func testEyevueIsStillsOnlySlowAndConnectedByThisApp() {
        let eyevue = GlassesFamily.eyevue.descriptor
        XCTAssertFalse(eyevue.streamsLiveVideo)
        XCTAssertTrue(eyevue.takesPhotos)
        XCTAssertTrue(eyevue.photosTakeSeconds)
        XCTAssertFalse(eyevue.capabilities.concurrentWithMic)
        XCTAssertEqual(eyevue.lens, .none)
        XCTAssertEqual(eyevue.connection, .bluetoothFromThisApp)
        XCTAssertFalse(eyevue.usesMetaSDK)
        XCTAssertFalse(eyevue.testedByUs)
        XCTAssertEqual(eyevue.setupSteps, [.closeTheirOwnApp, .pairAudioInBluetoothSettings, .scanAndConnect, .testPhoto])
    }

    func testRokidUsesOnlyItsOwnCompanionWhenIncluded() {
        let rokid = GlassesFamily.rokid.descriptor
        XCTAssertEqual(rokid.connection, RokidSession.included ? .throughHiRokid : .notAvailableYet)
        XCTAssertEqual(rokid.setupSteps, [])
        XCTAssertEqual(rokid.lens, .allModels)
        XCTAssertFalse(rokid.usesMetaSDK)
        XCTAssertFalse(rokid.reconnectsByItself)
        XCTAssertFalse(rokid.testedByUs)
        XCTAssertFalse(rokid.streamsLiveVideo)
    }

    /// Plan MF P0: a Bluetooth headset and nothing more, so nothing is claimed that needs a camera or
    /// a lens, and iOS does the connecting.
    func testVoiceOnlyHasNoCameraNoLensAndNothingToConnect() {
        let voiceOnly = GlassesFamily.voiceOnly.descriptor
        XCTAssertEqual(voiceOnly.capabilities, .unavailable)
        XCTAssertFalse(voiceOnly.takesPhotos)
        XCTAssertFalse(voiceOnly.streamsLiveVideo)
        XCTAssertEqual(voiceOnly.lens, .none)
        XCTAssertEqual(voiceOnly.connection, .iPhoneBluetooth)
        XCTAssertEqual(voiceOnly.setupSteps, [.pairAudioInBluetoothSettings])
        XCTAssertFalse(voiceOnly.usesMetaSDK)
        XCTAssertTrue(voiceOnly.reconnectsByItself)
        XCTAssertFalse(voiceOnly.testedByUs)
    }

    /// Plan OP: a display and nothing else, connected by this app when the wearer asks.
    func testEvenIsADisplayWithNoCamera() {
        let even = GlassesFamily.even.descriptor
        XCTAssertEqual(even.capabilities, .unavailable)
        XCTAssertFalse(even.takesPhotos)
        XCTAssertFalse(even.streamsLiveVideo)
        XCTAssertEqual(even.lens, .allModels)
        XCTAssertEqual(even.connection, .bluetoothFromThisApp)
        XCTAssertEqual(even.setupSteps, [.closeTheirOwnApp, .scanAndConnect, .testLensCard])
        XCTAssertFalse(even.usesMetaSDK)
        XCTAssertTrue(even.reconnectsByItself, "five tries after a drop, then a press")
        XCTAssertFalse(even.testedByUs)
        XCTAssertEqual(GlassesFamily.even.cameraBackend, .evenG2)
    }

    #if !AVENKIN_PHONE_ONLY
    func testTheEvenWordsSayWhatTheGlassesHave() {
        XCTAssertEqual(GlassesFamily.even.plainName, "Even G2 glasses")
        let lines = GlassesFamily.even.descriptor.abilityLines
        XCTAssertTrue(lines.contains("An in-lens display."))
        XCTAssertTrue(lines.contains { $0.contains("this iPhone's camera") && $0.contains("phone or earbuds") })
        XCTAssertTrue(lines.contains { $0.contains("only while the app is open") })
        XCTAssertFalse(lines.contains { $0.contains("Photos only") || $0.contains("Live video") })
    }

    /// No camera to build, and the refusal says so of these glasses, not of voice-only ones.
    @MainActor
    func testTheEvenCameraIsNone() async {
        let camera = VoiceOnlyCameraBackend(noCamera: VoiceOnlyCameraBackend.displayOnly)
        XCTAssertFalse(camera.isReady(configuringIfNeeded: true))
        XCTAssertEqual(camera.capabilities, GlassesFamily.even.descriptor.capabilities)
        do {
            _ = try await camera.capturePhoto()
            XCTFail("There is no camera")
        } catch {
            XCTAssertEqual(error.localizedDescription, VoiceOnlyCameraBackend.displayOnly.localizedDescription)
            XCTAssertNotEqual(error.localizedDescription, VoiceOnlyCameraBackend.noCamera.localizedDescription)
        }
    }

    /// The choice is for any pair, so its words name no maker.
    func testTheVoiceOnlyWordsNameNoMaker() {
        let family = GlassesFamily.voiceOnly
        let words = ([family.displayName, family.choiceSubtitle] + family.descriptor.abilityLines)
            .joined(separator: " ").lowercased()
        for maker in ["google", "gemini", "android", "samsung", "meta", "heycyan"] {
            XCTAssertFalse(words.contains(maker), maker)
        }
    }

    /// The picked name counts only while these glasses are the chosen ones.
    func testThePickedPairIsIgnoredForAnotherFamily() {
        let defaults = UserDefaults.standard
        let saved = ["cameraBackend", "voiceOnlyGlassesName"].map { ($0, defaults.object(forKey: $0)) }
        defer { saved.forEach { defaults.set($0.1, forKey: $0.0) } }
        Config.voiceOnlyGlassesName = "XR-1042"
        GlassesFamily.choose(.voiceOnly)
        XCTAssertEqual(Config.chosenGlassesPortName, "XR-1042")
        GlassesFamily.choose(.meta)
        XCTAssertNil(Config.chosenGlassesPortName)
    }

    /// The table restates the backend's own declaration; the two must not drift.
    @MainActor
    func testTheTableMatchesTheHeyCyanBackend() {
        XCTAssertEqual(GlassesFamily.heyCyan.descriptor.capabilities, HeyCyanCameraBackend.declaredCapabilities)
    }

    @MainActor
    func testTheTableMatchesTheRokidBackend() {
        XCTAssertEqual(GlassesFamily.rokid.descriptor.capabilities,
                       RokidCameraBackend().capabilities)
    }

    /// A family the app cannot connect says only that, not what the glasses could do.
    func testRokidConnectionInstructionsMatchBuild() {
        if RokidSession.included {
            XCTAssertTrue(GlassesFamily.rokid.choiceSubtitle.contains("Hi Rokid"))
            return
        }
        XCTAssertEqual(GlassesFamily.rokid.descriptor.abilityLines, [GlassesFamilyDescriptor.notAvailableYetLine])
        XCTAssertTrue(GlassesFamily.rokid.choiceSubtitle.contains("can't be connected from this app"))
        XCTAssertFalse(GlassesFamilyDescriptor.notAvailableYetLine.lowercased().contains("beta"))
    }

    /// Four families are marked "(Beta)" in their name (owner decision 2026-12-26). Meta's glasses and a
    /// plain Bluetooth pair are not, and nobody's are called experimental.
    func testFourFamiliesAreMarkedBeta() {
        XCTAssertEqual(GlassesFamily.allCases.map(\.displayName),
                       ["Meta glasses", "HeyCyan glasses (Beta)", "EYEVUE glasses (Beta)", "Rokid glasses (Beta)",
                        "Even G2 glasses (Beta)", "Other Bluetooth glasses"])
        XCTAssertEqual(GlassesDisplayChoice.allCases.map(\.displayName).filter { $0.hasSuffix(" (Beta)") },
                       ["EVEN G2 (Beta)", "Rokid RV101 (Beta)"])
    }

    /// The mark is in the name only: the other words say what the glasses do.
    func testTheOtherWordsPutNoLabelOnAnyFamily() {
        for family in GlassesFamily.allCases {
            let words = [family.plainName, family.choiceSubtitle] + family.descriptor.abilityLines
            for line in words {
                for label in ["beta", "experimental", "early support", "not yet tested"] {
                    XCTAssertFalse(line.lowercased().contains(label), line)
                }
            }
        }
    }
    #endif

    // MARK: - Storage

    func testTheFamilyIsStoredOnTheCameraBackendKeyOneToOne() {
        for family in GlassesFamily.allCases {
            XCTAssertEqual(GlassesFamily(family.cameraBackend), family)
        }
        for choice in CameraBackendChoice.allCases {
            XCTAssertEqual(GlassesFamily(choice).cameraBackend, choice)
        }
        XCTAssertEqual(GlassesFamily.allCases.count, CameraBackendChoice.allCases.count)
    }

    #if !AVENKIN_PHONE_ONLY
    func testChoosingWritesTheKeyAndTheDefaultIsMeta() {
        let key = "cameraBackend"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(GlassesFamily.chosen, .meta, "nothing changes for anyone who never chooses")
        GlassesFamily.choose(.heyCyan)
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "heyCyan")
        XCTAssertEqual(GlassesFamily.chosen, .heyCyan)
        GlassesFamily.choose(.meta)
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), "metaRayBan")
    }
    #endif

    // MARK: - Gates

    func testMetaRunsOnlyForMetaOnACopyWithGlasses() {
        let table: [(GlassesFamily, Bool, Bool)] = [
            (.meta, true, true),
            (.meta, false, false),
            (.heyCyan, true, false),
            (.heyCyan, false, false),
            (.eyevue, true, false),
            (.eyevue, false, false),
            (.rokid, true, false),
            (.rokid, false, false),
            (.even, true, false),
            (.even, false, false),
            (.voiceOnly, true, false),
            (.voiceOnly, false, false),
        ]
        for (family, supported, expected) in table {
            XCTAssertEqual(GlassesFamilyGate.metaLinkRuns(family: family, glassesSupported: supported), expected,
                           "\(family) supported=\(supported)")
        }
    }

    func testTheCameraWaitsForARelaunchOnlyWhenTheChoiceMovedAwayFromIt() {
        XCTAssertFalse(GlassesFamilyGate.cameraWaitsForRelaunch(chosen: .meta, cameraBuiltFor: nil))
        XCTAssertFalse(GlassesFamilyGate.cameraWaitsForRelaunch(chosen: .meta, cameraBuiltFor: .meta))
        XCTAssertFalse(GlassesFamilyGate.cameraWaitsForRelaunch(chosen: .heyCyan, cameraBuiltFor: .heyCyan))
        XCTAssertTrue(GlassesFamilyGate.cameraWaitsForRelaunch(chosen: .heyCyan, cameraBuiltFor: .meta))
        XCTAssertTrue(GlassesFamilyGate.cameraWaitsForRelaunch(chosen: .meta, cameraBuiltFor: .heyCyan))
    }

    /// Glasses chosen in onboarding work without reopening the app. Meta's glasses take the camera
    /// in the same run only if Meta's launch setup was not skipped in it, and never a busy camera.
    func testWhenTheCameraFollowsTheChoiceInTheSameRun() {
        XCTAssertTrue(GlassesFamilyGate.cameraFollowsNow(to: .heyCyan, metaSetupSkipped: false, cameraIdle: true))
        XCTAssertTrue(GlassesFamilyGate.cameraFollowsNow(to: .heyCyan, metaSetupSkipped: true, cameraIdle: true))
        XCTAssertTrue(GlassesFamilyGate.cameraFollowsNow(to: .meta, metaSetupSkipped: false, cameraIdle: true))
        XCTAssertFalse(GlassesFamilyGate.cameraFollowsNow(to: .meta, metaSetupSkipped: true, cameraIdle: true))
        for family in GlassesFamily.allCases {
            for skipped in [false, true] {
                XCTAssertFalse(GlassesFamilyGate.cameraFollowsNow(to: family, metaSetupSkipped: skipped,
                                                                  cameraIdle: false))
            }
        }
    }

    /// The phone-only build, and an organisation that hides the glasses area, never see the choice;
    /// an organisation that draws it read-only sees it and cannot change it.
    func testWhereTheChoiceIsDrawnAndChangeable() {
        for supported in [false, true] {
            for shown in [false, true] {
                for editable in [false, true] {
                    let drawn = GlassesFamilyGate.choiceShown(glassesSupported: supported, glassesAreaShown: shown)
                    let changeable = GlassesFamilyGate.choiceEditable(glassesSupported: supported, glassesAreaShown: shown,
                                                                      glassesAreaEditable: editable)
                    XCTAssertEqual(drawn, supported && shown)
                    XCTAssertEqual(changeable, supported && shown && editable)
                }
            }
        }
    }

    /// The managed lockdown never hides the glasses area today (a technician still has to get the
    /// glasses working), so the choice follows it wherever it stands.
    func testTheGlassesAreaFollowsTheLockdown() {
        let lockdown = ManagedLockdown.standard
        XCTAssertFalse(SettingsLockPolicy.isLocked(.glasses, lockdown: lockdown, restricted: true))
    }
}

/// Plan OC P0 — the status words for the chosen family: the card's pill and the glasses settings'
/// top row, over every HeyCyan phase × lock × microphone, and Meta's words unchanged.
final class GlassesFamilyStatusTests: XCTestCase {

    private static let phases: [HeyCyanLinkPhase] = [.idle, .connecting, .discovering, .opening, .ready,
                                                     .notThisFamily, .disconnected]
    private static let locks: [HeyCyanLockState] = [.unknown, .open, .locked]

    private func reading(_ phase: HeyCyanLinkPhase, _ lock: HeyCyanLockState = .unknown, microphone: Bool = false,
                         chosen: Bool = true, battery: Int? = nil) -> HeyCyanLinkReading {
        HeyCyanLinkReading(hasChosenGlasses: chosen, phase: phase, lock: lock, microphoneOpen: microphone,
                           batteryLevel: battery)
    }

    func testNoPillWithoutAChosenPairOrOnACopyWithoutGlasses() {
        for phase in Self.phases {
            XCTAssertNil(GlassesFamilyStatus.heyCyanPill(reading(phase, chosen: false), glassesSupported: true))
            XCTAssertNil(GlassesFamilyStatus.heyCyanPill(reading(phase), glassesSupported: false))
        }
    }

    func testThePillOverEveryPhaseLockAndMicrophone() {
        for phase in Self.phases {
            for lock in Self.locks {
                for microphone in [false, true] {
                    let pill = GlassesFamilyStatus.heyCyanPill(reading(phase, lock, microphone: microphone),
                                                               glassesSupported: true)
                    let label = "\(phase)/\(lock)/\(microphone)"
                    guard let pill else { return XCTFail(label) }
                    switch phase {
                    case .ready where lock == .locked:
                        XCTAssertEqual(pill.word, "Glasses locked", label)
                        XCTAssertEqual(pill.tone, .warn, label)
                        XCTAssertEqual(pill.action, .hint, label)
                        XCTAssertEqual(pill.hint, HeyCyanLockState.instruction, label)
                    case .ready:
                        XCTAssertEqual(pill.word, "Glasses attached", label)
                        XCTAssertEqual(pill.tone, .ok, label)
                        XCTAssertTrue(pill.showsLiveDot, label)
                        XCTAssertEqual(pill.action, .disconnect, label)
                    case .connecting, .discovering, .opening:
                        XCTAssertEqual(pill.word, "Connecting…", label)
                        XCTAssertEqual(pill.action, .none, label)
                    case .notThisFamily:
                        XCTAssertEqual(pill.action, .hint, label)
                        XCTAssertEqual(pill.hint, GlassesFamilyStatus.notThisFamilyDetail(chosen: .heyCyan, found: nil), label)
                    case .idle, .disconnected:
                        XCTAssertEqual(pill.word, "Glasses away", label)
                        XCTAssertEqual(pill.action, .connect, "\(label): they never reconnect by themselves")
                    }
                    // Not colour alone: a pill that is not fine also says so in its word.
                    if pill.tone != .ok { XCTAssertNotEqual(pill.word, "Glasses attached", label) }
                    XCTAssertFalse(pill.accessibilityHint.isEmpty, label)
                }
            }
        }
    }

    func testTheSettingsRowOverEveryPhaseLockAndMicrophone() {
        XCTAssertEqual(GlassesFamilyStatus.heyCyanRow(reading(.idle, chosen: false)).action, .pair)
        for phase in Self.phases {
            for lock in Self.locks {
                for microphone in [false, true] {
                    let row = GlassesFamilyStatus.heyCyanRow(reading(phase, lock, microphone: microphone, battery: 64))
                    let label = "\(phase)/\(lock)/\(microphone)"
                    switch phase {
                    case .ready where lock == .locked:
                        XCTAssertEqual(row.status, "Locked", label)
                        XCTAssertEqual(row.action, .checkAgain, "\(label): one check per press, from a button")
                        XCTAssertEqual(row.detail, HeyCyanLockState.instruction, label)
                    case .ready:
                        XCTAssertEqual(row.status, "Connected", label)
                        XCTAssertEqual(row.action, .disconnect, label)
                        if microphone {
                            XCTAssertTrue(row.detail?.contains("microphone") == true, label)
                        } else {
                            XCTAssertNotNil(row.detail, label)
                            XCTAssertEqual(row.detail?.contains("locked") == true, lock == .unknown, label)
                        }
                    case .connecting, .discovering, .opening:
                        XCTAssertEqual(row.action, nil, label)
                    case .notThisFamily:
                        XCTAssertEqual(row.action, .pair, label)
                    case .idle, .disconnected:
                        XCTAssertEqual(row.status, "Not connected", label)
                        XCTAssertEqual(row.action, .connect, label)
                        XCTAssertEqual(row.detail, GlassesFamilyStatus.notConnectedDetail, label)
                    }
                    // Never Meta's words for HeyCyan glasses.
                    for text in [row.status, row.detail ?? ""] {
                        XCTAssertFalse(text.contains("Meta"), label)
                    }
                }
            }
        }
    }

    /// With Bluetooth unusable a press can't connect, so the row and the card say why.
    func testHeyCyanSaysWhyBluetoothStopsIt() {
        for state in HeyCyanBluetoothState.allCases {
            for phase in [HeyCyanLinkPhase.idle, .disconnected] {
                var away = reading(phase)
                away.bluetooth = state
                let problem = GlassesFamilyStatus.bluetoothProblem(state)
                XCTAssertEqual(problem != nil, state.isBlocked, state.rawValue)
                XCTAssertEqual(GlassesFamilyStatus.heyCyanRow(away).detail,
                               problem ?? GlassesFamilyStatus.notConnectedDetail, state.rawValue)
                let pill = GlassesFamilyStatus.heyCyanPill(away, glassesSupported: true)
                XCTAssertEqual(pill?.action, state.isBlocked ? .hint : .connect, state.rawValue)
                XCTAssertEqual(pill?.hint, problem, state.rawValue)
            }
        }
    }

    /// The Devices & Privacy row: Meta's words exactly as before for Meta, the HeyCyan session's for
    /// HeyCyan — and a HeyCyan link never moves Meta's words, nor Meta's phase HeyCyan's.
    func testTheDevicesRowFollowsTheChosenFamily() {
        let meta: [(GlassesConnectionPhase, String)] = [(.connected, "Connected"), (.connecting, "Connecting…"),
                                                        (.addedDisconnected, "Not connected"),
                                                        (.noGlassesAdded, "Not added")]
        for (phase, word) in meta {
            for heyCyanPhase in Self.phases {
                XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .meta, metaPhase: phase, metaPaused: false,
                                                             heyCyan: reading(heyCyanPhase, .open),
                                                             audioGlasses: .none), word)
            }
            XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .meta, metaPhase: phase, metaPaused: true,
                                                         heyCyan: .nothingChosen,
                                                         audioGlasses: .none), "Paused")
        }
        for (phase, _) in meta {
            XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .heyCyan, metaPhase: phase, metaPaused: true,
                                                         heyCyan: reading(.ready, .locked),
                                                         audioGlasses: .none), "Locked")
            XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .heyCyan, metaPhase: phase, metaPaused: false,
                                                         heyCyan: .nothingChosen,
                                                         audioGlasses: .none), "Not set up")
            XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .rokid, metaPhase: phase, metaPaused: false,
                                                         heyCyan: reading(.ready, .open), audioGlasses: .none,
                                                         rokidStatus: "Connected"), "Connected")
        }
    }

    /// The card: Meta's pill is exactly the existing one; HeyCyan's comes from its own reading and
    /// ignores Meta's phase.
    func testTheCardPillForEachFamily() {
        let phases: [GlassesConnectionPhase] = [.noGlassesAdded, .addedDisconnected, .connecting, .connected]
        for phase in phases {
            for stoodDown in [false, true] {
                XCTAssertEqual(
                    SessionCardGlassesPill.presentation(family: .meta, link: phase, stoodDown: stoodDown,
                                                        glassesSupported: true, heyCyan: reading(.ready, .open),
                                                        audioGlasses: .none, metaRegisteredBefore: true),
                    SessionCardGlassesPill.presentation(link: phase, stoodDown: stoodDown, glassesSupported: true))
                let heyCyan = SessionCardGlassesPill.presentation(family: .heyCyan, link: phase, stoodDown: stoodDown,
                                                                  glassesSupported: true, heyCyan: reading(.idle),
                                                                  audioGlasses: .none, metaRegisteredBefore: true)
                XCTAssertEqual(heyCyan?.word, "Glasses away")
                XCTAssertEqual(heyCyan?.action, .connect)
                XCTAssertEqual(heyCyan?.accessibilityLabel, heyCyan?.word)
            }
        }
        let locked = SessionCardGlassesPill.presentation(family: .heyCyan, link: .connected, stoodDown: false,
                                                         glassesSupported: true, heyCyan: reading(.ready, .locked),
                                                         audioGlasses: .none, metaRegisteredBefore: true)
        XCTAssertEqual(locked?.tint, .warn)
        XCTAssertEqual(locked?.hint, HeyCyanLockState.instruction)
        XCTAssertNil(SessionCardGlassesPill.presentation(family: .heyCyan, link: .connected, stoodDown: false,
                                                         glassesSupported: true, heyCyan: .nothingChosen,
                                                         audioGlasses: .none, metaRegisteredBefore: true),
                     "no pair chosen: the card says nothing about glasses, even with Meta's linked")
        for phase in phases {
            XCTAssertNil(SessionCardGlassesPill.presentation(family: .rokid, link: phase, stoodDown: false,
                                                             glassesSupported: true, heyCyan: reading(.ready, .open),
                                                             audioGlasses: .none, metaRegisteredBefore: true),
                         "The Rokid card must ignore the Meta link")
        }
    }

    // MARK: - Even G2

    private func even(_ phase: EvenLinkPhase) -> EvenLinkReading {
        EvenLinkReading(hasChosenGlasses: true, phase: phase)
    }

    func testTheEvenRowInEveryState() {
        let none = GlassesFamilyStatus.evenRow(.nothingChosen)
        XCTAssertEqual(none.status, "Not set up")
        XCTAssertEqual(none.action, .pair)
        let table: [(EvenLinkPhase, String, GlassesFamilyStatus.Row.Action?)] = [
            (.idle, "Not connected", .connect),
            (.disconnected, "Not connected", .connect),
            (.connecting, "Connecting…", nil),
            (.preparing, "Connected", .disconnect),
            (.ready, "Connected", .disconnect),
            (.oneSideConnected(missing: .left), "One side connected", .connect),
        ]
        for (phase, status, action) in table {
            let row = GlassesFamilyStatus.evenRow(even(phase))
            XCTAssertEqual(row.status, status, phase.name)
            XCTAssertEqual(row.action, action, phase.name)
            XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .even, metaPhase: .connected, metaPaused: false,
                                                         heyCyan: .nothingChosen, audioGlasses: .none,
                                                         even: even(phase)), status)
        }
    }

    func testOneSideConnectedNamesTheMissingTemple() throws {
        let left = try XCTUnwrap(GlassesFamilyStatus.evenRow(even(.oneSideConnected(missing: .left))).detail)
        let right = try XCTUnwrap(GlassesFamilyStatus.evenRow(even(.oneSideConnected(missing: .right))).detail)
        XCTAssertTrue(left.contains("left temple") && left.contains("both temples close"))
        XCTAssertTrue(right.contains("right temple") && right.contains("both temples close"))
        let away = try XCTUnwrap(GlassesFamilyStatus.evenRow(even(.disconnected)).detail)
        XCTAssertTrue(away.contains("when you press Connect") && away.contains("close the Even app fully"))
    }

    func testTheCardForEvenGlassesReadsOnlyTheirOwnLink() {
        let table: [(EvenLinkPhase, String, SessionCardGlassesPill.Action)] = [
            (.disconnected, "Glasses away", .connect),
            (.connecting, "Connecting…", .none),
            (.ready, "Glasses attached", .disconnect),
            (.oneSideConnected(missing: .right), "One side connected", .connect),
        ]
        for link in [GlassesConnectionPhase.noGlassesAdded, .connected] {
            func pill(_ reading: EvenLinkReading, supported: Bool = true) -> SessionCardGlassesPill.Presentation? {
                SessionCardGlassesPill.presentation(family: .even, link: link, stoodDown: false,
                                                    glassesSupported: supported, heyCyan: .nothingChosen,
                                                    audioGlasses: .none, metaRegisteredBefore: true, even: reading)
            }
            for (phase, word, action) in table {
                XCTAssertEqual(pill(even(phase))?.word, word)
                XCTAssertEqual(pill(even(phase))?.action, action)
            }
            XCTAssertNil(pill(.nothingChosen), "no pair chosen: the card says nothing about glasses")
            XCTAssertNil(pill(even(.ready), supported: false))
        }
    }

    /// Plan OZ: EYEVUE glasses' card and settings row, over every phase of their own link.
    func testEyevueGlassesReadOnlyTheirOwnLink() throws {
        func reading(_ phase: EyevueLinkPhase, chosen: Bool = true) -> EyevueLinkReading {
            EyevueLinkReading(hasChosenGlasses: chosen, phase: phase, batteryLevel: 86, bluetooth: .on)
        }
        let table: [(EyevueLinkPhase, String, SessionCardGlassesPill.Action, GlassesFamilyStatus.Row.Action?)] = [
            (.idle, "Glasses away", .connect, .connect),
            (.connecting, "Connecting…", .none, nil),
            (.discovering, "Connecting…", .none, nil),
            (.opening, "Connecting…", .none, nil),
            (.ready, "Glasses attached", .disconnect, .disconnect),
            (.notThisFamily, "Glasses not recognised", .hint, .pair),
            (.disconnected, "Glasses away", .connect, .connect),
        ]
        for link in [GlassesConnectionPhase.noGlassesAdded, .connected] {
            func pill(_ reading: EyevueLinkReading, supported: Bool = true) -> SessionCardGlassesPill.Presentation? {
                SessionCardGlassesPill.presentation(family: .eyevue, link: link, stoodDown: false,
                                                    glassesSupported: supported, heyCyan: .nothingChosen,
                                                    audioGlasses: .none, metaRegisteredBefore: true, eyevue: reading)
            }
            for (phase, word, action, rowAction) in table {
                XCTAssertEqual(pill(reading(phase))?.word, word)
                XCTAssertEqual(pill(reading(phase))?.action, action)
                XCTAssertEqual(GlassesFamilyStatus.eyevueRow(reading(phase)).action, rowAction)
            }
            XCTAssertNil(pill(.nothingChosen), "no pair chosen: the card says nothing about glasses")
            XCTAssertNil(pill(reading(.ready), supported: false))
        }
        XCTAssertEqual(GlassesFamilyStatus.eyevueRow(.nothingChosen).action, .pair)
        XCTAssertTrue(GlassesFamilyStatus.eyevueRow(reading(.ready)).detail?.contains("86") == true)
        var off = reading(.disconnected)
        off.bluetooth = .off
        XCTAssertEqual(GlassesFamilyStatus.eyevueRow(off).detail, GlassesFamilyStatus.bluetoothProblem(.off))
    }

    /// Glasses of another make are never left at "pair again and pick your glasses".
    func testTheWrongGlassesAreToldWhereToGo() {
        for chosen in [GlassesFamily.heyCyan, .eyevue] {
            for found in [nil, GlassesFamily.heyCyan, .eyevue] where found != chosen {
                let text = GlassesFamilyStatus.notThisFamilyDetail(chosen: chosen, found: found)
                XCTAssertTrue(text.contains("Settings › Devices & Privacy › Glasses"), text)
                XCTAssertTrue(text.contains(found?.plainName ?? GlassesFamily.voiceOnly.plainName), text)
            }
        }
    }

    private func card(_ family: GlassesFamily, _ link: GlassesConnectionPhase, _ audio: AudioGlassesPresence,
                      registered: Bool, supported: Bool = true) -> SessionCardGlassesPill.Presentation? {
        SessionCardGlassesPill.presentation(family: family, link: link, stoodDown: false, glassesSupported: supported,
                                            heyCyan: .nothingChosen, audioGlasses: audio,
                                            metaRegisteredBefore: registered)
    }

    /// Plan MF P0: voice-only glasses on the card, for their own family and for a phone that has never
    /// had Meta's. Meta's own pill is untouched in every state it draws one.
    func testTheCardForVoiceOnlyGlasses() {
        let heard = AudioGlassesPresence.audioOnly(portName: "Sam's Glasses")
        let phases: [GlassesConnectionPhase] = [.noGlassesAdded, .addedDisconnected, .connecting, .connected]
        for phase in phases {
            let own = card(.voiceOnly, phase, heard, registered: true)
            XCTAssertEqual(own?.word, "Voice-only glasses")
            XCTAssertEqual(own?.action, .hint)
            XCTAssertNil(card(.voiceOnly, phase, .none, registered: true), "not in view is not called away")
            XCTAssertNil(card(.voiceOnly, phase, heard, registered: true, supported: false))
            XCTAssertNil(card(.heyCyan, phase, heard, registered: false), "HeyCyan's card reads only its own link")
            let meta = SessionCardGlassesPill.presentation(link: phase, stoodDown: false, glassesSupported: true)
            XCTAssertEqual(card(.meta, phase, heard, registered: true), meta)
            if phase != .noGlassesAdded { XCTAssertEqual(card(.meta, phase, heard, registered: false), meta) }
        }
        let never = card(.meta, .noGlassesAdded, heard, registered: false)
        XCTAssertEqual(never?.word, "Voice-only glasses")
        XCTAssertNotEqual(never?.hint, card(.voiceOnly, .noGlassesAdded, heard, registered: false)?.hint,
                          "it says where a camera could be connected")
        XCTAssertNil(card(.meta, .noGlassesAdded, .none, registered: false))
    }

    func testTheSettingsRowForVoiceOnlyGlasses() {
        for (audio, word) in [(AudioGlassesPresence.none, "Not in view"),
                              (.audioOnly(portName: "Sam's Glasses"), "Connected for voice")] {
            XCTAssertEqual(GlassesFamilyStatus.rowStatus(family: .voiceOnly, metaPhase: .connected, metaPaused: true,
                                                         heyCyan: reading(.ready, .open), audioGlasses: audio), word)
        }
    }
}
