import AVFoundation
import XCTest
@testable import OpenGlasses

/// Tests the pure, throwing `AVAudioFormat` constructor that replaces the force-unwrapped
/// `AVAudioFormat(...)!` calls in the realtime audio managers. Valid params yield a matching
/// format; degenerate params throw a typed `AudioSessionError.invalidFormat(context:)` instead
/// of trapping (the crash these glasses hit on unexpected Bluetooth/LE-Audio input formats).
final class AudioFormatFactoryTests: XCTestCase {

    func testValidInt16InterleavedFormat() throws {
        let format = try AudioFormatFactory.pcm(
            .pcmFormatInt16,
            sampleRate: 24000,
            channels: 1,
            interleaved: true,
            context: "playback"
        )
        XCTAssertEqual(format.sampleRate, 24000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(format.commonFormat, .pcmFormatInt16)
        XCTAssertTrue(format.isInterleaved)
    }

    func testValidFloat32NonInterleavedFormat() throws {
        let format = try AudioFormatFactory.pcm(
            .pcmFormatFloat32,
            sampleRate: 16000,
            channels: 1,
            interleaved: false,
            context: "capture resampling"
        )
        XCTAssertEqual(format.sampleRate, 16000)
        XCTAssertEqual(format.channelCount, 1)
        XCTAssertEqual(format.commonFormat, .pcmFormatFloat32)
        XCTAssertFalse(format.isInterleaved)
    }

    func testZeroSampleRateThrowsInvalidFormatWithContext() {
        XCTAssertThrowsError(
            try AudioFormatFactory.pcm(
                .pcmFormatFloat32,
                sampleRate: 0,
                channels: 1,
                interleaved: false,
                context: "playback"
            )
        ) { error in
            XCTAssertEqual(error as? AudioSessionError, .invalidFormat(context: "playback"))
        }
    }

    func testZeroChannelsThrowsInvalidFormatWithContext() {
        XCTAssertThrowsError(
            try AudioFormatFactory.pcm(
                .pcmFormatFloat32,
                sampleRate: 16000,
                channels: 0,
                interleaved: false,
                context: "capture resampling"
            )
        ) { error in
            XCTAssertEqual(error as? AudioSessionError, .invalidFormat(context: "capture resampling"))
        }
    }

    func testContextIsPreservedInThrownError() {
        XCTAssertThrowsError(
            try AudioFormatFactory.pcm(
                .pcmFormatInt16,
                sampleRate: -1,
                channels: 2,
                interleaved: true,
                context: "diagnostic-marker"
            )
        ) { error in
            guard case .invalidFormat(let context)? = error as? AudioSessionError else {
                return XCTFail("Expected AudioSessionError.invalidFormat, got \(error)")
            }
            XCTAssertEqual(context, "diagnostic-marker")
        }
    }
}

/// The guard in front of `installTap`: a 0 Hz / 0-channel input format — what the input node
/// reports while the microphone is unavailable — raises an uncatchable Objective-C exception
/// if a tap is installed on it (TestFlight build 463, "in background with Meta AI open").
final class TapFormatGuardTests: XCTestCase {

    func testAnEmptyFormatIsNotUsableForATap() {
        // `AVAudioFormat()` is the empty format: 0 Hz, 0 channels — the same shape an inactive
        // input reports.
        let empty = AVAudioFormat()
        XCTAssertEqual(empty.sampleRate, 0)
        XCTAssertEqual(empty.channelCount, 0)
        XCTAssertFalse(AudioFormatFactory.isUsableTapFormat(empty))
    }

    func testARealInputFormatIsUsable() throws {
        let format = try AudioFormatFactory.pcm(.pcmFormatFloat32, sampleRate: 48000, channels: 1,
                                                interleaved: false, context: "capture")
        XCTAssertTrue(AudioFormatFactory.isUsableTapFormat(format))
    }

    func testEitherZeroDimensionIsRefused() {
        XCTAssertFalse(AudioFormatFactory.isUsableTapFormat(sampleRate: 0, channelCount: 1))
        XCTAssertFalse(AudioFormatFactory.isUsableTapFormat(sampleRate: 16000, channelCount: 0))
        XCTAssertTrue(AudioFormatFactory.isUsableTapFormat(sampleRate: 16000, channelCount: 1))
    }

    // MARK: - Stale tap format (build 581)

    func testATapFormatAtTheHardwareRateMatches() {
        XCTAssertTrue(AudioFormatFactory.tapFormatMatchesHardware(tapSampleRate: 48000,
                                                                  hardwareSampleRate: 48000))
        XCTAssertTrue(AudioFormatFactory.tapFormatMatchesHardware(tapSampleRate: 16000,
                                                                  hardwareSampleRate: 16000))
    }

    func testARateLeftOverFromTheLastRouteDoesNotMatch() {
        // The reset shape: the node still says 48 kHz after the session moved to a 16 kHz
        // Bluetooth route, or the other way round.
        XCTAssertFalse(AudioFormatFactory.tapFormatMatchesHardware(tapSampleRate: 48000,
                                                                   hardwareSampleRate: 16000))
        XCTAssertFalse(AudioFormatFactory.tapFormatMatchesHardware(tapSampleRate: 16000,
                                                                   hardwareSampleRate: 24000))
    }

    func testAnUnknownHardwareRateIsNotAMismatch() {
        // 0 Hz is the unavailable input `isUsableTapFormat` already refuses; this check must not
        // turn it into a second, differently logged refusal.
        XCTAssertTrue(AudioFormatFactory.tapFormatMatchesHardware(tapSampleRate: 48000,
                                                                  hardwareSampleRate: 0))
    }

    // MARK: - Both checks together (builds 770, 802, 808)

    func testATapAtTheHardwareRateIsSafe() {
        XCTAssertNil(AudioFormatFactory.inputTapRefusal(tapSampleRate: 48000, tapChannelCount: 1,
                                                        hardwareSampleRate: 48000))
        XCTAssertNil(AudioFormatFactory.inputTapRefusal(tapSampleRate: 16000, tapChannelCount: 1,
                                                        hardwareSampleRate: 16000))
    }

    func testTheRebuildAfterARouteChangeIsRefusedAsStale() {
        // The 808 shape: the listener rebuilt its engine on a configuration change, and the new
        // engine's input node still reported the old route's rate.
        XCTAssertEqual(AudioFormatFactory.inputTapRefusal(tapSampleRate: 48000, tapChannelCount: 1,
                                                          hardwareSampleRate: 16000), .staleRate)
        XCTAssertEqual(AudioFormatFactory.inputTapRefusal(tapSampleRate: 16000, tapChannelCount: 1,
                                                          hardwareSampleRate: 48000), .staleRate)
    }

    func testAnEmptyFormatIsUnavailableBeforeItIsStale() {
        // AVFAudio checks the empty format first; so does this, and logs it as it always was.
        XCTAssertEqual(AudioFormatFactory.inputTapRefusal(tapSampleRate: 0, tapChannelCount: 0,
                                                          hardwareSampleRate: 48000), .unavailable)
        XCTAssertEqual(AudioFormatFactory.inputTapRefusal(tapSampleRate: 48000, tapChannelCount: 0,
                                                          hardwareSampleRate: 16000), .unavailable)
    }

    func testAnUnknownOrSkippedHardwareRateDoesNotRefuse() {
        XCTAssertNil(AudioFormatFactory.inputTapRefusal(tapSampleRate: 48000, tapChannelCount: 1,
                                                        hardwareSampleRate: 0))
        // Voice processing passes nil: its IO unit runs at its own rate.
        XCTAssertNil(AudioFormatFactory.inputTapRefusal(tapSampleRate: 24000, tapChannelCount: 1,
                                                        hardwareSampleRate: nil))
    }

    func testTheFormatOverloadReadsBothFormats() throws {
        let tap = try AudioFormatFactory.pcm(.pcmFormatFloat32, sampleRate: 48000, channels: 1,
                                             interleaved: false, context: "tap")
        let hardware = try AudioFormatFactory.pcm(.pcmFormatFloat32, sampleRate: 16000, channels: 1,
                                                  interleaved: false, context: "hardware")
        XCTAssertEqual(AudioFormatFactory.inputTapRefusal(tap: tap, hardware: hardware), .staleRate)
        XCTAssertNil(AudioFormatFactory.inputTapRefusal(tap: tap, hardware: tap))
        XCTAssertNil(AudioFormatFactory.inputTapRefusal(tap: tap, hardware: nil))
        XCTAssertEqual(AudioFormatFactory.inputTapRefusal(tap: AVAudioFormat(), hardware: hardware),
                       .unavailable)
    }

    func testRefusalsLogAsTokens() {
        XCTAssertEqual(PrivacyToken(AudioFormatFactory.InputTapRefusal.unavailable.token).description,
                       "formatInvalid")
        XCTAssertEqual(PrivacyToken(AudioFormatFactory.InputTapRefusal.staleRate.token).description,
                       "staleInputFormat")
    }
}

/// Every microphone tap asks the hardware first. The stale-rate check existed since build 581 but
/// only the realtime engine used it, and the wake-word listener crashed on the same exception in
/// builds 770, 802 and 808. Read from the sources: a real input node can't be made to go stale in
/// a headless test.
final class InputTapHardwareCheckGuardTests: XCTestCase {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    /// A file that installs a tap on an input node also checks the tap format against the
    /// hardware. Comments are skipped.
    func testEveryInputNodeTapChecksTheHardwareRate() throws {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources,
                                                                      includingPropertiesForKeys: nil))
        var tapping: [String] = []
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let code = try String(contentsOf: url, encoding: .utf8)
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("///") }
                .joined(separator: "\n")
            guard code.range(of: #"[iI]nputNode\.installTap(CatchingRefusal)?\(onBus"#,
                             options: .regularExpression) != nil
            else { continue }
            tapping.append(url.lastPathComponent)
            if !code.contains("AudioFormatFactory.inputTapRefusal(")
                && !code.contains("AudioFormatFactory.tapFormatMatchesHardware(") {
                offenders.append(url.lastPathComponent)
            }
        }
        // The scan must see the taps it guards, or a moved folder would pass it silently.
        XCTAssertTrue(tapping.contains("WakeWordService.swift"), "\(tapping)")
        XCTAssertGreaterThanOrEqual(tapping.count, 5, "\(tapping)")
        XCTAssertEqual(offenders, [],
                       "check AudioFormatFactory.inputTapRefusal(tap:hardware:) before installTap")
    }
}

/// A refused tap throws instead of aborting. AVFAudio raises an Objective-C exception when a tap
/// can't be installed — the format no longer matching the hardware after a route change is the
/// field case (builds 581, 770, 802, 808 and 821 aborted in InstallTapOnNode, 821 past the format
/// checks above) — and Swift cannot catch one.
final class InputTapRefusalTests: XCTestCase {

    func testObjCExceptionBecomesASwiftError() {
        XCTAssertThrowsError(try ObjCExceptionGuard.run {
            NSException(name: .invalidArgumentException, reason: "test refusal", userInfo: nil).raise()
        }) { error in
            XCTAssertEqual(ObjCExceptionGuard.exceptionName(of: error),
                           NSExceptionName.invalidArgumentException.rawValue)
            XCTAssertEqual(error.localizedDescription, "test refusal")
        }
    }

    func testNoExceptionRunsTheBodyOnce() throws {
        var runs = 0
        try ObjCExceptionGuard.run { runs += 1 }
        XCTAssertEqual(runs, 1)
    }

    func testOtherErrorsAreNotNamedAsExceptions() {
        XCTAssertNil(ObjCExceptionGuard.exceptionName(of: AudioSessionError.microphonePermissionDenied))
    }

    /// A real AVFAudio refusal, reachable without a microphone: a second tap on the same bus
    /// raises the same kind of exception as a stale-format tap does on a device.
    func testARefusedTapThrowsInvalidFormat() throws {
        let engine = AVAudioEngine()
        let mixer = engine.mainMixerNode
        try mixer.installTapCatchingRefusal(onBus: 0, bufferSize: 1024, format: nil,
                                            subsystem: .captureTap, context: "test tap") { _, _ in }
        defer { mixer.removeTap(onBus: 0) }
        XCTAssertThrowsError(
            try mixer.installTapCatchingRefusal(onBus: 0, bufferSize: 1024, format: nil,
                                                subsystem: .captureTap, context: "test tap") { _, _ in }
        ) { error in
            XCTAssertEqual(error as? AudioSessionError, .invalidFormat(context: "test tap"))
        }
    }
}

/// No microphone tap is installed raw: every one goes through `installTapCatchingRefusal`, so the
/// next route change the format checks miss is a failed start, not an abort.
final class InputTapRefusalGuardTests: XCTestCase {

    private static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("OpenGlasses/Sources")

    func testNoRawInstallTapOutsideTheInstaller() throws {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: Self.sources,
                                                                      includingPropertiesForKeys: nil))
        var guarded = 0
        var offenders: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let code = try String(contentsOf: url, encoding: .utf8)
                .components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            if code.contains("installTapCatchingRefusal(onBus") { guarded += 1 }
            guard url.lastPathComponent != "InputTapInstaller.swift" else { continue }
            if code.range(of: #"\.installTap\(onBus"#, options: .regularExpression) != nil {
                offenders.append(url.lastPathComponent)
            }
        }
        // The scan must see the taps it guards, or a moved folder would pass it silently.
        XCTAssertGreaterThanOrEqual(guarded, 5)
        XCTAssertEqual(offenders, [], "install taps with installTapCatchingRefusal(onBus:...)")
    }
}
