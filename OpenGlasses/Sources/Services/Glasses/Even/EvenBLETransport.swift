#if !AVENKIN_PHONE_ONLY
import CoreBluetooth
import Foundation
import UIKit

/// The CoreBluetooth edge for Even G2 glasses (Plan OP). It scans, opens a link to each temple, and
/// moves bytes; what they mean, and what to do when something fails, is `EvenSessionMachine`'s.
///
/// A link stays up, and can be made again, with the phone locked: the app has the `bluetooth-central`
/// background mode. There is no state restoration, so a link doesn't outlive the app, and a scan stops
/// when the app leaves the foreground. Trying again after a loss is `EvenReconnect`'s decision. The
/// central, and with it iOS's Bluetooth question, is made by the first scan or connect and never before.
///
/// The service is recognised by holding both the write and the notify characteristic, so a pair that
/// lists its services differently is still found. The glasses' microphone characteristic is never
/// touched.
@MainActor
final class EvenBLETransport: NSObject, EvenTransport {

    // Read by the delegate callbacks before they hop to the main actor. `CBUUID` isn't annotated
    // `Sendable`, but these are immutable and made once.
    nonisolated(unsafe) static let writeUUID = CBUUID(string: "00002760-08C2-11E1-9073-0E8AC72E5401")
    nonisolated(unsafe) static let notifyUUID = CBUUID(string: "00002760-08C2-11E1-9073-0E8AC72E5402")
    /// How the consumer service's identifier ends. A preference, not a requirement.
    nonisolated static let serviceTail = "5450"
    nonisolated(unsafe) static let serviceUUID = CBUUID(string: "00002760-08C2-11E1-9073-0E8AC72E" + serviceTail)

    var onEvent: ((EvenTransportEvent) -> Void)?

    /// One temple's link, from the connect to the disconnect.
    private final class Link {
        let side: EvenSide
        let id: UUID
        let generation: Int
        var peripheral: CBPeripheral?
        var isConnected = false
        /// Services whose characteristics have yet to be listed.
        var servicesToList = 0
        var write: CBCharacteristic?
        var notify: CBCharacteristic?
        var writeType = EvenWriteType.withResponse
        var writes: [EvenWrite] = []
        /// The next packet of `writes[0]`.
        var packet = 0
        var awaitsAcknowledgement = false

        init(side: EvenSide, id: UUID, generation: Int) {
            self.side = side
            self.id = id
            self.generation = generation
        }
    }

    private var central: CBCentralManager?
    private var links: [EvenSide: Link] = [:]
    /// Peripherals whose last link is still coming down. A new link to one waits for it, so the old
    /// link's goodbye can't be taken for the new one's.
    private var closing: [UUID: CBPeripheral] = [:]
    private var isScanning = false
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
        if isScanning {
            stopScan()
            onEvent?(.scanStopped)
        }
    }

    /// Becoming active after a banner or a phone call is not coming back.
    private func becameActive() {
        guard isAway else { return }
        isAway = false
        onEvent?(.returnedToForeground)
    }

    private func ensureCentral() {
        guard central == nil else { return }
        // No restore identifier: no state restoration.
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - Scanning

    func startScan() {
        ensureCentral()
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
        // A pair another app holds doesn't advertise. Only counted, for the support report.
        let own = Set(links.values.map(\.id)).union(closing.keys)
        let held = central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID])
        onEvent?(.heldByOthers(held.filter { !own.contains($0.identifier) }.count))
        // Unfiltered: the glasses are known by name and manufacturer data, not by an advertised service.
        central.scanForPeripherals(withServices: nil)
    }

    // MARK: - Links

    func connect(_ side: EvenSide, peripheral: UUID, generation: Int) {
        disconnect(side)
        ensureCentral()
        let link = Link(side: side, id: peripheral, generation: generation)
        links[side] = link
        switch Self.reading(of: central?.state) {
        case .ready:
            open(link)
        case .off, .notAllowed, .unsupported:
            fail(link, .couldNotConnect)
        case .notAsked:
            // Opened when Bluetooth says it is on (`centralManagerDidUpdateState`).
            break
        }
    }

    private func open(_ link: Link) {
        guard let central, link.peripheral == nil, closing[link.id] == nil else { return }
        guard let peripheral = central.retrievePeripherals(withIdentifiers: [link.id]).first else {
            fail(link, .couldNotConnect)
            return
        }
        link.peripheral = peripheral
        peripheral.delegate = self
        central.connect(peripheral)
    }

    func discover(_ side: EvenSide) {
        // Every service: the right one is told by its characteristics.
        links[side]?.peripheral?.discoverServices(nil)
    }

    func subscribe(_ side: EvenSide) {
        guard let link = links[side], let peripheral = link.peripheral, let notify = link.notify else { return }
        if notify.isNotifying {
            say(link, .subscribed)
        } else {
            peripheral.setNotifyValue(true, for: notify)
        }
    }

    func disconnect(_ side: EvenSide) {
        guard let link = links.removeValue(forKey: side) else { return }
        guard let peripheral = link.peripheral else {
            // It was still waiting for the link before it. The next connect doesn't wait again.
            closing[link.id] = nil
            return
        }
        if peripheral.state == .connected { closing[link.id] = peripheral }
        central?.cancelPeripheralConnection(peripheral)
    }

    private func say(_ link: Link, _ event: EvenSessionMachine.TempleEvent) {
        guard links[link.side] === link else { return }
        onEvent?(.temple(link.side, event, generation: link.generation))
    }

    /// The link is over. It is forgotten before that is said, so nothing more comes from it.
    private func fail(_ link: Link, _ event: EvenSessionMachine.TempleEvent) {
        guard links[link.side] === link else { return }
        links[link.side] = nil
        onEvent?(.temple(link.side, event, generation: link.generation))
    }

    private func link(for id: UUID) -> Link? {
        links.values.first { $0.id == id && $0.peripheral != nil }
    }

    // MARK: - Writing

    func write(_ write: EvenWrite, generation: Int) {
        guard let link = links[write.side], link.generation == generation else { return }
        guard link.write != nil, !write.packets.isEmpty else {
            say(link, .writeFailed(id: write.id))
            return
        }
        link.writes.append(write)
        pump(link)
    }

    private func pump(_ link: Link) {
        while links[link.side] === link, let peripheral = link.peripheral, let characteristic = link.write,
              let current = link.writes.first {
            switch link.writeType {
            case .withResponse:
                guard !link.awaitsAcknowledgement else { return }
                link.awaitsAcknowledgement = true
                peripheral.writeValue(Data(current.packets[link.packet]), for: characteristic, type: .withResponse)
                return
            case .withoutResponse:
                // `peripheralIsReady(toSendWriteWithoutResponse:)` picks it up again.
                guard peripheral.canSendWriteWithoutResponse else { return }
                peripheral.writeValue(Data(current.packets[link.packet]), for: characteristic, type: .withoutResponse)
                packetSent(link, failed: false)
            }
        }
    }

    private func packetSent(_ link: Link, failed: Bool) {
        guard let current = link.writes.first else { return }
        link.packet += 1
        guard failed || link.packet == current.packets.count else { return }
        link.writes.removeFirst()
        link.packet = 0
        say(link, failed ? .writeFailed(id: current.id) : .written(id: current.id))
    }

    // MARK: - The service

    /// Both characteristics, in one service.
    private func characteristics(in service: CBService) -> (write: CBCharacteristic, notify: CBCharacteristic)? {
        let all = service.characteristics ?? []
        guard let write = all.first(where: {
                  $0.uuid == Self.writeUUID
                      && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse))
              }),
              let notify = all.first(where: {
                  $0.uuid == Self.notifyUUID
                      && ($0.properties.contains(.notify) || $0.properties.contains(.indicate))
              }) else { return nil }
        return (write, notify)
    }

    private func servicesListed(_ link: Link, _ peripheral: CBPeripheral) {
        let services = peripheral.services ?? []
        let candidates = services.filter { characteristics(in: $0) != nil }
        let chosen = candidates.first { $0.uuid.uuidString.hasSuffix(Self.serviceTail) } ?? candidates.first
        guard let chosen, let found = characteristics(in: chosen) else {
            say(link, .serviceMissing)
            return
        }
        link.write = found.write
        link.notify = found.notify
        link.writeType = found.write.properties.contains(.write) ? .withResponse : .withoutResponse
        onEvent?(.writeType(link.side, link.writeType))
        say(link, .serviceFound(maximumWriteLength: min(
            peripheral.maximumWriteValueLength(for: .withResponse),
            peripheral.maximumWriteValueLength(for: .withoutResponse))))
    }

    // MARK: - Bluetooth itself

    nonisolated static func reading(of state: CBManagerState?) -> EvenBluetoothState {
        switch state {
        case .poweredOn?: return .ready
        case .poweredOff?: return .off
        case .unauthorized?: return .notAllowed
        case .unsupported?: return .unsupported
        // Resetting comes back as one of the others.
        case .unknown?, .resetting?, nil: return .notAsked
        @unknown default: return .notAsked
        }
    }

    private func bluetoothChanged(to state: CBManagerState) {
        let reading = Self.reading(of: state)
        onEvent?(.bluetooth(reading))
        if reading == .ready {
            scanIfPossible()
            links.values.forEach(open)
            return
        }
        // Every link and peripheral is gone with the radio, and CoreBluetooth doesn't always say so.
        closing = [:]
        guard reading.isBlocked || state == .resetting else { return }
        for link in Array(links.values) {
            fail(link, link.isConnected ? .disconnected : .couldNotConnect)
        }
    }
}

extension EvenBLETransport: CBCentralManagerDelegate, CBPeripheralDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in self.bluetoothChanged(to: state) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name
        let data = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map { [UInt8]($0) }
        let id = peripheral.identifier
        Task { @MainActor in
            guard self.isScanning else { return }
            self.onEvent?(.sighted(peripheral: id, name: name, manufacturerData: data))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        let id = peripheral.identifier
        Task { @MainActor in
            guard let link = self.link(for: id) else { return }
            link.isConnected = true
            self.say(link, .connected)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        let id = peripheral.identifier
        Task { @MainActor in
            guard let link = self.link(for: id) else { return }
            self.fail(link, .couldNotConnect)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        let id = peripheral.identifier
        Task { @MainActor in
            if self.closing.removeValue(forKey: id) != nil {
                // The old link's goodbye. A new link to the same temple may be waiting for it.
                self.links.values.filter { $0.id == id }.forEach(self.open)
                return
            }
            guard let link = self.link(for: id) else { return }
            self.fail(link, .disconnected)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let id = peripheral.identifier
        Task { @MainActor in
            guard let link = self.link(for: id) else { return }
            let services = peripheral.services ?? []
            guard !services.isEmpty else {
                self.say(link, .serviceMissing)
                return
            }
            link.servicesToList = services.count
            for service in services {
                peripheral.discoverCharacteristics([Self.writeUUID, Self.notifyUUID], for: service)
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let id = peripheral.identifier
        Task { @MainActor in
            guard let link = self.link(for: id), link.servicesToList > 0 else { return }
            link.servicesToList -= 1
            if link.servicesToList == 0 { self.servicesListed(link, peripheral) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.notifyUUID else { return }
        let id = peripheral.identifier
        let isOn = characteristic.isNotifying && error == nil
        Task { @MainActor in
            guard let link = self.link(for: id) else { return }
            self.say(link, isOn ? .subscribed : .subscribeFailed)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        // The value is read here: by the time the hop lands it may hold the next one.
        guard characteristic.uuid == Self.notifyUUID, error == nil, let data = characteristic.value else { return }
        let id = peripheral.identifier
        let bytes = [UInt8](data)
        Task { @MainActor in
            guard let link = self.link(for: id) else { return }
            self.say(link, .received(bytes))
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard characteristic.uuid == Self.writeUUID else { return }
        let id = peripheral.identifier
        let failed = error != nil
        Task { @MainActor in
            guard let link = self.link(for: id), link.awaitsAcknowledgement else { return }
            link.awaitsAcknowledgement = false
            self.packetSent(link, failed: failed)
            self.pump(link)
        }
    }

    nonisolated func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        let id = peripheral.identifier
        Task { @MainActor in
            guard let link = self.link(for: id) else { return }
            self.pump(link)
        }
    }
}
#endif
