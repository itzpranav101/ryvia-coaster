import CoasterKit
import Foundation

nonisolated struct Calls: Hashable {
    var reminds = true, chirps = true, vibrates = true
    init(reminds: Bool = true, chirps: Bool = true, vibrates: Bool = true) { self.reminds = reminds; self.chirps = chirps; self.vibrates = vibrates }
    init(_ p: LightPeriod) { self.init(reminds: p.remindersOn, chirps: p.chirps, vibrates: p.vibrates) }
}
nonisolated extension LightPeriod {
    init(startMinute: UInt16, weekdays: Weekdays = .everyDay, calls c: Calls, look: LightLook) { self.init(startMinute: startMinute, weekdays: weekdays, remindersOn: c.reminds, chirps: c.chirps, vibrates: c.vibrates, look: look) }
}

nonisolated struct DayPart: Equatable {
    static let day = 1440, shortest = 15
    var from: Int, length: Int
    var days: Weekdays = .everyDay
    var look: LightLook
    var calls = Calls()

    var to: Int { (from + length) % Self.day }
    var isAllDay: Bool { length >= Self.day }

    static func length(from: Int, to: Int) -> Int { let n = ((to - from) % day + day) % day; return n == 0 ? day : n }

    mutating func begin(at m: Int) {
        let end = from + length, wraps = end > Self.day
        let new = Self.length(from: m, to: end % Self.day)
        if !wraps, m >= end, length < Self.day { from = m } else { from = m; length = new }
    }
    mutating func end(at m: Int) { length = Self.length(from: from, to: m) }

    func shines(day d: Int, minute m: Int) -> Bool { let t = d * Self.day + m; return spans.contains { s in [t, t + 7 * Self.day].contains { $0 >= s.start && $0 < s.end } } }

    fileprivate var spans: [Span] { (0..<7).filter { days.contains(day: $0) }.map { Span(start: $0 * Self.day + from, length: length) } }
}

nonisolated private struct Span { var start: Int, length: Int; var end: Int { start + length } }

nonisolated struct WeekLight: Equatable {
    static let week = 7 * DayPart.day
    struct Stretch: Equatable {
        var start: Int, length: Int
        var period: Int, look: LightLook, calls: Calls
        var isDark: Bool { look.isDark }
    }
    private(set) var stretches: [Stretch]

    init(_ periods: [LightPeriod]) {
        var at: [Int: Int] = [:]
        for (i, p) in periods.enumerated() { for d in 0..<7 where p.weekdays.contains(day: d) { let m = d * DayPart.day + Int(p.startMinute); if at[m] == nil { at[m] = i } } }
        let list = at.keys.sorted()
        func stretch(_ m: Int, _ n: Int, _ i: Int) -> Stretch { Stretch(start: m, length: n, period: i, look: periods[i].look, calls: Calls(periods[i])) }
        guard !list.isEmpty else { stretches = periods.isEmpty ? [] : [stretch(0, Self.week, 0)]; return }
        stretches = list.enumerated().map { n, m in stretch(m, n + 1 < list.count ? list[n + 1] - m : list[0] + Self.week - m, at[m]!) }
    }

    private static func around(_ m: Int) -> Int { (m % week + week) % week }
    private func index(_ minute: Int) -> Int {
        let m = Self.around(minute)
        return (stretches.lastIndex { $0.start <= m }) ?? stretches.count - 1
    }
    func at(_ minute: Int) -> Stretch { stretches[index(minute)] }

    func hours(at minute: Int) -> Stretch {
        let m = Self.around(minute), i = index(m); var s = stretches[i]
        if s.start > m { s.start -= Self.week }
        if s.isDark {
            var k = i
            while s.length < Self.week { k = (k + stretches.count - 1) % stretches.count; guard k != i, stretches[k].isDark else { break }; s.start -= stretches[k].length; s.length += stretches[k].length }
            k = i
            while s.length < Self.week { k = (k + 1) % stretches.count; guard k != i, stretches[k].isDark else { break }; s.length += stretches[k].length }
            s.length = min(s.length, Self.week)
        } else if s.length > DayPart.day {
            let n = (m - s.start) / DayPart.day; s.start += n * DayPart.day; s.length = min(DayPart.day, s.length - n * DayPart.day)
        }
        return s
    }

    var parts: [DayPart] {
        var out: [DayPart] = []
        for s in stretches where !s.isDark {
            var start = s.start, left = s.length
            while left > 0 {
                let n = min(left, DayPart.day), part = DayPart(from: start % DayPart.day, length: n, days: Weekdays(day: start / DayPart.day), look: s.look, calls: s.calls)
                if let k = out.firstIndex(where: { $0.from == part.from && $0.length == n && $0.look == part.look && $0.calls == part.calls && !$0.days.contains(part.days) }) { out[k].days.formUnion(part.days) } else { out.append(part) }
                start += n; left -= n
            }
        }
        return out.sorted { ($0.from, $0.length) < ($1.from, $1.length) }
    }

    func placing(_ new: DayPart, over old: Int? = nil) -> [LightPeriod]? {
        var all = parts; if let old, all.indices.contains(old) { all.remove(at: old) }
        return periods(all.flatMap { Self.cut($0, by: new.spans) } + (new.look.isDark ? [] : [new]))
    }
    func losers(to new: DayPart, over old: Int? = nil) -> (gone: [DayPart], cut: [DayPart]) {
        var gone: [DayPart] = [], cut: [DayPart] = []
        for (i, p) in parts.enumerated() where i != old { let left = Self.cut(p, by: new.spans); if left.isEmpty { gone.append(p) } else if left != [p] { cut.append(p) } }
        return (gone, cut)
    }
    func removing(_ i: Int) -> [LightPeriod]? { var all = parts; guard all.indices.contains(i) else { return nil }; all.remove(at: i); return periods(all) }

    private static func cut(_ part: DayPart, by takers: [Span]) -> [DayPart] {
        var whole = Weekdays(), left: [Span] = []
        for s in part.spans {
            var pieces = [s]
            for t in takers { for shift in [-week, 0, week] {
                let a = t.start + shift, b = t.end + shift
                pieces = pieces.flatMap { p in b <= p.start || a >= p.end ? [p] : [Span(start: p.start, length: a - p.start), Span(start: b, length: p.end - b)].filter { $0.length > 0 } }
            } }
            if pieces.count == 1, pieces[0].length == s.length { whole.insert(Weekdays(day: s.start / DayPart.day)) } else { left += pieces }
        }
        if part.length == DayPart.day {
            left.sort { $0.start < $1.start }
            var k = 0
            while k < left.count, left.count > 1 {
                let n = (k + 1) % left.count
                if around(left[k].end) == around(left[n].start), left[k].length + left[n].length <= DayPart.day { left[k].length += left[n].length; left.remove(at: n); if n < k { k -= 1 } } else { k += 1 }
            }
        }
        var out: [DayPart] = []
        if !whole.isEmpty { var p = part; p.days = whole; out.append(p) }
        for s in left {
            let m = around(s.start), d = Weekdays(day: m / DayPart.day)
            if let k = out.firstIndex(where: { $0.from == m % DayPart.day && $0.length == s.length && !$0.days.contains(d) }) { out[k].days.formUnion(d) } else { var p = part; p.from = m % DayPart.day; p.length = s.length; p.days = d; out.append(p) }
        }
        return out
    }

    private func periods(_ lights: [DayPart]) -> [LightPeriod]? {
        var lit = Set<Int>(), dark = Set<Int>(), covered: [Span] = []
        for p in lights { for s in p.spans { lit.insert(s.start); dark.insert(Self.around(s.end)); covered.append(s) } }
        func isLit(_ m: Int) -> Bool { covered.contains { s in [m, m + Self.week].contains { $0 >= s.start && $0 < s.end } } }
        for s in stretches where !isLit(s.start) { dark.insert(s.start) }
        dark.subtract(lit)
        let all = (lit.union(dark)).sorted()
        var kept: [(minute: Int, calls: Calls)] = []
        for (n, m) in all.enumerated() where dark.contains(m) {
            let r = at(m).calls, before = all[(n + all.count - 1) % all.count]
            if all.count > 1, dark.contains(before), at(before).calls == r { continue }
            kept.append((m, r))
        }
        if lights.isEmpty { return [LightPeriod(startMinute: 0, look: .dark)] }
        var out = lights.map { LightPeriod(startMinute: UInt16($0.from), weekdays: $0.days, calls: $0.calls, look: $0.look) }
        for k in kept {
            let start = UInt16(k.minute % DayPart.day), d = Weekdays(day: k.minute / DayPart.day)
            if let i = out.firstIndex(where: { $0.look == .dark && $0.startMinute == start && Calls($0) == k.calls }) { out[i].weekdays.formUnion(d) } else { out.append(LightPeriod(startMinute: start, weekdays: d, calls: k.calls, look: .dark)) }
        }
        return out.count > LightPlan.periodLimit ? nil : out.sorted { ($0.startMinute, $0.weekdays.rawValue) < ($1.startMinute, $1.weekdays.rawValue) }
    }
}

nonisolated struct RibbonPart: Identifiable, Equatable {
    var period: Int
    var from: Int, to: Int
    var begins: Int, lasts: Int
    var look: LightLook
    var calls: Calls
    var id: Int { from }
    var ends: Int { (begins + lasts) % DayPart.day }
    var isAllDay: Bool { lasts >= DayPart.day }
    var isOff: Bool { look.isDark }
}

nonisolated extension LightPlan {
    func ribbon(day d: Int) -> [RibbonPart] {
        let week = WeekLight(periods), start = d * DayPart.day
        var out: [RibbonPart] = [], m = 0
        while m < DayPart.day {
            let h = week.hours(at: start + m), began = h.start > start + m ? h.start - WeekLight.week : h.start, end = min(began + h.length - start, DayPart.day)
            guard end > m else { break }
            out.append(RibbonPart(period: h.period, from: m, to: end, begins: ((began % DayPart.day) + DayPart.day) % DayPart.day, lasts: h.length, look: h.look, calls: h.calls))
            m = end
        }
        return out
    }
    func ribbon(on date: Date, calendar: Calendar = .current) -> [RibbonPart] { ribbon(day: (calendar.component(.weekday, from: date) + 5) % 7) }
}
