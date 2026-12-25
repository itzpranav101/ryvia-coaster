import CoasterKit
import Foundation
import Network

@MainActor
public final class MQTTClient: RelayBus {
    struct Timing {
        var keepAlive: TimeInterval = 60
        var answer: TimeInterval = 10
        var quickAnswer: TimeInterval = 4
        var connect: TimeInterval = 15
        var firstRetry: TimeInterval = 1
        var lastRetry: TimeInterval = 60
        var refusedRetry: TimeInterval = 300
        var stable: TimeInterval = 20
    }

    public let isDemo = false
    public private(set) var status = RelayStatus.off
    public var onStatus: ((RelayStatus) -> Void)?
    public var onMessage: ((RelayMessage) -> Void)?
    public var onSubscriptionRefused: ((String) -> Void)?

    private struct Outgoing {
        let ticket: Int, message: RelayMessage, completion: (Error?) -> Void
        var id: UInt16
    }

    private let address: RelayAddress
    private let plain: Bool
    private let timing: Timing
    private let clientName = "ck" + (0..<10).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()

    private var wantsConnection = false
    private var connection: NWConnection?
    private var epoch = 0
    private var framer = MQTTFramer()
    private var onlineSince: Date?
    private var failures = 0
    private var filters: [String] = []
    private var subscribing: [UInt16: [String]] = [:]
    private var outgoing: [Outgoing] = []
    private var lastTicket = 0
    private var lastID: UInt16 = 0

    private var connectWork: DispatchWorkItem?
    private var retryWork: DispatchWorkItem?
    private var pingWork: DispatchWorkItem?
    private var answerWork: DispatchWorkItem?
    private var answerDue = 0.0
    private var isSigningIn = false
    private var monitor: NWPathMonitor?
    private var hasNetwork = true

    public convenience init(address: RelayAddress) { self.init(address: address, plain: false, timing: Timing()) }

    private init(address: RelayAddress, plain: Bool, timing: Timing) {
        self.address = address
        self.plain = plain
        self.timing = timing
    }

    #if DEBUG
    convenience init?(plainLocalhost address: RelayAddress, timing: Timing = Timing()) {
        guard ["localhost", "127.0.0.1", "::1"].contains(address.host) else { return nil }
        self.init(address: address, plain: true, timing: timing)
    }
    #endif

    deinit {
        connection?.cancel()
        monitor?.cancel()
    }


    public func start() {
        guard !wantsConnection else { return }
        wantsConnection = true
        failures = 0
        watchNetwork()
        set(.connecting)
        open()
    }

    public func stop() {
        guard wantsConnection else { return }
        wantsConnection = false
        monitor?.cancel()
        monitor = nil
        if status == .online, let connection {
            connection.send(content: MQTTRequest.disconnect.encoded(), completion: .contentProcessed { _ in connection.cancel() })
            self.connection = nil
        }
        close()
        retryWork?.cancel()
        retryWork = nil
        set(.off)
        let left = outgoing
        outgoing = []
        left.forEach { $0.completion(TransportError.notConnected) }
    }

    public func check() {
        guard wantsConnection else { return }
        if status == .online { ping(within: timing.quickAnswer) } else if retryWork != nil { failures = 0; open() }
    }

    private func set(_ new: RelayStatus) {
        guard new != status else { return }
        status = new
        onStatus?(new)
    }

    private func open() {
        retryWork?.cancel()
        retryWork = nil
        close()
        guard let port = NWEndpoint.Port(rawValue: address.port), port.rawValue != 0, !address.host.isEmpty else {
            return set(.unreachable("The relay's address isn't complete."))
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters: NWParameters
        if plain { parameters = NWParameters(tls: nil, tcp: tcp) } else {
            let tls = NWProtocolTLS.Options()
            sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
            parameters = NWParameters(tls: tls, tcp: tcp)
        }
        let c = NWConnection(host: NWEndpoint.Host(address.host), port: port, using: parameters)
        connection = c
        let mine = epoch
        c.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, mine == self.epoch else { return }
                switch state {
                case .ready: self.signIn()
                case .waiting(let error), .failed(let error): self.lost(self.explain(error))
                default: break
                }
            }
        }
        c.start(queue: .main)
        receive(c, mine)
        connectWork = MainSchedule.after(timing.connect) { [weak self] in self?.lost("The relay doesn't answer.") }
    }

    private func close() {
        epoch += 1
        [connectWork, pingWork, answerWork].forEach { $0?.cancel() }
        connectWork = nil
        pingWork = nil
        answerWork = nil
        connection?.cancel()
        connection = nil
        framer = MQTTFramer()
        subscribing = [:]
        isSigningIn = false
    }

    private func signIn() {
        isSigningIn = true
        send(MQTTRequest.connect(client: clientName, user: address.user, password: address.password, keepAlive: UInt16(max(1, timing.keepAlive))))
    }

    private func lost(_ why: String) { lost(.unreachable(why), retryAfter: nil) }

    private func lost(_ new: RelayStatus, retryAfter fixed: TimeInterval?) {
        guard wantsConnection else { return }
        close()
        let new = status == .online ? .connecting : new
        if let since = onlineSince, Date().timeIntervalSince(since) >= timing.stable { failures = 0 }
        onlineSince = nil
        let wait = fixed ?? min(timing.lastRetry, timing.firstRetry * pow(2, Double(min(failures, 16))))
        failures += 1
        retryWork?.cancel()
        retryWork = MainSchedule.after(wait * .random(in: 0.5...1)) { [weak self] in self?.open() }
        set(new)
    }

    private func explain(_ error: NWError) -> String {
        guard hasNetwork else { return "There is no internet connection." }
        switch error {
        case .dns: return "The relay's address can't be found. Check the host name."
        case .tls: return "A secure connection to the relay couldn't be made, so nothing was sent. Check the host name and port."
        case .posix(let code) where [.ENETDOWN, .ENETUNREACH, .EHOSTUNREACH].contains(code): return "There is no internet connection."
        case .posix(.ECONNREFUSED): return "The relay refuses the connection. Check the host name and port."
        default: return "The connection to the relay broke off."
        }
    }

    private func watchNetwork() {
        let m = NWPathMonitor()
        monitor = m
        m.pathUpdateHandler = { [weak self] path in
            let usable = path.status == .satisfied
            MainActor.assumeIsolated {
                guard let self, self.wantsConnection else { return }
                let had = self.hasNetwork
                self.hasNetwork = usable
                guard usable, self.status != .wrongPassword else { return }
                if self.status == .online || !had { self.check() }
            }
        }
        m.start(queue: .main)
    }


    private func send(_ frame: MQTTFrame) {
        let mine = epoch
        connection?.send(content: frame.encoded(), completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            MainActor.assumeIsolated {
                guard let self, mine == self.epoch else { return }
                self.lost(self.explain(error))
            }
        })
    }

    private func receive(_ c: NWConnection, _ mine: Int) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isOver, error in
            MainActor.assumeIsolated {
                guard let self, mine == self.epoch else { return }
                if let data, !data.isEmpty { self.took(data) }
                guard mine == self.epoch else { return }
                if self.isSigningIn, isOver || error != nil {
                    self.lost("The relay hung up while signing in. Check the host name, port, user name and password.")
                } else if let error { self.lost(self.explain(error)) }
                else if isOver { self.lost("The relay closed the connection.") }
                else { self.receive(c, mine) }
            }
        }
    }

    private func took(_ data: Data) {
        answerWork?.cancel()
        answerWork = nil
        framer.append(data)
        let mine = epoch
        do {
            while mine == epoch, let frame = try framer.next() { handle(try MQTTAnswer(frame)) }
        } catch { lost("The relay sent something this app can't read.") }
    }

    private func handle(_ answer: MQTTAnswer) {
        guard status == .online else {
            guard case .connack(let code) = answer else { return lost("The relay sent something this app can't read.") }
            return welcome(code)
        }
        switch answer {
        case .publish(let topic, let payload, let delivery, let retained, let id):
            if delivery == .acknowledged { send(MQTTRequest.puback(id: id)) }
            onMessage?(RelayMessage(topic: topic, payload: payload, retained: retained))
        case .puback(let id):
            guard let i = outgoing.firstIndex(where: { $0.id == id }) else { return }
            outgoing.remove(at: i).completion(nil)
        case .suback(let id, let codes):
            guard let asked = subscribing.removeValue(forKey: id) else { return }
            for (filter, code) in zip(asked, codes) where code >= 0x80 { onSubscriptionRefused?(filter) }
        case .unsuback, .pingresp: break
        case .connack: lost("The relay sent something this app can't read.")
        }
    }

    private func welcome(_ code: UInt8) {
        switch code {
        case 0:
            connectWork?.cancel()
            connectWork = nil
            isSigningIn = false
            onlineSince = Date()
            if !filters.isEmpty { ask(for: filters) }
            for i in outgoing.indices {
                outgoing[i].id = freshID()
                send(MQTTRequest.publish(outgoing[i].message, .acknowledged, id: outgoing[i].id))
            }
            keepAlive()
            set(.online)
        case 4, 5: lost(.wrongPassword, retryAfter: timing.refusedRetry)
        case 3: lost("The relay is not available right now.")
        default: lost("The relay refused the connection (code \(code)).")
        }
    }

    private func keepAlive() {
        pingWork?.cancel()
        pingWork = MainSchedule.after(timing.keepAlive * 0.75) { [weak self] in
            guard let self else { return }
            self.ping(within: self.timing.answer)
            self.keepAlive()
        }
    }

    private func ping(within limit: TimeInterval) {
        send(MQTTRequest.ping)
        let due = ProcessInfo.processInfo.systemUptime + limit
        if answerWork != nil, answerDue <= due { return }
        answerDue = due
        answerWork?.cancel()
        answerWork = MainSchedule.after(limit) { [weak self] in self?.lost("The relay stopped answering.") }
    }

    private func freshID() -> UInt16 {
        repeat { lastID = lastID == .max ? 1 : lastID + 1 }
        while subscribing[lastID] != nil || outgoing.contains(where: { $0.id == lastID })
        return lastID
    }


    public func subscribe(_ new: [String]) {
        filters += new.filter { !filters.contains($0) }
        if status == .online { ask(for: new) }
    }

    public func unsubscribe(_ old: [String]) {
        filters.removeAll { old.contains($0) }
        if status == .online, !old.isEmpty { send(MQTTRequest.unsubscribe(old, id: freshID())) }
    }

    private func ask(for wanted: [String]) {
        let id = freshID()
        subscribing[id] = wanted
        send(MQTTRequest.subscribe(wanted, id: id))
    }

    @discardableResult
    public func publish(_ message: RelayMessage, _ delivery: RelayDelivery, completion: @escaping (Error?) -> Void) -> Int {
        lastTicket += 1
        guard wantsConnection, delivery == .acknowledged || status == .online else {
            completion(TransportError.notConnected)
            return lastTicket
        }
        if delivery == .once {
            send(MQTTRequest.publish(message, .once, id: 0))
            completion(nil)
        } else {
            let id = freshID()
            outgoing.append(Outgoing(ticket: lastTicket, message: message, completion: completion, id: id))
            if status == .online { send(MQTTRequest.publish(message, .acknowledged, id: id)) }
        }
        return lastTicket
    }

    public func cancel(_ ticket: Int) {
        guard let i = outgoing.firstIndex(where: { $0.ticket == ticket }) else { return }
        outgoing.remove(at: i).completion(TransportError.notConnected)
    }
}
