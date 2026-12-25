import Foundation
import Observation

public struct SipRecord: Codable, Hashable, Sendable, Identifiable {
    public var t: UInt32
    public var liftMs: UInt16
    public var flags: UInt16
    public var undone: Bool

    public init(t: UInt32, liftMs: UInt16, flags: UInt16 = 0, undone: Bool = false) {
        self.t = t; self.liftMs = liftMs; self.flags = flags; self.undone = undone
    }

    public var id: UInt64 { UInt64(t) << 16 | UInt64(liftMs) }
    public var date: Date { Date(timeIntervalSince1970: TimeInterval(t)) }
}

struct HistoryFile: Codable {
    static let currentVersion = 1
    var version = HistoryFile.currentVersion
    var lastLogCount = 0
    var records: [SipRecord] = []
    var resolvedUndated: [UInt64]? = nil
    var logPosition: LogPosition? = nil
}

public struct LogPosition: Codable, Equatable, Sendable {
    public var next: UInt32
    public var lastT: UInt32
    public var lastLiftMs: UInt16

    public init(after last: NumberedLogEntry) {
        next = last.number &+ 1
        lastT = last.entry.t
        lastLiftMs = last.entry.liftMs
    }
    func isLast(_ e: NumberedLogEntry) -> Bool { e.number &+ 1 == next && e.entry.t == lastT && e.entry.liftMs == lastLiftMs }
}

public struct UptimeAnchor: Equatable, Sendable {
    public var uptime: UInt32
    public var at: Date
    public init(uptime: UInt32, at: Date) { self.uptime = uptime; self.at = at }
    public var bootedAt: Date { at.addingTimeInterval(-TimeInterval(uptime)) }
}

@MainActor
@Observable
public final class HistoryStore {
    public private(set) var records: [SipRecord] = [] { didSet { counted = records.filter { !$0.undone } } }
    public private(set) var counted: [SipRecord] = []
    public var lastLogCount = 0
    public var logPosition: LogPosition?
    public private(set) var lastSaveError: String?
    public private(set) var loadProblem: String?

    @ObservationIgnored private var undatedIDs: Set<UInt64> = [] { didSet { undatedSkipped = undatedIDs.count } }
    public private(set) var undatedSkipped = 0
    @ObservationIgnored private var resolvedUndated: Set<UInt64> = []
    @ObservationIgnored private var readOnly = false

    @ObservationIgnored public let fileURL: URL?

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        load()
    }

    public nonisolated static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Coaster", isDirectory: true)
    }

    private func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let file = try JSONDecoder().decode(HistoryFile.self, from: Data(contentsOf: fileURL))
            guard file.version <= HistoryFile.currentVersion else {
                throw CocoaError(.fileReadUnknown, userInfo: [NSLocalizedDescriptionKey: "it was written by a newer version of Ryvia"])
            }
            records = file.records.sorted { $0.t < $1.t }
            lastLogCount = file.lastLogCount
            logPosition = file.logPosition
            resolvedUndated = Set(file.resolvedUndated ?? [])
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = fileURL.deletingPathExtension().appendingPathExtension("bad-\(stamp).json")
            do {
                try FileManager.default.moveItem(at: fileURL, to: aside)
                loadProblem = "The saved history couldn't be read (\(error.localizedDescription)). It was set aside as \(aside.lastPathComponent) and a new history was started."
            } catch {
                readOnly = true
                loadProblem = "The saved history couldn't be read and couldn't be set aside, so it is left untouched. New sips are not being saved."
            }
        }
    }

    public func save() {
        guard let fileURL, !readOnly else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let file = HistoryFile(lastLogCount: lastLogCount, records: records,
                                   resolvedUndated: resolvedUndated.isEmpty ? nil : resolvedUndated.sorted(),
                                   logPosition: logPosition)
            try JSONEncoder().encode(file).write(to: fileURL, options: .atomic)
            lastSaveError = nil
        } catch {
            lastSaveError = error.localizedDescription
        }
    }

    @discardableResult
    public func merge(_ entries: [LogEntry], anchor: UptimeAnchor? = nil) -> Int {
        var dated: [Int: UInt32] = [:]
        if let anchor {
            let boot = anchor.bootedAt.timeIntervalSince1970
            var i = entries.count - 1
            while i >= 0, entries[i].hasValidTime, TimeInterval(entries[i].t) >= boot { i -= 1 }
            var ceiling = anchor.uptime
            while i >= 0, !entries[i].hasValidTime, entries[i].t <= ceiling {
                dated[i] = UInt32(max(0, (boot + TimeInterval(entries[i].t)).rounded()))
                ceiling = entries[i].t
                i -= 1
            }
        }
        var known = Set(records.map(\.id))
        var fresh: [SipRecord] = []
        for (i, e) in entries.enumerated() {
            let rawID = SipRecord(t: e.t, liftMs: e.liftMs).id
            var t = e.t
            if !e.hasValidTime {
                if let real = dated[i] {
                    t = real
                    resolvedUndated.insert(rawID)
                    undatedIDs.remove(rawID)
                } else {
                    if !resolvedUndated.contains(rawID) { undatedIDs.insert(rawID) }
                    continue
                }
            }
            let r = SipRecord(t: t, liftMs: e.liftMs, flags: e.flags)
            if known.insert(r.id).inserted { fresh.append(r) }
        }
        if !fresh.isEmpty { records = (records + fresh).sorted { $0.t < $1.t } }
        return fresh.count
    }

    public func contains(_ entry: LogEntry) -> Bool {
        guard entry.hasValidTime else { return false }
        let id = SipRecord(t: entry.t, liftMs: entry.liftMs).id
        var lo = 0, hi = records.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if records[mid].t < entry.t { lo = mid + 1 } else { hi = mid }
        }
        while lo < records.count, records[lo].t == entry.t {
            if records[lo].id == id { return true }
            lo += 1
        }
        return false
    }

    @discardableResult
    public func markLastUndone(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let i = records.lastIndex(where: { !$0.undone }),
              calendar.isDate(records[i].date, inSameDayAs: now) else { return false }
        records[i].undone = true
        return true
    }

    public var lastSip: SipRecord? { counted.last }

    public func removeAll() {
        records = []
        lastLogCount = 0
        logPosition = nil
        undatedIDs = []
        resolvedUndated = []
        save()
    }
}

public struct DayCount: Identifiable, Equatable, Sendable {
    public var day: Date
    public var count: Int
    public var id: Date { day }
}

public struct HourCount: Identifiable, Equatable, Sendable {
    public var hour: Int
    public var count: Int
    public var id: Int { hour }
}

public enum HistoryStats {
    private static func tail(_ records: [SipRecord], from: Date) -> ArraySlice<SipRecord> {
        var i = records.count
        while i > 0, records[i - 1].date >= from { i -= 1 }
        return records[i...]
    }

    private static func dayStarts(_ days: Int, now: Date, calendar: Calendar) -> [Date] {
        var starts = [calendar.startOfDay(for: now)]
        while starts.count < days { starts.append(dayBefore(starts[starts.count - 1], calendar)) }
        return starts
    }
    private static func dayBefore(_ start: Date, _ calendar: Calendar) -> Date { calendar.startOfDay(for: start.addingTimeInterval(-1)) }

    public static func perDay(_ records: [SipRecord], days: Int, now: Date, calendar: Calendar) -> [DayCount] {
        guard days > 0 else { return [] }
        let starts = dayStarts(days, now: now, calendar: calendar)
        var buckets: [Date: Int] = [:]
        for r in tail(records, from: starts[days - 1]) where !r.undone {
            buckets[calendar.startOfDay(for: r.date), default: 0] += 1
        }
        return starts.reversed().map { DayCount(day: $0, count: buckets[$0] ?? 0) }
    }

    public static func perHour(_ records: [SipRecord], days: Int, now: Date, calendar: Calendar) -> [HourCount] {
        let from = dayStarts(days, now: now, calendar: calendar)[max(days, 1) - 1]
        var hours = Array(repeating: 0, count: 24)
        for r in tail(records, from: from) where !r.undone && r.date <= now {
            hours[calendar.component(.hour, from: r.date)] += 1
        }
        return hours.enumerated().map { HourCount(hour: $0.offset, count: $0.element) }
    }

    public static func streak(_ records: [SipRecord], goal: Int, now: Date, calendar: Calendar) -> Int {
        guard goal > 0 else { return 0 }
        var dayStart = calendar.startOfDay(for: now)
        let tomorrow = calendar.dateInterval(of: .day, for: now)?.end ?? now
        var index = records.count - 1
        while index >= 0, records[index].date >= tomorrow { index -= 1 }
        var streak = 0
        var isToday = true
        while true {
            var count = 0
            while index >= 0, records[index].date >= dayStart {
                if !records[index].undone { count += 1 }
                index -= 1
            }
            if count >= goal { streak += 1 } else if !isToday { break }
            isToday = false
            guard index >= 0 else { break }
            dayStart = dayBefore(dayStart, calendar)
        }
        return streak
    }

    public static func countToday(_ records: [SipRecord], now: Date, calendar: Calendar) -> Int {
        tail(records, from: calendar.startOfDay(for: now)).filter { !$0.undone && calendar.isDate($0.date, inSameDayAs: now) }.count
    }
}
