import CoasterKit
import Foundation
import SwiftUI

extension AppModel {
    var weekday: Int { (Calendar.current.component(.weekday, from: now) + 5) % 7 }

    func openHours(_ i: Int, on c: Coaster) {
        guard let plan = c.session.lightPlan else { return }
        let parts = WeekLight(plan.periods).parts
        guard parts.indices.contains(i) else { return }
        desk.hours = HoursDraft(base: plan.periods, wasOn: plan.isOn, old: i, part: parts[i], end: nil, isNew: false, ownLook: true, mine: parts[i].look, ownReminders: true, opened: parts[i], written: plan.periods)
        sheet = .hours; c.tryOn(parts[i].look, flowing: true); walkOn()
    }
    func addHours(on c: Coaster) {
        guard let plan = c.session.lightPlan else { return }
        Touch.settle()
        let base = plan.isOn ? plan.periods : [LightPeriod(startMinute: 0, look: .dark)]
        let free = LightPlan(isOn: true, periods: base).ribbon(day: weekday).filter { $0.isOff && !$0.isAllDay && $0.lasts >= 60 }.max { $0.lasts < $1.lasts }
        let part = free.map { DayPart(from: $0.begins, length: $0.lasts, look: .dark) } ?? DayPart(from: WeekLight(base).parts.isEmpty ? 9 * 60 : (Times.minute(of: now) / 60 + 1) % 24 * 60, length: WeekLight(base).parts.isEmpty ? 9 * 60 : 180, look: .dark)
        desk.hours = HoursDraft(base: base, wasOn: plan.isOn, old: nil, part: part, end: .from, isNew: true, ownLook: false)
        sheet = .hours; changeHours(on: c, walk: true) { _ in }
    }
    func changeHours(on c: Coaster, walk: Bool = false, _ edit: (inout DayPart) -> Void) {
        guard var h = desk.hours else { return }
        catchUp(&h, c)
        let before = h.part.look; edit(&h.part)
        if h.part.look != before { h.ownLook = true }
        if !h.ownLook, let i = LookIdea.fitting(from: h.part.from, length: h.part.length).first { h.part.look = i.look; if !h.ownReminders { h.part.calls.reminds = i.reminders } }
        let all = WeekLight(h.base).placing(h.part, over: h.old)
        h.isFull = all == nil; if let all, !h.isNew { h.written = all }
        desk.hours = h
        guard let all else { return }
        if !h.isNew { c.session.editLightPlan { $0.isOn = true; $0.periods = all } }
        let jumps = h.part.look.effect != before.effect
        c.tryOn(h.part.look, flowing: walk || jumps); if walk { walkOn() }
    }
    private func catchUp(_ h: inout HoursDraft, _ c: Coaster) {
        guard !h.isNew, let now = c.session.lightPlan?.periods, now != h.written else { return }
        h.base = now; h.written = now; h.old = WeekLight(now).parts.firstIndex { $0 == h.opened || $0 == h.part }
    }
    func finishHours(on c: Coaster) {
        if let h = desk.hours, h.isNew, let plan = c.session.lightPlan {
            guard let all = WeekLight(plan.isOn ? plan.periods : [LightPeriod(startMinute: 0, look: .dark)]).placing(h.part) else { desk.hours?.isFull = true; Touch.problem(); return }
            c.session.editLightPlan { $0.isOn = true; $0.periods = all }
        }
        leaveHours(on: c)
    }
    private func leaveHours(on c: Coaster) { c.session.flushLight(); desk.hours = nil; sheet = nil; Touch.done(); c.tryOn(nil, flowing: true) }
    func closeHours(on c: Coaster) {
        guard desk.hours != nil else { return }
        c.session.flushLight(); desk.hours = nil; c.tryOn(nil, flowing: true)
    }
    func removeHours(on c: Coaster) {
        guard var h = desk.hours else { return }
        catchUp(&h, c)
        if let i = h.old, let all = WeekLight(h.base).removing(i) { c.session.editLightPlan { $0.periods = all; if WeekLight(all).parts.isEmpty { $0.isOn = false; $0.alert = AlertLook() } } }
        leaveHours(on: c)
    }


    func use(_ idea: LightIdea) {
        guard let c = selected else { return }
        sheet = nil; Touch.done()
        if let plan = c.session.lightPlan, plan.isOn, plan.periods != idea.periods, !LightIdea.all.contains(where: { $0.periods == plan.periods }), plan.periods != desk.kept(for: c.id), !WeekLight(plan.periods).parts.isEmpty {
            desk.keep(plan.periods, for: c.id, as: desk.cameFromIdea(c.id) ? .changed : .own)
        }
        desk.setFromIdea(idea.periods != desk.kept(for: c.id), for: c.id)
        c.session.editLightPlan { $0.isOn = true; $0.periods = idea.periods }
        if page != .light { go(.light) } else { walkOn() }
    }
    func tryAlert(_ p: AlertPattern?, hue: UInt8 = 0, saturation: UInt8 = 230, on c: Coaster) { c.trial = p.map { AlertLook(pattern: $0, hue: hue, saturation: saturation, ownColour: true) } }
    func alert(on c: Coaster, _ edit: (inout AlertLook) -> Void) {
        let hue = (c.session.draft ?? c.session.deviceSettings)?.hue ?? c.record.hue
        c.session.editLightPlan {
            if !$0.isOn { $0.isOn = true; $0.periods = [LightPeriod(startMinute: 0, look: .gauge(hue: hue))] }
            edit(&$0.alert)
        }
    }
}
