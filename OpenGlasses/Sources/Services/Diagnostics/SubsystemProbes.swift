import Foundation

/// The live edge of the subsystem self-test: each probe exercises the real
/// service, so `SubsystemTestRunner` stays a pure, unit-tested core.
///
/// Kept apart from the screen that runs them (the Advanced & Support page,
/// `DiagnosticsSupportView`). The Developer panel ran its own copy of the same six
/// checks until both sat one page apart; there is one self-test now.
@MainActor
enum SubsystemProbes {

    static func makeRunner(appState: AppState) -> SubsystemTestRunner {
        var tests: [SubsystemTest] = [
            SubsystemTest(id: "glasses", name: "Glasses Link", icon: "eyeglasses") { @MainActor in
                guard appState.isConnected else {
                    // Which kind of not connected (Plan HX P3). "Pair via the Meta AI app" was
                    // the answer to someone who had paired.
                    return .fail(appState.glassesService.reachability.probeDetail, reason: .glassesNotConnected)
                }
                let name = appState.glassesService.deviceName ?? "Glasses"
                let battery = appState.glassesService.batteryLevel.map { " · \($0)%" } ?? ""
                return .pass("\(name)\(battery)")
            },
            SubsystemTest(id: "camera", name: "Camera Photo", icon: "camera") { @MainActor in
                guard appState.isConnected else {
                    return .fail("Needs connected glasses", reason: .glassesNotConnected)
                }
                do {
                    let data = try await appState.cameraService.capturePhoto()
                    return .pass("\(max(1, data.count / 1024)) KB photo")
                } catch {
                    return .fail(error.localizedDescription, reason: .error(SafeErrorSummary(error)))
                }
            },
            SubsystemTest(id: "hud", name: "HUD Render", icon: "rectangle.dashed") { @MainActor in
                guard appState.glassesDisplay.hasDisplayCapability else {
                    return .fail("No display on this device", reason: .noDisplay)
                }
                appState.glassesDisplay.showNotification(
                    title: "Test", body: "Self-test render check", icon: .info, duration: 4
                )
                return .pass("Card sent to lens")
            },
            SubsystemTest(id: "query", name: "AI Query", icon: "brain.head.profile") { @MainActor in
                guard Config.activeModel != nil else {
                    return .fail("No model configured", reason: .noModel)
                }
                do {
                    let reply = try await appState.llmService.completeStateless(
                        "Reply with exactly: OK",
                        system: "You are a connectivity probe. Reply with exactly: OK"
                    )
                    let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.localizedCaseInsensitiveContains("ok")
                        ? .pass(Config.activeModel?.name ?? "Model answered")
                        : .fail("Unexpected reply: \(String(trimmed.prefix(60)))", reason: .unexpectedReply)
                } catch {
                    return .fail(error.localizedDescription, reason: .serviceError(SafeErrorSummary(error)))
                }
            },
            SubsystemTest(id: "tts", name: "Text to Speech", icon: "speaker.wave.2") { @MainActor in
                await appState.speechService.speak(String(localized: "Test okay"), source: .diagnostic, urgency: .low, mirrorToHUD: false)
                return .pass("Spoken")
            },
        ]
        #if !AVENKIN_PHONE_ONLY
        tests.append(SubsystemTest(id: "telemetry", name: "SDK Telemetry", icon: "antenna.radiowaves.left.and.right.slash") { @MainActor in
            // Verifies on-device what only a packet capture could otherwise tell us: that the
            // glasses SDK's data collection is off in the *shipped* bundle, and that nothing
            // has had to be blocked at the network layer to keep it that way.
            let optOut = MetaTelemetryBlock.bundleOptOut
            let blocked = MetaTelemetryBlock.blockedCount
            if !optOut.analytics || !optOut.crashReporting {
                let missing = [optOut.analytics ? nil : "Analytics",
                               optOut.crashReporting ? nil : "CrashReporting"].compactMap { $0 }
                return .fail("Opt-out missing from Info.plist: \(missing.joined(separator: ", "))",
                             reason: .telemetryOptOutMissing)
            }
            if blocked > 0 {
                return .fail("Opt-out set but ignored — \(blocked) upload(s) blocked at the network layer",
                             reason: .telemetryUploadsBlocked)
            }
            return .pass("Opt-out set · no uploads attempted")
        })
        #endif
        tests.append(SubsystemTest(id: "wakeword", name: "Wake Word", icon: "waveform.badge.mic") { @MainActor in
            // Name the switch that is actually off. "Check mic permission or silent mode" was
            // the answer on build 420 when the real cause was the master listening switch,
            // which neither of those hints leads to.
            if appState.wakeWordService.isListening {
                return .pass("Listening for “\(Config.wakePhrase.capitalized)”")
            }
            if !appState.listeningEnabled {
                return .fail("Listening is switched off — turn on Listen for Wake Phrase in Settings › Assistant › Voice & Triggers",
                             reason: .listeningOff)
            }
            if Config.silentMode {
                return .fail("Push-to-Talk is on — the wake phrase is not listened for", reason: .pushToTalk)
            }
            if appState.micMuted {
                return .fail("Microphone is muted", reason: .microphoneMuted)
            }
            return .fail("Not listening — check microphone and speech recognition permission",
                         reason: .notListening)
        })
        let availableTests = GlassesSupportPolicy.isSupported ? tests : tests.filter {
            !["glasses", "camera", "hud", "telemetry"].contains($0.id)
        }
        return SubsystemTestRunner(tests: availableTests, log: { [weak appState] message in
            appState?.addDebugEvent(message)
        })
    }
}
