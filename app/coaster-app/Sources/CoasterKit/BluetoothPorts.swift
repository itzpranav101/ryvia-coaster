
import Foundation
import CoreBluetooth

@MainActor
protocol PeripheralPort: AnyObject {
    var identifier: UUID { get }
    var name: String? { get }
    var state: CBPeripheralState { get }
    var notificationLimit: Int { get }
    var events: PeripheralEvents? { get set }

    func discover()
    func subscribe(to characteristic: CoasterCharacteristic)
    func read(_ characteristic: CoasterCharacteristic)
    func write(_ characteristic: CoasterCharacteristic, _ data: Data)
    func readRSSI()
}

struct DiscoveryFailure: Error, Equatable {
    var message: String
    var mayPass: Bool
}

@MainActor
protocol PeripheralEvents: AnyObject {
    func port(_ port: PeripheralPort, discovered result: Result<Set<CoasterCharacteristic>, DiscoveryFailure>)
    func port(_ port: PeripheralPort, subscribedTo characteristic: CoasterCharacteristic, error: Error?)
    func port(_ port: PeripheralPort, value: Data?, for characteristic: CoasterCharacteristic, error: Error?)
    func port(_ port: PeripheralPort, wrote characteristic: CoasterCharacteristic, error: Error?)
    func port(_ port: PeripheralPort, rssi: Int)
}

@MainActor
protocol CentralPort: AnyObject {
    var state: CBManagerState { get }
    var events: CentralEvents? { get set }

    func scan(repeats: Bool)
    func stopScan()
    func connect(_ port: PeripheralPort)
    func cancel(_ port: PeripheralPort)
    func known(_ id: UUID) -> PeripheralPort?
}

@MainActor
protocol CentralEvents: AnyObject {
    func centralChanged(_ state: CBManagerState)
    func centralRestored(_ ports: [PeripheralPort])
    func centralFound(_ port: PeripheralPort, name: String, rssi: Int)
    func centralConnected(_ port: PeripheralPort)
    func centralFailed(_ port: PeripheralPort, error: Error?)
    func centralDisconnected(_ port: PeripheralPort, error: Error?)
}


@MainActor private let serviceID = CBUUID(string: CoasterProtocol.serviceUUID)
@MainActor private let characteristicIDs: [CBUUID: CoasterCharacteristic] =
    Dictionary(uniqueKeysWithValues: CoasterCharacteristic.allCases.map { (CBUUID(string: $0.rawValue), $0) })

@MainActor
final class CoreBluetoothPeripheral: NSObject, PeripheralPort, @preconcurrency CBPeripheralDelegate {
    let peripheral: CBPeripheral
    weak var events: PeripheralEvents?
    private var characteristics: [CoasterCharacteristic: CBCharacteristic] = [:]

    init(_ peripheral: CBPeripheral) {
        self.peripheral = peripheral
        super.init()
        peripheral.delegate = self
    }

    var identifier: UUID { peripheral.identifier }
    var name: String? { peripheral.name }
    var state: CBPeripheralState { peripheral.state }
    var notificationLimit: Int { peripheral.maximumWriteValueLength(for: .withoutResponse) }

    func discover() {
        characteristics = [:]
        peripheral.discoverServices([serviceID])
    }
    func subscribe(to c: CoasterCharacteristic) { if let ch = characteristics[c] { peripheral.setNotifyValue(true, for: ch) } }
    func read(_ c: CoasterCharacteristic) { if let ch = characteristics[c] { peripheral.readValue(for: ch) } }
    func write(_ c: CoasterCharacteristic, _ data: Data) { if let ch = characteristics[c] { peripheral.writeValue(data, for: ch, type: .withResponse) } }
    func readRSSI() { peripheral.readRSSI() }

    private func fail(_ message: String, mayPass: Bool = true) {
        events?.port(self, discovered: .failure(DiscoveryFailure(message: message, mayPass: mayPass)))
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { return fail("Couldn't read the coaster's services: \(CoasterSession.describe(BluetoothError.map(error)))") }
        guard let service = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            return fail("This device doesn't offer the Coaster service.", mayPass: false)
        }
        peripheral.discoverCharacteristics(Array(characteristicIDs.keys), for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error { return fail("Couldn't read the coaster's interface: \(CoasterSession.describe(BluetoothError.map(error)))") }
        characteristics = [:]
        for ch in service.characteristics ?? [] {
            if let kind = characteristicIDs[ch.uuid] { characteristics[kind] = ch }
        }
        events?.port(self, discovered: .success(Set(characteristics.keys)))
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard invalidatedServices.contains(where: { $0.uuid == serviceID }) else { return }
        fail("The coaster's interface changed.")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let kind = characteristicIDs[characteristic.uuid] { events?.port(self, subscribedTo: kind, error: error) }
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let kind = characteristicIDs[characteristic.uuid] { events?.port(self, value: characteristic.value, for: kind, error: error) }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let kind = characteristicIDs[characteristic.uuid] { events?.port(self, wrote: kind, error: error) }
    }
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil { events?.port(self, rssi: RSSI.intValue) }
    }
}

@MainActor
final class CoreBluetoothCentral: NSObject, CentralPort, @preconcurrency CBCentralManagerDelegate {
    weak var events: CentralEvents?
    private var manager: CBCentralManager!
    private var ports: [UUID: CoreBluetoothPeripheral] = [:]

    init(restoreIdentifier: String?) {
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main,
                                   options: restoreIdentifier.map { [CBCentralManagerOptionRestoreIdentifierKey: $0] })
    }

    static var isAllowed: Bool { CBCentralManager.authorization == .allowedAlways }

    private func port(for peripheral: CBPeripheral) -> CoreBluetoothPeripheral {
        if let port = ports[peripheral.identifier], port.peripheral === peripheral { return port }
        let port = CoreBluetoothPeripheral(peripheral)
        port.events = ports[peripheral.identifier]?.events
        ports[peripheral.identifier] = port
        return port
    }

    var state: CBManagerState { manager.state }
    func scan(repeats: Bool) {
        manager.scanForPeripherals(withServices: [serviceID], options: [CBCentralManagerScanOptionAllowDuplicatesKey: repeats])
    }
    func stopScan() { manager.stopScan() }
    func connect(_ port: PeripheralPort) { if let p = (port as? CoreBluetoothPeripheral)?.peripheral { manager.connect(p, options: nil) } }
    func cancel(_ port: PeripheralPort) { if let p = (port as? CoreBluetoothPeripheral)?.peripheral { manager.cancelPeripheralConnection(p) } }
    func known(_ id: UUID) -> PeripheralPort? {
        let found = manager.retrievePeripherals(withIdentifiers: [id]).first
            ?? manager.retrieveConnectedPeripherals(withServices: [serviceID]).first { $0.identifier == id }
        return found.map { port(for: $0) } ?? ports[id]
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) { events?.centralChanged(central.state) }
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        events?.centralRestored(restored.map { port(for: $0) })
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? CoasterProtocol.advertisedName
        events?.centralFound(port(for: peripheral), name: name, rssi: RSSI.intValue)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) { events?.centralConnected(port(for: peripheral)) }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        events?.centralFailed(port(for: peripheral), error: error)
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        events?.centralDisconnected(port(for: peripheral), error: error)
    }
}

enum BluetoothError {
    static func map(_ error: Error) -> Error {
        let ns = error as NSError
        if ns.domain == CBATTErrorDomain {
            switch CBATTError.Code(rawValue: ns.code) {
            case .insufficientEncryption, .insufficientAuthentication, .insufficientAuthorization:
                return TransportError.pairingFailed
            default: break
            }
        }
        if ns.domain == CBErrorDomain {
            switch CBError.Code(rawValue: ns.code) {
            case .peerRemovedPairingInformation: return TransportError.pairingRemoved
            case .encryptionTimedOut: return TransportError.pairingFailed
            default: break
            }
        }
        return TransportError.other(error.localizedDescription)
    }
}
