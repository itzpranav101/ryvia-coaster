import CoreHaptics
import UIKit

enum Touch {
    private static let selection = UISelectionFeedbackGenerator()
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid), soft = UIImpactFeedbackGenerator(style: .soft), notice = UINotificationFeedbackGenerator()
    static func prepare() { selection.prepare(); rigid.prepare() }
    static func tick() { selection.selectionChanged(); selection.prepare() }
    static func detent(strong: Bool) { rigid.impactOccurred(intensity: strong ? 0.95 : 0.42); rigid.prepare() }
    static func settle() { soft.impactOccurred(intensity: 0.8) }
    static func press() { rigid.impactOccurred(intensity: 1); Task { try? await Task.sleep(for: .milliseconds(85)); soft.impactOccurred(intensity: 0.55) } }
    static func hush() { soft.impactOccurred(intensity: 0.5); Task { for _ in 0..<2 { try? await Task.sleep(for: .milliseconds(140)); soft.impactOccurred(intensity: 0.5) } } }
    static func strength(_ v: Double) { rigid.impactOccurred(intensity: 0.15 + 0.85 * v); rigid.prepare() }
    static func shake(_ v: Double) {
        guard v > 0 else { return }
        if engine == nil, CHHapticEngine.capabilitiesForHardware().supportsHaptics { engine = try? CHHapticEngine() }
        guard let engine, (try? engine.start()) != nil, let p = try? CHHapticPattern(events: [CHHapticEvent(eventType: .hapticContinuous, parameters: [.init(parameterID: .hapticIntensity, value: Float(0.2 + 0.8 * v)), .init(parameterID: .hapticSharpness, value: 0.35)], relativeTime: 0, duration: 0.25)], parameters: []),
              let one = try? engine.makePlayer(with: p) else { return }
        try? one.start(atTime: 0)
    }
    static func done() { notice.notificationOccurred(.success) }
    static func problem() { notice.notificationOccurred(.warning) }

    private static var engine: CHHapticEngine?
    private static var film: CHHapticPatternPlayer?
    static func prepareFilm() {
        film = nil
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        engine = try? CHHapticEngine(); try? engine?.start()
        func beat(_ t: Double, _ strong: Float, _ sharp: Float, _ long: Double = 0) -> CHHapticEvent {
            CHHapticEvent(eventType: long > 0 ? .hapticContinuous : .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: strong), .init(parameterID: .hapticSharpness, value: sharp)] + (long > 0 ? [.init(parameterID: .decayTime, value: Float(long)), .init(parameterID: .sustained, value: 0)] : []), relativeTime: t, duration: long)
        }
        let touch = OpeningFilm.touch, light = OpeningFilm.light
        var events = [beat(touch, 1.0, 0.45), beat(touch + 0.02, 0.5, 0.08, 0.7), beat(touch + 0.82, 0.38, 0.6), beat(light, 0.85, 0.25), beat(7.45, 0.55, 0.2)]
        events += (1..<8).map { beat(light + 0.30 * Double($0) / 7, 0.20 + 0.03 * Float($0), 0.35) }
        events += (0..<8).map { beat(5.85 + 0.62 * Double($0) / 7, 0.14 + 0.025 * Float($0), 0.3) }
        film = (try? CHHapticPattern(events: events, parameters: [])).flatMap { try? engine?.makePlayer(with: $0) }
    }
    static func startFilm() { try? film?.start(atTime: CHHapticTimeImmediate) }
    static func endFilm() { try? film?.stop(atTime: CHHapticTimeImmediate); film = nil }
    static func bootHum() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        engine = try? CHHapticEngine(); try? engine?.start()
        var events = (0..<8).map { i in
            CHHapticEvent(eventType: .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: 0.18 + 0.05 * Float(i)), .init(parameterID: .hapticSharpness, value: 0.25 + 0.05 * Float(i))], relativeTime: 0.62 + 0.095 * Double(i))
        }
        events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [.init(parameterID: .hapticIntensity, value: 0.85), .init(parameterID: .hapticSharpness, value: 0.3)], relativeTime: 1.46))
        if let p = try? CHHapticPattern(events: events, parameters: []) { try? engine?.makePlayer(with: p).start(atTime: CHHapticTimeImmediate) }
    }
}
