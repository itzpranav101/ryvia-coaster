import CoasterKit
import Foundation
import Network
@testable import CoasterRemote

@MainActor
final class TinyBroker {
    @MainActor private final class Client {
        let connection: NWConnection
        var framer = MQTTFramer()
        var name = ""
        var filters: [String] = []
        var isSignedIn = false
        var lastID: UInt16 = 0
        var unacknowledged: Set<UInt16> = []
        init(_ c: NWConnection) { connection = c }
    }

    struct Arrival: Equatable { var topic: String, payload: Data, qos: UInt8, retained: Bool }

    let user: String, password: String
    private(set) var port: UInt16 = 0
    private(set) var retained: [String: Data] = [:]
    private var clients: [Client] = []
    private var listener: NWListener?

    private(set) var signIns: [String] = []
    private(set) var refusals = 0
    private(set) var arrivals: [Arrival] = []
    private(set) var pings = 0
    private(set) var goodbyes = 0
    private(set) var subscriptions: [[String]] = []
    private(set) var problems: [String] = []
    var signedIn: Int { clients.filter(\.isSignedIn).count }
    var unacknowledged: Int { clients.map(\.unacknowledged.count).reduce(0, +) }

    var pieces: (() -> Int)?
    var swallowsPublishes = false
    var isMute = false
    var refusedFilters: Set<String> = []
    var refusalCode: UInt8?

    init(user: String = "", password: String = "") { self.user = user; self.password = password }

    var address: RelayAddress { RelayAddress(host: "127.0.0.1", port: port, user: user, password: password) }

    func start() async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let l = try NWListener(using: parameters)
        listener = l
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            nonisolated(unsafe) var isOpen = true
            l.stateUpdateHandler = { state in
                guard isOpen else { return }
                switch state {
                case .ready: isOpen = false; done.resume()
                case .failed(let error), .waiting(let error): isOpen = false; done.resume(throwing: error)
                default: break
                }
            }
            l.start(queue: .main)
        }
        port = l.port?.rawValue ?? 0
    }

    func stop() {
        listener?.cancel()
        listener = nil
        dropAll()
    }

    func dropAll() {
        let all = clients
        clients = []
        all.forEach { $0.connection.forceCancel() }
    }

    private func accept(_ connection: NWConnection) {
        let client = Client(connection)
        clients.append(client)
        connection.start(queue: .main)
        receive(client)
    }

    private func drop(_ client: Client) {
        clients.removeAll { $0 === client }
        client.connection.cancel()
    }

    private func receive(_ client: Client) {
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak client] data, _, isOver, error in
            MainActor.assumeIsolated {
                guard let self, let client, self.clients.contains(where: { $0 === client }) else { return }
                client.framer.append(data ?? Data())
                do { while let frame = try client.framer.next() { try self.handle(frame, client) } }
                catch { self.problems.append("\(error)"); return self.drop(client) }
                if isOver || error != nil { self.drop(client) } else { self.receive(client) }
            }
        }
    }

    private func say(_ frame: MQTTFrame, to client: Client) {
        guard !isMute else { return }
        var bytes = frame.encoded()
        if let pieces {
            while !bytes.isEmpty {
                let part = Data(bytes.prefix(max(1, pieces())))
                bytes = Data(bytes.dropFirst(part.count))
                client.connection.send(content: part, completion: .contentProcessed { _ in })
            }
        } else { client.connection.send(content: bytes, completion: .contentProcessed { _ in }) }
    }

    private func handle(_ frame: MQTTFrame, _ client: Client) throws {
        var r = MQTTReader(frame.body)
        guard client.isSignedIn || frame.kind == .connect else { throw MQTTError.malformed("not signed in") }
        switch frame.kind {
        case .connect:
            guard try r.text() == "MQTT", try r.byte() == 4 else { throw MQTTError.malformed("protocol") }
            let flags = try r.byte()
            _ = try r.short()
            client.name = try r.text()
            guard flags & 1 == 0, flags & 2 != 0, (1...23).contains(client.name.count) else { throw MQTTError.malformed("connect flags") }
            let user = flags & 0x80 != 0 ? try r.text() : ""
            let password = flags & 0x40 != 0 ? try r.text() : ""
            guard r.isAtEnd else { throw MQTTError.malformed("connect") }
            let code = refusalCode ?? (user == self.user && password == self.password ? 0 : 4)
            say(MQTTFrame(kind: .connack, body: Data([0, code])), to: client)
            guard code == 0 else {
                refusals += 1
                let c = client.connection
                clients.removeAll { $0 === client }
                return c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
            }
            for other in clients where other !== client && other.name == client.name { drop(other) }
            client.isSignedIn = true
            signIns.append(client.name)
        case .subscribe:
            guard frame.flags == 2 else { throw MQTTError.malformed("subscribe flags") }
            let id = try r.short()
            var new: [String] = [], codes = Data()
            while !r.isAtEnd {
                let filter = try r.text(), qos = try r.byte()
                guard qos <= 1 else { throw MQTTError.malformed("qos") }
                if refusedFilters.contains(filter) { codes.append(0x80); continue }
                codes.append(qos)
                new.append(filter)
            }
            guard !codes.isEmpty else { throw MQTTError.malformed("empty subscribe") }
            subscriptions.append(new)
            client.filters += new.filter { !client.filters.contains($0) }
            say(MQTTFrame(kind: .suback, body: Data([UInt8(id >> 8), UInt8(id & 255)]) + codes), to: client)
            for filter in new {
                for (topic, payload) in retained.sorted(by: { $0.key < $1.key }) where MemoryRelay.matches(filter, topic) {
                    pass(topic, payload, retained: true, to: client)
                }
            }
        case .unsubscribe:
            let id = try r.short()
            while !r.isAtEnd { let f = try r.text(); client.filters.removeAll { $0 == f } }
            say(MQTTFrame(kind: .unsuback, body: Data([UInt8(id >> 8), UInt8(id & 255)])), to: client)
        case .publish:
            let qos = frame.flags >> 1 & 3, isRetained = frame.flags & 1 != 0
            guard qos <= 1 else { throw MQTTError.malformed("qos") }
            let topic = try r.text(), id = qos > 0 ? try r.short() : 0
            guard qos == 0 || id != 0, !topic.contains("+"), !topic.contains("#") else { throw MQTTError.malformed("publish") }
            let payload = r.remainder()
            guard !swallowsPublishes else { return }
            arrivals.append(Arrival(topic: topic, payload: payload, qos: qos, retained: isRetained))
            if qos == 1 { say(MQTTFrame(kind: .puback, body: Data([UInt8(id >> 8), UInt8(id & 255)])), to: client) }
            publish(topic, payload, retained: isRetained)
        case .puback:
            guard client.unacknowledged.remove(try r.short()) != nil else { throw MQTTError.malformed("puback for nothing") }
        case .pingreq:
            pings += 1
            say(MQTTFrame(kind: .pingresp), to: client)
        case .disconnect:
            goodbyes += 1
            drop(client)
        default: throw MQTTError.malformed("unexpected \(frame.kind)")
        }
    }

    func publish(_ topic: String, _ payload: Data, retained isRetained: Bool = false) {
        if isRetained { retained[topic] = payload.isEmpty ? nil : payload }
        for c in clients where c.isSignedIn && c.filters.contains(where: { MemoryRelay.matches($0, topic) }) { pass(topic, payload, retained: false, to: c) }
    }

    private func pass(_ topic: String, _ payload: Data, retained: Bool, to client: Client) {
        client.lastID = client.lastID == .max ? 1 : client.lastID + 1
        client.unacknowledged.insert(client.lastID)
        say(MQTTRequest.publish(RelayMessage(topic: topic, payload: payload, retained: retained), .acknowledged, id: client.lastID), to: client)
    }

    func forgetProblems() { problems = [] }

    func sendRaw(_ bytes: Data) { for c in clients { c.connection.send(content: bytes, completion: .contentProcessed { _ in }) } }
}
