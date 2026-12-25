import CoasterKit
import XCTest
@testable import CoasterRemote

final class LogDownloadTests: XCTestCase {
    private func answer(from asked: UInt32, first: UInt32, next: UInt32) -> [[Data]] {
        let from = asked < first || asked > next ? first : asked
        let all = (from..<next).map { NumberedLogEntry(number: $0, entry: LogEntry(t: 1_798_000_000 + $0, liftMs: 1000, flags: 0)).encoded() }
            + [NumberedLogEntry.endMark(next: next).encoded()]
        return stride(from: 0, to: all.count, by: RelayLog.maxEntries).map { Array(all[$0..<min($0 + RelayLog.maxEntries, all.count)]) }
    }

    private func numbers(_ d: inout LogDownload, _ messages: [[Data]], held: Int) -> [UInt32] {
        messages.flatMap { $0 }.flatMap { d.take($0, held: held) }.map { $0.number(at: 0, UInt32.self) }
    }

    func testWholeAnswers() {
        var d = LogDownload()
        XCTAssertEqual(numbers(&d, answer(from: 0, first: 0, next: 5), held: 5), [], "nobody asked")
        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, answer(from: 0, first: 0, next: 40), held: 40), Array(0...40))
        XCTAssertEqual(numbers(&d, answer(from: 0, first: 0, next: 40), held: 40), [], "a second answer to the same question")
        d.ask(from: 39)
        XCTAssertEqual(numbers(&d, answer(from: 39, first: 0, next: 40), held: 40), [39, 40])
        d.ask(from: 40)
        XCTAssertEqual(numbers(&d, answer(from: 40, first: 0, next: 40), held: 40), [40], "nothing new")
        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, answer(from: 0, first: 0, next: 0), held: 0), [0], "an empty log")
        d.ask(from: 90)
        XCTAssertEqual(numbers(&d, answer(from: 90, first: 0, next: 3), held: 3), [0, 1, 2, 3], "a log started afresh: the session finds out by the number")
        d.ask(from: 10)
        XCTAssertEqual(numbers(&d, answer(from: 10, first: 44, next: 300), held: 256), Array(44...300), "the beginning is overwritten")
    }

    func testLostPieces() {
        let all = answer(from: 0, first: 0, next: 60)
        var d = LogDownload()
        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, Array(all.dropFirst()), held: 60), [], "the first one is lost")
        XCTAssertEqual(numbers(&d, all, held: 60), Array(0...60), "the next answer is whole")

        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, [all[0], all[2], all[3]], held: 60), Array(0..<16), "one in the middle is lost")
        d.ask(from: 16)
        XCTAssertEqual(numbers(&d, answer(from: 16, first: 0, next: 60), held: 60), Array(16...60))

        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, Array(all.dropLast()), held: 60), Array(0..<48), "the end is lost")

        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, [all[3]], held: 60), [], "only the end arrives")
        d.ask(from: 59)
        XCTAssertEqual(numbers(&d, [[NumberedLogEntry.endMark(next: 60).encoded()]], held: 60), [], "an end mark alone does not make up for the sip before it")
    }

    func testAskingAgainMeanwhile() {
        let all = answer(from: 0, first: 0, next: 60)
        var d = LogDownload()
        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, [all[0], all[1]], held: 60), Array(0..<32))
        d.ask(from: 32)
        XCTAssertEqual(numbers(&d, [all[2], all[3]], held: 60), Array(32...60), "the first answer goes on")
        XCTAssertEqual(numbers(&d, answer(from: 32, first: 0, next: 60), held: 60), [], "and the second one is not needed any more")

        let long = answer(from: 0, first: 44, next: 300)
        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, Array(long[..<9]), held: 256), [])
        d.ask(from: 0)
        XCTAssertEqual(numbers(&d, Array(long[9...]), held: 256), Array(44...300))
    }

    func testRandomLosses() {
        var rng = SplitMix64(seed: 9)
        for _ in 0..<500 {
            let next = UInt32.random(in: 0...700, using: &rng), first = next > 256 ? next - 256 : 0
            var need = UInt32.random(in: 0...next, using: &rng), got: [UInt32] = [], d = LogDownload(), rounds = 0
            let start = max(need, first), loss = Double.random(in: 0...0.15, using: &rng)
            while got.last != next, rounds < 100_000 {
                rounds += 1
                d.ask(from: need)
                let arrives = answer(from: need, first: first, next: next).filter { _ in Double.random(in: 0..<1, using: &rng) >= loss }
                got += numbers(&d, arrives, held: Int(next - first))
                need = got.last.map { min($0 + 1, next) } ?? need
            }
            XCTAssertEqual(got, Array(start...next))
        }
    }
}
