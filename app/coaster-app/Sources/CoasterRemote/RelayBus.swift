import CoasterKit
import Foundation

public struct RelayMessage: Equatable, Sendable {
    public var topic: String
    public var payload: Data
    public var retained: Bool

    public init(topic: String, payload: Data, retained: Bool = false) {
        self.topic = topic; self.payload = payload; self.retained = retained
    }
}

public enum RelayDelivery: UInt8, Sendable {
    case once = 0
    case acknowledged = 1
}

public enum RelayStatus: Equatable, Sendable {
    case off
    case connecting
    case online
    case wrongPassword
    case unreachable(String)

    public var problem: String? {
        switch self {
        case .off, .connecting, .online: return nil
        case .wrongPassword: return "The relay doesn't accept this user name or password."
        case .unreachable(let why): return why
        }
    }
}

@MainActor
public protocol RelayBus: AnyObject {
    var isDemo: Bool { get }
    var status: RelayStatus { get }
    var onStatus: ((RelayStatus) -> Void)? { get set }
    var onMessage: ((RelayMessage) -> Void)? { get set }
    var onSubscriptionRefused: ((String) -> Void)? { get set }

    func start()
    func stop()
    func check()
    func subscribe(_ filters: [String])
    func unsubscribe(_ filters: [String])
    @discardableResult
    func publish(_ message: RelayMessage, _ delivery: RelayDelivery, completion: @escaping (Error?) -> Void) -> Int
    func cancel(_ ticket: Int)
}

extension RelayBus {
    public func check() {}
}

@MainActor
public final class MemoryRelay {
    public var delay: TimeInterval
    public var isUp = true {
        didSet { if isUp != oldValue { for bus in buses.compactMap(\.bus) { bus.relayChanged() } } }
    }
    var isHolding = false { didSet { if !isHolding { let all = held; held = []; all.forEach(take) } } }
    private var held: [RelayMessage] = []
    public private(set) var retained: [String: Data] = [:]
    private(set) var taken: [RelayMessage] = []
    private struct Entry { weak var bus: MemoryBus? }
    private var buses: [Entry] = []

    public init(delay: TimeInterval = 0.05) { self.delay = delay }

    public func connect() -> MemoryBus {
        let bus = MemoryBus(relay: self)
        buses.removeAll { $0.bus == nil }
        buses.append(Entry(bus: bus))
        return bus
    }

    func take(_ message: RelayMessage) {
        if isHolding { held.append(message); return }
        taken.append(message)
        if taken.count > 500 { taken.removeFirst(250) }
        if message.retained { retained[message.topic] = message.payload.isEmpty ? nil : message.payload }
        for bus in buses.compactMap(\.bus) where bus.listens(to: message.topic) {
            bus.deliver(RelayMessage(topic: message.topic, payload: message.payload))
        }
    }

    static func matches(_ filter: String, _ topic: String) -> Bool {
        let f = filter.split(separator: "/", omittingEmptySubsequences: false), t = topic.split(separator: "/", omittingEmptySubsequences: false)
        return f.count == t.count && zip(f, t).allSatisfy { $0 == "+" || $0 == $1 }
    }
}

@MainActor
public final class MemoryBus: RelayBus {
    public let isDemo = true
    public private(set) var status = RelayStatus.off
    public var onStatus: ((RelayStatus) -> Void)?
    public var onMessage: ((RelayMessage) -> Void)?
    public var onSubscriptionRefused: ((String) -> Void)?

    private let relay: MemoryRelay
    private var filters: [String] = []
    private var wantsConnection = false
    private var outgoing: [(ticket: Int, message: RelayMessage, completion: (Error?) -> Void)] = []
    private var lastTicket = 0
    private var line: [@MainActor () -> Void] = []
    private var session = 0

    fileprivate init(relay: MemoryRelay) { self.relay = relay }

    public func start() {
        guard !wantsConnection else { return }
        wantsConnection = true
        relayChanged()
    }

    public func stop() {
        wantsConnection = false
        session += 1
        set(.off)
        let left = outgoing
        outgoing = []
        left.forEach { $0.completion(TransportError.notConnected) }
    }

    fileprivate func relayChanged() {
        guard wantsConnection else { return }
        session += 1
        guard relay.isUp else { return set(.unreachable("The relay doesn't answer.")) }
        set(.connecting)
        later { [weak self] in
            guard let self else { return }
            self.set(.online)
            self.sendRetained(for: self.filters)
            self.flush()
        }
    }

    private func set(_ new: RelayStatus) {
        guard new != status else { return }
        status = new
        onStatus?(new)
    }

    public func subscribe(_ new: [String]) {
        filters += new.filter { !filters.contains($0) }
        if status == .online { later { [weak self] in self?.sendRetained(for: new) } }
    }

    public func unsubscribe(_ old: [String]) { filters.removeAll { old.contains($0) } }

    @discardableResult
    public func publish(_ message: RelayMessage, _ delivery: RelayDelivery, completion: @escaping (Error?) -> Void) -> Int {
        lastTicket += 1
        guard delivery == .acknowledged || status == .online else { completion(TransportError.notConnected); return lastTicket }
        outgoing.append((lastTicket, message, completion))
        if status == .online { later { [weak self] in self?.flush() } }
        return lastTicket
    }

    public func cancel(_ ticket: Int) {
        guard let i = outgoing.firstIndex(where: { $0.ticket == ticket }) else { return }
        outgoing.remove(at: i).completion(TransportError.notConnected)
    }

    private func flush() {
        while status == .online, !outgoing.isEmpty {
            let next = outgoing.removeFirst()
            relay.take(next.message)
            next.completion(nil)
        }
    }

    fileprivate func listens(to topic: String) -> Bool { status == .online && filters.contains { MemoryRelay.matches($0, topic) } }

    fileprivate func deliver(_ message: RelayMessage) { later { [weak self] in self?.onMessage?(message) } }

    private func sendRetained(for wanted: [String]) {
        for filter in wanted where filters.contains(filter) {
            for (topic, payload) in relay.retained.sorted(by: { $0.key < $1.key }) where MemoryRelay.matches(filter, topic) {
                onMessage?(RelayMessage(topic: topic, payload: payload, retained: true))
            }
        }
    }

    private func later(_ work: @escaping @MainActor () -> Void) {
        let current = session
        line.append { [weak self] in if self?.session == current { work() } }
        MainSchedule.after(relay.delay) { [weak self] in
            guard let self, !self.line.isEmpty else { return }
            self.line.removeFirst()()
        }
    }
}
