import CoasterKit
import Foundation

nonisolated struct LookIdea: Identifiable, Equatable {
    let name: String, note: String
    let look: LightLook
    var reminders = true
    var id: String { name }

    enum Mood: CaseIterable { case night, morning, work, evening }

    private static func look(_ e: LightEffect, _ hue: UInt8, _ level: UInt8, saturation: UInt8 = 230, to: UInt8 = 0, _ s: LightSpeed = .calm) -> LightLook { LightLook(effect: e, hue: hue, saturation: saturation, level: level, hue2: to, speed: s) }

    static let showpieces: [LookIdea] = [
        .init(name: "Northern lights", note: "Green and violet curtains, drifting", look: look(.aurora, 100, 100, saturation: 240, to: 195, .normal)),
        .init(name: "Fireplace", note: "Flames that rise, fall and settle", look: look(.fire, 13, 100, saturation: 240, .normal)),
        .init(name: "Ocean", note: "Swells that meet and break", look: look(.ocean, 162, 100, to: 122, .normal)),
        .init(name: "Lava lamp", note: "Soft blobs that meet and part", look: look(.lava, 14, 100, saturation: 250, to: 200, .normal)),
        .init(name: "Night rain", note: "Drops that land and send out rings", look: look(.rain, 186, 100, saturation: 200, to: 140, .normal)),
        .init(name: "Summer storm", note: "Dark clouds, far golden lightning", look: look(.storm, 170, 100, saturation: 250, to: 28, .normal)),
    ]
    private static let more: [LookIdea] = [
        .init(name: "Polar night", note: "Rose and blue veils, very slow", look: look(.aurora, 232, 90, saturation: 235, to: 172)),
        .init(name: "Blue flame", note: "A cool fire", look: look(.fire, 158, 100, saturation: 235, .normal)),
        .init(name: "Moonlit sea", note: "Silver crests on a calm sea", look: look(.ocean, 172, 90, saturation: 190, to: 150)),
        .init(name: "Pink lava", note: "Pink blobs in deep violet", look: look(.lava, 240, 100, saturation: 235, to: 190)),
        .init(name: "Blossom rain", note: "Pink drops, one at a time", look: look(.rain, 200, 100, saturation: 215, to: 228)),
        .init(name: "Thunderstorm", note: "Soft lightning in violet clouds", look: look(.storm, 192, 100, saturation: 240, to: 150, .normal)),
    ]

    static let all: [Mood: [LookIdea]] = [
        .night: [
            .init(name: "Night light", note: "Dim and warm, enough to find your bottle", look: look(.steady, 16, 14, saturation: 215), reminders: false),
            .init(name: "Low fire", note: "Embers that hardly move", look: look(.ember, 8, 22), reminders: false),
            .init(name: "Starlight", note: "Single lights come and go", look: look(.stars, 156, 26, saturation: 170), reminders: false),
            .init(name: "Slow breath", note: "Deep red, breathing slowly", look: look(.breathe, 2, 18), reminders: false),
        ],
        .morning: [
            .init(name: "Sunrise", note: "Rose flowing into gold", look: look(.drift, 246, 85, to: 28)),
            .init(name: "Fresh white", note: "Clear and bright to wake up", look: look(.steady, 20, 100, saturation: 20)),
            .init(name: "Morning tide", note: "Warm waves round the ring", look: look(.wave, 24, 85)),
            .init(name: "First sips", note: "The ring fills as you drink", look: look(.progress, 110, 100)),
        ],
        .work: [
            .init(name: "Work light", note: "Clear white, nothing moves", look: look(.steady, 20, 100, saturation: 60)),
            .init(name: "Follow my sips", note: "The ring fills towards your goal", look: look(.progress, 140, 100)),
            .init(name: "Until the next sip", note: "The ring empties until it\u{2019}s time", look: look(.countdown, 122, 100)),
            .init(name: "Focus", note: "Blue, breathing slowly", look: look(.breathe, 150, 80)),
            .init(name: "Slow comet", note: "One light travels round", look: look(.comet, 128, 90)),
        ],
        .evening: [
            .init(name: "Sunset", note: "Orange flowing into violet", look: look(.drift, 14, 80, to: 208)),
            showpieces[1],
            showpieces[0],
            .init(name: "Cosy light", note: "Warm white, half bright", look: look(.steady, 20, 55, saturation: 125)),
            .init(name: "Rainbow", note: "Every colour, turning slowly", look: look(.rainbow, 0, 75)),
        ],
    ]

    static func lamps(at minute: Int) -> [LookIdea] {
        let m = Mood.allCases, now = m.firstIndex(of: mood(of: minute / 60 % 24))!
        let names = Set((showpieces + more).map(\.name))
        let rest = (0..<m.count).flatMap { all[m[(now + $0) % m.count]]! }.filter { $0.look.canBeLamp && !names.contains($0.name) }
        return showpieces + rest.filter { !$0.look.isLive } + more + rest.filter(\.look.isLive)
    }

    static func look(_ name: String) -> LightLook { every.first { $0.name == name }?.look ?? .dark }
    static func name(of look: LightLook) -> String? { every.first { $0.look == look }?.name }
    private static let every: [LookIdea] = showpieces + more + Mood.allCases.flatMap { all[$0]! }

    private static func mood(of hour: Int) -> Mood { switch hour { case 5..<9: .morning; case 9..<17: .work; case 17..<22: .evening; default: .night } }

    static func fitting(from: Int, length: Int) -> [LookIdea] {
        var minutes: [Mood: Int] = [:]
        for m in stride(from: from, to: from + max(length, 15), by: 15) { minutes[mood(of: m / 60 % 24), default: 0] += 15 }
        let order = Mood.allCases.filter { minutes[$0] != nil }.sorted { a, b in
            func weight(_ x: Mood) -> Double { Double(minutes[x]!) / (x == .morning ? 0.8 : 1) }
            return weight(a) > weight(b)
        }
        guard let first = order.first else { return [] }
        let rest = order.dropFirst().filter { minutes[$0]! >= 120 }
        if rest.isEmpty { return all[first]! }
        var out = Array(all[first]!.prefix(3))
        for m in rest { out += all[m]!.prefix(rest.count > 1 ? 1 : 2) }
        return out
    }
}
