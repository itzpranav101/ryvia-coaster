import CoasterKit
import SwiftUI
import simd

nonisolated enum Hue {
    static func light(_ hue: Double, _ saturation: Double) -> SIMD3<Float> {
        let h = (hue - hue.rounded(.down)) * 6
        func part(_ k: Double) -> Float { let x = abs((h + k).truncatingRemainder(dividingBy: 6) - 3) - 1; return Float(pow(1 - saturation * (1 - min(max(x, 0), 1)), 2.6)) }
        return SIMD3(part(0), part(4), part(2))
    }
    static func light(_ hue: UInt8, _ saturation: UInt8) -> SIMD3<Float> { light(Double(hue) / 256, Double(saturation) / 255) }

    static func ink(_ hue: UInt8, _ saturation: UInt8 = 230, night: Bool = true) -> Color {
        let l = light(hue, saturation); func up(_ v: Float) -> Double { Double(pow(max(v, 0), 1 / 2.2)) }
        var c = SIMD3(up(l.x), up(l.y), up(l.z))
        if !night {
            let bright = 0.30 * c.x + 0.59 * c.y + 0.11 * c.z
            c *= min(1, 0.52 / max(bright, 0.01))
        }
        return Color(.sRGB, red: c.x, green: c.y, blue: c.z)
    }

    static func stage(_ leds: [RingModel.LED]) -> [SIMD3<Float>] {
        leds.map { led in
            guard led.level > 0 else { return .zero }
            let x = Float(led.level * 255 / 32), bright = x <= 1 ? pow(x, 0.85) : 1 + 0.5 * log2(x)
            return light(led.hue, led.saturation) * min(bright, 2.4)
        }
    }

    static func paint(_ hue: UInt8, _ saturation: UInt8 = 230) -> Color {
        let l = light(hue, saturation)
        var c = SIMD3<Double>(pow(Double(l.x), 1 / 2.2), pow(Double(l.y), 1 / 2.2), pow(Double(l.z), 1 / 2.2))
        let bright: Double = 0.30 * c.x + 0.59 * c.y + 0.11 * c.z, wanted: Double = 0.62 + (bright - 0.62) * 0.55
        if bright > wanted { c *= wanted / bright } else { c += (SIMD3(repeating: 1) - c) * ((wanted - bright) / max(1 - bright, 0.01)) * 0.8 }
        if saturation >= 150 { let grey = SIMD3<Double>(repeating: 0.30 * c.x + 0.59 * c.y + 0.11 * c.z); c += (grey - c) * 0.16 }
        if saturation < 46 { c = SIMD3(0.99, 0.97, 0.94) } else if saturation < 150, hue < 40 { c = c + (SIMD3(1, 0.86, 0.68) - c) * 0.6 }
        return Color(.sRGB, red: min(c.x, 1), green: min(c.y, 1), blue: min(c.z, 1))
    }

    static let names: [(until: Int, name: String)] = [
        (5, "Red"), (17, "Red orange"), (24, "Orange"), (33, "Amber"), (48, "Yellow"), (66, "Lime"), (100, "Green"), (116, "Mint"), (134, "Turquoise"),
        (146, "Sky"), (178, "Blue"), (194, "Indigo"), (206, "Violet"), (222, "Magenta"), (238, "Rose"), (250, "Crimson"), (256, "Red")]
    static func name(_ hue: UInt8, _ saturation: UInt8) -> String {
        if saturation < 46 { return "White" }
        if saturation < 150, hue < 40 { return "Warm white" }
        return names.first { Int(hue) < $0.until }?.name ?? "Red"
    }
}
