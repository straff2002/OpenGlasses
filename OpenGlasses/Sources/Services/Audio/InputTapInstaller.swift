import AVFoundation
import ObjCExceptionCatcher

/// Runs one Objective-C framework call and reports an `NSException` it raises as a Swift error.
///
/// Swift cannot catch an Objective-C exception: it reaches `std::terminate` and the app aborts.
/// Wrap only the single framework call that is known to raise for a refused request — never Swift
/// code, whose cleanup an unwinding exception skips.
enum ObjCExceptionGuard {
    static func run(_ body: () -> Void) throws {
        try OGObjCExceptionCatcher.perform(body)
    }

    /// The exception's name, when `error` came from `run`. Apple's own text, never user data.
    static func exceptionName(of error: Error) -> String? {
        let nsError = error as NSError
        guard nsError.domain == OGObjCExceptionErrorDomain else { return nil }
        return nsError.userInfo[OGObjCExceptionNameKey] as? String
    }
}

extension AVAudioNode {
    /// `installTap(onBus:bufferSize:format:block:)`, but a refused tap throws instead of aborting.
    ///
    /// AVFAudio raises an Objective-C exception when the tap format no longer matches the node's
    /// hardware input — the rate or channel count moved with a Bluetooth route change between the
    /// format being read and the tap being installed, or a fresh engine still reports the previous
    /// route. TestFlight builds 581, 770, 802, 808 and 821 aborted there from the wake-word
    /// listener and the live session's capture, even with the format checked first: the check and
    /// the tap are two reads of a route that can change in between. The checks in
    /// `AudioFormatFactory` stay (they name the cause in the log); this is what makes a missed case
    /// a failed start rather than a crash. Every caller already handles a throw as a failed start.
    ///
    /// Throws `AudioSessionError.invalidFormat(context:)`.
    func installTapCatchingRefusal(onBus bus: AVAudioNodeBus,
                                   bufferSize: AVAudioFrameCount,
                                   format: AVAudioFormat?,
                                   subsystem: PrivacyLog.AudioSubsystem,
                                   context: String,
                                   block: @escaping AVAudioNodeTapBlock) throws {
        do {
            try ObjCExceptionGuard.run {
                installTap(onBus: bus, bufferSize: bufferSize, format: format, block: block)
            }
        } catch {
            let hardware = (self as? AVAudioInputNode)?.inputFormat(forBus: bus)
            PrivacyLog.audio(subsystem, .formatInvalid,
                             detail: PrivacyToken("tapRefused"),
                             hertz: format.map { Int($0.sampleRate) },
                             channels: format.map { Int($0.channelCount) })
            if let hardware {
                PrivacyLog.audio(subsystem, .formatInvalid,
                                 detail: PrivacyToken("tapRefusedHardware"),
                                 hertz: Int(hardware.sampleRate),
                                 channels: Int(hardware.channelCount))
            }
            throw AudioSessionError.invalidFormat(context: context)
        }
    }
}
