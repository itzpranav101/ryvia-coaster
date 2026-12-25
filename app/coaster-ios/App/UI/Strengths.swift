import CoasterKit
import SwiftUI
import UIKit

struct Strengths: View {
    let coaster: Coaster
    var body: some View {
        let c = coaster
        if let p = c.session.press {
            StrengthRow(title: "Brightness", note: "For all its light, in lamp mode too.", icon: "sun.max.fill", value: p.brightness, range: CoasterPress.brightnessRange, colours: c.glow.isEmpty ? nil : c.glow.map { Hue.paint($0.hue, $0.saturation) }) { v in
                c.session.editPress { $0.brightness = v }
            }
            StrengthRow(title: "Vibration", note: vibration(p), icon: "dot.radiowaves.left.and.right", value: p.vibration, range: CoasterPress.vibrationRange, felt: true) { v in
                c.session.editPress { $0.vibration = v }
            } ended: { c.feel(.vibration) }
            StrengthRow(title: "Chirp", note: p.isSilent ? "Off while silent mode is on." : p.chirp == 0 ? "It never chirps." : nil, icon: "speaker.wave.3.fill", value: p.chirp, range: CoasterPress.chirpRange) { v in
                c.session.editPress { $0.chirp = v }
            } ended: { c.feel(.chirp) }
            .disabled(p.isSilent)
        }
    }
    private func vibration(_ p: CoasterPress) -> String? {
        if p.vibration == 0 { return "It never vibrates." }
        return p.isSilent && p.vibration > CoasterPress.silentVibration ? "Silent mode keeps it at \(Int(CoasterPress.silentVibration).asPercent)." : nil
    }
}

extension Int { var asPercent: String { (Double(self) / 100).formatted(.percent.precision(.fractionLength(0))) } }

struct StrengthRow: View {
    let title: String; var note: String?
    let icon: String, value: UInt8, range: ClosedRange<UInt8>
    var colours: [Color]?
    var felt = false
    let changed: (UInt8) -> Void
    var ended: () -> Void = {}
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    @State private var pulled: Double?
    @State private var from = 0.0
    private static let height: CGFloat = 46

    var body: some View {
        let least = Double(range.lowerBound), share = pulled ?? (Double(value) - least) / (100 - least)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                RowTitle(title, note: note); Spacer(minLength: 12)
                Text(value == 0 ? "Off" : Int(value).asPercent).font(.system(.body, weight: .medium)).monospacedDigit().foregroundStyle(ink.full).contentTransition(.numericText(value: Double(value))).animation(.quick, value: value)
            }
            GeometryReader { g in
                let h = Self.height, way = max(g.size.width - h, 1), w = h + way * share
                ZStack(alignment: .leading) {
                    Capsule(style: .circular).fill(ink.full.opacity(ink.night ? 0.10 : 0.07)).overlay { Capsule(style: .circular).strokeBorder(LinearGradient(colors: [.white.opacity(ink.night ? 0.28 : 0.9), .white.opacity(0.06), .white.opacity(ink.night ? 0.12 : 0.5)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8) }
                    Capsule(style: .circular).fill(paint(share))
                        .overlay { Capsule(style: .circular).fill(LinearGradient(stops: [.init(color: .white.opacity(colours == nil ? 0.06 : 0.18), location: 0), .init(color: .white.opacity(0.02), location: 0.45), .init(color: .black.opacity(0.06), location: 1)], startPoint: .top, endPoint: .bottom)) }
                        .frame(width: w).opacity(value == 0 && pulled == nil ? 0 : 1)
                        .shadow(color: colours?.last?.opacity(ink.night ? 0.20 + 0.35 * share : 0.10 + 0.16 * share) ?? .clear, radius: colours == nil ? 0 : 6 + 9 * share, y: 1)
                    Image(systemName: value == 0 ? off : icon, variableValue: colours == nil ? max(share, 0.05) : nil)
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(value == 0 && pulled == nil ? ink.soft : colours == nil ? ink.page : .black.opacity(0.62))
                        .contentTransition(.symbolEffect(.replace)).frame(width: h, height: h)
                }
                .contentShape(.capsule)
                .gesture(SidePull { move in
                    if pulled == nil { from = share; Touch.prepare() }
                    let x = min(max(from + move / way, 0), 1); pulled = x; set(x)
                } ended: { withAnimation(.playful) { pulled = nil }; ended() })
                .simultaneousGesture(SpatialTapGesture().onEnded { t in withAnimation(.settle) { set(min(max((t.location.x - h / 2) / way, 0), 1)) }; ended() })
            }
            .frame(height: Self.height).scaleEffect(y: pulled == nil ? 1 : 1.10).animation(.playful, value: pulled == nil)
        }
        .opacity(enabled ? 1 : 0.42)
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue([value == 0 ? "Off" : Int(value).asPercent, note].compactMap(\.self).joined(separator: ". "))
        .accessibilityAdjustableAction { d in step(d == .increment ? 10 : -10); ended() }
    }
    private var off: String { icon.hasPrefix("speaker") ? "speaker.slash.fill" : icon }
    private func paint(_ share: Double) -> AnyShapeStyle {
        guard let c = colours, let one = c.first else { return AnyShapeStyle(ink.full.opacity(0.92)) }
        return AnyShapeStyle(LinearGradient(colors: c.count > 1 ? c : [one.mix(with: .black, by: 0.10), one, one.mix(with: .white, by: 0.16)], startPoint: .leading, endPoint: .trailing).opacity(0.45 + 0.55 * share))
    }
    private func set(_ share: Double) {
        let least = Double(range.lowerBound), n = UInt8(min(max(((least + share * (100 - least)) / 5).rounded() * 5, least), 100))
        guard n != value else { return }
        if felt { Touch.strength(Double(n) / 100) } else if n == 100 || n == range.lowerBound { Touch.detent(strong: true) } else { Touch.tick() }
        changed(n)
    }
    private func step(_ d: Int) { let n = UInt8(min(max(Int(value) + d, Int(range.lowerBound)), 100)); if n != value { changed(n) } }
}

struct SidePull: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    var ended: () -> Void
    init(moved: @escaping (CGFloat) -> Void, ended: @escaping () -> Void) { self.moved = moved; self.ended = ended }
    final class Judge: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return true }
            let v = p.velocity(in: p.view); return abs(v.x) > abs(v.y)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Judge { Judge() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer { let g = UIPanGestureRecognizer(); g.delegate = context.coordinator; g.maximumNumberOfTouches = 1; return g }
    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        switch g.state {
        case .began, .changed: moved(context.converter.localTranslation?.x ?? 0)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}
