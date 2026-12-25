import Foundation

public struct DiscoveredCoaster: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var rssi: Int
}

@MainActor
public final class BluetoothLink: CoasterTransport {
    public var onEvent: ((TransportEvent) -> Void)? {
        get { link.onEvent }
        set { link.onEvent = newValue }
    }
    public var onDiscovered: (([DiscoveredCoaster]) -> Void)?
    public var onAvailability: ((LinkState) -> Void)? {
        get { hub.onAvailability }
        set { hub.onAvailability = newValue }
    }

    public var displayName: String { link.displayName }
    public let isDemo = false
    public var target: UUID? { link.target }
    public var availability: LinkState { hub.availability }

    private let hub: BluetoothHub
    private let link: PeripheralLink
    private var seen: [UUID: DiscoveredCoaster] = [:]

    public convenience init(target: UUID?, restoreIdentifier: String? = nil) {
        self.init(target: target, hub: BluetoothHub(repeats: false) { CoreBluetoothCentral(restoreIdentifier: restoreIdentifier) })
    }

    init(target: UUID?, hub: BluetoothHub) {
        self.hub = hub
        link = PeripheralLink(target: target, hub: hub)
        hub.onFound = { [weak self] id, name, rssi in
            guard let self else { return }
            self.seen[id] = DiscoveredCoaster(id: id, name: name, rssi: rssi)
            self.onDiscovered?(self.seen.values.sorted { $0.rssi > $1.rssi })
        }
    }

    public func start() { link.start() }

    public func reconnect() { link.reconnect() }

    public func stop() {
        hub.stopScan()
        link.stop()
    }

    public func scan() { hub.scan() }
    public func stopScan() { hub.stopScan() }

    public func setTarget(_ id: UUID) { link.setTarget(id) }

    public func supports(_ characteristic: CoasterCharacteristic) -> Bool { link.supports(characteristic) }
    public func read(_ characteristic: CoasterCharacteristic, completion: @escaping (Result<Data, Error>) -> Void) {
        link.read(characteristic, completion: completion)
    }
    public func write(_ characteristic: CoasterCharacteristic, _ data: Data, completion: @escaping (Error?) -> Void) {
        link.write(characteristic, data, completion: completion)
    }
}
