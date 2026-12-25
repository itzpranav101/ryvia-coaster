import Foundation

nonisolated enum Now {
    #if DEBUG
    static let shift: TimeInterval = {
        guard let t = ProcessInfo.processInfo.environment["COASTER_CLOCK"]?.split(separator: ":").compactMap({ Int($0) }), t.count == 2 else { return 0 }
        let n = Date()
        return (Calendar.current.date(bySettingHour: t[0], minute: t[1], second: 0, of: n) ?? n).timeIntervalSince(n)
    }()
    static var date: Date { Date().addingTimeInterval(shift) }
    #else
    static var date: Date { Date() }
    #endif
}

nonisolated enum Times {
    static func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
    static func clock(minute: Int) -> String {
        let m = ((minute % 1440) + 1440) % 1440
        return clock(Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Now.date) ?? Now.date)
    }
    static func short(minute: Int) -> String { let t = clock(minute: minute); return t.contains { $0.isLetter } ? t.replacingOccurrences(of: ":00", with: "") : t }
    static func bare(_ d: Date) -> String {
        clock(d).components(separatedBy: CharacterSet(charactersIn: "0123456789:.").inverted).joined().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
    static func dayPart(_ d: Date) -> String {
        clock(d).components(separatedBy: CharacterSet(charactersIn: "0123456789:.")).joined().trimmingCharacters(in: .whitespaces.union(.init(charactersIn: "\u{202F}\u{00A0}"))).lowercased()
    }
    static func countdown(_ s: TimeInterval) -> String {
        let n = max(0, Int(s.rounded(.up)))
        return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60)
    }
    static func quiet(from end: Int, until start: Int) -> (start: UInt8, end: UInt8) { (UInt8((end / 60) % 24), UInt8(((start + 59) / 60) % 24)) }
    static func span(minutes m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
    static func ago(_ d: Date, now: Date = Now.date) -> String {
        let s = now.timeIntervalSince(d)
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        return Calendar.current.isDate(d, inSameDayAs: now) ? "at \(clock(d))" : d.formatted(.dateTime.weekday(.wide)) + " at " + clock(d)
    }
    static func minute(of d: Date, _ c: Calendar = .current) -> Int { c.component(.hour, from: d) * 60 + c.component(.minute, from: d) }
    static func ml(_ n: Int) -> String { "\(n)\u{00A0}ml" }
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String { "\(n) " + (n == 1 ? one : many ?? one + "s") }
}
