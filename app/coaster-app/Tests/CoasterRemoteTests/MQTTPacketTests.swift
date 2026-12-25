import CoasterKit
import XCTest
@testable import CoasterRemote

final class MQTTPacketTests: XCTestCase {

    func testConnectBytes() {
        let bytes = MQTTRequest.connect(client: "ck1", user: "me", password: "pw", keepAlive: 60).encoded()
        XCTAssertEqual(bytes.hex, "10" + "17" + "00044d515454" + "04" + "c2" + "003c" + "0003636b31" + "00026d65" + "00027077")
        let open = MQTTRequest.connect(client: "ck1", user: "", password: "", keepAlive: 60).encoded()
        XCTAssertEqual(open.hex, "10" + "0f" + "00044d515454" + "04" + "02" + "003c" + "0003636b31")
    }

    func testPublishSubscribeAndSmallPackets() {
        let m = RelayMessage(topic: "a/b", payload: Data([1, 2]), retained: true)
        XCTAssertEqual(MQTTRequest.publish(m, .acknowledged, id: 0x1234).encoded().hex, "3309" + "0003612f62" + "1234" + "0102")
        XCTAssertEqual(MQTTRequest.publish(RelayMessage(topic: "a/b", payload: Data()), .once, id: 0).encoded().hex, "3005" + "0003612f62")
        XCTAssertEqual(MQTTRequest.subscribe(["a", "b/+"], id: 7).encoded().hex, "820c" + "0007" + "00016101" + "0003622f2b01")
        XCTAssertEqual(MQTTRequest.unsubscribe(["a"], id: 8).encoded().hex, "a205" + "0008" + "000161")
        XCTAssertEqual(MQTTRequest.puback(id: 0x0102).encoded().hex, "40020102")
        XCTAssertEqual(MQTTRequest.ping.encoded().hex, "c000")
        XCTAssertEqual(MQTTRequest.disconnect.encoded().hex, "e000")
    }

    func testRemainingLength() throws {
        for (length, header) in [(0, "00"), (127, "7f"), (128, "8001"), (16_383, "ff7f"), (16_384, "808001"), (2_097_151, "ffff7f"), (2_097_152, "80808001")] {
            let body = Data(repeating: 9, count: length)
            let bytes = MQTTFrame(kind: .publish, body: body).encoded()
            XCTAssertEqual(Data(bytes.dropFirst().prefix(header.count / 2)).hex, header, "\(length)")
            var framer = MQTTFramer(longest: 3_000_000)
            framer.append(bytes)
            XCTAssertEqual(try framer.next()?.body.count, length)
            XCTAssertNil(try framer.next())
        }
    }

    func testAnswers() throws {
        func parse(_ hex: String) throws -> MQTTAnswer? {
            var framer = MQTTFramer()
            framer.append(Data(hex: hex))
            return try framer.next().map(MQTTAnswer.init)
        }
        XCTAssertEqual(try parse("20020005"), .connack(code: 5))
        XCTAssertEqual(try parse("9004000a0180"), .suback(id: 10, codes: [1, 0x80]))
        XCTAssertEqual(try parse("40020102"), .puback(id: 0x0102))
        XCTAssertEqual(try parse("d000"), .pingresp)
        XCTAssertEqual(try parse("3307000161000542ff"), .publish(topic: "a", payload: Data([0x42, 0xFF]), delivery: .acknowledged, retained: true, id: 5))
        XCTAssertEqual(try parse("300400016199"), .publish(topic: "a", payload: Data([0x99]), delivery: .once, retained: false, id: 0))
    }

    func testNonsenseIsRefusedNotTrusted() {
        for bad in ["20ffffffff01", "0000", "f000",
                    "200100", "400101",
                    "30030005aa",
                    "3405000161" + "0001",
                    "3205000161" + "0000",
                    "3003" + "0001ff"] {
            var framer = MQTTFramer()
            framer.append(Data(hex: bad))
            XCTAssertThrowsError(try framer.next().map(MQTTAnswer.init), bad)
        }
    }

    func testFragmentedAndGluedReads() throws {
        var rng = SplitMix64(seed: 20_261_224)
        for round in 0..<300 {
            var frames: [MQTTFrame] = [], stream = Data()
            for _ in 0..<Int.random(in: 1...12, using: &rng) {
                let frame: MQTTFrame
                switch Int.random(in: 0..<5, using: &rng) {
                case 0: frame = MQTTFrame(kind: .pingresp)
                case 1: frame = MQTTFrame(kind: .puback, body: Data([UInt8.random(in: 0...255, using: &rng), 1]))
                case 2: frame = MQTTFrame(kind: .suback, body: Data([0, 1, 1]))
                default:
                    let size = [0, 1, 100, 118, 119, 120, 121, 122, 123, 124, 125, 600, 16_370].randomElement(using: &rng)!
                    let payload = Data((0..<size).map { _ in UInt8.random(in: 0...255, using: &rng) })
                    frame = MQTTRequest.publish(RelayMessage(topic: "ck/t/s", payload: payload, retained: Bool.random(using: &rng)), .once, id: 0)
                }
                frames.append(frame)
                stream += frame.encoded()
            }
            var framer = MQTTFramer(), got: [MQTTFrame] = []
            let most = [1, 2, 3, 7, 200, 50_000].randomElement(using: &rng)!
            while !stream.isEmpty {
                let n = min(stream.count, Int.random(in: 1...most, using: &rng))
                framer.append(Data(stream.prefix(n)))
                stream = Data(stream.dropFirst(n))
                if Bool.random(using: &rng) || stream.isEmpty { while let f = try framer.next() { got.append(f) } }
            }
            XCTAssertEqual(got, frames, "round \(round)")
        }
    }

    func testRandomBytesNeverCrash() {
        var rng = SplitMix64(seed: 7)
        for _ in 0..<2000 {
            var framer = MQTTFramer()
            framer.append(Data((0..<Int.random(in: 0...80, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }))
            while let frame = try? framer.next() { _ = try? MQTTAnswer(frame) }
        }
    }

    func testAnOverlongPacketIsPassedOver() throws {
        var framer = MQTTFramer(longest: 1000)
        let big = MQTTFrame(kind: .publish, body: Data(count: 5000)).encoded(), small = MQTTFrame(kind: .pingresp)
        let stream = big + small.encoded() + big + small.encoded()
        var got: [MQTTFrame] = []
        for start in stride(from: 0, to: stream.count, by: 700) {
            framer.append(Data(stream[start..<min(start + 700, stream.count)]))
            while let f = try framer.next() { got.append(f) }
        }
        XCTAssertEqual(got, [small, small])
    }
}
