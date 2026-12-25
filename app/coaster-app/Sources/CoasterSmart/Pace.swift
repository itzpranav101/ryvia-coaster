import CoasterKit
import Foundation

public struct PacePlan: Equatable, Sendable {
    public enum State: String, CaseIterable, Sendable {
        case notStarted
        case ahead, onPace, behind
        case done
        case outOfReach
        case dayOver
    }

    public var done: Int
    public var goal: Int
    public var expectedByNow: Double
    public var state: State
    public var sipsLeft: Int
    public var suggestedIntervalMin: Int
    public var finishTime: Date?

    public init(done: Int, goal: Int, expectedByNow: Double, state: State, sipsLeft: Int, suggestedIntervalMin: Int, finishTime: Date?) {
        self.done = done; self.goal = goal; self.expectedByNow = expectedByNow; self.state = state
        self.sipsLeft = sipsLeft; self.suggestedIntervalMin = suggestedIntervalMin; self.finishTime = finishTime
    }
}

public enum Pace {
    public static let intervals = 15...120
    static let step = 5

    public static func plan(sips: [SipRecord], goalSips: Int, wakeMinute: Int, sleepMinute: Int, now: Date,
                            calendar: Calendar, previousInterval: Int? = nil) -> PacePlan {
        let goal = max(goalSips, 1)
        let today = calendar.wholeDay(now)
        let taken = sips.countable.filter { $0.date >= today.start && $0.date < today.end }
        let left = max(goal - taken.count, 0)

        let day = PaceDay(WakingHours(wake: wakeMinute, sleep: sleepMinute), today, calendar)
        let elapsed = day.awake(until: now)
        let remaining = day.length - elapsed
        let windDown = min(60, day.length / 16)
        let everyday = (day.length - windDown) / Double(goal)
        let fastest = everyday < 20 ? everyday * 0.75 : roundedUp(min(max(everyday / 2, 15), 30))
        let reachable = Double(left - 1) * fastest <= remaining

        let expected = Double(goal) * curve(elapsed / (day.length - windDown))
        let slack = min(max(1.5, Double(goal) * 0.12), Double(goal) * 0.5)
        let lead = Double(taken.count) - expected

        let state: PacePlan.State
        if left == 0 { state = .done }
        else if remaining <= 0 { state = .dayOver }
        else if taken.isEmpty, expected < 1 { state = .notStarted }
        else if !reachable { state = .outOfReach }
        else if lead > slack { state = .ahead }
        else if lead < -slack { state = .behind }
        else { state = .onPace }

        func finish(_ interval: Int) -> Double {
            let due = taken.last.map { day.awake(until: min($0.date, now)) + Double(interval) } ?? 0
            return max(elapsed, due) + Double(left - 1) * Double(interval)
        }

        let interval: Int
        if remaining <= 0 {
            interval = steps(everyday, previous: previousInterval)
        } else if left == 0 {
            interval = intervals.upperBound
        } else if !reachable {
            interval = steps(fastest, atLeast: fastest, previous: previousInterval)
        } else {
            let time = max(remaining - windDown, remaining * 0.75)
            interval = steps(time / Double(left), atLeast: fastest, previous: previousInterval) { finish($0) <= day.length }
        }

        var finishTime: Date?
        if left == 0 { finishTime = min(taken[goal - 1].date, now) }
        else if remaining > 0, reachable { finishTime = day.date(atAwake: max(min(finish(interval), day.length - 1), elapsed)) }

        return PacePlan(done: taken.count, goal: goal, expectedByNow: expected, state: state, sipsLeft: left,
                        suggestedIntervalMin: interval, finishTime: finishTime)
    }

    static func curve(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return 0.4 * x + 0.6 * x * x * (3 - 2 * x)
    }

    private static func roundedUp(_ minutes: Double) -> Double { (minutes / Double(step)).rounded(.up) * Double(step) }

    private static func steps(_ minutes: Double, atLeast fastest: Double = 0, previous: Int?, fits: (Int) -> Bool = { _ in true }) -> Int {
        let low = max(intervals.lowerBound, Int(roundedUp(fastest)))
        if let p = previous, p % step == 0, p >= low, p <= intervals.upperBound,
           minutes > Double(p - 3), minutes < Double(p + step + 3), fits(p) { return p }
        return min(max(Int(min(minutes, 1440) / Double(step)) * step, low), intervals.upperBound)
    }
}

private struct PaceDay {
    let parts: [DateInterval]
    let length: Double

    init(_ hours: WakingHours, _ day: DateInterval, _ calendar: Calendar) {
        var parts = hours.parts(of: day, calendar: calendar)
        if parts.count == 2, parts[0].duration < parts[1].duration / 2 { parts.removeFirst() }
        self.parts = parts
        length = parts.reduce(0) { $0 + $1.duration } / 60
    }

    func awake(until date: Date) -> Double {
        parts.reduce(0) { $0 + min(max(date.timeIntervalSince($1.start), 0), $1.duration) } / 60
    }

    func date(atAwake minutes: Double) -> Date {
        var rest = minutes * 60
        for part in parts {
            if rest < part.duration { return part.start.addingTimeInterval(max(rest, 0)) }
            rest -= part.duration
        }
        return parts[parts.count - 1].end
    }
}
