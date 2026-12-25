import CoasterKit
import Foundation

struct Seeded: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

func calendar(_ zone: String = "Europe/Berlin") -> Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: zone)!
    c.locale = Locale(identifier: "en_GB")
    return c
}

let zones = ["Europe/Berlin", "America/Los_Angeles", "Africa/Cairo", "America/Santiago", "Australia/Lord_Howe",
             "Asia/Kathmandu", "Pacific/Kiritimati", "Pacific/Pago_Pago", "UTC"]

func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ c: Calendar) -> Date {
    c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

func sip(_ date: Date, lift: UInt16 = 4000, undone: Bool = false) -> SipRecord {
    SipRecord(t: UInt32(date.timeIntervalSince1970), liftMs: lift, undone: undone)
}

func sips(_ count: Int, from start: Date, every minutes: Double) -> [SipRecord] {
    (0..<count).map { sip(start.addingTimeInterval(Double($0) * minutes * 60), lift: UInt16(3000 + $0)) }
}

func habit(_ times: [Double], days: Int, before now: Date, today: Bool = false, _ c: Calendar) -> [SipRecord] {
    let midnight = c.startOfDay(for: now)
    var all: [SipRecord] = []
    for back in (today ? 0 : 1)..<(days + 1) {
        let day = c.date(byAdding: .day, value: -back, to: midnight)!
        for hour in times { all.append(sip(c.date(bySettingHour: Int(hour), minute: Int((hour * 60).rounded()) % 60, second: 0, of: day)!)) }
    }
    return all.sorted { $0.t < $1.t }
}

func randomHistory(_ rng: inout Seeded, until now: Date, days: Int = 40) -> [SipRecord] {
    var all: [SipRecord] = []
    for back in 0..<days {
        let count = [0, 1, 5, 12, 25, 60, 200].randomElement(using: &rng)!
        for _ in 0..<Int.random(in: 0...count, using: &rng) {
            let at = now.addingTimeInterval(-Double(back) * 86_400 - Double.random(in: -3600...86_400, using: &rng))
            all.append(sip(at, lift: .random(in: 300...60_000, using: &rng), undone: Int.random(in: 0..<12, using: &rng) == 0))
        }
    }
    for _ in 0..<Int.random(in: 0...20, using: &rng) { all.append(SipRecord(t: .random(in: 0...1_699_999_999, using: &rng), liftMs: 2500)) }
    return all.shuffled(using: &rng)
}

func noise(_ rng: inout Seeded, around now: Date) -> [SipRecord] {
    (0..<30).map { _ in sip(now.addingTimeInterval(-.random(in: 0...3_000_000, using: &rng)), lift: .random(in: 61_000...65_000, using: &rng), undone: true) }
        + (0..<10).map { _ in SipRecord(t: .random(in: 0...1_672_531_199, using: &rng), liftMs: .random(in: 61_000...65_000, using: &rng)) }
}
