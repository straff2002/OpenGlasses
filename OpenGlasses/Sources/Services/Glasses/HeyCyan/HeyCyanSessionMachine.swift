import Foundation

/// Whether the vendor's authorisation gate is open, as far as replies have shown
/// (`docs/heycyan-protocol.md` §2.3). Derived **only** from observed `0x41` replies: `03` alone is
/// locked, any other well-formed control reply is open, and nothing else moves it.
enum HeyCyanLockState: String, Equatable, Sendable {
    case unknown
    case open
    case locked

    /// What the wearer is told, once, when a lock is seen. Our app never opens the gate itself: the
    /// exchange belongs to the vendor and is not something to imitate or work around.
    static let instruction = String(localized: "These glasses are locked. Open the HeyCyan app once to unlock them, then come back. You'll need to do this again each time the glasses restart.")
}

/// How far the link has come.
enum HeyCyanLinkPhase: String, Equatable, Sendable {
    case idle
    case connecting
    /// Connected; services being discovered, the notify characteristic being subscribed.
    case discovering
    /// Subscribed; the opening requests are going out.
    case opening
    case ready
    /// Connected, but there is no serial service: not this protocol, whatever the name said.
    case notThisFamily
    case disconnected
}

/// The session state machine for one HeyCyan-family connection (Plan IG P1/P2). Pure: the session
/// object feeds it transport events, frames and ticks with the time, and performs its effects.
///
/// # Opening sequence
///
/// Notify subscription comes first, before any write (the only set-up the vendor SDK does). Then,
/// paced ``openingPace`` apart (field report: 150 ms), in the order a working pure-BLE client used:
/// **version** (answers even on a locked unit, so identification works whatever the lock), **time
/// sync** (every connection: unsynced glasses misdate their media), **capability**, **media counts**
/// (`02 04`, which doubles as the first lock probe) and **battery**. Replies are not awaited: the
/// time-sync reply carries nothing, and a missing reply must not stall the rest.
///
/// Nothing in the sequence turns the glasses' own wake word on (a working client does): their voice
/// mode would take the microphone and lock the camera out.
struct HeyCyanSessionMachine {

    static let openingPace: TimeInterval = 0.15
    /// From the request to the serial channel being ready, whatever held it up: Bluetooth itself, the
    /// connect, discovery or the subscription. CoreBluetooth would wait for ever.
    static let connectTimeout: TimeInterval = 15

    enum Input: Equatable {
        case connectRequested
        case linkConnected
        /// Services discovered, notify subscribed and discovery settled.
        case serialChannelReady
        case serialServiceMissing
        case deviceInformation(firmware: String?, hardware: String?, software: String?)
        case maximumWriteLength(Int)
        case notification(CaptureNotification)
        case disconnected
        case tick
        /// The wearer came back (from the vendor's app, say): check the lock once more.
        case reprobeLock
    }

    enum Effect: Equatable {
        case send(CaptureCommand)
        /// The lock was seen for the first time on this connection. Say it, once.
        case reportLock(String)
        case photoTaken
        case voiceActivated
        case voiceWindowEnded
        case lockChanged(HeyCyanLockState)
        case phaseChanged(HeyCyanLinkPhase)
        /// The connect took too long. Drop the link and say `disconnected`.
        case connectTimedOut
    }

    enum OpeningStep: String, CaseIterable, Equatable {
        case version, timeSync, capability, mediaCounts, battery
    }

    var requestForm: CaptureCommand.ReadForm = .sdk
    var makeTimeSync: () -> HeyCyanTimeSync = { .now() }

    private(set) var phase: HeyCyanLinkPhase = .idle
    private(set) var lock: HeyCyanLockState = .unknown
    private(set) var lockReported = false
    private(set) var reprobeOutstanding = false
    private(set) var pendingOpening: [OpeningStep] = []
    private(set) var nextOpeningAt: TimeInterval = 0
    private var connectDeadline: TimeInterval?
    /// The opening requests sent, and those that got any reply, the last time a link opened. Kept after
    /// the link goes, because that is when a report is made.
    private(set) var openingSent: Set<OpeningStep> = []
    private(set) var openingAnswered: Set<OpeningStep> = []

    private(set) var version: HeyCyanVersion?
    private(set) var deviceInformation: (firmware: String?, hardware: String?, software: String?)?
    private(set) var battery: HeyCyanBattery?
    private(set) var capability: HeyCyanCapability?
    private(set) var mediaCounts: (photos: UInt16, videos: UInt16, audio: UInt16)?
    private(set) var unsyncedMedia: UInt8?
    private(set) var lastEvent: HeyCyanDeviceEvent?
    private(set) var glassesVoiceActive = false
    /// The glasses acknowledged transfer mode (`04`) and not yet its exit (`09`). This app never
    /// enters it; the record exists so a capture refuses rather than shoots into a transfer.
    private(set) var transferMode = false
    private(set) var maximumWriteLength: Int?

    init() {}

    /// Connected and past the opening sequence. Captures wait for this.
    var isReady: Bool { phase == .ready }

    mutating func handle(_ input: Input, at now: TimeInterval) -> [Effect] {
        var effects: [Effect] = []
        switch input {
        case .connectRequested:
            reset()
            connectDeadline = now + Self.connectTimeout
            move(to: .connecting, into: &effects)
        case .linkConnected:
            move(to: .discovering, into: &effects)
        case .serialServiceMissing:
            connectDeadline = nil
            move(to: .notThisFamily, into: &effects)
        case .serialChannelReady:
            guard phase == .discovering || phase == .connecting else { break }
            connectDeadline = nil
            openingSent = []
            openingAnswered = []
            pendingOpening = OpeningStep.allCases
            nextOpeningAt = now
            move(to: .opening, into: &effects)
            sendOpeningIfDue(at: now, into: &effects)
        case .deviceInformation(let firmware, let hardware, let software):
            deviceInformation = (firmware, hardware, software)
        case .maximumWriteLength(let length):
            maximumWriteLength = length
        case .notification(let notification):
            receive(notification, into: &effects)
        case .disconnected:
            reset()
            move(to: .disconnected, into: &effects)
        case .tick:
            if let deadline = connectDeadline, now >= deadline {
                connectDeadline = nil
                effects.append(.connectTimedOut)
            }
            sendOpeningIfDue(at: now, into: &effects)
        case .reprobeLock:
            guard lock == .locked, !reprobeOutstanding, phase == .ready || phase == .opening else { break }
            reprobeOutstanding = true
            effects.append(.send(.control(.readMediaCounts)))
        }
        return effects
    }

    /// The glasses' voice mode was released by us (mode `0B` sent).
    mutating func noteVoiceReleased() { glassesVoiceActive = false }

    // MARK: - Internals

    private mutating func reset() {
        connectDeadline = nil
        lock = .unknown
        lockReported = false
        reprobeOutstanding = false
        pendingOpening = []
        glassesVoiceActive = false
        transferMode = false
        battery = nil
        version = nil
        capability = nil
        mediaCounts = nil
        unsyncedMedia = nil
        lastEvent = nil
        deviceInformation = nil
        maximumWriteLength = nil
    }

    private mutating func move(to next: HeyCyanLinkPhase, into effects: inout [Effect]) {
        guard phase != next else { return }
        phase = next
        effects.append(.phaseChanged(next))
    }

    private mutating func sendOpeningIfDue(at now: TimeInterval, into effects: inout [Effect]) {
        guard phase == .opening, now >= nextOpeningAt else { return }
        guard !pendingOpening.isEmpty else { return }
        let step = pendingOpening.removeFirst()
        effects.append(.send(command(for: step)))
        openingSent.insert(step)
        nextOpeningAt = now + Self.openingPace
        if pendingOpening.isEmpty { move(to: .ready, into: &effects) }
    }

    private func command(for step: OpeningStep) -> CaptureCommand {
        switch step {
        case .version: return .version(requestForm)
        case .timeSync: return .timeSync(makeTimeSync())
        case .capability: return .capability(requestForm)
        case .mediaCounts: return .control(.readMediaCounts)
        case .battery: return .battery(requestForm)
        }
    }

    /// The opening request a frame answers. A refusal and a reply too short to read are answers too:
    /// the question is whether the glasses talk at all.
    private static func openingStep(answeredBy notification: CaptureNotification) -> OpeningStep? {
        switch notification {
        case .version, .malformed(opcode: CaptureCommand.versionOpcode, payload: _): return .version
        case .timeSyncAcknowledged: return .timeSync
        case .capability, .malformed(opcode: CaptureCommand.capabilityOpcode, payload: _): return .capability
        case .control(.mediaCounts), .control(.locked), .control(.unreadable): return .mediaCounts
        case .battery, .malformed(opcode: CaptureCommand.batteryOpcode, payload: _): return .battery
        default: return nil
        }
    }

    private mutating func receive(_ notification: CaptureNotification, into effects: inout [Effect]) {
        if let step = Self.openingStep(answeredBy: notification), openingSent.contains(step) {
            openingAnswered.insert(step)
        }
        switch notification {
        case .control(let reply):
            observeLock(from: reply, into: &effects)
            switch reply {
            case .mediaCounts(let photos, let videos, let audio):
                mediaCounts = (photos, videos, audio)
            case .mode(let ack) where ack.echoes(.transfer):
                transferMode = true
            case .mode(let ack) where ack.echoes(.transferStop):
                transferMode = false
            default:
                break
            }
        case .battery(let reading):
            battery = reading
        case .version(let reading):
            version = reading
        case .capability(let reading):
            capability = reading
        case .event(let event):
            lastEvent = event
            switch event {
            case .photoTaken:
                effects.append(.photoTaken)
            case .voiceActivated(let active):
                if active != false {
                    glassesVoiceActive = true
                    effects.append(.voiceActivated)
                }
            case .voiceWindowEnded:
                glassesVoiceActive = false
                effects.append(.voiceWindowEnded)
            case .battery(let level, let charging):
                if let level { battery = HeyCyanBattery(level: level, isCharging: charging) }
            case .unsyncedMediaCount(let count):
                unsyncedMedia = count
            default:
                break
            }
        default:
            break
        }
    }

    private mutating func observeLock(from reply: CaptureControlReply, into effects: inout [Effect]) {
        let observed: HeyCyanLockState
        if reply == .locked {
            observed = .locked
        } else if reply.showsUnlocked {
            observed = .open
        } else {
            return
        }
        reprobeOutstanding = false
        if observed != lock {
            lock = observed
            effects.append(.lockChanged(observed))
        }
        if observed == .locked, !lockReported {
            lockReported = true
            effects.append(.reportLock(HeyCyanLockState.instruction))
        }
    }
}
