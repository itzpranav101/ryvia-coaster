import Foundation
import CoreBluetooth

@MainActor
final class PeripheralLink: CoasterTransport, PeripheralEvents {
    var onEvent: ((TransportEvent) -> Void)?
    private(set) var displayName = CoasterProtocol.advertisedName
    let isDemo = false
    private(set) var target: UUID?

    private let hub: BluetoothHub
    private var peripheral: PeripheralPort?
    private var available: Set<CoasterCharacteristic> = []
    private var pendingSubscriptions = 0
    private(set) var wantsConnection = false
    private(set) var ready = false
    private var reads: [CoasterCharacteristic: [(Result<Data, Error>) -> Void]] = [:]
    private var writes: [CoasterCharacteristic: [(Error?) -> Void]] = [:]
    private var rssiTimer: Timer?

    private static let maxSetupAttempts = 3
    private var setupAttempts = 0
    private var setupFailure: String?
    private var setupWatchdog: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var statusNeedsRead = false
    private var statusRereadInFlight = false
    private var rereads: Set<CoasterCharacteristic> = []

    init(target: UUID?, hub: BluetoothHub) {
        self.target = target
        self.hub = hub
        hub.add(self)
    }

    var isLooking: Bool { wantsConnection && peripheral == nil }


    func start() {
        wantsConnection = true
        setupAttempts = 0
        hub.open()
        if hub.isOn {
            if ready, let p = peripheral, p.identifier == target, p.state == .connected { onEvent?(.state(.connected)) }
            else { connectToTarget() }
        } else if hub.availability != .idle { onEvent?(.state(hub.availability)) }
    }

    func reconnect() {
        wantsConnection = true
        retryWork?.cancel()
        setupWatchdog?.cancel()
        setupAttempts = 0
        setupFailure = nil
        hub.open()
        guard hub.isOn else {
            if hub.availability != .idle { onEvent?(.state(hub.availability)) }
            return
        }
        if let p = peripheral, p.identifier == target, p.state == .connected || p.state == .connecting {
            ready = false
            available = []
            failPending(TransportError.notConnected)
            if p.state == .connected {
                hub.central?.cancel(p)
                return
            }
        }
        connectToTarget()
    }

    func stop() {
        wantsConnection = false
        retryWork?.cancel()
        setupFailure = nil
        hub.stopScanIfUnused()
        if hub.isOn, let peripheral { hub.central?.cancel(peripheral) }
        lose()
        onEvent?(.state(.idle))
    }

    func setTarget(_ id: UUID) {
        if let old = peripheral, old.identifier != id {
            if hub.isOn { hub.central?.cancel(old) }
            old.events = nil
            peripheral = nil
            lose()
        }
        target = id
    }

    func supports(_ characteristic: CoasterCharacteristic) -> Bool { ready && available.contains(characteristic) }

    func read(_ characteristic: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        guard ready, let peripheral, available.contains(characteristic) else {
            return completion(.failure(TransportError.notConnected))
        }
        reads[characteristic, default: []].append(completion)
        peripheral.read(characteristic)
    }

    func write(_ characteristic: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        guard ready, let peripheral, available.contains(characteristic) else {
            return completion(TransportError.notConnected)
        }
        writes[characteristic, default: []].append(completion)
        peripheral.write(characteristic, data)
    }


    private func connectToTarget() {
        guard wantsConnection, hub.isOn, let central = hub.central, let target else { return }
        if let p = peripheral, p.identifier == target, p.state == .connected, ready { return }
        if let known = central.known(target) {
            attach(known)
            onEvent?(.state(.connecting))
            if hub.takeRestored(target), known.state == .connected {
                return setUp(known)
            }
            central.connect(known)
        } else {
            onEvent?(.state(.scanning))
            hub.beginScan()
        }
    }

    private func attach(_ p: PeripheralPort) {
        peripheral = p
        p.events = self
        if let name = p.name, !name.isEmpty { displayName = name }
    }

    private func setUp(_ p: PeripheralPort) {
        statusNeedsRead = false
        statusRereadInFlight = false
        rereads = []
        setupWatchdog?.cancel()
        setupWatchdog = MainSchedule.after(hub.setupLimit) { [weak self] in
            guard let self, !self.ready else { return }
            self.failSetup("The coaster connected but didn't finish setting up.")
        }
        p.discover()
    }

    private func failSetup(_ message: String, mayPass: Bool = true) {
        setupWatchdog?.cancel()
        guard wantsConnection, let central = hub.central, let peripheral else { return }
        if !mayPass { setupAttempts = Self.maxSetupAttempts }
        setupFailure = message
        ready = false
        available = []
        failPending(TransportError.notConnected)
        if peripheral.state == .connected {
            central.cancel(peripheral)
        } else {
            afterSetupFailure()
        }
    }

    private func afterSetupFailure() {
        guard let message = setupFailure else { return }
        setupFailure = nil
        setupAttempts += 1
        if setupAttempts < Self.maxSetupAttempts {
            onEvent?(.state(.failed("\(message) Trying again…")))
            retryLater()
        } else {
            onEvent?(.state(.failed(message)))
        }
    }

    private func retryLater() {
        retryWork?.cancel()
        retryWork = MainSchedule.after(hub.retryDelay) { [weak self] in self?.connectToTarget() }
    }

    private func lose() {
        ready = false
        available = []
        setupWatchdog?.cancel()
        rssiTimer?.invalidate()
        rssiTimer = nil
        failPending(TransportError.notConnected)
    }

    private func failPending(_ error: Error) {
        let r = reads, w = writes
        reads = [:]
        writes = [:]
        r.values.joined().forEach { $0(.failure(error)) }
        w.values.joined().forEach { $0(error) }
    }


    func bluetoothIsOn() { if wantsConnection { connectToTarget() } }

    func bluetoothIsGone() { lose() }
    func reportAvailability(_ state: LinkState) { if wantsConnection { onEvent?(.state(state)) } }

    func found(_ port: PeripheralPort) { if isLooking, port.identifier == target { connectToTarget() } }

    func connected(_ port: PeripheralPort) {
        guard port.identifier == target, wantsConnection else { return }
        attach(port)
        setUp(port)
    }

    func failedToConnect(_ port: PeripheralPort, error: Error?) {
        guard port.identifier == target, wantsConnection else { return }
        let mapped = error.map(BluetoothError.map)
        onEvent?(.state(.failed(mapped.map { CoasterSession.describe($0) } ?? "Couldn't connect to the coaster.")))
        if let mapped = mapped as? TransportError, mapped == .pairingRemoved { return }
        retryLater()
    }

    func disconnected(_ port: PeripheralPort, error: Error?) {
        guard port.identifier == peripheral?.identifier else { return }
        lose()
        guard wantsConnection, port.identifier == target else { return }
        if setupFailure != nil { return afterSetupFailure() }
        if let error, let mapped = BluetoothError.map(error) as? TransportError, mapped == .pairingRemoved {
            onEvent?(.state(.failed(CoasterSession.describe(mapped))))
            return
        }
        onEvent?(.state(.connecting))
        hub.central?.connect(port)
    }


    func port(_ port: PeripheralPort, discovered result: Result<Set<CoasterCharacteristic>, DiscoveryFailure>) {
        guard wantsConnection else { return }
        switch result {
        case .failure(let failure):
            failSetup(failure.message, mayPass: failure.mayPass)
        case .success(let found):
            available = found
            guard CoasterCharacteristic.required.allSatisfy(found.contains) else {
                return failSetup("This coaster's firmware is missing part of the Bluetooth interface this app needs.", mayPass: false)
            }
            let subscribe = CoasterCharacteristic.notifying.filter(found.contains)
            pendingSubscriptions = subscribe.count
            for c in subscribe { port.subscribe(to: c) }
        }
    }

    func port(_ port: PeripheralPort, subscribedTo characteristic: CoasterCharacteristic, error: Error?) {
        guard wantsConnection else { return }
        if let error {
            guard !ready, available.contains(characteristic), !CoasterCharacteristic.required.contains(characteristic) else {
                return failSetup("Couldn't subscribe to the coaster: \(CoasterSession.describe(BluetoothError.map(error)))")
            }
            available.remove(characteristic)
        }
        guard !ready, pendingSubscriptions > 0 else { return }
        pendingSubscriptions -= 1
        guard pendingSubscriptions == 0 else { return }
        ready = true
        setupAttempts = 0
        setupWatchdog?.cancel()
        statusNeedsRead = port.notificationLimit < CoasterStatus.byteSize
        onEvent?(.state(.connected))
        port.readRSSI()
        rssiTimer?.invalidate()
        rssiTimer = MainSchedule.every(5) { [weak self] in
            guard let self, self.ready else { return }
            self.peripheral?.readRSSI()
        }
    }

    func port(_ port: PeripheralPort, value: Data?, for kind: CoasterCharacteristic, error: Error?) {
        guard ready, available.contains(kind) else { return }
        if var queue = reads[kind], !queue.isEmpty {
            let completion = queue.removeFirst()
            reads[kind] = queue
            if let error { completion(.failure(BluetoothError.map(error))) }
            else { completion(.success(value ?? Data())) }
            return
        }
        guard error == nil, let value else {
            if kind == .status { statusRereadInFlight = false }
            rereads.remove(kind)
            return
        }
        if kind == .status {
            if statusRereadInFlight {
                statusRereadInFlight = false
            } else if statusNeedsRead || value.count < CoasterStatus.byteSize {
                statusRereadInFlight = true
                port.read(kind)
                return
            }
        } else if rereads.remove(kind) == nil, value.count >= port.notificationLimit, Self.canReread(kind, value) {
            rereads.insert(kind)
            port.read(kind)
            return
        }
        onEvent?(.notify(kind, value))
    }

    private static func canReread(_ kind: CoasterCharacteristic, _ value: Data) -> Bool {
        switch kind {
        case .lightPlan, .alarms, .lightNow: return true
        case .network: return value.first == 0
        default: return false
        }
    }

    func port(_ port: PeripheralPort, wrote characteristic: CoasterCharacteristic, error: Error?) {
        guard var queue = writes[characteristic], !queue.isEmpty else { return }
        let completion = queue.removeFirst()
        writes[characteristic] = queue
        completion(error.map(BluetoothError.map))
    }

    func port(_ port: PeripheralPort, rssi: Int) { if ready { onEvent?(.rssi(rssi)) } }
}

@MainActor
final class BluetoothHub: CentralEvents {
    private(set) var availability: LinkState = .idle
    private(set) var central: CentralPort?
    private var members: [Weak] = []
    private struct Weak { weak var link: PeripheralLink? }
    var links: [PeripheralLink] { members.compactMap(\.link) }
    private(set) var wantsScan = false

    var onAvailability: ((LinkState) -> Void)?
    var onFound: ((_ id: UUID, _ name: String, _ rssi: Int) -> Void)?
    var onRestored: (([UUID]) -> Void)?

    let retryDelay: TimeInterval
    let setupLimit: TimeInterval
    private let repeats: Bool
    private let make: () -> CentralPort
    private var restored: Set<UUID> = []

    init(repeats: Bool, retryDelay: TimeInterval = 3, setupLimit: TimeInterval = 15, make: @escaping () -> CentralPort) {
        self.repeats = repeats
        self.retryDelay = retryDelay
        self.setupLimit = setupLimit
        self.make = make
    }

    func open() {
        guard central == nil else { return }
        let port = make()
        central = port
        port.events = self
    }

    var isOn: Bool { central?.state == .poweredOn }

    func add(_ link: PeripheralLink) {
        members.removeAll { $0.link == nil }
        members.append(Weak(link: link))
    }


    func scan() {
        wantsScan = true
        open()
        if isOn { beginScan() }
    }

    func stopScan() {
        wantsScan = false
        stopScanIfUnused()
        if repeats, isOn, links.contains(where: \.isLooking) { beginScan() }
    }

    func beginScan() { central?.scan(repeats: repeats && wantsScan) }

    func stopScanIfUnused() {
        if isOn, !wantsScan, !links.contains(where: \.isLooking) { central?.stopScan() }
    }

    func takeRestored(_ id: UUID) -> Bool { restored.remove(id) != nil }

    func letGo(_ id: UUID) {
        guard takeRestored(id), isOn, let port = central?.known(id) else { return }
        central?.cancel(port)
    }


    func centralChanged(_ state: CBManagerState) {
        switch state {
        case .poweredOn:
            availability = .idle
            onAvailability?(.idle)
            if wantsScan { beginScan() }
            links.forEach { $0.bluetoothIsOn() }
        case .poweredOff: report(.bluetoothOff)
        case .unauthorized: report(.unauthorized)
        case .unsupported: report(.unsupported)
        case .resetting:
            restored = []
            links.forEach { $0.bluetoothIsGone() }
            links.forEach { $0.reportAvailability(.connecting) }
        default: break
        }
    }

    private func report(_ state: LinkState) {
        availability = state
        restored = []
        links.forEach { $0.bluetoothIsGone() }
        onAvailability?(state)
        links.forEach { $0.reportAvailability(state) }
    }

    func centralRestored(_ ports: [PeripheralPort]) {
        restored.formUnion(ports.map(\.identifier))
        onRestored?(ports.map(\.identifier))
    }

    func centralFound(_ port: PeripheralPort, name: String, rssi: Int) {
        onFound?(port.identifier, name, rssi)
        let looking = links.filter(\.isLooking)
        looking.forEach { $0.found(port) }
        if !looking.isEmpty { stopScanIfUnused() }
    }

    func centralConnected(_ port: PeripheralPort) { links.forEach { $0.connected(port) } }
    func centralFailed(_ port: PeripheralPort, error: Error?) { links.forEach { $0.failedToConnect(port, error: error) } }
    func centralDisconnected(_ port: PeripheralPort, error: Error?) {
        restored.remove(port.identifier)
        links.forEach { $0.disconnected(port, error: error) }
    }
}
