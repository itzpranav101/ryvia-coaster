import CoasterKit
import CoasterSmart
import Foundation
import Testing
@testable import Coaster

private func at(_ h: Int, _ m: Int = 0, _ s: Int = 0, day d: Int = 24) -> Date { Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m, second: s))! }
private func lift(_ d: Date, _ ms: UInt16 = 3000) -> SipRecord { SipRecord(t: UInt32(d.timeIntervalSince1970), liftMs: ms) }
private func byHand(_ l: HandLog) -> DayMerge.Source { .init(coaster: HandLog.source, sips: l.records) }

@Suite struct AddingByHand {
    private let office = UUID(), home = UUID(), noon = at(12)

    @Test func theyCountTowardsTheDay() {
        let l = HandLog(file: nil); l.add(.coffee, sips: 5, at: noon); l.add(.bottle, sips: 15, at: at(13)); l.add(.sip, sips: 1, at: at(9))
        let d = DayMerge([.init(coaster: office, sips: [lift(at(9)), lift(at(10))]), byHand(l)], on: noon, calendar: .current)
        #expect(d.total == 23); #expect(d.byHand == 21)
    }
    @Test func everyCoasterHearsWhatWasDrunkWithoutIt() {
        let l = HandLog(file: nil); l.add(.tea, sips: 5, at: noon)
        let d = DayMerge([.init(coaster: office, sips: [lift(at(9))]), .init(coaster: home, sips: [lift(at(20)), lift(at(21))]), byHand(l)], on: noon, calendar: .current)
        #expect(d.sipsElsewhere(than: office) == 7); #expect(d.sipsElsewhere(than: home) == 6)
        let e = l.entries[0].id; l.remove(e)
        #expect(DayMerge([.init(coaster: office, sips: [lift(at(9))]), byHand(l)], on: noon, calendar: .current).sipsElsewhere(than: office) == 0)
    }
    @Test func twoCoffeesInOneSecondAreTwo() {
        let l = HandLog(file: nil); l.add(.coffee, sips: 5, at: noon); l.add(.coffee, sips: 5, at: noon)
        #expect(l.entries.count == 2); #expect(l.records.count == 10); #expect(Set(l.records.map(\.id)).count == 10)
    }
    @Test func theLargestDrinkIsWhole() {
        let l = HandLog(file: nil); l.add(.bottle, sips: 500, at: noon)
        #expect(l.records.count == HandLog.most)
        #expect(DayMerge([byHand(l)], on: noon, calendar: .current).total == HandLog.most)
    }
    @Test func theyCanNotBeTakenForALift() {
        let l = HandLog(file: nil); l.add(.glass, sips: 4, at: noon)
        #expect(l.records.allSatisfy { $0.isByHand && $0.liftMs < 200 }); #expect(!lift(noon).isByHand)
    }
    @Test func extraSipsInARowAreOneLine() {
        let l = HandLog(file: nil); l.add(.sip, sips: 1, at: noon); l.add(.sip, sips: 1, at: noon.addingTimeInterval(5))
        #expect(l.entries.count == 1); #expect(l.entries[0].sips == 2)
        l.add(.sip, sips: 1, at: noon.addingTimeInterval(120)); #expect(l.entries.count == 2)
    }
    @Test func oneThatStandsInHealthIsLeftAlone() {
        let l = HandLog(file: nil), e = l.add(.sip, sips: 1, at: noon); l.change(e.id) { $0.inHealth = 50 }
        l.add(.sip, sips: 1, at: noon); #expect(l.entries.map(\.sips) == [1, 1])
    }
    @Test func midnightDividesThem() {
        let l = HandLog(file: nil); l.add(.milk, sips: 4, at: at(23, 59, 59)); l.add(.milk, sips: 4, at: at(0, 0, 0, day: 25))
        #expect(l.on(noon).count == 1); #expect(l.on(at(8, day: 25)).count == 1)
        #expect(DayMerge([byHand(l)], on: noon, calendar: .current).total == 4)
    }
    @Test func anExtraSipAfterMidnightIsOfTheNewDay() {
        let l = HandLog(file: nil); l.add(.sip, sips: 1, at: at(23, 59, 50)); l.add(.sip, sips: 1, at: at(0, 0, 20, day: 25))
        #expect(l.entries.count == 2)
    }
    @Test func aWholeDrinkHasTheSameLimitEverywhere() {
        #expect(HandLog.sips(in: 200, each: 50) == 4); #expect(HandLog.sips(in: 750, each: 50) == 15); #expect(HandLog.sips(in: 2000, each: 25) == HandLog.most); #expect(HandLog.sips(in: 10, each: 50) == 1)
    }
    @Test func aSipThatHasToGoToHealthAgainStillTakesMore() {
        let l = HandLog(file: nil), e = l.add(.sip, sips: 1, at: noon); l.change(e.id) { $0.inHealth = 0 }
        l.add(.sip, sips: 1, at: noon); #expect(l.entries.map(\.sips) == [2])
    }
    @Test func anExtraSipStandsWithItsLift() {
        let l = HandLog(file: nil); l.add(.sip, sips: 2, at: at(9)); l.add(.coffee, sips: 5, at: at(11))
        let m = DayMerge([.init(coaster: office, sips: [lift(at(9)), lift(at(10))]), byHand(l)], on: noon, calendar: .current).marks(l.entries)
        #expect(m.map(\.sips) == [3, 1, 5]); #expect(m.map(\.coaster) == [office, office, nil]); #expect(m.map(\.added) == [nil, nil, "Coffee"]); #expect(m.map(\.ml) == [0, 0, 250])
        #expect(Set(m.map(\.id)).count == 3)
    }
    @Test func aCoffeeInTheSecondOfALiftHasItsOwnLine() {
        let l = HandLog(file: nil); l.add(.sip, sips: 1, at: at(9)); l.add(.coffee, sips: 5, at: at(9))
        let m = DayMerge([.init(coaster: office, sips: [lift(at(9))]), byHand(l)], on: noon, calendar: .current).marks(l.entries)
        #expect(m.map(\.sips) == [2, 5]); #expect(m.map(\.coaster) == [office, nil]); #expect(m.last?.added == "Coffee"); #expect(Set(m.map(\.id)).count == 2)
    }
    @Test func theLinesAddUpToTheDay() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<60 {
            let l = HandLog(file: nil)
            for _ in 0..<Int.random(in: 0...12, using: &rng) { l.add(HandDrink.allCases.randomElement(using: &rng)!, sips: .random(in: 1...20, using: &rng), at: at(.random(in: 8...11, using: &rng), .random(in: 0...3, using: &rng))) }
            let lifts = (0..<10).map { _ in lift(at(.random(in: 8...11, using: &rng), .random(in: 0...3, using: &rng)), .random(in: 200...60_000, using: &rng)) }
            let d = DayMerge([.init(coaster: office, sips: lifts), byHand(l)], on: noon, calendar: .current)
            #expect(d.marks(l.entries).reduce(0) { $0 + $1.sips } == d.total)
        }
    }
    @Test func theyAreKept() throws {
        let f = URL.temporaryDirectory.appending(path: "hand-\(UUID()).json"); defer { try? FileManager.default.removeItem(at: f) }
        let l = HandLog(file: f); l.add(.other, sips: 3, at: noon); l.change(l.entries[0].id) { $0.word = "Soup"; $0.sips = 6 }
        let again = HandLog(file: f); #expect(again.entries == l.entries); #expect(again.entries[0].name == "Soup")
        again.remove(again.entries[0].id); #expect(HandLog(file: f).entries.isEmpty)
    }
    @Test func aDrinkFromANewerVersionStays() throws {
        let f = URL.temporaryDirectory.appending(path: "hand-\(UUID()).json"); defer { try? FileManager.default.removeItem(at: f) }
        try Data(#"[{"id":"\#(UUID().uuidString)","at":820000000,"kind":"smoothie","sips":4}]"#.utf8).write(to: f)
        let l = HandLog(file: f); #expect(l.entries.map(\.kind) == [.other]); #expect(l.entries.map(\.sips) == [4])
    }
    @Test func aBrokenFileIsPutAside() throws {
        let d = URL.temporaryDirectory.appending(path: "hand-\(UUID())"), f = d.appending(path: "hand.json"); defer { try? FileManager.default.removeItem(at: d) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); try Data("nonsense".utf8).write(to: f)
        let l = HandLog(file: f); #expect(l.entries.isEmpty); l.add(.tea, sips: 5, at: noon)
        #expect(HandLog(file: f).entries.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: d.path).contains { $0.contains("bad-") })
    }
    @Test func theyAreReadAloudInOneBreath() {
        func d(_ k: HandDrink, _ ml: Int) -> HandEntry { HandEntry(at: noon, kind: k, sips: 4, ml: ml) }
        #expect(HandDrink.together([d(.coffee, 250)]) == "coffee 250\u{00A0}ml"); #expect(HandDrink.together([d(.tea, 250), HandEntry(at: noon, kind: .sip, sips: 2), d(.coffee, 60), d(.tea, 300)]).hasPrefix("tea 550\u{00A0}ml")); #expect(HandDrink.together([HandEntry(at: noon, kind: .sip, sips: 2)]).isEmpty)
        let e = HandEntry(at: noon, kind: .other, sips: 4, word: "Red Bull "); #expect(e.name == "Red Bull"); #expect(e.inWords == "Red Bull")
        #expect(HandEntry(at: noon, kind: .other, sips: 4, word: "  ").name == "Other"); #expect(HandEntry(at: noon, kind: .soft, sips: 4).inWords == "soft drink")
    }


    @Test func aDrinkIsAsMuchAsWasSaid() {
        let l = HandLog(file: nil), e = l.add(.coffee, sips: 5, ml: 230, at: noon)
        #expect(e.ml == 230); #expect(e.amount == "230\u{00A0}ml"); l.change(e.id) { $0.ml = 180; $0.sips = 4 }; #expect(l.entries[0].ml == 180)
        l.change(e.id) { $0.ml = 99_999 }; #expect(l.entries[0].ml == HandLog.mostMl); l.change(e.id) { $0.ml = -5 }; #expect(l.entries[0].ml == HandLog.notch)
        l.change(e.id) { $0.ml = nil }; #expect(l.entries[0].ml != nil)
    }
    @Test func extraSipsAreCountedNotMeasured() {
        let l = HandLog(file: nil), e = l.add(.sip, sips: 1, ml: 300, at: noon); #expect(e.ml == nil); #expect(e.amount == "1 sip")
        l.change(e.id) { $0.sips = 2; $0.ml = 80 }; #expect(l.entries[0].ml == nil); #expect(l.entries[0].amount == "2 sips")
    }
    @Test func oldDrinksGetTheirMillilitres() throws {
        let f = URL.temporaryDirectory.appending(path: "hand-\(UUID()).json"); defer { try? FileManager.default.removeItem(at: f) }
        let was: [(String, Int)] = [("sip", 2), ("glass", 4), ("glass", 6), ("bottle", 15), ("coffee", 5), ("juice", 3), ("soft", 7), ("soft", 6), ("other", 60)]
        try Data(("[" + was.enumerated().map { #"{"id":"\#(UUID().uuidString)","at":\#(820_000_000 + $0.offset),"kind":"\#($0.element.0)","sips":\#($0.element.1)}"# }.joined(separator: ",") + "]").utf8).write(to: f)
        let l = HandLog(file: f); #expect(l.entries[4].amount == "5 sips"); l.settle(each: 50, bottle: 750)
        #expect(l.entries.map(\.ml) == [nil, 200, 300, 750, 250, 150, 330, 300, 2000]); #expect(l.entries.map(\.sips) == was.map(\.1), "an old day never changes")
        l.change(l.entries[4].id) { $0.ml = 260 }; #expect(HandLog(file: f).entries[4].ml == 260)
    }
    @Test func oldDrinksKnowTheSizeOfASip() throws {
        let f = URL.temporaryDirectory.appending(path: "hand-\(UUID()).json"); defer { try? FileManager.default.removeItem(at: f) }
        let was: [(String, Int)] = [("coffee", 8), ("bottle", 20), ("tea", 4)]
        try Data(("[" + was.enumerated().map { #"{"id":"\#(UUID().uuidString)","at":\#(820_000_000 + $0.offset),"kind":"\#($0.element.0)","sips":\#($0.element.1)}"# }.joined(separator: ",") + "]").utf8).write(to: f)
        let l = HandLog(file: f); l.settle(each: 30, bottle: 600); #expect(l.entries.map(\.ml) == [250, 600, 120]); #expect(l.entries.map(\.sips) == [8, 20, 4])
        l.settle(each: 90, bottle: 500); #expect(l.entries.map(\.ml) == [250, 600, 120], "said once"); #expect(HandLog(file: f).entries.map(\.ml) == [250, 600, 120])
    }
    @Test func theAmountsAreRemembered() throws {
        let p = try JSONDecoder().decode(Preferences.self, from: Data(#"{"drinkSips":{"coffee":3},"bottleMl":600}"#.utf8)); #expect(p.drinkMl.isEmpty); #expect(p.bottleMl == 600)
        var q = p; q.drinkMl = ["milk": 240]; let again = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(q)); #expect(again == q)
    }
    @Test func anAmountStandsAtANotch() { #expect(HandLog.fits(333) == 330); #expect(HandLog.fits(337) == 340); #expect(HandLog.fits(4) == 10) }
    @Test func theRulerReachesEveryUsualAmount() {
        for k in HandDrink.allCases { #expect(k.most % 100 == 0); #expect(k.most <= HandLog.mostMl); if let u = k.usual { #expect(u % HandLog.notch == 0); #expect(u <= k.most); #expect(HandLog.ml(from: HandLog.sips(in: u, each: 50), of: k) == u) } }
        #expect(HandLog.fits(0) == 10); #expect(HandLog.fits(5000) == 2000)
    }
    @Test func theLinesTellHowMuch() {
        let l = HandLog(file: nil); l.add(.coffee, sips: 5, ml: 230, at: at(11)); l.add(.juice, sips: 3, ml: 140, at: at(11)); l.add(.sip, sips: 1, at: at(9))
        let m = DayMerge([byHand(l)], on: noon, calendar: .current).marks(l.entries); #expect(m.map(\.ml) == [0, 370]); #expect(m.map(\.sips) == [1, 8])
    }
}
