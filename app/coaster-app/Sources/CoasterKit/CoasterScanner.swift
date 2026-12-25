import Foundation
import Observation

public struct NearbyCoaster: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var rssi: Int

    public init(id: UUID, name: String, rssi: Int) { self.id = id; self.name = name; self.rssi = rssi }
}

@MainActor
@Observable
public final class CoasterScanner {
    public private(set) var nearby: [NearbyCoaster] = []
    public private(set) var isScanning = false
    public private(set) var availability: LinkState = .idle
    public private(set) var restored: [UUID] = []

    @ObservationIgnored private let hub: BluetoothHub
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var links: [UUID: PeripheralLink] = [:]
    @ObservationIgnored private var heard: [UUID: (name: String, rssi: Double, at: Date)] = [:]
    @ObservationIgnored private var publishedAt = Date.distantPast
    @ObservationIgnored private var tidyTimer: Timer?

    static let keepFor: TimeInterval = 8
    static let publishEvery: TimeInterval = 0.5

    public convenience init(restoreIdentifier: String? = nil) {
        self.init(hub: BluetoothHub(repeats: true) { CoreBluetoothCentral(restoreIdentifier: restoreIdentifier) })
        if restoreIdentifier != nil, CoreBluetoothCentral.isAllowed { hub.open() }
    }

    init(hub: BluetoothHub, now: @escaping () -> Date = Date.init) {
        self.hub = hub
        self.now = now
        hub.onAvailability = { [weak self] state in
            guard let self else { return }
            self.availability = state
            if state != .idle { self.endScan() }
        }
        hub.onFound = { [weak self] id, name, rssi in self?.hear(id, name, rssi) }
        hub.onRestored = { [weak self] ids in self?.restored = ids }
    }


    public func startScan() {
        guard !isScanning else { return }
        heard = [:]
        nearby = []
        isScanning = true
        hub.scan()
        if availability != .idle { return endScan() }
        tidyTimer = MainSchedule.every(1) { [weak self] in self?.tidy() }
    }

    public func stopScan() {
        guard isScanning else { return }
        endScan()
    }

    private func endScan() {
        isScanning = false
        tidyTimer?.invalidate()
        tidyTimer = nil
        hub.stopScan()
    }

    private func hear(_ id: UUID, _ name: String, _ rssi: Int) {
        guard isScanning else { return }
        let old = heard[id]
        let level = rssi == 127 ? old?.rssi ?? -100 : old.map { $0.rssi * 0.7 + Double(rssi) * 0.3 } ?? Double(rssi)
        heard[id] = (name, level, now())
        if old?.name != name || now().timeIntervalSince(publishedAt) >= Self.publishEvery { publish() }
    }

    func tidy() {
        heard = heard.filter { now().timeIntervalSince($0.value.at) < Self.keepFor }
        publish()
    }

    private func publish() {
        publishedAt = now()
        let list = heard.map { NearbyCoaster(id: $0.key, name: $0.value.name, rssi: Int($0.value.rssi.rounded())) }
            .sorted { ($0.rssi, $1.id.uuidString) > ($1.rssi, $0.id.uuidString) }
        if list != nearby { nearby = list }
    }


    public func link(for id: UUID) -> CoasterTransport {
        if let link = links[id] { return link }
        let link = PeripheralLink(target: id, hub: hub)
        links[id] = link
        return link
    }

    public func reconnect(_ id: UUID) { links[id]?.reconnect() }

    public func forget(_ id: UUID) {
        links.removeValue(forKey: id)?.stop()
        hub.letGo(id)
        restored.removeAll { $0 == id }
    }
}
