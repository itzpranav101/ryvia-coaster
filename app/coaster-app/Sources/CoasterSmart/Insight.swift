import Foundation

public enum Insight: Equatable, Sendable {
    case driestStretch(startHour: Int, endHour: Int)
    case weekChange(Double)
    case streak(days: Int)
    case goalDays(reached: Int, of: Int)
    case yesterdayGap(DateInterval)
    case bestHour(Int)
    case typicalGap(minutes: Int)

    public static func pick(from rhythm: Rhythm) -> [Insight] {
        let full = rhythm.days.dropLast()
        guard full.count(where: { $0.sips > 0 }) >= 4, full.reduce(0, { $0 + $1.sips }) >= 20 else { return [] }
        var found: [(use: Double, fact: Insight)] = []

        if let dry = rhythm.driestStretch {
            found.append((0.9, .driestStretch(startHour: dry.startHour, endHour: dry.endHour)))
        } else if let yesterday = full.last, yesterday.sips >= 3, let gap = yesterday.longestGap, let usual = rhythm.typicalGapMin,
                  gap.duration >= 150 * 60, gap.duration >= Double(usual) * 60 * 2.5 {
            found.append((0.7, .yesterdayGap(gap)))
        }
        if let change = rhythm.weekChange, abs(change) >= 0.1 {
            found.append((0.6 + min(abs(change), 0.5) * 0.5, .weekChange(change)))
        }
        let week = full.suffix(7)
        let reached = week.count(where: \.reachedGoal)
        if rhythm.streak >= 3 {
            found.append((0.5 + Double(min(rhythm.streak, 30)) / 100, .streak(days: rhythm.streak)))
        } else if week.count == 7, week.allSatisfy({ $0.sips > 0 }), reached > 0 {
            found.append((0.55, .goalDays(reached: reached, of: 7)))
        }
        if let hour = rhythm.bestHour, isPeak(hour, rhythm.hourWeights) { found.append((0.45, .bestHour(hour))) }
        if let gap = rhythm.typicalGapMin { found.append((0.3, .typicalGap(minutes: gap))) }

        return found.enumerated().sorted { ($1.element.use, $0.offset) < ($0.element.use, $1.offset) }.prefix(3).map(\.element.fact)
    }

    private static func isPeak(_ hour: Int, _ weights: [Double]) -> Bool {
        let used = weights.filter { $0 >= 0.015 }
        guard weights.indices.contains(hour), used.count >= 3 else { return false }
        return weights[hour] >= 1.4 * used.reduce(0, +) / Double(used.count)
    }


    public func sentence(locale: Locale, calendar: Calendar) -> String {
        let clock = ClockWords(locale)
        switch self {
        case let .driestStretch(start, end):
            return "You sip least between \(clock.time(start)) and \(clock.time(end))."
        case let .weekChange(change):
            let percent = change.isNaN ? 0 : Int((min(abs(change), 100) * 100).rounded())
            if percent == 0 { return "You took about as many sips in the last 7 full days as in the 7 before." }
            return "You took \(percent)% \(change > 0 ? "more" : "fewer") sips in the last 7 full days than in the 7 before."
        case let .streak(days):
            return "You have reached your goal \(Self.count(days, "day")) in a row."
        case let .goalDays(reached, of):
            return "You reached your goal on \(reached) of the last \(of) full days."
        case let .yesterdayGap(gap):
            let from = calendar.dateComponents([.hour, .minute], from: gap.start), to = calendar.dateComponents([.hour, .minute], from: gap.end)
            let minutes = Int((gap.end.timeIntervalSince1970 / 60).rounded(.down) - (gap.start.timeIntervalSince1970 / 60).rounded(.down))
            return "Yesterday the coaster noticed no sips for \(Self.duration(minutes)), "
                + "from \(clock.time(from.hour ?? 0, from.minute ?? 0)) to \(clock.time(to.hour ?? 0, to.minute ?? 0))."
        case let .bestHour(hour):
            return "You sip most between \(clock.time(hour)) and \(clock.time(hour + 1))."
        case let .typicalGap(minutes):
            let rounded = minutes >= 20 ? Int((Double(minutes) / 5).rounded()) * 5 : minutes
            return "You usually go about \(Self.duration(rounded)) between sips."
        }
    }

    private static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    private static func duration(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return count(m, "minute") }
        return m == 0 ? count(h, "hour") : "\(count(h, "hour")) \(count(m, "minute"))"
    }
}

private struct ClockWords {
    let twelve: Bool
    let am: String, pm: String

    init(_ locale: Locale) {
        twelve = locale.hourCycle == .oneToTwelve || locale.hourCycle == .zeroToEleven
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let english = locale.language.languageCode == .english
        am = english ? calendar.amSymbol : "AM"
        pm = english ? calendar.pmSymbol : "PM"
    }

    func time(_ hour: Int, _ minute: Int = 0) -> String {
        let h = (hour % 24 + 24) % 24
        guard twelve else { return "\(h < 10 ? "0" : "")\(h):\(minute < 10 ? "0" : "")\(minute)" }
        if minute == 0, h % 12 == 0 { return h == 0 ? "midnight" : "noon" }
        return "\(h % 12 == 0 ? 12 : h % 12)\(minute == 0 ? "" : ":\(minute < 10 ? "0" : "")\(minute)") \(h < 12 ? am : pm)"
    }
}
