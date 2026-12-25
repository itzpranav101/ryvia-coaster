import CoasterKit
import XCTest
@testable import CoasterRemote

final class MQTTClientTests: RelayTestCase {
    private var broker: TinyBroker!
    private var clients: [MQTTClient] = []

    override func tearDown() async throws {
        await MainActor.run {
            clients.forEach { $0.onStatus = nil; $0.stop() }
            clients = []
            broker?.stop()
            if let broker { XCTAssertEqual(broker.problems, [], "the client broke the protocol") }
            broker = nil
        }
    }

    private var quick: MQTTClient.Timing {
        var t = MQTTClient.Timing()
        t.firstRetry = 0.05; t.lastRetry = 0.2; t.refusedRetry = 0.3; t.answer = 0.2; t.quickAnswer = 0.1; t.connect = 1
        return t
    }

    private func broker(user: String = "", password: String = "") async throws -> TinyBroker {
        broker = TinyBroker(user: user, password: password)
        try await broker.start()
        return broker
    }

    private func client(_ address: RelayAddress, _ timing: MQTTClient.Timing? = nil) throws -> (MQTTClient, Record) {
        let c = try XCTUnwrap(MQTTClient(plainLocalhost: address, timing: timing ?? quick)), record = Record()
        c.onStatus = { record.statuses.append($0) }
        c.onMessage = { record.messages.append($0) }
        clients.append(c)
        return (c, record)
    }

    @MainActor final class Record { var statuses: [RelayStatus] = [], messages: [RelayMessage] = [], answers: [Error?] = [] }

    func testPlainConnectionsOnlyToThisMachine() {
        for host in ["relay.example.org", "192.168.1.2", "localhost.example.org", "127.0.0.1.example.org", ""] {
            XCTAssertNil(MQTTClient(plainLocalhost: RelayAddress(host: host, port: 1883)), host)
        }
        XCTAssertNotNil(MQTTClient(plainLocalhost: RelayAddress(host: "localhost", port: 1883)))
    }

    func testMessagesBothWaysInOrder() async throws {
        let broker = try await broker(user: "u", password: "p")
        broker.publish("t/kept", Data([7]), retained: true)
        let (a, aRecord) = try client(broker.address), (b, bRecord) = try client(broker.address)
        a.subscribe(["t/+"])
        a.start(); b.start()
        await until("both online") { a.status == .online && b.status == .online && aRecord.messages.count == 1 }
        XCTAssertEqual(aRecord.messages, [RelayMessage(topic: "t/kept", payload: Data([7]), retained: true)])
        for i in 0..<50 { b.publish(RelayMessage(topic: "t/x", payload: Data([UInt8(i)])), i % 2 == 0 ? .once : .acknowledged) { bRecord.answers.append($0) } }
        await until("all there") { aRecord.messages.count == 51 && bRecord.answers.count == 50 }
        XCTAssertEqual(aRecord.messages.dropFirst().map { $0.payload[0] }, (0..<50).map(UInt8.init))
        XCTAssertFalse(aRecord.messages.dropFirst().contains { $0.retained })
        XCTAssertTrue(bRecord.answers.allSatisfy { $0 == nil })
        await until("acknowledged") { broker.unacknowledged == 0 }
        a.stop()
        await until("said goodbye") { broker.goodbyes == 1 && broker.signedIn == 1 }
        XCTAssertEqual(a.status, .off)
    }

    func testBytesInPieces() async throws {
        let broker = try await broker()
        nonisolated(unsafe) var rng = SplitMix64(seed: 3)
        broker.pieces = { Int.random(in: 1...9, using: &rng) }
        let (a, record) = try client(broker.address)
        a.subscribe(["t"])
        a.start()
        await until("online") { a.status == .online && broker.subscriptions.count == 1 }
        let payloads = (0..<30).map { Data(repeating: UInt8($0), count: $0 * 20) }
        payloads.forEach { broker.publish("t", $0) }
        await until("all there") { record.messages.count == 30 }
        XCTAssertEqual(record.messages.map(\.payload), payloads)
    }

    func testWrongPasswordIsSaidClearlyAndNotRetriedInAHurry() async throws {
        let broker = try await broker(user: "u", password: "right")
        var address = broker.address
        address.password = "wrong"
        var timing = quick
        timing.refusedRetry = 60
        let (a, record) = try client(address, timing)
        a.start()
        await until("refused") { a.status == .wrongPassword }
        XCTAssertEqual(record.statuses, [.connecting, .wrongPassword])
        XCTAssertEqual(a.status.problem, "The relay doesn't accept this user name or password.")
        await pause(0.4)
        XCTAssertEqual(broker.refusals, 1, "hammering a relay that said no")
        a.check()
        await until("asked again") { broker.refusals == 2 }
        XCTAssertFalse(record.statuses.contains(.online))
    }

    func testOtherRefusalsAreRetried() async throws {
        let broker = try await broker()
        broker.refusalCode = 3
        let (a, _) = try client(broker.address)
        a.start()
        await until("not available") { a.status == .unreachable("The relay is not available right now.") }
        broker.refusalCode = nil
        await until("in after all") { a.status == .online }
    }

    func testDropsAreRepaired() async throws {
        let broker = try await broker()
        broker.publish("t/kept", Data([1]), retained: true)
        let (a, record) = try client(broker.address)
        a.subscribe(["t/+"])
        a.subscribe(["u"])
        a.start()
        await until("online") { a.status == .online && record.messages.count == 1 }

        broker.swallowsPublishes = true
        a.publish(RelayMessage(topic: "t/a", payload: Data([2])), .acknowledged) { record.answers.append($0) }
        await pause(0.1)
        XCTAssertTrue(record.answers.isEmpty)
        broker.swallowsPublishes = false
        broker.dropAll()
        await until("back") { broker.signIns.count == 2 && a.status == .online }
        await until("sent again") { record.answers.count == 1 && record.messages.count == 3 }
        XCTAssertNil(record.answers[0])
        XCTAssertEqual(broker.signIns[0], broker.signIns[1], "the same name, so a half-dead old connection is replaced")
        XCTAssertEqual(broker.subscriptions, [["t/+", "u"], ["t/+", "u"]])
        XCTAssertTrue(record.messages.contains(RelayMessage(topic: "t/a", payload: Data([2]))))
        XCTAssertEqual(broker.arrivals.count, 1)
        XCTAssertEqual(record.statuses, [.connecting, .online, .connecting, .online])
    }

    func testRelayGoneForAWhile() async throws {
        let broker = try await broker()
        let (a, record) = try client(broker.address)
        a.start()
        await until("online") { a.status == .online }
        broker.stop()
        await until("noticed") { a.status.problem != nil }
        XCTAssertEqual(a.status, .unreachable("The relay refuses the connection. Check the host name and port."))
        a.publish(RelayMessage(topic: "t", payload: Data([1])), .once) { record.answers.append($0) }
        XCTAssertEqual(record.answers.first??.localizedDescription, "The coaster isn't connected.", "QoS 0 is now or never")
        a.publish(RelayMessage(topic: "t", payload: Data([2])), .acknowledged) { record.answers.append($0) }
        let dropped = a.publish(RelayMessage(topic: "t", payload: Data([3])), .acknowledged) { record.answers.append($0) }
        a.cancel(dropped)
        XCTAssertEqual(record.answers.count, 2)
        XCTAssertNotNil(record.answers[1])
        try await broker.start()
        await until("back") { a.status == .online && record.answers.count == 3 }
        XCTAssertEqual(broker.arrivals.map { $0.payload[0] }, [2], "what was taken back is not sent")
    }

    func testRetriesSpreadOut() async throws {
        var timing = quick
        timing.firstRetry = 0.05; timing.lastRetry = 0.4
        broker = TinyBroker()
        try await broker.start()
        broker.refusalCode = 3
        let (a, _) = try client(broker.address, timing)
        a.start()
        await pause(1.5)
        XCTAssertGreaterThanOrEqual(broker.refusals, 4)
        XCTAssertLessThanOrEqual(broker.refusals, 10)
    }

    func testASilentRelayIsNoticed() async throws {
        let broker = try await broker()
        var timing = quick
        timing.keepAlive = 0.2
        let (a, _) = try client(broker.address, timing)
        a.start()
        await until("pings are answered") { broker.pings >= 3 }
        XCTAssertEqual(a.status, .online)
        XCTAssertEqual(broker.signIns.count, 1)
        broker.isMute = true
        await until("noticed") { a.status != .online }
        broker.isMute = false
        await until("back") { a.status == .online }
    }

    func testCheckFindsADeadConnectionQuickly() async throws {
        let broker = try await broker()
        let (a, _) = try client(broker.address)
        a.start()
        await until("online") { a.status == .online }
        a.check()
        await pause(0.3)
        XCTAssertEqual(broker.signIns.count, 1, "a live one is left alone")
        broker.isMute = true
        a.check()
        await until("noticed", limit: 1) { a.status != .online }
    }

    func testNonsenseFromTheRelay() async throws {
        let broker = try await broker()
        let (a, _) = try client(broker.address)
        a.start()
        await until("online") { a.status == .online }
        broker.sendRaw(Data([0x30, 0xFF, 0xFF, 0xFF, 0xFF, 0x01]))
        await until("hung up and came back") { broker.signIns.count == 2 && a.status == .online }
    }

    func testARefusedSubscriptionIsReported() async throws {
        let broker = try await broker()
        broker.refusedFilters = ["no"]
        let (a, record) = try client(broker.address)
        var refused: [String] = []
        a.onSubscriptionRefused = { refused.append($0) }
        a.subscribe(["yes", "no"])
        a.start()
        await until("told") { refused == ["no"] }
        broker.publish("yes", Data([1]))
        await until("the other works") { record.messages.count == 1 }
        XCTAssertEqual(a.status, .online)
    }

    func testUnsubscribeAndStop() async throws {
        let broker = try await broker()
        let (a, record) = try client(broker.address)
        a.subscribe(["a", "b"])
        a.start()
        await until("online") { a.status == .online && broker.subscriptions.count == 1 }
        a.unsubscribe(["a"])
        a.publish(RelayMessage(topic: "sync", payload: Data()), .acknowledged) { record.answers.append($0) }
        await until("processed") { record.answers.count == 1 }
        broker.publish("a", Data([1]))
        broker.publish("b", Data([2]))
        await until("only b") { !record.messages.isEmpty }
        XCTAssertEqual(record.messages.map(\.topic), ["b"])
        broker.swallowsPublishes = true
        a.publish(RelayMessage(topic: "t", payload: Data([1])), .acknowledged) { record.answers.append($0) }
        a.stop()
        XCTAssertEqual(record.answers.count, 2, "nobody is left waiting")
        XCTAssertNotNil(record.answers[1])
        await pause(0.3)
        XCTAssertEqual(broker.signIns.count, 1, "stopped means stopped")
    }

    func testTheRealClientInsistsOnTLS() async throws {
        let broker = try await broker(user: "u", password: "p")
        let a = MQTTClient(address: broker.address)
        clients.append(a)
        var statuses: [RelayStatus] = []
        a.onStatus = { statuses.append($0) }
        a.start()
        await until("refused to talk", limit: 20) { a.status.problem != nil || !broker.problems.isEmpty }
        XCTAssertTrue(broker.signIns.isEmpty)
        XCTAssertFalse(statuses.contains(.online))
        a.stop()
        broker.forgetProblems()
    }
}
