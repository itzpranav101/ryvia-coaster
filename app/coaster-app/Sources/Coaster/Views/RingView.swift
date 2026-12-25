import SwiftUI
import CoasterKit

struct RingView: View {
    let leds: [RingModel.LED]
    @Environment(\.colorScheme) private var colorScheme

    private static let halfWidth = 55.5, seatRadius = 39.0
    private static let power = 2.9
    private static let outline: [(x: Double, y: Double)] = stride(from: 0.0, to: 360, by: 3).map { degrees in
        let c = cos(degrees * .pi / 180), s = sin(degrees * .pi / 180)
        return (halfWidth * copysign(pow(abs(c), 2 / power), c), halfWidth * copysign(pow(abs(s), 2 / power), s))
    }
    private static let exits: [(x: Double, y: Double)] = RingModel.ledPositions.map { p in
        var nx = copysign(pow(abs(p.x), power - 1), p.x), ny = copysign(pow(abs(p.y), power - 1), p.y)
        let length = hypot(nx, ny)
        nx /= length; ny /= length
        var d = 0.0
        while pow(abs(p.x + d * nx), power) + pow(abs(p.y + d * ny), power) < pow(halfWidth, power) { d += 0.1 }
        return (p.x + d * nx, p.y + d * ny)
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let mm = side * 0.41 / Self.halfWidth

            func point(_ p: (x: Double, y: Double)) -> CGPoint { CGPoint(x: center.x + p.x * mm, y: center.y - p.y * mm) }
            func circle(_ c: CGPoint, _ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)) }
            func color(_ led: RingModel.LED) -> Color {
                Color(hue: led.hue, saturation: led.saturation, brightness: 1)
            }
            func glow(_ led: RingModel.LED) -> Double { led.level <= 0 ? 0 : pow(min(led.level * 3.3, 1), 0.6) }

            context.drawLayer { layer in
                layer.addFilter(.blur(radius: side * 0.026))
                for (i, led) in leds.enumerated() where led.level > 0 {
                    layer.fill(circle(point(Self.exits[i]), side * 0.055),
                               with: .color(color(led).opacity(glow(led) * (colorScheme == .dark ? 0.9 : 0.7))))
                }
            }

            var body = Path()
            body.addLines(Self.outline.map(point))
            body.closeSubpath()
            let top = colorScheme == .dark ? Color(white: 0.24) : Color(white: 0.99)
            let bottom = colorScheme == .dark ? Color(white: 0.15) : Color(white: 0.90)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.18), radius: side * 0.02, y: side * 0.008))
                layer.fill(body, with: .linearGradient(Gradient(colors: [top, bottom]),
                                                       startPoint: point((0, Self.halfWidth)), endPoint: point((0, -Self.halfWidth))))
            }
            context.stroke(body, with: .color(.primary.opacity(0.10)), lineWidth: 1)
            context.stroke(circle(center, Self.seatRadius * mm), with: .color(.primary.opacity(0.07)), lineWidth: 1)

            let button = point((0, -53)), usb = point((0, 53))
            context.fill(Path(roundedRect: CGRect(x: button.x - side * 0.035, y: button.y - side * 0.008,
                                                  width: side * 0.07, height: side * 0.016), cornerRadius: side * 0.008),
                         with: .color(.primary.opacity(0.22)))
            context.fill(Path(roundedRect: CGRect(x: usb.x - side * 0.026, y: usb.y - side * 0.008,
                                                  width: side * 0.052, height: side * 0.016), cornerRadius: side * 0.006),
                         with: .color(.primary.opacity(0.22)))

            for (i, led) in leds.enumerated() {
                let dot = circle(point(RingModel.ledPositions[i]), side * 0.0155)
                if led.level > 0 {
                    context.fill(dot, with: .color(color(led).opacity(0.22 + 0.78 * glow(led))))
                    if colorScheme == .light { context.stroke(dot, with: .color(.primary.opacity(0.12)), lineWidth: 0.75) }
                } else {
                    context.fill(dot, with: .color(.primary.opacity(0.13)))
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

struct LiveRing<Center: View>: View {
    let session: CoasterSession
    @ViewBuilder var center: () -> Center

    var body: some View {
        let light = session.lightNow, dims = light?.dimmer.isMoving == true
        let animated = (session.status?.reminding ?? false) || session.isCelebrating(at: Date()) || dims || (session.isLamp && !isStill(light))
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated)) { timeline in
            ZStack {
                RingView(leds: frame(at: timeline.date))
                center()
            }
        }
    }

    private func isStill(_ light: LightNow?) -> Bool { light.map { $0.source == .live && $0.look.effect == .steady } ?? true }

    private func frame(at date: Date) -> [RingModel.LED] {
        let light = session.lightNow, moment = session.coasterMs(at: date) ?? light.map { Double($0.coasterMs) } ?? 0
        if session.isLamp, let light {
            return LightEngine.frame(light, at: isStill(light) && !light.dimmer.isMoving ? Double(light.changedAtMs) + 5000 : moment)
        }
        guard let status = session.status, let settings = session.draft ?? session.deviceSettings else {
            return Array(repeating: .off, count: CoasterProtocol.ledCount)
        }
        return RingModel.frame(status: status, settings: settings,
                               celebrating: session.isCelebrating(at: date),
                               time: date.timeIntervalSinceReferenceDate,
                               brightness: light?.dimmer.percent(at: moment) ?? 100)
    }
}

@MainActor
func ringCaption(for session: CoasterSession, at date: Date) -> String {
    guard let status = session.status, let settings = session.draft ?? session.deviceSettings else { return "Ring off" }
    if session.isLamp { return session.lightNow?.source.isAlert == true ? "Ring is calling: a timer or an alarm" : "Ring is a lamp" }
    switch RingModel.scene(status: status, settings: settings, celebrating: session.isCelebrating(at: date)) {
    case .off: return "Ring off while you're away"
    case .reminder: return "Ring is breathing: time for a sip"
    case .celebration: return "Ring is celebrating: goal reached"
    case .gauge:
        let lit = RingModel.litCount(drinks: Int(status.drinksToday), goal: Int(settings.goalSips))
        return "Ring shows progress: \(lit) of \(CoasterProtocol.ledCount) lights"
    }
}
