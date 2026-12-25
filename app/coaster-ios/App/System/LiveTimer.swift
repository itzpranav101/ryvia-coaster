import ActivityKit
import CoasterKit
import Foundation
import WidgetKit

enum WidgetRefresh { static func ask() { WidgetCenter.shared.reloadAllTimelines() } }

final class LiveTimer {
    private var shown: [UUID: Activity<TimerActivity>] = [:]
    private var states: [UUID: TimerActivity.ContentState] = [:]
    private var expected: [UUID: Date] = [:]
    static let ringing: TimeInterval = 180

    init() { for a in Activity<TimerActivity>.activities { shown[a.attributes.coaster] = a; states[a.attributes.coaster] = a.content.state } }

    func show(name: String, id: UUID, hue: UInt8, ends: Date, total: TimeInterval) {
        expected[id] = Now.date
        put(id, name, hue, .init(ends: ends.roundedToSecond, pausedAt: nil, total: total, ringing: false))
    }
    func follow(_ m: AppModel) {
        for id in Array(shown.keys) where m.coaster(id) == nil { end(id) }
        for c in m.coasters {
            guard let t = c.session.timer else {
                if let s = states[c.id], s.pausedAt == nil, m.now > s.ends.addingTimeInterval(Self.ringing) { end(c.id) }
                continue
            }
            guard !t.isIdle else {
                if shown[c.id] != nil, Now.date.timeIntervalSince(expected[c.id] ?? .distantPast) > 6 { end(c.id) }
                continue
            }
            expected[c.id] = nil
            let ends = (c.session.timerReceivedAt ?? m.now).addingTimeInterval(t.remaining)
            if t.phase == .running, m.now > ends.addingTimeInterval(Self.ringing) { end(c.id); continue }
            put(c.id, c.name, t.hue, .init(ends: ends.roundedToSecond, pausedAt: t.phase == .paused ? t.remaining : nil, total: t.total, ringing: t.phase == .ringing))
        }
    }
    func close(_ id: UUID) { if let s = states[id], s.ringing || s.ends < Now.date { end(id) } }

    private func put(_ id: UUID, _ name: String, _ hue: UInt8, _ s: TimerActivity.ContentState) {
        if let old = states[id], shown[id] != nil, old.ringing == s.ringing, old.pausedAt.map({ Int($0) }) == s.pausedAt.map({ Int($0) }), s.pausedAt != nil || s.ringing || abs(old.ends.timeIntervalSince(s.ends)) < 2 { return }
        states[id] = s
        let content = ActivityContent(state: s, staleDate: s.pausedAt != nil || s.ringing ? nil : s.ends)
        if let a = shown[id] { let send = SendableActivity(a); Task { await send.update(content) } }
        else if ActivityAuthorizationInfo().areActivitiesEnabled { shown[id] = try? Activity.request(attributes: TimerActivity(coaster: id, name: name, hue: hue), content: content) }
    }
    private func end(_ id: UUID) {
        states[id] = nil; expected[id] = nil
        guard let a = shown.removeValue(forKey: id) else { return }
        let send = SendableActivity(a); Task { await send.end() }
    }
}
nonisolated private struct SendableActivity: @unchecked Sendable {
    let a: Activity<TimerActivity>
    init(_ a: Activity<TimerActivity>) { self.a = a }
    func update(_ c: ActivityContent<TimerActivity.ContentState>) async { await a.update(c) }
    func end() async { await a.end(nil, dismissalPolicy: .immediate) }
}
