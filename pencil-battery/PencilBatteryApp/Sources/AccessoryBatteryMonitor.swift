import Combine
import CoreBluetooth
import Foundation

struct AccessoryBatteryDisplay: Equatable {
    let id: String
    let name: String
    let reading: AccessoryBatteryReading?

    var isPencil: Bool { AccessoryBatteryReading.isPencilName(name) }
}

// Bluetooth delegates and the refresh timer run on the main queue.
final class AccessoryBatteryMonitor: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private final class Peer {
        let peripheral: CBPeripheral
        var characteristics: [CBCharacteristic] = []
        var samples: [ObjectIdentifier: (percent: Int, date: Date)] = [:]
        var requestedReads: [ObjectIdentifier: Date] = [:]

        init(_ peripheral: CBPeripheral) {
            self.peripheral = peripheral
        }

        var name: String {
            let name = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return name.isEmpty ? "Bluetooth device" : String(name.prefix(80))
        }

        func reading(at now: Date) -> AccessoryBatteryReading? {
            guard peripheral.state == .connected else { return nil }
            let values = characteristics.compactMap { samples[ObjectIdentifier($0)] }.filter {
                (0..<70).contains(now.timeIntervalSince($0.date))
            }
            guard let oldest = values.map({ $0.date }).min() else { return nil }
            return AccessoryBatteryReading(percentages: values.map { $0.percent }, receivedAt: oldest)
        }
    }

    @Published private(set) var devices: [AccessoryBatteryDisplay] = []
    @Published private(set) var status = "Tap to read your Apple Pencil battery."

    private let batteryService = CBUUID(string: "180F")
    private let batteryLevel = CBUUID(string: "2A19")
    private let deviceInformation = CBUUID(string: "180A")
    private let defaults = UserDefaults.standard
    private let enabledKey = "accessory-battery.enabled"
    private var central: CBCentralManager?
    private var peers: [UUID: Peer] = [:]
    private var timer: Timer?
    private var foreground = false
    private var nextDiscovery = Date.distantPast

    func setForeground(_ active: Bool) {
        foreground = active
        if active {
            if defaults.bool(forKey: enabledKey) { refresh() }
        } else {
            timer?.invalidate()
            timer = nil
            releaseConnections()
        }
    }

    func refresh() {
        guard Bundle.main.object(forInfoDictionaryKey: "NSBluetoothAlwaysUsageDescription") != nil else {
            status = "Bluetooth is unavailable in this build of Pencil Battery."
            return
        }
        defaults.set(true, forKey: enabledKey)
        if let central {
            refreshConnected(central)
        } else {
            status = "Checking Bluetooth access…"
            central = CBCentralManager(delegate: self, queue: .main, options: [
                CBCentralManagerOptionShowPowerAlertKey: false
            ])
        }
        if timer == nil && foreground {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.tick()
            }
        }
    }

    private func releaseConnections() {
        let previous = peers.values.map(\.peripheral)
        peers.removeAll()
        for peripheral in previous where peripheral.state != .disconnected {
            central?.cancelPeripheralConnection(peripheral)
        }
        publishDevices()
    }

    private func refreshConnected(_ central: CBCentralManager) {
        nextDiscovery = .now.addingTimeInterval(30)
        switch central.state {
        case .poweredOn:
            guard foreground else { return }
            let batteries = central.retrieveConnectedPeripherals(withServices: [batteryService])
            let batteryIDs = Set(batteries.map(\.identifier))
            let pencils = central.retrieveConnectedPeripherals(withServices: [deviceInformation]).filter {
                !batteryIDs.contains($0.identifier) && AccessoryBatteryReading.isPencilName($0.name)
            }
            let connected = (batteries + pencils).filter { AccessoryBatteryReading.isPencilName($0.name) }
            let identifiers = Set(connected.map(\.identifier))
            for id in Array(peers.keys) where !identifiers.contains(id) {
                if let peer = peers.removeValue(forKey: id), peer.peripheral.state != .disconnected {
                    central.cancelPeripheralConnection(peer.peripheral)
                }
            }
            for peripheral in connected where peripheral.state != .disconnecting {
                if let peer = peers[peripheral.identifier] {
                    guard peer.peripheral.state == .connected else { continue }
                    for characteristic in peer.characteristics {
                        read(characteristic, from: peer)
                    }
                } else {
                    peers[peripheral.identifier] = Peer(peripheral)
                    peripheral.delegate = self
                    central.connect(peripheral, options: nil)
                }
            }
            status = connected.isEmpty
                ? "Apple Pencil has no readable battery connection. Wake or reconnect your Pencil, then tap to check again."
                : "Reading your Apple Pencil battery."
            publishDevices()
        case .poweredOff:
            status = "Turn on Bluetooth to read accessory batteries."
            releaseConnections()
        case .unauthorized:
            status = "Allow Bluetooth for Pencil Battery in iPad Settings."
            releaseConnections()
        case .unsupported:
            status = "Bluetooth battery reading is unavailable on this device."
            releaseConnections()
        case .unknown, .resetting:
            status = "Checking Bluetooth access…"
        @unknown default:
            status = "Bluetooth battery reading is unavailable."
            releaseConnections()
        }
    }

    private func tick() {
        guard foreground, let central else { return }
        if Date() >= nextDiscovery { refreshConnected(central) }
        guard central.state == .poweredOn else { return }

        // Devices that send notifications push changes immediately. Only the
        // Pencil needs a one-second fallback when notifications are unavailable.
        for peer in peers.values where AccessoryBatteryReading.isPencilName(peer.name) {
            for characteristic in peer.characteristics where !characteristic.isNotifying {
                read(characteristic, from: peer)
            }
        }
        publishDevices()
    }

    private func read(_ characteristic: CBCharacteristic, from peer: Peer) {
        guard peer.peripheral.state == .connected, characteristic.properties.contains(.read) else { return }
        let key = ObjectIdentifier(characteristic)
        let now = Date()
        if let previous = peer.requestedReads[key], now.timeIntervalSince(previous) < 4 { return }
        peer.requestedReads[key] = now
        peer.peripheral.readValue(for: characteristic)
    }

    private func publishDevices() {
        let now = Date()
        let display = peers.values.map { peer in
            AccessoryBatteryDisplay(
                id: peer.peripheral.identifier.uuidString,
                name: peer.name,
                reading: peer.reading(at: now)
            )
        }.sorted {
            if $0.isPencil != $1.isPencil { return $0.isPencil }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        if devices != display { devices = display }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        refreshConnected(central)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peers[peripheral.identifier]?.peripheral === peripheral else { return }
        peripheral.discoverServices([batteryService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        removePeer(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        removePeer(peripheral)
    }

    private func removePeer(_ peripheral: CBPeripheral) {
        guard peers[peripheral.identifier]?.peripheral === peripheral else { return }
        peers.removeValue(forKey: peripheral.identifier)
        publishDevices()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peers[peripheral.identifier]?.peripheral === peripheral, error == nil else { return }
        for service in peripheral.services ?? [] where service.uuid == batteryService {
            peripheral.discoverCharacteristics([batteryLevel], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let peer = peers[peripheral.identifier], peer.peripheral === peripheral, error == nil else { return }
        for characteristic in service.characteristics ?? [] where characteristic.uuid == batteryLevel {
            let canRead = characteristic.properties.contains(.read)
            let canNotify = !characteristic.properties.intersection([.notify, .indicate]).isEmpty
            guard canRead || canNotify, !peer.characteristics.contains(where: { $0 === characteristic }) else { continue }
            peer.characteristics.append(characteristic)
            if canNotify { peripheral.setNotifyValue(true, for: characteristic) }
            if canRead { read(characteristic, from: peer) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let peer = peers[peripheral.identifier], peer.peripheral === peripheral,
              peer.characteristics.contains(where: { $0 === characteristic }) else { return }
        let key = ObjectIdentifier(characteristic)
        peer.requestedReads.removeValue(forKey: key)
        guard error == nil, let value = characteristic.value, value.count == 1,
              let byte = value.first, byte <= 100 else {
            peer.samples.removeValue(forKey: key)
            publishDevices()
            return
        }
        peer.samples[key] = (Int(byte), .now)
        status = "Showing the charge reported by your Apple Pencil."
        publishDevices()
    }
}
