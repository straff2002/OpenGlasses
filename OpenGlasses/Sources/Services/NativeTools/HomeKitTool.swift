import Foundation
import HomeKit

/// Controls smart home devices via Apple HomeKit.
/// Supports lights, switches, thermostats, locks, and scene activation.
final class HomeKitTool: NativeTool, @unchecked Sendable {
    let name = "smart_home"
    let description = "Control smart home devices via HomeKit. Turn lights on/off, adjust brightness/color temperature, set thermostat, lock/unlock doors, or activate scenes."
    let parametersSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "action": [
                "type": "string",
                "description": "Action: 'on', 'off', 'toggle', 'set', 'brightness', 'temperature', 'lock', 'unlock', 'scene', 'list', 'list_scenes'",
            ],
            "device": [
                "type": "string",
                "description": "Device or room name (e.g. 'living room lights', 'bedroom fan', 'front door'). Fuzzy matched.",
            ],
            "value": [
                "type": "string",
                "description": "Value for 'set'/'brightness'/'temperature' actions (e.g. '75' for brightness %, '72' for thermostat °F, 'warm' for color temp)",
            ],
        ],
        "required": ["action"],
    ]

    /// Single shared HomeKit manager — persists for the app lifetime.
    /// Initialized lazily but always on the main thread.
    private static var _shared: HomeKitManager?
    private static var shared: HomeKitManager {
        if let existing = _shared { return existing }
        // This should be called from main thread via prepareShared()
        let manager = HomeKitManager()
        _shared = manager
        HomeDataAsk.markAsked()
        return manager
    }

    /// Creates the manager on the main thread. Creating it is what makes iOS ask for Home data.
    @MainActor
    static func prepareShared() {
        _ = shared
    }

    /// At launch: load the homes ahead of the first request, only when iOS has already asked.
    @MainActor
    static func prepareSharedIfAsked() {
        if HomeDataAsk.hasAsked() { prepareShared() }
    }

    /// How many Apple Home homes the shared manager has seen, without creating it or asking for
    /// access: zero until `prepareShared` has run. Plan KH P1: a scenario reads this to know whether
    /// there is a home to control, and must not be what raises HomeKit's permission prompt.
    @MainActor
    static var knownHomeCount: Int { _shared?.homeManager?.homes.count ?? 0 }

    /// The Home data permission as iOS last reported it, without creating the manager: nil until
    /// `prepareShared` has run, because creating it is what asks.
    @MainActor
    static var knownAuthorization: HMHomeManagerAuthorizationStatus? { _shared?.homeManager?.authorizationStatus }

    /// Ask for Home data and return the answer when iOS reports it. It gives up after `limit`, so
    /// nothing waits for ever; the status is empty then.
    @MainActor
    static func requestAuthorization(givingUpAfter limit: TimeInterval = 60) async -> HMHomeManagerAuthorizationStatus {
        await shared.awaitAuthorization(givingUpAfter: limit)
    }

    /// Whether the scene this name would set touches a lock, a door, a garage or an alarm. Nil when
    /// the home isn't loaded or has no such scene. Never creates the manager: that is what asks for
    /// Home data.
    @MainActor
    static func sceneTouchesSecurity(named name: String) -> Bool? {
        guard let home = _shared?.homeManager?.homes.first,
              let scene = scene(in: home, named: name) else { return nil }
        if HomeSecurityWords.names(scene.name) { return true }
        return scene.actions.contains { action in
            // An action that can't be read could be any of them.
            guard let write = action as? HMCharacteristicWriteAction<NSCopying>,
                  let service = write.characteristic.service else { return true }
            return securityServices.contains(service.serviceType) || namesSecurity(service.accessory)
        }
    }

    private static let securityServices: Set<String> = [
        HMServiceTypeLockMechanism, HMServiceTypeLockManagement, HMServiceTypeGarageDoorOpener,
        HMServiceTypeDoor, HMServiceTypeWindow, HMServiceTypeSecuritySystem,
    ]

    private static func namesSecurity(_ accessory: HMAccessory?) -> Bool {
        guard let accessory else { return true }
        return HomeSecurityWords.names(accessory.name) || HomeSecurityWords.names(accessory.room?.name ?? "")
    }

    private static func scene(in home: HMHome, named name: String) -> HMActionSet? {
        let target = name.lowercased()
        return home.actionSets.first { $0.name.lowercased().contains(target) }
    }

    /// A plug that opens the garage is still the garage. Checked where the name has become a device.
    private func standingYesRefusal(_ accessory: HMAccessory) -> String? {
        guard StandingApprovalScope.isActive, Self.namesSecurity(accessory) else { return nil }
        return StandingApprovalScope.refusal(device: accessory.name)
    }

    init() {}

    func execute(args: [String: Any]) async throws -> String {
        ActivityToolReporting.title("Didn't change anything in your home")
        guard AIFeatureGate.isEnabled(.smartHomeControl) else {
            return AIFeatureGate.disabledMessage(.smartHomeControl)
        }
        guard let action = args["action"] as? String else {
            return "No action specified. Use 'on', 'off', 'toggle', 'set', 'brightness', 'temperature', 'lock', 'unlock', 'scene', 'list', or 'list_scenes'."
        }

        // The first request for something in the home is what brings iOS's question up.
        let step = await MainActor.run {
            HomeDataAsk.step(asked: HomeDataAsk.hasAsked(),
                             appInFront: PermissionMoment.phoneInFront)
        }
        switch step {
        case .proceed:
            break
        case .needsPhone:
            return HomeDataAsk.needsPhoneLine
        case .ask:
            if await Self.requestAuthorization(givingUpAfter: HomeDataAsk.answerLimit).isEmpty {
                return HomeDataAsk.unansweredLine
            }
        }

        // Ensure HomeKit is initialized on main thread
        await MainActor.run { Self.prepareShared() }
        let manager = Self.shared
        await manager.ensureReady()

        guard let homeManager = manager.homeManager else {
            return "HomeKit initialization failed. Please try again."
        }

        let authStatus = homeManager.authorizationStatus
        PrivacyLog.homeBridge(.homeKit, .authorizationChanged, status: Int(authStatus.rawValue),
                              count: homeManager.homes.count)
        // Accept if authorized OR if we have homes (auth may lag behind on some iOS versions)
        if !authStatus.contains(.authorized) && homeManager.homes.isEmpty {
            return "HomeKit access not authorized. Please enable Home Data for Avenkin in iPhone Settings → Privacy & Security → HomeKit. (Auth status: \(authStatus.rawValue))"
        }

        // Homes may not have loaded yet — retry a few times
        var home: HMHome? = homeManager.homes.first
        if home == nil {
            for attempt in 1...3 {
                PrivacyLog.homeBridge(.homeKit, .waitingForHomes, attempt: attempt)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                home = homeManager.homes.first
                if home != nil { break }
            }
        }
        guard let home else {
            PrivacyLog.homeBridge(.homeKit, .homesUnavailable,
                                  status: Int(homeManager.authorizationStatus.rawValue))
            return "No HomeKit home found. Open the Apple Home app and make sure you have a home set up with accessories."
        }

        let deviceName = (args["device"] as? String)?.lowercased() ?? ""
        let value = args["value"] as? String ?? ""

        switch action.lowercased() {
        case "list":
            return listDevices(home: home)
        case "list_scenes":
            return listScenes(home: home)
        case "scene":
            return await activateScene(home: home, sceneName: deviceName.isEmpty ? value : deviceName)
        case "on", "off", "toggle":
            return await controlPower(home: home, deviceName: deviceName, action: action.lowercased())
        case "brightness":
            return await setBrightness(home: home, deviceName: deviceName, value: value)
        case "temperature":
            return await setThermostat(home: home, deviceName: deviceName, value: value)
        case "lock":
            return await setLock(home: home, deviceName: deviceName, locked: true)
        case "unlock":
            return await setLock(home: home, deviceName: deviceName, locked: false)
        case "set":
            if let intValue = Int(value), intValue >= 0 && intValue <= 100 {
                return await setBrightness(home: home, deviceName: deviceName, value: value)
            }
            return await controlPower(home: home, deviceName: deviceName, action: "on")
        default:
            return "Unknown action '\(action)'. Use 'on', 'off', 'toggle', 'brightness', 'temperature', 'lock', 'unlock', 'scene', or 'list'."
        }
    }

    // MARK: - List

    private func listDevices(home: HMHome) -> String {
        var result: [String] = []
        for room in home.rooms {
            let accessories = room.accessories.map { acc -> String in
                let state = getPowerState(acc) ?? "unknown"
                let reachable = acc.isReachable ? "" : " [offline]"
                return "\(acc.name) (\(state)\(reachable))"
            }
            if !accessories.isEmpty {
                result.append("\(room.name): \(accessories.joined(separator: ", "))")
            }
        }
        if result.isEmpty {
            return "No devices found in '\(home.name)'. Add devices via the Apple Home app."
        }
        return "Home: \(home.name). \(result.joined(separator: ". "))"
    }

    private func listScenes(home: HMHome) -> String {
        let scenes = home.actionSets.map { $0.name }
        if scenes.isEmpty {
            return "No scenes set up. Create scenes in the Apple Home app."
        }
        return "Available scenes: \(scenes.joined(separator: ", "))"
    }

    // MARK: - Power Control

    private func controlPower(home: HMHome, deviceName: String, action: String) async -> String {
        guard let (accessory, characteristic) = findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeLightbulb, characteristicType: HMCharacteristicTypePowerState)
            ?? findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeSwitch, characteristicType: HMCharacteristicTypePowerState)
            ?? findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeFan, characteristicType: HMCharacteristicTypePowerState)
            ?? findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeOutlet, characteristicType: HMCharacteristicTypePowerState)
        else {
            return "Couldn't find a controllable device matching '\(deviceName)'. Say 'list' to see available devices."
        }
        if let refusal = standingYesRefusal(accessory) { return refusal }

        guard accessory.isReachable else {
            return "\(accessory.name) is not reachable. The device may be offline or disconnected from the network."
        }

        // Read current value first — some accessories require this before writes
        do {
            try await characteristic.readValue()
        } catch {
            PrivacyLog.homeBridge(.homeKit, .readBeforeWriteFailed,
                                  error: SafeErrorSummary(error))
        }

        let newValue: Bool
        if action == "toggle" {
            let current = characteristic.value as? Bool ?? false
            newValue = !current
        } else {
            newValue = (action == "on")
        }

        do {
            try await characteristic.writeValue(newValue)
            // Plan LA: HomeKit returns from a write once the accessory has taken it.
            ActionCompletionReport.record(.done(summary: "\(accessory.name) \(newValue ? "on" : "off")"))
            ActivityToolReporting.title(newValue ? "Turned something on in your home" : "Turned something off in your home")
            return "\(accessory.name) turned \(newValue ? "on" : "off")."
        } catch {
            return "Failed to control \(accessory.name): \(error.localizedDescription). Is the device reachable? (reachable=\(accessory.isReachable))"
        }
    }

    // MARK: - Brightness

    private func setBrightness(home: HMHome, deviceName: String, value: String) async -> String {
        guard let brightness = Int(value), brightness >= 0 && brightness <= 100 else {
            return "Brightness must be a number between 0 and 100."
        }

        guard let (accessory, characteristic) = findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeLightbulb, characteristicType: HMCharacteristicTypeBrightness) else {
            return "Couldn't find a dimmable light matching '\(deviceName)'."
        }
        if let refusal = standingYesRefusal(accessory) { return refusal }

        guard accessory.isReachable else {
            return "\(accessory.name) is not reachable. The device may be offline."
        }

        do {
            try await characteristic.readValue()
            if let powerChar = findCharacteristic(accessory: accessory, serviceType: HMServiceTypeLightbulb, characteristicType: HMCharacteristicTypePowerState) {
                try await powerChar.writeValue(true)
                ActivityToolReporting.title("Turned something on in your home")
            }
            try await characteristic.writeValue(brightness)
            ActionCompletionReport.record(.done(summary: "\(accessory.name) \(brightness)%"))
            ActivityToolReporting.title("Changed something in your home")
            return "\(accessory.name) brightness set to \(brightness)%."
        } catch {
            return "Failed to set brightness: \(error.localizedDescription)"
        }
    }

    // MARK: - Thermostat

    private func setThermostat(home: HMHome, deviceName: String, value: String) async -> String {
        guard let temp = Double(value) else {
            return "Temperature must be a number (e.g. '72' for 72 degrees Fahrenheit)."
        }

        let celsius = (temp - 32) * 5.0 / 9.0

        guard let (accessory, characteristic) = findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeThermostat, characteristicType: HMCharacteristicTypeTargetTemperature) else {
            return "Couldn't find a thermostat matching '\(deviceName)'."
        }
        if let refusal = standingYesRefusal(accessory) { return refusal }

        do {
            try await characteristic.writeValue(celsius)
            // A target temperature is a setting the room has not reached: spoken.
            ActionCompletionReport.record(.partial(reason: .unverified))
            ActivityToolReporting.title("Set a thermostat in your home")
            return "\(accessory.name) set to \(Int(temp)) degrees Fahrenheit."
        } catch {
            return "Failed to set thermostat: \(error.localizedDescription)"
        }
    }

    // MARK: - Lock

    private func setLock(home: HMHome, deviceName: String, locked: Bool) async -> String {
        guard let (accessory, characteristic) = findAccessory(home: home, name: deviceName, serviceType: HMServiceTypeLockMechanism, characteristicType: HMCharacteristicTypeTargetLockMechanismState) else {
            return "Couldn't find a lock matching '\(deviceName)'."
        }

        guard accessory.isReachable else {
            return "\(accessory.name) is not reachable. The device may be offline."
        }

        let lockValue = locked ? HMCharacteristicValueLockMechanismState.secured.rawValue : HMCharacteristicValueLockMechanismState.unsecured.rawValue

        do {
            try await characteristic.readValue()
            try await characteristic.writeValue(lockValue)
            // A lock's target is not its state, and a door is never something to be quiet about.
            ActionCompletionReport.record(.partial(reason: .unverified))
            ActivityToolReporting.title(locked ? "Asked a door to lock" : "Asked a door to unlock")
            return "\(accessory.name) \(locked ? "locked" : "unlocked")."
        } catch {
            return "Failed to \(locked ? "lock" : "unlock"): \(error.localizedDescription)"
        }
    }

    // MARK: - Scenes

    private func activateScene(home: HMHome, sceneName: String) async -> String {
        guard let scene = Self.scene(in: home, named: sceneName) else {
            let available = home.actionSets.map { $0.name }.joined(separator: ", ")
            return "No scene matching '\(sceneName)'. Available: \(available.isEmpty ? "none" : available)"
        }

        do {
            try await home.executeActionSet(scene)
            ActionCompletionReport.record(.done(summary: "\(scene.name) scene"))
            ActivityToolReporting.title("Set a scene in your home")
            return "Scene '\(scene.name)' activated."
        } catch {
            return "Failed to activate '\(scene.name)': \(error.localizedDescription)"
        }
    }

    // MARK: - Helpers

    private func findAccessory(home: HMHome, name: String, serviceType: String, characteristicType: String) -> (HMAccessory, HMCharacteristic)? {
        let target = name.lowercased()
        let allAccessories = home.accessories
        let candidates = allAccessories.filter { acc in
            let accName = acc.name.lowercased()
            let roomName = acc.room?.name.lowercased() ?? ""
            return accName.contains(target) || target.contains(accName) ||
                roomName.contains(target) || "\(roomName) \(accName)".contains(target)
        }

        let searchList = candidates.isEmpty ? allAccessories : candidates

        for accessory in searchList {
            if let characteristic = findCharacteristic(accessory: accessory, serviceType: serviceType, characteristicType: characteristicType) {
                return (accessory, characteristic)
            }
        }
        return nil
    }

    private func findCharacteristic(accessory: HMAccessory, serviceType: String, characteristicType: String) -> HMCharacteristic? {
        for service in accessory.services where service.serviceType == serviceType {
            for char in service.characteristics where char.characteristicType == characteristicType {
                return char
            }
        }
        return nil
    }

    private func getPowerState(_ accessory: HMAccessory) -> String? {
        for service in accessory.services {
            for char in service.characteristics where char.characteristicType == HMCharacteristicTypePowerState {
                if let on = char.value as? Bool {
                    return on ? "on" : "off"
                }
            }
        }
        return nil
    }
}

// MARK: - Shared HomeKit Manager

/// Singleton that holds the HMHomeManager for the app's lifetime.
/// Properly handles the async delegate callback race condition.
private class HomeKitManager: NSObject, HMHomeManagerDelegate {
    var homeManager: HMHomeManager?
    private var isReady = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    override init() {
        super.init()
        // HMHomeManager MUST be created on the main thread
        assert(Thread.isMainThread, "HomeKitManager must be initialized on the main thread")
        let manager = HMHomeManager()
        manager.delegate = self
        self.homeManager = manager
        PrivacyLog.homeBridge(.homeKit, .managerInitialized)
    }

    func ensureReady() async {
        if isReady { return }

        // Wait for the delegate callback or timeout
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if isReady {
                continuation.resume()
                return
            }
            waiters.append(continuation)

            // Timeout after 10 seconds
            Task {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                // If still waiting, force-resume
                if !self.isReady {
                    self.isReady = true
                    PrivacyLog.homeBridge(.homeKit, .homesTimedOut)
                    for waiter in self.waiters {
                        waiter.resume()
                    }
                    self.waiters.removeAll()
                }
            }
        }
    }

    /// Setup's Home Data row, waiting for the answer. Touched on the main actor only.
    private var authorizationWaiters: [UUID: CheckedContinuation<HMHomeManagerAuthorizationStatus, Never>] = [:]

    @MainActor
    func awaitAuthorization(givingUpAfter limit: TimeInterval) async -> HMHomeManagerAuthorizationStatus {
        guard let homeManager else { return [] }
        // Empty is "not asked, or not answered yet"; every answer sets at least one flag.
        guard homeManager.authorizationStatus.isEmpty else { return homeManager.authorizationStatus }
        let waiter = UUID()
        return await withCheckedContinuation { (continuation: CheckedContinuation<HMHomeManagerAuthorizationStatus, Never>) in
            authorizationWaiters[waiter] = continuation
            Task { @MainActor in
                // The status is also read as it settles, in case no callback comes for an answer
                // iOS already had.
                let deadline = Date().addingTimeInterval(limit)
                while Date() < deadline, self.authorizationWaiters[waiter] != nil,
                      self.homeManager?.authorizationStatus.isEmpty != false {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                self.answerAuthorizationWaiter(waiter)
            }
        }
    }

    /// Removed before it is resumed, so the callback and the limit can't both answer one waiter.
    @MainActor
    private func answerAuthorizationWaiter(_ waiter: UUID) {
        authorizationWaiters.removeValue(forKey: waiter)?
            .resume(returning: homeManager?.authorizationStatus ?? [])
    }

    @MainActor
    private func answerAuthorizationWaiters() {
        guard homeManager?.authorizationStatus.isEmpty == false else { return }
        for waiter in Array(authorizationWaiters.keys) { answerAuthorizationWaiter(waiter) }
    }

    // HMHomeManagerDelegate
    func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in self.answerAuthorizationWaiters() }
        PrivacyLog.homeBridge(.homeKit, .homesUpdated,
                              status: Int(manager.authorizationStatus.rawValue),
                              count: manager.homes.count)
        isReady = true
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }

    func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        PrivacyLog.homeBridge(.homeKit, .authorizationChanged, status: Int(status.rawValue))
        Task { @MainActor in self.answerAuthorizationWaiters() }
        if status.contains(.authorized) && !isReady {
            // Auth granted — homes should follow shortly, but mark ready if we have homes
            if !manager.homes.isEmpty {
                isReady = true
                for waiter in waiters {
                    waiter.resume()
                }
                waiters.removeAll()
            }
        }
    }
}
