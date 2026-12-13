#if !AVENKIN_PHONE_ONLY
import CoreBluetooth
import Foundation
import UIKit

/// The CoreBluetooth edge for HeyCyan-family glasses (Plan IG P2). Our own code; no vendor binary.
///
/// Decisions, all foreground-only like the EVEN transport: no `bluetooth-central` background mode,
/// no state restoration, no automatic reconnect, no background scanning (a scan stops when the app
/// leaves the foreground). Connect and disconnect happen only when the wearer presses them.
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
/// No serial service after discovery means "not this family", whatever the name said.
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
    static let connectTimeout: TimeInterval = 15

    var onEvent: ((HeyCyanTransportEvent) -> Void)?
    var onNotify: (([UInt8]) -> Void)?

    /// One scan result.
    struct Discovered: Identifiable, Equatable {
        let id: UUID
        let name: String
        let rssi: Int
        let suggestsFamily: Bool
    }

    @Published private(set) var discovered: [Discovered] = []
    @Published private(set) var isScanning = false
    @Published private(set) var bluetoothState: String = "unknown"

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyReady = false
    private var queue = HeyCyanWriteQueue()
    private var settleTask: Task<Void, Never>?
    private var connectTimeoutTask: Task<Void, Never>?
    private var deviceInfo: [CBUUID: String] = [:]
    private var pendingConnectID: UUID?
    private var backgroundObserver: NSObjectProtocol?

    override init() {
        super.init()
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stopScan() }
        }
    }

    // MARK: - Scanning (diagnostics only)

    func startScan() {
        ensureCentral()
        discovered = []
        isScanning = true
        if central?.state == .poweredOn {
            // Unfiltered on purpose: the family's advertised service UUIDs are not established.
            central?.scanForPeripherals(withServices: nil)
        }
    }

    func stopScan() {
        isScanning = false
        central?.stopScan()
    }

    // MARK: - HeyCyanTransport

    func connect(peripheralID: UUID) {
        // A second connect while one is under way would open a second GATT session.
        if pendingConnectID == peripheralID || peripheral?.identifier == peripheralID { return }
        ensureCentral()
        stopScan()
        pendingConnectID = peripheralID
        onEvent?(.connecting)
        guard let central, central.state == .poweredOn else {
            // Connect once Bluetooth reports powered on (centralManagerDidUpdateState).
            return
        }
        beginConnect(central: central, id: peripheralID)
    }

    func disconnect() {
        settleTask?.cancel()
        connectTimeoutTask?.cancel()
        pendingConnectID = nil
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        clearLink()
    }

    func write(frame: [UInt8]) {
        guard notifyReady else { return }
        queue.enqueue(frame: frame)
        pump()
    }

    // MARK: - Internals

    private func ensureCentral() {
        guard central == nil else { return }
        // No restore identifier: no state restoration (foreground-only decision).
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func beginConnect(central: CBCentralManager, id: UUID) {
        guard let target = central.retrievePeripherals(withIdentifiers: [id]).first else {
            pendingConnectID = nil
            onEvent?(.disconnected(reason: "the chosen glasses are not known to this iPhone; scan again"))
            return
        }
        peripheral = target
        target.delegate = self
        central.connect(target)
        connectTimeoutTask?.cancel()
        connectTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.connectTimeout * 1_000_000_000))
            guard let self, !Task.isCancelled, !self.notifyReady, self.peripheral != nil else { return }
            self.disconnect()
            self.onEvent?(.disconnected(reason: "connect timed out"))
        }
    }

    private func clearLink() {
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
            onEvent?(.serialServiceMissing)
            return
        }
        guard notifyReady, let writeCharacteristic else { return }
        connectTimeoutTask?.cancel()
        let withoutResponse = writeCharacteristic.properties.contains(.writeWithoutResponse)
        queue.writeType = withoutResponse ? .withoutResponse : .withResponse
        let length = peripheral.maximumWriteValueLength(for: withoutResponse ? .withoutResponse : .withResponse)
        queue.setMaximumWriteLength(length)
        onEvent?(.deviceInformation(firmware: deviceInfo[Self.firmwareUUID], hardware: deviceInfo[Self.hardwareUUID],
                                    software: deviceInfo[Self.softwareUUID]))
        onEvent?(.serialChannelReady(writeType: queue.writeType, maximumWriteLength: length))
    }
}

extension HeyCyanBLETransport: CBCentralManagerDelegate, CBPeripheralDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in
            self.bluetoothState = String(describing: state.rawValue)
            guard state == .poweredOn else { return }
            if self.isScanning { central.scanForPeripherals(withServices: nil) }
            if let id = self.pendingConnectID, self.peripheral == nil { self.beginConnect(central: central, id: id) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        guard let name, !name.isEmpty else { return }
        let entry = Discovered(id: peripheral.identifier, name: name, rssi: RSSI.intValue,
                               suggestsFamily: HeyCyanDiscovery.nameSuggestsFamily(name))
        Task { @MainActor in
            if let index = self.discovered.firstIndex(where: { $0.id == entry.id }) {
                self.discovered[index] = entry
            } else {
                self.discovered.append(entry)
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        Task { @MainActor in
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            self.pendingConnectID = nil
            self.onEvent?(.connected)
            peripheral.discoverServices(nil)
            self.scheduleSettle()
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let reason = error.map { "connect failed: \(($0 as NSError).code)" } ?? "connect failed"
        Task { @MainActor in
            guard peripheral.identifier == self.peripheral?.identifier else { return }
            self.pendingConnectID = nil
            self.clearLink()
            self.onEvent?(.disconnected(reason: reason))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        let reason = error.map { "link lost: \(($0 as NSError).code)" }
        Task { @MainActor in
            guard peripheral.identifier == self.peripheral?.identifier || self.peripheral == nil else { return }
            self.settleTask?.cancel()
            self.clearLink()
            // No automatic reconnect: the wearer connects again from the diagnostics screen.
            self.onEvent?(.disconnected(reason: reason))
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            let services = peripheral.services ?? []
            self.onEvent?(.services(services.map(\.uuid.uuidString)))
            for service in services where service.uuid == Self.serialServiceUUID || service.uuid == Self.deviceInformationUUID {
                peripheral.discoverCharacteristics(nil, for: service)
            }
            self.scheduleSettle()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        Task { @MainActor in
            for characteristic in service.characteristics ?? [] {
                switch characteristic.uuid {
                case Self.writeUUID:
                    self.writeCharacteristic = characteristic
                case Self.notifyUUID:
                    peripheral.setNotifyValue(true, for: characteristic)
                case Self.firmwareUUID, Self.hardwareUUID, Self.softwareUUID:
                    peripheral.readValue(for: characteristic)
                default:
                    break
                }
            }
            self.scheduleSettle()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let enabled = characteristic.isNotifying && error == nil
        Task { @MainActor in
            guard characteristic.uuid == Self.notifyUUID else { return }
            self.notifyReady = enabled
            self.scheduleSettle()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        let uuid = characteristic.uuid
        Task { @MainActor in
            switch uuid {
            case Self.notifyUUID:
                self.onNotify?(bytes)
            case Self.firmwareUUID, Self.hardwareUUID, Self.softwareUUID:
                self.deviceInfo[uuid] = String(decoding: bytes, as: UTF8.self)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\u{0} "))
                self.onEvent?(.deviceInformation(firmware: self.deviceInfo[Self.firmwareUUID],
                                                 hardware: self.deviceInfo[Self.hardwareUUID],
                                                 software: self.deviceInfo[Self.softwareUUID]))
            default:
                break
            }
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        Task { @MainActor in self.pump() }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        Task { @MainActor in
            self.queue.acknowledged()
            self.pump()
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
