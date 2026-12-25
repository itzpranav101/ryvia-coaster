import CoasterKit
import Foundation

public struct DaySummary: Equatable, Sendable, Identifiable {
    public var day: Date
    public var sips: Int
    public var reachedGoal: Bool
    public var first: Date?
    public var last: Date?
    public var longestGap: DateInterval?
    public var id: Date { day }

    public init(day: Date, sips: Int, reachedGoal: Bool, first: Date? = nil, last: Date? = nil, longestGap: DateInterval? = nil) {
        self.day = day; self.sips = sips; self.reachedGoal = reachedGoal
        self.first = first; self.last = last; self.longestGap = longestGap
    }
}

public struct Rhythm: Equatable, Sendable {
    public var hourWeights: [Double]
    public var days: [DaySummary]
    public var streak: Int
    public var driestStretch: (startHour: Int, endHour: Int)?
    public var bestHour: Int?
    public var typicalGapMin: Int?
    public var weekChange: Double?

    public init(hourWeights: [Double], days: [DaySummary], streak: Int, driestStretch: (startHour: Int, endHour: Int)? = nil,
                bestHour: Int? = nil, typicalGapMin: Int? = nil, weekChange: Double? = nil) {
        self.hourWeights = hourWeights; self.days = days; self.streak = streak
        self.driestStretch = driestStretch; self.bestHour = bestHour; self.typicalGapMin = typicalGapMin; self.weekChange = weekChange
    }

    public static func == (a: Rhythm, b: Rhythm) -> Bool {
        a.hourWeights == b.hourWeights && a.days == b.days && a.streak == b.streak
            && a.driestStretch?.startHour == b.driestStretch?.startHour && a.driestStretch?.endHour == b.driestStretch?.endHour
            && a.bestHour == b.bestHour && a.typicalGapMin == b.typicalGapMin && a.weekChange == b.weekChange
    }

    static let window = 28

    public static func read(sips: [SipRecord], goalSips: Int, now: Date, calendar: Calendar,
                            wakeMinute: Int? = nil, sleepMinute: Int? = nil) -> Rhythm {
        let all = sips.countable
        let days = lastDays(now, calendar)
        let today = window - 1

        var first = all.count
        while first > 0, all[first - 1].date >= days[0].start { first -= 1 }
        var dates: [[Date]] = Array(repeating: [], count: window)
        var hours = Array(repeating: 0, count: 24), pastHours = hours
        var index = 0
        var steady = isSteady(days[0], calendar)
        for sip in all[first...] {
            let date = sip.date
            while index < window, date >= days[index].end {
                index += 1
                if index < window { steady = isSteady(days[index], calendar) }
            }
            guard index < window else { break }
            dates[index].append(date)
            guard date <= now else { continue }
            let hour = steady ? Int(date.timeIntervalSince(days[index].start) / 3600) : calendar.component(.hour, from: date)
            hours[hour] += 1
            if index < today { pastHours[hour] += 1 }
        }
        let activeDays = dates.count { !$0.isEmpty }
        let total = hours.reduce(0, +)

        let waking: WakingHours
        if let wakeMinute, let sleepMinute { waking = WakingHours(wake: wakeMinute, sleep: sleepMinute) }
        else { waking = usualHours(hours, activeDays: activeDays) }

        let summaries = days.indices.map { i in
            DaySummary(day: days[i].start, sips: dates[i].count, reachedGoal: goalSips > 0 && dates[i].count >= goalSips,
                       first: dates[i].first, last: dates[i].last,
                       longestGap: longestGap(dates[i], waking.parts(of: days[i], calendar: calendar),
                                              from: all.first?.date ?? now, to: now))
        }

        let weights = smoothed(hours)
        return Rhythm(hourWeights: weights, days: summaries,
                      streak: HistoryStats.streak(all, goal: goalSips, now: now, calendar: calendar),
                      driestStretch: dates.dropLast().count { !$0.isEmpty } >= 5 ? driest(pastHours, waking) : nil,
                      bestHour: activeDays >= 3 && total >= 15 ? weights.indices.max { weights[$0] < weights[$1] } : nil,
                      typicalGapMin: typicalGap(dates, days, waking),
                      weekChange: weekChange(dates.map(\.count), since: all.first?.date, days))
    }


    private static func lastDays(_ now: Date, _ calendar: Calendar) -> [DateInterval] {
        var days = [calendar.wholeDay(now)]
        while days.count < window { days.append(calendar.wholeDay(days[days.count - 1].start.addingTimeInterval(-1))) }
        return days.reversed()
    }

    private static func isSteady(_ day: DateInterval, _ calendar: Calendar) -> Bool {
        day.duration == 86_400 && calendar.component(.hour, from: day.start) == 0
    }

    private static func longestGap(_ sips: [Date], _ parts: [DateInterval], from earliest: Date, to now: Date) -> DateInterval? {
        guard !sips.isEmpty else { return nil }
        var longest: DateInterval?
        for part in parts {
            var start = max(part.start, earliest)
            let end = min(part.end, now)
            for next in sips.filter({ $0 > start && $0 < end }) + [end] where next > start {
                if next.timeIntervalSince(start) > longest?.duration ?? 0 { longest = DateInterval(start: start, end: next) }
                start = next
            }
        }
        return longest
    }

    private static func weekChange(_ counts: [Int], since earliest: Date?, _ days: [DateInterval]) -> Double? {
        let today = counts.count - 1
        let last = counts[(today - 7)..<today], before = counts[(today - 14)..<(today - 7)]
        guard let earliest, earliest < days[today - 14].end,
              last.count(where: { $0 > 0 }) >= 4, before.count(where: { $0 > 0 }) >= 4 else { return nil }
        let old = before.reduce(0, +), new = last.reduce(0, +)
        guard old >= 10 else { return nil }
        return Double(new - old) / Double(old)
    }


    private static func smoothed(_ hours: [Int]) -> [Double] {
        let total = hours.reduce(0, +)
        guard total > 0 else { return Array(repeating: 0, count: 24) }
        return hours.indices.map { h in
            Double(hours[(h + 23) % 24] + 4 * hours[h] + hours[(h + 1) % 24]) / Double(6 * total)
        }
    }

    private static func isQuiet(_ count: Int, of total: Int) -> Bool { Double(count) < 0.015 * Double(total) }

    private static func usualHours(_ hours: [Int], activeDays: Int) -> WakingHours {
        let total = hours.reduce(0, +)
        guard activeDays >= 3, total >= 20 else { return WakingHours(wake: 7 * 60, sleep: 23 * 60) }
        var best = (start: 0, length: 0)
        for start in 0..<24 {
            var length = 0
            while length < 24, isQuiet(hours[(start + length) % 24], of: total) { length += 1 }
            if length > best.length { best = (start, length) }
        }
        guard best.length >= 4 else { return WakingHours(wake: 0, sleep: 0) }
        return WakingHours(wake: (best.start + best.length) % 24 * 60, sleep: best.start * 60)
    }

    private static func driest(_ hours: [Int], _ waking: WakingHours) -> (startHour: Int, endHour: Int)? {
        let total = hours.reduce(0, +)
        let up = (waking.wake + 59) / 60, down = (waking.passesMidnight ? waking.sleep + 1440 : waking.sleep) / 60
        var lived = up < down ? Array(up..<down) : []
        while let h = lived.last, isQuiet(hours[h % 24], of: total) { lived.removeLast() }
        while let h = lived.first, isQuiet(hours[h % 24], of: total) { lived.removeFirst() }
        let counted = lived.reduce(0) { $0 + hours[$1 % 24] }
        guard lived.count >= 6, counted >= 40 else { return nil }

        let usual = Double(counted) / Double(lived.count)
        var best = (sum: 0.0, start: 0, end: 0), run = (sum: 0.0, start: 0)
        for (i, h) in lived.enumerated() {
            if run.sum <= 0 { run = (0, i) }
            run.sum += usual / 2 - Double(hours[h % 24])
            if run.sum > best.sum { best = (run.sum, run.start, i + 1) }
        }
        let length = best.end - best.start
        guard length >= 2, length <= lived.count / 2 else { return nil }
        let expected = usual * Double(length)
        let found = Double(lived[best.start..<best.end].reduce(0) { $0 + hours[$1 % 24] })
        guard expected - found >= 3 * expected.squareRoot() else { return nil }
        return (lived[best.start] % 24, (lived[best.end - 1] + 1) % 24)
    }


    private static func typicalGap(_ dates: [[Date]], _ days: [DateInterval], _ waking: WakingHours) -> Int? {
        var gaps: [Double] = []
        var daysWithGaps = 0
        var evening: Date?
        for (day, sips) in zip(days, dates) {
            let before = gaps.count
            let up = waking.passesMidnight ? day.start.addingTimeInterval(TimeInterval(waking.wake * 60)) : day.start
            var previous = evening
            for sip in sips {
                if let p = previous, p >= up || sip < up { gaps.append(sip.timeIntervalSince(p)) }
                previous = sip
            }
            evening = waking.passesMidnight ? sips.last.flatMap { $0 >= up ? $0 : nil } : nil
            if gaps.count > before { daysWithGaps += 1 }
        }
        guard gaps.count >= 10, daysWithGaps >= 3 else { return nil }
        return max(1, Int((median(gaps) / 60).rounded()))
    }
}
