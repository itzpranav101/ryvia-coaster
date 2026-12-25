import Foundation
import UserNotifications

nonisolated enum Install {
    static let ends: Date? = {
        guard let u = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: u),
              let a = d.range(of: Data("<plist".utf8)), let b = d.range(of: Data("</plist>".utf8)), a.lowerBound < b.upperBound,
              let p = try? PropertyListSerialization.propertyList(from: d.subdata(in: a.lowerBound..<b.upperBound), format: nil) as? [String: Any],
              let days = p["TimeToLive"] as? Int, days <= 7 else { return nil }
        return p["ExpirationDate"] as? Date
    }()
    static func remind() {
        let centre = UNUserNotificationCenter.current(); centre.removePendingNotificationRequests(withIdentifiers: ["install"])
        guard let ends, ends.timeIntervalSinceNow > 25 * 3600 else { return }
        let n = UNMutableNotificationContent()
        n.title = "Ryvia needs renewing by tomorrow"; n.body = "Connect your iPhone to your Mac and press Run in Xcode. Nothing is lost."; n.sound = .default
        centre.add(UNNotificationRequest(identifier: "install", content: n, trigger: UNTimeIntervalNotificationTrigger(timeInterval: ends.timeIntervalSinceNow - 24 * 3600, repeats: false)))
    }
}
