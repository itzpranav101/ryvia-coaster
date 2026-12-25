import CoasterKit
import CoasterSmart
import Foundation
import HealthKit

final class WaterDiary {
    private let store = HKHealthStore(), type = HKQuantityType(.dietaryWater)
    private var marks: [String: Date] { get { UserDefaults.standard.dictionary(forKey: "healthUpTo") as? [String: Date] ?? [:] } set { UserDefaults.standard.set(newValue, forKey: "healthUpTo") } }
    private var since: Date { get { UserDefaults.standard.object(forKey: "healthSince") as? Date ?? Now.date } set { UserDefaults.standard.set(newValue, forKey: "healthSince") } }
    private var busy = false

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    var allowed: Bool? { switch store.authorizationStatus(for: type) { case .sharingAuthorized: true; case .sharingDenied: false; default: nil } }
    var isAllowed: Bool { isAvailable && store.authorizationStatus(for: type) == .sharingAuthorized }
    func ask() async -> Bool {
        guard isAvailable else { return false }
        try? await store.requestAuthorization(toShare: [type], read: [])
        guard isAllowed else { return false }
        since = Now.date; marks = [:]; return true
    }
    private var gone: [String] { get { UserDefaults.standard.stringArray(forKey: "healthGone") ?? [] } set { UserDefaults.standard.set(newValue, forKey: "healthGone") } }
    func takeBack(_ e: HandEntry) { gone.append(e.id.uuidString) }
    private func byHand(_ m: AppModel) -> Bool {
        let new = m.sheet == .drinks && !m.isAway ? [] : m.hand.entries.filter { $0.kind.isWater && ($0.inHealth.map { $0 == 0 } ?? ($0.at > since)) }
        let again = Set(new.map(\.id.uuidString)), old = gone.filter { !again.contains($0) }
        if old.count < gone.count { gone = old }
        guard !old.isEmpty || !new.isEmpty, isAllowed else { return false }
        let ml = new.map { e in e.ml.map(Double.init) ?? Double(e.sips) * m.mlPerSip }
        let samples = zip(new, ml).map { e, ml in HKQuantitySample(type: type, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: ml), start: e.at, end: e.at, metadata: [HKMetadataKeyWasUserEntered: true, HKMetadataKeyExternalUUID: e.id.uuidString, HKMetadataKeySyncIdentifier: e.id.uuidString, HKMetadataKeySyncVersion: Int(Date().timeIntervalSince1970 * 1000)]) }
        busy = true
        Task {
            if !old.isEmpty, (try? await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: old))) != nil { gone.removeAll(where: old.contains) }
            if !samples.isEmpty, (try? await store.save(samples)) != nil {
                for (e, ml) in zip(new, ml) {
                    guard let n = m.hand.entries.first(where: { $0.id == e.id }) else { gone.append(e.id.uuidString); continue }
                    m.hand.change(e.id) { $0.inHealth = n.sips == e.sips && n.ml == e.ml && n.at == e.at ? ml : 0 }
                }
            }
            busy = false
        }
        return true
    }
    func follow(_ m: AppModel) {
        guard !busy, !byHand(m) else { return }
        let new = m.coasters.compactMap { c -> (UUID, [Date])? in
            let from = marks[c.id.uuidString] ?? since, sips = c.session.history.counted.map(\.date).filter { $0 > from }
            return sips.isEmpty ? nil : (c.id, sips)
        }
        guard !new.isEmpty, isAllowed else { return }
        let ml = m.mlPerSip
        let samples = new.flatMap(\.1).map { HKQuantitySample(type: type, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: ml), start: $0, end: $0, metadata: [HKMetadataKeyWasUserEntered: false]) }
        busy = true
        Task {
            if (try? await store.save(samples)) != nil { for (id, dates) in new { marks[id.uuidString] = dates.max() } }
            busy = false
        }
    }
}
