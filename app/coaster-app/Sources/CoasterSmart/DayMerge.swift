import CoasterKit
import Foundation

public struct DayMerge: Equatable, Sendable {
    public struct Source: Equatable, Sendable {
        public var coaster: UUID
        public var sips: [SipRecord]
        public init(coaster: UUID, sips: [SipRecord]) { self.coaster = coaster; self.sips = sips }
    }

    public struct Sip: Equatable, Sendable, Identifiable {
        public var coaster: UUID
        public var record: SipRecord
        public var id: UInt64 { record.id }
        public var date: Date { record.date }
        public init(coaster: UUID, record: SipRecord) { self.coaster = coaster; self.record = record }
    }

    public struct Share: Equatable, Sendable, Identifiable {
        public var coaster: UUID
        public var sips: Int
        public var fraction: Double
        public var id: UUID { coaster }
        public init(coaster: UUID, sips: Int, fraction: Double) { self.coaster = coaster; self.sips = sips; self.fraction = fraction }
    }

    public let day: Date
    public let sips: [Sip]
    public let shares: [Share]

    public var total: Int { sips.count }
    public var records: [SipRecord] { sips.map(\.record) }

    public init(_ sources: [Source], on date: Date, calendar: Calendar) {
        let whole = calendar.wholeDay(date)
        day = whole.start
        let joined = Self.join(sources) { $0.date >= whole.start && $0.date < whole.end }
        sips = joined
        let counts = Dictionary(joined.map { ($0.coaster, 1) }, uniquingKeysWith: +)
        var seen: Set<UUID> = []
        shares = sources.map(\.coaster).filter { seen.insert($0).inserted }.map {
            let n = counts[$0] ?? 0
            return Share(coaster: $0, sips: n, fraction: n == 0 ? 0 : Double(n) / Double(joined.count))
        }
    }

    public func sipsElsewhere(than coaster: UUID) -> Int { sips.count { $0.coaster != coaster } }

    public static func history(_ sources: [Source]) -> [SipRecord] { join(sources) { _ in true }.map(\.record) }

    private static func join(_ sources: [Source], where wanted: (SipRecord) -> Bool) -> [Sip] {
        var seen: Set<UInt64> = []
        for source in sources { for r in source.sips where r.undone && wanted(r) { seen.insert(r.id) } }
        var joined: [Sip] = []
        for source in sources {
            for r in source.sips where !r.undone && r.t > CoasterProtocol.validUnixFloor && wanted(r) && seen.insert(r.id).inserted {
                joined.append(Sip(coaster: source.coaster, record: r))
            }
        }
        return joined.sorted {
            $0.record.t != $1.record.t ? $0.record.t < $1.record.t
                : $0.coaster != $1.coaster ? $0.coaster.uuidString < $1.coaster.uuidString : $0.record.liftMs < $1.record.liftMs
        }
    }
}
