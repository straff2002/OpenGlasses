#if !AVENKIN_PHONE_ONLY
import CoreBluetooth
import Foundation
import UIKit

/// The CoreBluetooth edge for HeyCyan-family glasses (Plan IG P2). Our own code; no vendor binary.
///
/// Decisions, like the Even transport's: a link stays up, and can be made again, with the phone locked
/// (the app has the `bluetooth-central` background mode); no state restoration; no background scanning
/// (a scan stops when the app leaves the foreground).
/// It is passive: it connects and disconnects when the session tells it to. Trying again after a loss is
/// `HeyCyanReconnect`'s decision, and giving up on a connect is `HeyCyanSessionMachine`'s.
///
/// Sequence on connect (`docs/heycyan-protocol.md` §2, field reports):
/// 1. connect with no special options (whether the glasses need any is unknown);
/// 2. discover all services — logged, so a tester's report shows the GATT table — then the serial
///    service's and Device Information's characteristics;
/// 3. subscribe the notify characteristic **before any write**;
/// 4. wait for discovery to settle: ``discoverySettle`` with no further discovery callback (one
///    client needed 4 s, and debounced duplicate connects that had opened a second GATT session);
/// 5. report ``HeyCyanTransportEvent/serialChannelReady(writeType:maximumWriteLength:)`` with the
///    negotiated write size, which the session logs.
///
/// No serial service after discovery means "not this family", whatever the name said, and the device is
/// let go.
@MainActor
final class HeyCyanBLETransport: NSObject, ObservableObject, HeyCyanTransport {

    nonisolated(unsafe) static let serialServiceUUID = CBUUID(string: HeyCyanDiscovery.serialService)
    nonisolated(unsafe) static let writeUUID = CBUUID(string: HeyCyanDiscovery.writeCharacteristic)
    nonisolated(unsafe) static let notifyUUID = CBUUID(string: HeyCyanDiscovery.notifyCharacteristic)
    nonisolated(unsafe) static let deviceInformationUUID = CBUUID(string: HeyCyanDiscovery.deviceInformationService)
    nonisolated(unsafe) static let firmwareUUID = CBUUID(string: HeyCyanDiscovery.firmwareRevision)
    nonisolated(unsafe) static let hardwareUUID = CBUUID(string: HeyCyanDiscovery.hardwareRevision)
    nonisolated(unsafe) static let softwareUUID = CBUUID(string: HeyCyanDiscovery.softwareRevision)

    static let discoverySettle: TimeInterval = 4

    var onEvent: ((HeyCyanTransportEvent) -> Void)?
    var onNotify: (([UInt8]) -> Void)?

    /// One scan result.
    struct Discovered: Identifiable, Equatable {
        let id: UUID
        let name: String
        /// Nil for glasses iOS already holds: they were not heard, they were asked for.
        let rssi: Int?
        let suggestsFamily: Bool

        /// Nearest first. Glasses iOS already holds come before anything heard.
        static func nearestFirst(_ a: Discovered, _ b: Discovered) -> Bool { (a.rssi ?? .max) > (b.rssi ?? .max) }
    }

    @Published private(set) var discovered: [Discovered] = []
    @Published private(set) var isScanning = false

    private var central: CBCentralManager?
    /// Which glasses the link is for, and whose goodbye is still to come.
    private var slot = HeyCyanLinkSlot()
    /// The peripheral `slot` holds.
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyReady = false
    private var queue = HeyCyanWriteQueue()
    private var settleTask: Task<Void, Never>?
    private var deviceInfo: [CBUUID: String] = [:]
    private var foregroundObservers: [NSObjectProtocol] = []
    private var isAway = false

    override init() {
        super.init()
        foregroundObservers = [
            NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.leftTheForeground() }
            },
            NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.becameActive() }
            },
        ]
    }

    private func leftTheForeground() {
        isAway = true
        stopScan()
    }

    /// Becoming active after a banner or a phone call is not coming back.
    private func becameActive() {
        guard isAway else { return }
        isAway = false
        onEvent?(.returnedToForeground)
    }

    // MARK: - Scanning (diagnostics only)

    func startScan() {
        ensureCentral()
        discovered = []
        isScanning = true
        scanIfPossible()
    }

    func stopScan() {
        isScanning = false
        // Told to a central that isn't on, CoreBluetooth only complains.
        if central?.state == .poweredOn { central?.stopScan() }
    }

    private func scanIfPossible() {
        guard isScanning, let central, central.state == .poweredOn else { return }
        // Glasses another app holds may not advertise, but iOS can be asked for them by their service.
        let held = central.retrieveConnectedPeripherals(withServices: [Self.serialServiceUUID])
            .filter { !slot.isFor($0.identifier) }
        onEvent?(.heldByOthers(held.count))
        for peripheral in held {
            guard let name = peripheral.name, !name.isEmpty else { continue }
            // They have the serial service, which says more than any name.
            list(Discovered(id: peripheral.identifier, name: name, rssi: nil, suggestsFamily: true))
        }
        // Unfiltered on purpose: the family's advertised service UUIDs are not established.
        central.scanForPeripherals(withServices: nil)
    }

    private func list(_ entry: Discovered) {
        if let index = discovered.firstIndex(where: { $0.id == entry.id }) {
            let suggests = entry.suggestsFamily || discovered[index].suggestsFamily
            discovered[index] = Discovered(id: entry.id, name: entry.name, rssi: entry.rssi, suggestsFamily: suggests)
        } else {
            discovered.append(entry)
        }
    }

    // MARK: - HeyCyanTransport

    func connect(peripheralID: UUID) {
        // A second connect while one is under way would open a second GATT session.
        if slot.isFor(peripheralID) { return }
        letGo()
        ensureCentral()
        stopScan()
        slot.ask(for: peripheralID)
        onEvent?(.connecting)
        let bluetooth = Self.reading(of: central?.state)
        if bluetooth.isBlocked {
            letGo()
            onEvent?(.disconnected(reason: bluetooth.linkDownReason))
            return
        }
        // Otherwise it opens when Bluetooth says it is on (`bluetoothChanged`).
        openIfPossible()
    }

    func disconnect() { letGo() }

    func write(frame: [UInt8]) {
        guard notifyReady else { return }
        queue.enqueue(frame: frame)
        pump()
    }

    // MARK: - Internals

    private func ensureCentral() {
        guard central == nil else { return }
        // No restore identifier: no state restoration.
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func openIfPossible() {
        guard let central, central.state == .poweredOn, let id = slot.open() else { return }
        guard let target = central.retrievePeripherals(withIdentifiers: [id]).first else {
            letGo()
            onEvent?(.disconnected(reason: "the chosen glasses are not known to this iPhone; scan again"))
            return
        }
        peripheral = target
        target.delegate = self
        central.connect(target)
    }

    /// Drop the link, or the wish for one, and say nothing more about it.
    private func letGo() {
        slot.letGo(wasConnected: peripheral?.state == .connected)
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        clearLink()
    }

    private func bluetoothChanged(to state: CBManagerState) {
        let reading = Self.reading(of: state)
        onEvent?(.bluetooth(reading))
        if reading == .on {
            scanIfPossible()
            openIfPossible()
            return
        }
        // Not known yet: a connect that was asked for goes on waiting for the answer.
        if state == .unknown, peripheral == nil { return }
        // Every link and peripheral is gone with the radio, and CoreBluetooth doesn't always say so.
        let wasInUse = slot.isInUse
        slot.radioLost()
        clearLink()
        if wasInUse { onEvent?(.disconnected(reason: reading.linkDownReason)) }
    }

    private static func reading(of state: CBManagerState?) -> HeyCyanBluetoothState {
        switch state {
        case .poweredOn?: return .on
        case .poweredOff?: return .off
        case .unauthorized?: return .notAllowed
        case .unsupported?: return .unsupported
        // Resetting comes back as one of the others.
        case .unknown?, .resetting?, nil: return .unknown
        @unknown default: return .unknown
        }
    }

    private func clearLink() {
        settleTask?.cancel()
        settleTask = nil
        peripheral?.delegate = nil
        peripheral = nil
        writeCharacteristic = nil
        notifyReady = false
        queue.clear()
        deviceInfo = [:]
    }

    private func pump() {
        guard let peripheral, let writeCharacteristic else { return }
        let type: CBCharacteristicWriteType = queue.writeType == .withoutResponse ? .withoutResponse : .withResponse
        while let chunk = queue.next(canSendWithoutResponse: peripheral.canSendWriteWithoutResponse) {
            peripheral.writeValue(Data(chunk), for: writeCharacteristic, type: type)
        }
    }

    /// Restart the quiet window after every discovery callback; report readiness when it ends.
    private func scheduleSettle() {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.discoverySettle * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.reportReadyIfPossible()
        }
    }

    private func reportReadyIfPossible() {
        guard let peripheral else { return }
        let hasSerial = peripheral.services?.contains { $0.uuid == Self.serialServiceUUID } ?? false
        guard hasSerial else {
            letGo()
            onEvent?(.serialServiceMissing)
            return
        }
        guard notifyReady, let writeCharacteristic else { return }
        let withoutResponse = writeCharacteristic.properties.contains(.writeWithoutResponse)
        queue.writeType = withoutResponse ? .withoutResponse : .withResponse
        let length = peripheral.maximumWriteValueLength(for: withoutResponse ? .withoutResponse : .withResponse)
        queue.setMaximumWriteLength(length)
        onEvent?(.deviceInformation(firmware: deviceInfo[Self.firmwareUUID], hardware: deviceInfo[Self.hardwareUUID],
                                    software: deviceInfo[Self.softwareUUID]))
        onEvent?(.serialChannelReady(writeType: queue.writeType, maximumWriteLength: length))
    }
}

// CoreBluetooth calls these on the main queue (the central was made with `queue: .main`), so each
// one runs on the main actor in arrival order: a photo's blocks and the audio must stay in sequence.
// Only the current link's peripheral is listened to; an old link's late callbacks change nothing.
extension HeyCyanBLETransport: CBCentralManagerDelegate, CBPeripheralDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { bluetoothChanged(to: central.state) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        MainActor.assumeIsolated {
            guard isScanning else { return }
            let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
            guard let name, !name.isEmpty else { return }
            list(Discovered(id: peripheral.identifier, name: name, rssi: RSSI.intValue,
                            suggestsFamily: HeyCyanDiscovery.nameSuggestsFamily(name)))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            onEvent?(.connected)
            peripheral.discoverServices(nil)
            scheduleSettle()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            slot.letGo(wasConnected: false)
            clearLink()
            onEvent?(.disconnected(reason: error.map { "connect failed: \(($0 as NSError).code)" } ?? "connect failed"))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated {
            switch slot.goodbye(from: peripheral.identifier) {
            case .current:
                clearLink()
                onEvent?(.disconnected(reason: error.map { "link lost: \(($0 as NSError).code)" }))
            case .previous:
                // A new link to the same glasses may have been waiting for this.
                openIfPossible()
            case .stranger:
                break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            let services = peripheral.services ?? []
            onEvent?(.services(services.map(\.uuid.uuidString)))
            for service in services where service.uuid == Self.serialServiceUUID || service.uuid == Self.deviceInformationUUID {
                peripheral.discoverCharacteristics(nil, for: service)
            }
            scheduleSettle()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            for characteristic in service.characteristics ?? [] {
                switch characteristic.uuid {
                case Self.writeUUID:
                    writeCharacteristic = characteristic
                case Self.notifyUUID:
                    peripheral.setNotifyValue(true, for: characteristic)
                case Self.firmwareUUID, Self.hardwareUUID, Self.softwareUUID:
                    peripheral.readValue(for: characteristic)
                default:
                    break
                }
            }
            scheduleSettle()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, characteristic.uuid == Self.notifyUUID else { return }
            notifyReady = characteristic.isNotifying && error == nil
            scheduleSettle()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, let data = characteristic.value else { return }
            let bytes = [UInt8](data)
            let uuid = characteristic.uuid
            switch uuid {
            case Self.notifyUUID:
                onNotify?(bytes)
            case Self.firmwareUUID, Self.hardwareUUID, Self.softwareUUID:
                deviceInfo[uuid] = String(decoding: bytes, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0} "))
                onEvent?(.deviceInformation(firmware: deviceInfo[Self.firmwareUUID],
                                            hardware: deviceInfo[Self.hardwareUUID],
                                            software: deviceInfo[Self.softwareUUID]))
            default:
                break
            }
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            pump()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, characteristic.uuid == Self.writeUUID else { return }
            // Counted, and the queue goes on: a reply that never comes is the machines' business.
            if let error { onEvent?(.writeFailed(code: (error as NSError).code)) }
            queue.acknowledged()
            pump()
        }
    }
}

extension Config {
    /// The glasses the wearer chose on the diagnostics screen — a CoreBluetooth peripheral
    /// identifier, local to this iPhone. The only thing stored about them.
    static var heyCyanPeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "heyCyanPeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "heyCyanPeripheralID") }
    }
}
#endif
