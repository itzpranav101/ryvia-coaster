import CoasterKit
import CoasterSmart
import Foundation
import Observation

nonisolated enum HandDrink: String, Codable, CaseIterable, Identifiable, Sendable {
    case sip, glass, bottle, coffee, tea, juice, milk, soft, other
    var id: String { rawValue }
    var name: String {
        switch self {
        case .sip: "Extra sip"; case .glass: "Glass"; case .bottle: "Bottle"; case .coffee: "Coffee"; case .tea: "Tea"
        case .juice: "Juice"; case .milk: "Milk"; case .soft: "Soft drink"; case .other: "Other"
        }
    }
    var usual: Int? {
        switch self { case .sip, .bottle: nil; case .glass, .milk, .other: 200; case .coffee, .tea: 250; case .juice: 150; case .soft: 330 }
    }
    var most: Int { switch self { case .bottle, .other: HandLog.mostMl; default: 1000 } }
    static func together(_ drinks: [HandEntry]) -> String {
        var order: [String] = [], ml: [String: Int] = [:]
        for d in drinks where d.kind != .sip { let n = d.inWords; if ml[n] == nil { order.append(n) }; ml[n, default: 0] += d.ml ?? 0 }
        return order.map { "\($0) \(Times.ml(ml[$0]!))" }.formatted(.list(type: .and))
    }
    var isWater: Bool { switch self { case .sip, .glass, .bottle: true; default: false } }
}

nonisolated struct HandEntry: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var at: Date
    var kind: HandDrink
    var ml: Int?
    var sips: Int
    var word: String?
    var inHealth: Double?
    var name: String { own ?? kind.name }
    var inWords: String { own ?? (kind == .other ? "other drink" : kind.name.lowercased()) }
    private var own: String? { word.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }

    var amount: String { ml.map(Times.ml) ?? Times.count(sips, "sip") }

    init(id: UUID = UUID(), at: Date, kind: HandDrink, sips: Int, ml: Int? = nil, word: String? = nil) { self.id = id; self.at = at; self.kind = kind; self.sips = sips; self.ml = kind == .sip ? nil : ml.map(HandLog.fits) ?? HandLog.ml(from: sips, of: kind); self.word = word }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); at = try c.decode(Date.self, forKey: .at); sips = min(max(try c.decode(Int.self, forKey: .sips), 1), HandLog.most)
        kind = (try? c.decode(HandDrink.self, forKey: .kind)) ?? .other; word = try? c.decodeIfPresent(String.self, forKey: .word); inHealth = try? c.decodeIfPresent(Double.self, forKey: .inHealth)
        ml = kind == .sip ? nil : (try? c.decodeIfPresent(Int.self, forKey: .ml)).map(HandLog.fits)
    }
}

@Observable final class HandLog {
    nonisolated static let source = UUID(uuidString: "00000000-0000-0000-0000-0000000000AD")!
    nonisolated static let most = 60
    nonisolated static func sips(in ml: Int, each: Double) -> Int { min(max(Int((Double(ml) / max(each, 1)).rounded()), 1), most) }
    nonisolated static let notch = 10, mostMl = 2000
    nonisolated static func fits(_ ml: Int) -> Int { min(max(Int((Double(ml) / Double(notch)).rounded()) * notch, notch), mostMl) }
    nonisolated static func ml(from sips: Int, of k: HandDrink, each: Double = 50, bottle: Int = 750) -> Int { let u = k.usual ?? bottle; return Self.sips(in: u, each: each) == sips ? fits(u) : fits(Int((Double(sips) * each).rounded())) }
    nonisolated static let flag: UInt16 = 1 << 15

    private(set) var entries: [HandEntry] = []
    private(set) var version = 0
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var readOnly = false

    init(file: URL?) {
        self.file = file
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do { entries = try JSONDecoder().decode([HandEntry].self, from: Data(contentsOf: file)).sorted { $0.at < $1.at } } catch {
            let aside = file.deletingPathExtension().appendingPathExtension("bad-\(Int(Date().timeIntervalSince1970)).json")
            readOnly = (try? FileManager.default.moveItem(at: file, to: aside)) == nil
        }
    }

    @discardableResult func add(_ kind: HandDrink, sips: Int, ml: Int? = nil, word: String = "", at: Date) -> HandEntry {
        if kind == .sip, let i = entries.lastIndex(where: { $0.kind == .sip && ($0.inHealth ?? 0) == 0 && abs($0.at.timeIntervalSince(at)) < 60 && Calendar.current.isDate($0.at, inSameDayAs: at) }), entries[i].sips + sips <= Self.most { entries[i].sips += sips; keep(); return entries[i] }
        let e = HandEntry(at: at, kind: kind, sips: min(max(sips, 1), Self.most), ml: ml, word: word.isEmpty ? nil : word)
        entries.append(e); entries.sort { $0.at < $1.at }; keep(); return e
    }
    func change(_ id: UUID, _ edit: (inout HandEntry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        var e = entries[i]; edit(&e); e.sips = min(max(e.sips, 1), Self.most); e.ml = e.kind == .sip ? nil : Self.fits(e.ml ?? Self.ml(from: e.sips, of: e.kind))
        guard e != entries[i] else { return }
        entries[i] = e; entries.sort { $0.at < $1.at }; keep()
    }
    func settle(each: Double, bottle: Int) {
        guard entries.contains(where: { $0.kind != .sip && $0.ml == nil }) else { return }
        for i in entries.indices where entries[i].kind != .sip && entries[i].ml == nil { entries[i].ml = Self.ml(from: entries[i].sips, of: entries[i].kind, each: each, bottle: bottle) }
        keep()
    }
    func remove(_ id: UUID) { guard entries.contains(where: { $0.id == id }) else { return }; entries.removeAll { $0.id == id }; keep() }
    func on(_ day: Date, _ calendar: Calendar = .current) -> [HandEntry] { entries.filter { calendar.isDate($0.at, inSameDayAs: day) } }

    private func keep() {
        version += 1
        guard let file, !readOnly else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: file, options: .atomic)
    }

    var records: [SipRecord] { Self.records(entries) }
    static func records(_ entries: [HandEntry]) -> [SipRecord] {
        var used: [UInt32: UInt16] = [:], out: [SipRecord] = []
        for e in entries {
            let t = UInt32(clamping: Int(e.at.timeIntervalSince1970))
            for _ in 0..<e.sips { let n = used[t, default: 0]; guard n < 200 else { break }; out.append(SipRecord(t: t, liftMs: n, flags: flag)); used[t] = n + 1 }
        }
        return out
    }
}

extension SipRecord {
    nonisolated var isByHand: Bool { flags & HandLog.flag != 0 }
}

nonisolated struct SipMark: Equatable, Identifiable, Sendable {
    var id: UInt64, date: Date, sips: Int
    var coaster: UUID?
    var added: String?
    var ml = 0
}

extension DayMerge {
    nonisolated func marks(_ entries: [HandEntry]) -> [SipMark] {
        var names: [UInt32: [String]] = [:], ml: [UInt32: Int] = [:], extra: [UInt32: Int] = [:]
        for e in entries {
            let t = UInt32(clamping: Int(e.at.timeIntervalSince1970))
            if e.kind == .sip { extra[t, default: 0] += e.sips } else { names[t, default: []].append(e.name); ml[t, default: 0] += e.ml ?? 0 }
        }
        var out: [SipMark] = [], i = 0
        while i < sips.count {
            let t = sips[i].record.t, moment = sips[i...].prefix { $0.record.t == t }; i += moment.count
            let lifts = moment.filter { !$0.record.isByHand }, hand = moment.filter { $0.record.isByHand }
            for l in lifts { out.append(SipMark(id: l.id, date: l.date, sips: 1, coaster: l.coaster)) }
            let joins = lifts.isEmpty ? 0 : min(extra[t] ?? 0, hand.count), rest = hand.count - joins
            if joins > 0 { out[out.count - 1].sips += joins }
            if rest > 0, let first = hand.first { out.append(SipMark(id: first.id, date: first.date, sips: rest, added: names[t]?.joined(separator: " and "), ml: ml[t] ?? 0)) }
        }
        return out
    }
    nonisolated var byHand: Int { sips.count { $0.record.isByHand } }
}
