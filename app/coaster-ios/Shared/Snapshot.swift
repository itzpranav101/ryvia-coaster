import Foundation

nonisolated struct CoasterSnapshot: Codable, Hashable, Identifiable, Sendable {
    enum Next: String, Codable, Sendable { case sip, alarm, timer }
    var id: UUID
    var name: String
    var hue: UInt8 = 140
    var saturation: UInt8 = 230
    var isOn = true
    var isReachable = true
    var isDue = false
    var sips = 0
    var goal = 16
    var lastSip: Date?
    var marks: [Date] = []
    var dayFrom: Date?
    var dayTo: Date?
    var next: Next?
    var nextAt: Date?
    var nextFrom: Date?
    var timerEnds: Date?
    var timerTotal: TimeInterval?
    var updated = Date()
}

nonisolated enum SharedStore {
    static let group = Bundle.main.object(forInfoDictionaryKey: "CoasterGroup") as? String ?? ""
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }
    static var coasters: [CoasterSnapshot] {
        get { defaults.data(forKey: "snapshots").flatMap { try? JSONDecoder().decode([CoasterSnapshot].self, from: $0) } ?? [] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "snapshots") }
    }
}
