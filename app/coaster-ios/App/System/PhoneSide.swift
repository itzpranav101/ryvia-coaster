import CoasterKit
import Foundation
import UIKit
import UserNotifications

final class PhoneSide {
    private var lastSnapshot = SharedStore.coasters
    private let live = LiveTimer()
    private let water = WaterDiary()


    @discardableResult func askForNotifications() async -> Bool { (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false }
    func mayNotify() async -> Bool? {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus { case .notDetermined: nil; case .denied: false; default: true }
    }
    func reminder(from c: Coaster, wanted: Bool) {
        guard wanted, c.reach == .near, UIApplication.shared.applicationState != .active else { return }
        let n = UNMutableNotificationContent()
        n.title = "Time for a sip"; n.body = "\(c.name) is glowing for you."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "sip", content: n, trigger: nil))
    }
    func clearReminder(_ all: [Coaster]) {
        guard !all.contains(where: { $0.reach == .near && $0.session.status?.reminding == true }) else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["sip"])
    }


    let alarm = PhoneAlarm()
    func timerStarted(on c: Coaster, seconds: TimeInterval, hue: UInt8) { live.show(name: c.name, id: c.id, hue: hue, ends: Now.date.addingTimeInterval(seconds), total: seconds) }
    func heard(_ t: CoasterTimer, on c: Coaster, ring: Bool) {
        switch t.phase {
        case .running where ring: alarm.ring(for: c.id, at: (c.session.timerReceivedAt ?? Now.date).addingTimeInterval(t.remaining), name: c.name, hue: t.hue)
        case .ringing where ring: break
        default: alarm.clear(c.id)
        }
    }
    func closeCard(_ id: UUID) { live.close(id) }


    var healthAllowed: Bool? { water.allowed }
    var hasHealth: Bool { water.isAvailable }
    func askForHealth() async -> Bool { await water.ask() }
    func takeBack(_ e: HandEntry) { water.takeBack(e) }


    func follow(_ m: AppModel) {
        let now = m.now
        let list = m.coasters.map { c -> CoasterSnapshot in
            var s = CoasterSnapshot(id: c.id, name: c.name)
            s.hue = c.accent.hue; s.saturation = c.accent.saturation; s.isOn = c.isOn; s.isReachable = c.isReachable
            s.sips = m.today.total; s.goal = m.goal; s.lastSip = m.today.sips.last?.date; s.marks = m.today.marks(m.handToday).suffix(60).map(\.date.roundedToSecond); s.dayFrom = m.wake.roundedToSecond; s.dayTo = m.sleep.roundedToSecond
            s.isDue = c.session.status?.reminding == true
            if !c.isReachable, let old = lastSnapshot.first(where: { $0.id == c.id }) { s.next = old.next; s.nextAt = old.nextAt; s.nextFrom = old.nextFrom; s.hue = old.hue; s.saturation = old.saturation; s.isOn = old.isOn }
            else if let e = c.session.nextEvent(at: now) { s.next = e.kind == .alarm ? .alarm : e.kind == .timer ? .timer : .sip; s.nextAt = e.date.roundedToSecond; s.nextFrom = e.start.roundedToSecond }
            if let t = c.session.timer, t.phase == .running, let left = c.session.timerRemaining(at: now) { s.timerEnds = now.addingTimeInterval(left).roundedToSecond; s.timerTotal = t.total }
            s.updated = .distantPast
            return s
        }
        if !Self.same(list, lastSnapshot) {
            lastSnapshot = list
            SharedStore.coasters = list.map { var s = $0; s.updated = now; return s }
            WidgetRefresh.ask()
        }
        live.follow(m)
        if m.preferences.health, !m.preferences.demo { water.follow(m) }
    }
    private static func same(_ a: [CoasterSnapshot], _ b: [CoasterSnapshot]) -> Bool {
        guard a.count == b.count else { return false }
        func near(_ x: Date?, _ y: Date?) -> Bool { switch (x, y) { case (nil, nil): true; case let (x?, y?): abs(x.timeIntervalSince(y)) <= 2; default: false } }
        return zip(a, b).allSatisfy { x, y in
            var p = x, q = y; for k in [\CoasterSnapshot.nextAt, \.nextFrom, \.timerEnds] { guard near(x[keyPath: k], y[keyPath: k]) else { return false }; p[keyPath: k] = nil; q[keyPath: k] = nil }
            return p == q
        }
    }
}
extension Date { var roundedToSecond: Date { Date(timeIntervalSince1970: timeIntervalSince1970.rounded()) } }
