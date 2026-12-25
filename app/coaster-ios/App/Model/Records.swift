import CoasterKit
import Foundation
import Security

nonisolated struct CoasterRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var bluetooth: UUID?
    var name = "Coaster"
    var hue: UInt8 = 150
    var isDemo = false
    var hasRelayKey = false
    var relay: String?
    var isSetUp: Bool?
    var added = Date()
}

nonisolated struct Preferences: Codable, Equatable {
    enum Appearance: String, Codable, CaseIterable { case automatic, light, dark }
    var appearance = Appearance.automatic
    var wakeMinute = 8 * 60
    var sleepMinute = 23 * 60
    var bedMinute: Int { sleepMinute <= wakeMinute ? sleepMinute + 1440 : sleepMinute }
    var smartPace = false
    var phoneReminders = true
    var often: Int?
    var health = false
    var timerRingsPhone = false
    var bottleMl = 750
    var refills: [Date] = []
    var drinkMl: [String: Int] = [:]
    var goal: Int?
    var goalOwed: Set<UUID> = []
    var onboarded = false
    var demo = false
    var relayHost = "", relayPort = 8883, relayUser = ""

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self); let e = Preferences()
        func get<T: Decodable>(_ k: CodingKeys, _ or: T) -> T { (try? c.decodeIfPresent(T.self, forKey: k)) ?? or }
        appearance = get(.appearance, e.appearance); wakeMinute = get(.wakeMinute, e.wakeMinute); sleepMinute = get(.sleepMinute, e.sleepMinute)
        smartPace = get(.smartPace, e.smartPace); phoneReminders = get(.phoneReminders, e.phoneReminders); health = get(.health, e.health); timerRingsPhone = get(.timerRingsPhone, e.timerRingsPhone)
        bottleMl = get(.bottleMl, e.bottleMl); refills = get(.refills, e.refills); drinkMl = get(.drinkMl, e.drinkMl); goal = (try? c.decodeIfPresent(Int.self, forKey: .goal)) ?? nil; often = (try? c.decodeIfPresent(Int.self, forKey: .often)) ?? nil; goalOwed = get(.goalOwed, e.goalOwed); onboarded = get(.onboarded, e.onboarded); demo = get(.demo, e.demo)
        relayHost = get(.relayHost, e.relayHost); relayPort = get(.relayPort, e.relayPort); relayUser = get(.relayUser, e.relayUser)
    }
}

nonisolated enum Vault {
    private static func query(_ name: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.smartcoaster.phone", kSecAttrAccount: name] }
    static func read(_ name: String) -> Data? {
        var q = query(name); q[kSecReturnData] = true; q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    @discardableResult static func write(_ data: Data?, _ name: String) -> Bool {
        SecItemDelete(query(name) as CFDictionary)
        guard let data else { return true }
        var q = query(name); q[kSecValueData] = data; q[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
}
