import CoasterKit
import Foundation

public struct SipEstimate: Equatable, Sendable {
    public enum Confidence: String, CaseIterable, Sendable {
        case assumed
        case learning
        case learned
    }
    public var mlPerSip: Double
    public var confidence: Confidence
    public var refillsUsed: Int

    public init(mlPerSip: Double, confidence: Confidence, refillsUsed: Int) {
        self.mlPerSip = mlPerSip; self.confidence = confidence; self.refillsUsed = refillsUsed
    }
}

public enum SipSize {
    public static let assumedMl = 50.0
    static let plausibleMl = 5.0...150.0

    public static func estimate(capacityMl: Double, refills: [Date], sips: [SipRecord], now: Date) -> SipEstimate {
        guard capacityMl.isFinite, capacityMl > 0 else { return SipEstimate(mlPerSip: assumedMl, confidence: .assumed, refillsUsed: 0) }
        let assumed = min(assumedMl, capacityMl)

        let taps = refills.filter { $0 <= now && $0 > now.addingTimeInterval(-60 * 86_400) }.sorted()
        let times = sips.countable.map(\.date)
        var next = 0
        var bottles: [Double] = []
        for (from, to) in zip(taps, taps.dropFirst()) {
            while next < times.count, times[next] <= from { next += 1 }
            let first = next
            while next < times.count, times[next] <= to { next += 1 }
            guard next > first, to.timeIntervalSince(from) <= 2 * 86_400,
                  plausibleMl.contains(capacityMl / Double(next - first)) else { continue }
            bottles.append(Double(next - first))
        }
        bottles = bottles.suffix(12)
        guard !bottles.isEmpty else { return SipEstimate(mlPerSip: assumed, confidence: .assumed, refillsUsed: 0) }

        let typical = median(bottles)
        let agreeing = bottles.filter { abs($0 - typical) <= max(typical * 0.35, 1) }.count
        let learned = bottles.count >= 4 && Double(agreeing) >= Double(bottles.count) * 0.6
        let trust = learned ? 1 : Double(bottles.count) / Double(bottles.count + 1)
        return SipEstimate(mlPerSip: trust * capacityMl / typical + (1 - trust) * assumed,
                           confidence: learned ? .learned : .learning, refillsUsed: bottles.count)
    }
}

func median(_ values: [Double]) -> Double {
    guard !values.isEmpty else { return 0 }
    let s = values.sorted(), mid = s.count / 2
    return s.count % 2 == 1 ? s[mid] : (s[mid - 1] + s[mid]) / 2
}
