import CoasterKit
import Foundation
import Observation

@Observable final class LightDesk {
    var hours: HoursDraft?
    var shot = 0

    func keep(_ p: [LightPeriod], for c: UUID, as slot: Kept = .own) { UserDefaults.standard.set(LightPlan(isOn: true, periods: p).encoded(), forKey: "\(slot.rawValue)-\(c)") }
    enum Kept: String { case own = "own-plan", changed = "last-plan" }
    func cameFromIdea(_ c: UUID) -> Bool { UserDefaults.standard.bool(forKey: "plan-from-idea-\(c)") }
    func setFromIdea(_ on: Bool, for c: UUID) { UserDefaults.standard.set(on, forKey: "plan-from-idea-\(c)") }
    func kept(for c: UUID, as slot: Kept = .own) -> [LightPeriod]? { UserDefaults.standard.data(forKey: "\(slot.rawValue)-\(c)").flatMap { try? LightPlan(data: $0) }?.periods }
}

nonisolated struct HoursDraft: Equatable {
    enum End { case from, to }
    var base: [LightPeriod]
    let wasOn: Bool
    var old: Int?
    var part: DayPart
    var end: End?
    let isNew: Bool
    var ownLook: Bool
    var mine: LightLook?
    var ownReminders = false
    var opened: DayPart?
    var written: [LightPeriod]?
    var isFull = false
}

nonisolated struct LightIdea: Identifiable {
    let name: String, note: String
    let periods: [LightPeriod]
    var id: String { name }

    static let warmWhite = LightLook(effect: .steady, hue: 20, saturation: 110, level: 100)
    private static func look(_ e: LightEffect, _ hue: UInt8, _ level: UInt8 = 100, to: UInt8 = 0, _ s: LightSpeed = .calm) -> LightLook { LightLook(effect: e, hue: hue, saturation: 230, level: level, hue2: to, speed: s) }
    private static func at(_ h: Int, m: Int = 0, reminders: Bool = true, look l: LightLook) -> LightPeriod { LightPeriod(startMinute: UInt16(h * 60 + m), remindersOn: reminders, look: l) }

    static let all: [LightIdea] = [
        .init(name: "Work day", note: "Blue from \(Times.clock(minute: 540)) to \(Times.clock(minute: 1080)), amber in the evening, dark from \(Times.clock(minute: 1380)). Drink reminders only while it\u{2019}s light.", periods: [at(9, look: look(.steady, 148)), at(18, look: look(.steady, 26)), at(23, reminders: false, look: .dark)]),
        .init(name: "Always warm white", note: "One steady light, day and night. It only changes for a reminder, a timer or an alarm.", periods: [at(0, look: warmWhite)]),
        .init(name: "Follow my sips", note: "The ring fills as you drink towards your goal. Dark and quiet from \(Times.clock(minute: 1380)).", periods: [at(7, look: LookIdea.look("Follow my sips")), at(23, reminders: false, look: .dark)]),
        .init(name: "Counting down", note: "The ring empties until your next sip is due. Dark and quiet from \(Times.clock(minute: 1320)).", periods: [at(8, look: LookIdea.look("Until the next sip")), at(22, reminders: false, look: .dark)]),
        .init(name: "Sun to ember", note: "Sunrise colours, clear white for work, a sunset, then a low fire. Drink reminders from \(Times.clock(minute: 540)) to \(Times.clock(minute: 1230)).", periods: [at(6, m: 30, reminders: false, look: LookIdea.look("Sunrise")), at(9, look: LookIdea.look("Work light")), at(17, look: LookIdea.look("Sunset")), at(20, m: 30, reminders: false, look: LookIdea.look("Fireside")), at(23, m: 30, reminders: false, look: .dark)]),
        .init(name: "Northern night", note: "Your sips by day, green and violet drifting into each other after dark. Quiet from \(Times.clock(minute: 1410)).", periods: [at(8, look: LookIdea.look("First sips")), at(18, look: LookIdea.look("Northern lights")), at(23, m: 30, reminders: false, look: .dark)]),
    ]
}

nonisolated extension LightEffect {
    var word: String {
        switch self { case .dark: "Off"; case .steady: "Steady"; case .breathe: "Breathe"; case .wave: "Wave"; case .comet: "Comet"; case .stars: "Stars"; case .drift: "Two colours"; case .aurora: "Northern lights"; case .fire: "Fire"; case .ocean: "Ocean"; case .lava: "Lava lamp"; case .rain: "Rain"; case .storm: "Storm"; case .rainbow: "Rainbow"; case .ember: "Ember"; case .progress: "Sips"; case .countdown: "Countdown" }
    }
    var meaning: String {
        switch self {
        case .dark: "No light until something is due"
        case .steady: "One calm colour"
        case .breathe: "Swells and fades slowly"
        case .progress: "Fills with every sip towards your goal"
        case .countdown: "Empties until the next sip or alarm"
        case .drift: "Two colours flowing round the ring"
        case .ember: "A slow, uneven glow like a fire"
        case .wave: "A soft tide that rolls round the ring"
        case .comet: "One light with a long tail travels round"
        case .stars: "Single lights come and go"
        case .rainbow: "Every colour at once, turning slowly"
        case .aurora: "Curtains of light drifting over each other"
        case .fire: "Flames that rise, fall and settle"
        case .ocean: "Swells that meet, break and sink back"
        case .lava: "Big soft blobs that meet and part"
        case .rain: "Drops that fall and spread in rings"
        case .storm: "Dark clouds with lightning far away"
        }
    }
    static let choices: [LightEffect] = [.steady, .breathe, .aurora, .fire, .ocean, .lava, .rain, .storm, .wave, .comet, .stars, .drift, .rainbow, .ember, .progress, .countdown]
    var moves: Bool { ![.dark, .steady, .progress, .countdown].contains(self) }
    var hasTwoColours: Bool { [.drift, .aurora, .ocean, .lava, .rain, .storm].contains(self) }
    var isScene: Bool { [.aurora, .fire, .ocean, .lava, .rain, .storm].contains(self) }
}
nonisolated extension LightLook {
    mutating func turn(into e: LightEffect, fallback: UInt8) {
        if e != .dark, isDark { hue = fallback; saturation = 230; level = 100 }
        if e.isScene, e != effect, let i = LookIdea.showpieces.first(where: { $0.look.effect == e })?.look { hue = i.hue; saturation = i.saturation; hue2 = i.hue2; speed = i.speed }
        effect = e
        if e == .drift, abs(Int(hue2) - Int(hue)) < 6 { hue2 = hue &+ 42 }
    }
}
nonisolated extension AlertPattern {
    var word: String { switch self { case .breathe: "Breathe"; case .flash: "Flash"; case .orbit: "Orbit"; case .ripple: "Ripple" } }
}
