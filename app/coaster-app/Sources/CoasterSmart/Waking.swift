import CoasterKit
import Foundation

extension [SipRecord] {
    var countable: [SipRecord] {
        let kept = filter { !$0.undone && $0.t > CoasterProtocol.validUnixFloor }
        let sorted = zip(kept, kept.dropFirst()).allSatisfy { $0.t <= $1.t }
        return sorted ? kept : kept.sorted { $0.t < $1.t }
    }
}

extension Calendar {
    func wholeDay(_ date: Date) -> DateInterval {
        dateInterval(of: .day, for: date) ?? DateInterval(start: startOfDay(for: date), duration: 86_400)
    }
}

struct WakingHours: Equatable {
    let wake: Int, sleep: Int

    init(wake: Int, sleep: Int) {
        self.wake = Self.wrap(wake)
        self.sleep = Self.wrap(sleep)
    }
    private static func wrap(_ minute: Int) -> Int { let m = minute % 1440; return m < 0 ? m + 1440 : m }

    var passesMidnight: Bool { sleep <= wake }

    func parts(of day: DateInterval, calendar: Calendar) -> [DateInterval] {
        guard wake != sleep else { return [day] }
        let up = Self.moment(wake, in: day, calendar), down = Self.moment(sleep, in: day, calendar)
        let ranges = passesMidnight ? [(day.start, down), (up, day.end)] : [(up, down)]
        let parts = ranges.compactMap { $0 < $1 ? DateInterval(start: $0, end: $1) : nil }
        return parts.isEmpty ? [day] : parts
    }

    private static func moment(_ minute: Int, in day: DateInterval, _ calendar: Calendar) -> Date {
        let zone = calendar.timeZone
        let before = zone.secondsFromGMT(for: day.start)
        let localStart = Int(day.start.timeIntervalSince1970) + before
        let midnight = localStart - (localStart % 86_400 + 86_400) % 86_400
        let first = Date(timeIntervalSince1970: TimeInterval(midnight + minute * 60 - before))
        let after = zone.secondsFromGMT(for: first)
        var moment = first
        if after != before {
            let second = first.addingTimeInterval(TimeInterval(before - after))
            moment = zone.secondsFromGMT(for: second) == after ? second : max(first, second)
        }
        return min(max(moment, day.start), day.end)
    }
}
