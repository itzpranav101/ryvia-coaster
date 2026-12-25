import CoasterKit
import Foundation
import Observation

@Observable final class Dial {
    enum Kind: String, CaseIterable { case timer = "Timer", alarm = "Alarms" }
    var kind = Kind.timer
    var minutes: Int { didSet { UserDefaults.standard.set(minutes, forKey: "timerMinutes") } }
    var timerHue: UInt8 { didSet { UserDefaults.standard.set(Int(timerHue), forKey: "timerHue") } }
    var ownColour: Bool { didSet { UserDefaults.standard.set(ownColour, forKey: "timerOwnColour") } }
    var flags: TimerFlags { didSet { UserDefaults.standard.set(Int(flags.rawValue), forKey: "timerFlags") } }
    var alarmID: UInt8?
    var alarmMinute = 15 * 60
    private(set) var turning = false

    static let presets = [5, 15, 25, 45, 60]
    static let most = 180

    init() {
        let d = UserDefaults.standard
        minutes = d.object(forKey: "timerMinutes") as? Int ?? 25
        timerHue = UInt8(clamping: d.object(forKey: "timerHue") as? Int ?? 15)
        ownColour = d.bool(forKey: "timerOwnColour")
        flags = TimerFlags(rawValue: UInt8(clamping: d.object(forKey: "timerFlags") as? Int ?? Int(TimerFlags.all.rawValue)))
    }

    var angle: Float {
        switch kind {
        case .timer: return Float(minutes) / 60 * 2 * .pi
        case .alarm: return Float(alarmMinute % 720) / 720 * 2 * .pi
        }
    }
    var share: Double {
        switch kind {
        case .timer: return minutes % 60 == 0 && minutes > 0 ? 1 : Double(minutes % 60) / 60
        case .alarm: return Double(alarmMinute % 720) / 720
        }
    }

    @ObservationIgnored private var raw = 0.0

    func beginTurn() { turning = true; raw = kind == .timer ? Double(minutes) : Double(alarmMinute) }
    func turn(by turns: Double) -> (shell: Float, stepped: Bool, landmark: Bool) {
        var shell = turns
        switch kind {
        case .timer:
            raw += turns * 60
            if raw < 1 { shell += (1 - raw) / 60 * 0.85; raw = 1 }
            if raw > Double(Self.most) { shell -= (raw - Double(Self.most)) / 60 * 0.85; raw = Double(Self.most) }
            let m = Int(raw.rounded()), new = m != minutes
            if new { minutes = m }
            return (Float(shell * 2 * .pi), new, m % 5 == 0)
        case .alarm:
            raw += turns * 720; if raw < 0 { raw += 1440 }; if raw >= 1440 { raw -= 1440 }
            let m = (Int((raw / 5).rounded()) * 5) % 1440, new = m != alarmMinute
            if new { alarmMinute = m }
            return (Float(shell * 2 * .pi), new, m % 60 == 0)
        }
    }
    func endTurn() { turning = false }

    func disc(now: Date) -> DiscText {
        var d = DiscText()
        switch kind {
        case .timer:
            d.big = minutes >= 60 ? String(format: "%d:%02d:00", minutes / 60, minutes % 60) : "\(minutes):00"
            d.small = "ends at \(Times.clock(now.addingTimeInterval(Double(minutes) * 60)))"
        case .alarm:
            let date = Calendar.current.date(bySettingHour: alarmMinute / 60, minute: alarmMinute % 60, second: 0, of: now) ?? now
            d.big = Times.bare(date)
            let part = Times.dayPart(date), wait = Times.minute(of: date) - Times.minute(of: now), m = wait <= 0 ? wait + 1440 : wait
            d.small = (part.isEmpty ? "" : (part.hasPrefix("a") ? "in the morning" : alarmMinute < 18 * 60 ? "in the afternoon" : "in the evening") + "\n") + "\(Times.span(minutes: m)) from now"
        }
        return d
    }
}
