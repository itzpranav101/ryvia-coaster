import CoasterKit
import Foundation
import Observation

@MainActor
@Observable
public final class RelayHub {
    public private(set) var status = RelayStatus.off
    @ObservationIgnored private let bus: RelayBus
    @ObservationIgnored private var members: [Member] = []
    private struct Member {
        weak var link: RemoteLink?
        let filters: [String]
    }
    private var links: [RemoteLink] { members.compactMap(\.link) }

    public var isDemo: Bool { bus.isDemo }

    public convenience init(address: RelayAddress) { self.init(bus: MQTTClient(address: address)) }

    public init(bus: RelayBus) {
        self.bus = bus
        status = bus.status
        bus.onStatus = { [weak self] in self?.changed(to: $0) }
        bus.onMessage = { [weak self] message in self?.links.forEach { $0.receive(message) } }
        bus.onSubscriptionRefused = { [weak self] filter in self?.links.forEach { $0.refused(filter) } }
    }

    public func start() { bus.start() }
    public func stop() { bus.stop() }
    public func check() { bus.check() }

    private func changed(to new: RelayStatus) {
        status = new
        links.forEach { $0.hubChanged() }
    }


    func attach(_ link: RemoteLink) {
        guard !links.contains(where: { $0 === link }) else { return }
        unsubscribeUnused()
        members.append(Member(link: link, filters: link.filters))
        bus.subscribe(link.filters)
    }

    func detach(_ link: RemoteLink) {
        unsubscribeUnused(without: link)
    }

    private func unsubscribeUnused(without link: RemoteLink? = nil) {
        let gone = members.filter { $0.link == nil || $0.link === link }.flatMap(\.filters)
        members.removeAll { $0.link == nil || $0.link === link }
        let still = Set(members.flatMap(\.filters)), unused = Set(gone).subtracting(still)
        if !unused.isEmpty { bus.unsubscribe(gone.filter(unused.contains)) }
    }

    @discardableResult
    func publish(_ message: RelayMessage, _ delivery: RelayDelivery, completion: @escaping (Error?) -> Void) -> Int {
        bus.publish(message, delivery, completion: completion)
    }
    func cancel(_ ticket: Int) { bus.cancel(ticket) }
}
