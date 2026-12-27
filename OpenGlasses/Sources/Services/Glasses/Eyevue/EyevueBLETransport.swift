#if !AVENKIN_PHONE_ONLY
import CoreBluetooth
import Foundation
import UIKit

/// The CoreBluetooth edge for EYEVUE glasses (Plan OZ). Our own code; none of the vendor's.
///
/// Foreground only and passive, like `HeyCyanBLETransport`, whose rules for one link at a time and late
/// goodbyes it shares (`HeyCyanLinkSlot`). On connect:
/// 1. discover the services. Without `AA12` this is another device, and it is let go at once;
/// 2. turn on notifications for `AA14`, then `AA15`, before anything is written;
/// 3. wait ``settle``, then report the channel ready.
@MainActor
final class EyevueBLETransport: NSObject, ObservableObject, EyevueTransport {

    nonisolated(unsafe) static let serviceUUID = CBUUID(string: EyevueGATT.service)
    nonisolated(unsafe) static let writeUUID = CBUUID(string: EyevueGATT.write)
    nonisolated(unsafe) static let notifyUUID = CBUUID(string: EyevueGATT.notify)
    nonisolated(unsafe) static let photoUUID = CBUUID(string: EyevueGATT.photo)

    static let settle: TimeInterval = 1

    var onEvent: ((EyevueTransportEvent) -> Void)?
    var onNotify: ((EyevueChannel, [UInt8]) -> Void)?

    struct Discovered: Identifiable, Equatable {
        let id: UUID
        let name: String
        /// Nil for glasses iOS already holds: they were not heard, they were asked for.
        let rssi: Int?
        let suggestsFamily: Bool
    }

    @Published private(set) var discovered: [Discovered] = []
    @Published private(set) var isScanning = false

    private var central: CBCentralManager?
    private var slot = HeyCyanLinkSlot()
    /// The peripheral `slot` holds.
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var photoCharacteristic: CBCharacteristic?
    private var channelIsOpen = false
    private var settleTask: Task<Void, Never>?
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
        onEvent?(.leftForeground)
    }

    /// Becoming active after a banner or a phone call is not coming back.
    private func becameActive() {
        guard isAway else { return }
        isAway = false
        onEvent?(.returnedToForeground)
    }

    // MARK: - Scanning

    /// The devices to list, nearest first. Glasses iOS already holds come before anything heard.
    func devices(includingAll: Bool) -> [Discovered] {
        discovered.filter { includingAll || $0.suggestsFamily }
            .sorted { ($0.rssi ?? .max) > ($1.rssi ?? .max) }
    }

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
        let held = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID])
            .filter { !slot.isFor($0.identifier) }
        onEvent?(.heldByOthers(held.count))
        for peripheral in held {
            guard let name = peripheral.name, !name.isEmpty else { continue }
            list(Discovered(id: peripheral.identifier, name: name, rssi: nil, suggestsFamily: true))
        }
        // Unfiltered: the glasses don't advertise their service.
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

    // MARK: - EyevueTransport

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

    /// Every frame this app sends fits in one write (12 bytes at most). The session spaces them out.
    func write(frame: [UInt8]) {
        guard channelIsOpen, let peripheral, let writeCharacteristic else { return }
        let withResponse = writeCharacteristic.properties.contains(.write)
        peripheral.writeValue(Data(frame), for: writeCharacteristic, type: withResponse ? .withResponse : .withoutResponse)
    }

    // MARK: - Internals

    private func ensureCentral() {
        guard central == nil else { return }
        // No restore identifier: no state restoration (foreground only).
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
        // Every link is gone with the radio, and CoreBluetooth doesn't always say so.
        let wasInUse = slot.isInUse
        slot.radioLost()
        clearLink()
        if wasInUse { onEvent?(.disconnected(reason: reading.linkDownReason)) }
    }

    private static func reading(of state: CBManagerState?) -> EyevueBluetoothState {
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
        photoCharacteristic = nil
        channelIsOpen = false
    }

    private func notThisFamily() {
        letGo()
        onEvent?(.serviceMissing)
    }

    /// Notifications are on. Let the link settle, then hand it over.
    private func finishOpening(photos: Bool) {
        settleTask?.cancel()
        settleTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.settle * 1_000_000_000))
            guard let self, !Task.isCancelled, self.peripheral != nil else { return }
            self.channelIsOpen = true
            self.onEvent?(.channelReady(photos: photos))
        }
    }
}

// CoreBluetooth calls these on the main queue (the central was made with `queue: .main`), so each one runs
// on the main actor in arrival order: a photo's blocks must stay in sequence. Only the current link's
// peripheral is listened to; an old link's late callbacks change nothing.
extension EyevueBLETransport: CBCentralManagerDelegate, CBPeripheralDelegate {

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
                            suggestsFamily: EyevueGATT.nameSuggestsFamily(name)))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            onEvent?(.connected)
            peripheral.discoverServices(nil)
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
            guard peripheral === self.peripheral, error == nil else { return }
            let services = peripheral.services ?? []
            onEvent?(.services(services.map(\.uuid.uuidString)))
            guard let service = services.first(where: { $0.uuid == Self.serviceUUID }) else { return notThisFamily() }
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, error == nil, service.uuid == Self.serviceUUID else { return }
            func characteristic(_ uuid: CBUUID) -> CBCharacteristic? {
                service.characteristics?.first { $0.uuid == uuid }
            }
            guard let write = characteristic(Self.writeUUID), let notify = characteristic(Self.notifyUUID) else {
                return notThisFamily()
            }
            writeCharacteristic = write
            photoCharacteristic = characteristic(Self.photoUUID)
            peripheral.setNotifyValue(true, for: notify)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            switch characteristic.uuid {
            case Self.notifyUUID:
                // Refused, the connect runs out of time, and its failure is what the wearer sees.
                guard characteristic.isNotifying, error == nil else { return }
                if let photoCharacteristic {
                    peripheral.setNotifyValue(true, for: photoCharacteristic)
                } else {
                    finishOpening(photos: false)
                }
            case Self.photoUUID:
                finishOpening(photos: characteristic.isNotifying && error == nil)
            default:
                break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, let data = characteristic.value else { return }
            switch characteristic.uuid {
            case Self.notifyUUID: onNotify?(.command, [UInt8](data))
            case Self.photoUUID: onNotify?(.photo, [UInt8](data))
            default: break
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral, let error else { return }
            onEvent?(.writeFailed(code: (error as NSError).code))
        }
    }
}

extension Config {
    /// The glasses the wearer chose: a CoreBluetooth identifier, local to this iPhone.
    static var eyevuePeripheralID: String? {
        get { UserDefaults.standard.string(forKey: "eyevuePeripheralID") }
        set { UserDefaults.standard.set(newValue, forKey: "eyevuePeripheralID") }
    }
}
#endif
