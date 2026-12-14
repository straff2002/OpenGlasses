#if DAT_EXPERIMENTAL
import Foundation

// Plan OD P1. Compiled only in a project generated with AVENKIN_DAT_EXPERIMENTAL=1 (TestFlight
// only, never submitted for review); `DATExperimentalGuardTests` keeps it that way.

/// Listens to the glasses' capture button and hands each short or double press to the temple taps'
/// resolver, earcons and performer (`TempleActionResolver`, `TempleGestureDispatcher.carryOut`),
/// with the action the wearer chose for it (`CaptureButtonMap`). Holding the button is Meta's
/// (video) and is only counted. Modelled on `LensBandNavService`:
///
/// - **Only while it can matter.** The channel is opened when a pair's link is connected, the
///   wearer's switch lets the feature run (`DATExperimentalPolicy`, off by default) and nobody
///   ahead of it wants Inputs, and closed as soon as any of those stops holding.
/// - **Last in line for the session's one Inputs capability** (decision 6): a probe run, then the
///   page view's band channel, then this. Before either adds Inputs, this hands it back (`yield`)
///   and stays closed until they are done (`update(othersAhead:)`).
/// - **A failed or ended channel is not asked for again for the same connection**, so a pair that
///   refuses Inputs costs one attempt a connection. The wearer switching it off and on again asks
///   again.
@MainActor
final class CaptureButtonTalkService {
    private let source: InputsSource
    private let isEnabled: () -> Bool
    private let loadMap: () -> CaptureButtonMap
    private let ledger: CaptureButtonLedger
    /// Who resolves and carries out a press: `AppState` in the app.
    weak var performer: TempleActionPerforming?

    private var connected: [String] = []
    /// A probe run or the band channel holds or wants Inputs.
    private var othersAhead = false
    /// One of them is about to add it: the channel was handed back and stays closed until
    /// `update(othersAhead: false)`.
    private var yielding = false
    /// The connection the channel failed or ended on: not asked for again while it lasts.
    private var heldOffDevice: String?

    private var channel: InputsChannel?
    private var deviceId: String?
    private var openTask: Task<Void, Never>?
    /// Bumped at every open and every stop, so a late callback from an old channel is ignored.
    private var run = 0
    private var listening = false

    init(source: InputsSource,
         isEnabled: @escaping () -> Bool,
         loadMap: @escaping () -> CaptureButtonMap = { CaptureButtonMapStore().load() },
         ledger: CaptureButtonLedger) {
        self.source = source
        self.isEnabled = isEnabled
        self.loadMap = loadMap
        self.ledger = ledger
    }

    /// A channel is open or being opened.
    var isListening: Bool { channel != nil || openTask != nil }

    func update(connectedDeviceIds ids: [String]) {
        connected = ids
        if let held = heldOffDevice, !ids.contains(held) { heldOffDevice = nil }
        refresh()
    }

    /// Whether a probe run or the page view's band channel holds or wants Inputs.
    func update(othersAhead: Bool) {
        self.othersAhead = othersAhead
        if !othersAhead { yielding = false }
        refresh()
    }

    /// Hands the capability back before a probe or the band channel adds it: stops the channel and
    /// waits for an open in flight to finish (and remove what it added), so they never share it.
    func yield() async {
        yielding = true
        let pending = openTask
        refresh()
        await pending?.value
    }

    /// Opens or closes the channel to match what is true now. Also the wearer's switch changing.
    func refresh() {
        let switchedOn = isEnabled()
        // Switched off, a failed connection is forgotten: switching back on asks again.
        if !switchedOn { heldOffDevice = nil }
        let heldOff = heldOffDevice.map { connected.contains($0) } ?? false
        let wanted = switchedOn && !connected.isEmpty && !othersAhead && !yielding && !heldOff
        if !wanted {
            stop()
            // A failure or an end keeps its reading for the report until the connection changes.
            if !heldOff {
                ledger.noteChannel(switchedOn && !connected.isEmpty ? .heldBehind : .idle)
            }
        } else if let deviceId, !connected.contains(deviceId) {
            stop()
            refresh()
        } else if channel == nil, openTask == nil {
            open(deviceId: connected[0])
        }
    }

    /// One input from the channel. A short or double press of the capture button is resolved
    /// against what the app is doing now and carried out exactly as a temple tap assigned the same
    /// action; anything else is ignored. Returns the outcome, or nil when nothing was resolved.
    @discardableResult
    func handle(_ input: GlassesInput) async -> TempleOutcome? {
        guard let gesture = CaptureButtonPolicy.gesture(for: input) else {
            if input.origin == .captureButton, input.kind == .capture(.hold) {
                ledger.noteHold()
                PrivacyLog.device(.glasses, .captureButtonPress, state: PrivacyToken("hold"))
            }
            return nil
        }
        guard let performer else { return nil }
        let action = loadMap().action(for: gesture)
        let outcome = TempleActionResolver.resolve(action: action, context: performer.templeContext())
        ledger.notePress(gesture, action: action, outcome: outcome)
        PrivacyLog.device(.glasses, .captureButtonPress, state: PrivacyToken(gesture.rawValue),
                          reason: PrivacyToken(TempleGestureDispatcher.logToken(outcome)))
        await TempleGestureDispatcher.carryOut(outcome, with: performer)
        return outcome
    }

    private func open(deviceId id: String) {
        run += 1
        let thisRun = run
        deviceId = id
        listening = false
        ledger.noteChannel(.opening)
        let source = source
        let handlers = handlers(for: thisRun)
        openTask = Task { @MainActor [weak self] in
            do {
                let opened = try await source.open(deviceId: id, handlers: handlers)
                guard let self, self.run == thisRun else {
                    // Stopped while Inputs was being added: take it off again.
                    opened.stop()
                    return
                }
                self.openTask = nil
                self.channel = opened
                // `.active` may have come before the state listener was attached.
                if opened.state == .active { self.becameActive() }
            } catch {
                guard let self, self.run == thisRun else { return }
                self.openTask = nil
                self.deviceId = nil
                self.failed((error as? InputsProbeFailure) ?? .unknown, on: id)
            }
        }
    }

    private func stop() {
        run += 1
        openTask = nil
        channel?.stop()
        channel = nil
        deviceId = nil
        listening = false
    }

    private func becameActive() {
        guard !listening else { return }
        listening = true
        ledger.noteChannel(.listening)
        PrivacyLog.device(.glasses, .captureButtonChannel, state: PrivacyToken("active"))
    }

    private func failed(_ failure: InputsProbeFailure, on device: String?) {
        heldOffDevice = device ?? deviceId ?? connected.first
        stop()
        ledger.noteChannel(.failed(failure))
        PrivacyLog.device(.glasses, .captureButtonChannel, state: PrivacyToken("failed"),
                          reason: PrivacyToken(failure.rawValue))
    }

    private func ended(_ reason: CaptureButtonLedger.ChannelState.EndReason) {
        heldOffDevice = deviceId ?? connected.first
        stop()
        ledger.noteChannel(.ended(reason))
        PrivacyLog.device(.glasses, .captureButtonChannel, state: PrivacyToken("ended"),
                          reason: PrivacyToken(reason.rawValue))
    }

    private func handlers(for thisRun: Int) -> InputsChannelHandlers {
        InputsChannelHandlers(
            onInput: { [weak self] input in
                guard let self, self.run == thisRun else { return }
                Task { @MainActor [weak self] in await self?.handle(input) }
            },
            onState: { [weak self] state in
                guard let self, self.run == thisRun, state == .active else { return }
                self.becameActive()
            },
            onFailure: { [weak self] failure in
                guard let self, self.run == thisRun else { return }
                self.failed(failure, on: self.deviceId)
            },
            onEnded: { [weak self] in
                guard let self, self.run == thisRun else { return }
                self.ended(.sessionEnded)
            },
            onInputsEnded: { [weak self] in
                guard let self, self.run == thisRun else { return }
                self.ended(.inputsEnded)
            })
    }
}
#endif
