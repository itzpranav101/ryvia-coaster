import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}
func gradient(_ colors: [CGColor], _ stops: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops)!
}

let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0, 0, 0, 0.35))
ctx.addPath(platePath)
ctx.setFillColor(rgb(0.05, 0.08, 0.14))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(platePath)
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0.10, 0.16, 0.27), rgb(0.03, 0.05, 0.10)], [0, 1]),
                       start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

let center = CGPoint(x: 512, y: 512)
let discRadius: CGFloat = 268
let ringRadius: CGFloat = 292

var angles: [Double] = []
for k in 0..<32 {
    let a = Double(k) * 11.25
    if a == 0 || a == 90 || a == 168.75 || a == 180 || a == 191.25 { continue }
    angles.append(a)
}
func ledPoint(_ angle: Double, _ radius: CGFloat) -> CGPoint {
    let t = (angle + 180) * Double.pi / 180
    return CGPoint(x: center.x + radius * CGFloat(cos(t)), y: center.y + radius * CGFloat(sin(t)))
}
func ledColor(_ i: Int, _ alpha: CGFloat) -> CGColor {
    let f = CGFloat(i) / CGFloat(angles.count - 1)
    return rgb(0.10 + 0.10 * f, 0.92 - 0.30 * f, 1.0, alpha)
}

for (i, a) in angles.enumerated() {
    let p = ledPoint(a, ringRadius + 14)
    ctx.drawRadialGradient(gradient([ledColor(i, 0.55), ledColor(i, 0)], [0, 1]),
                           startCenter: p, startRadius: 0, endCenter: p, endRadius: 120, options: [])
}

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0, 0, 0, 0.55))
ctx.setFillColor(rgb(0.93, 0.95, 0.97))
ctx.fillEllipse(in: CGRect(x: center.x - discRadius, y: center.y - discRadius, width: discRadius * 2, height: discRadius * 2))
ctx.restoreGState()
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: center.x - discRadius, y: center.y - discRadius, width: discRadius * 2, height: discRadius * 2))
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(1, 1, 1), rgb(0.80, 0.84, 0.89)], [0, 1]),
                       start: CGPoint(x: 512, y: 512 + discRadius), end: CGPoint(x: 512, y: 512 - discRadius), options: [])
ctx.restoreGState()

ctx.setStrokeColor(rgb(0.55, 0.62, 0.70, 0.45))
ctx.setLineWidth(5)
ctx.strokeEllipse(in: CGRect(x: center.x - 176, y: center.y - 176, width: 352, height: 352))

let drop = CGMutablePath()
drop.move(to: CGPoint(x: 512, y: 640))
drop.addCurve(to: CGPoint(x: 424, y: 470), control1: CGPoint(x: 490, y: 590), control2: CGPoint(x: 424, y: 528))
drop.addArc(center: CGPoint(x: 512, y: 470), radius: 88, startAngle: .pi, endAngle: 0, clockwise: false)
drop.addCurve(to: CGPoint(x: 512, y: 640), control1: CGPoint(x: 600, y: 528), control2: CGPoint(x: 534, y: 590))
drop.closeSubpath()
ctx.saveGState()
ctx.addPath(drop)
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0.30, 0.86, 1.0), rgb(0.05, 0.45, 0.95)], [0, 1]),
                       start: CGPoint(x: 512, y: 640), end: CGPoint(x: 512, y: 380), options: [])
ctx.restoreGState()
ctx.setFillColor(rgb(1, 1, 1, 0.55))
ctx.fillEllipse(in: CGRect(x: 462, y: 440, width: 30, height: 52))

for (i, a) in angles.enumerated() {
    let p = ledPoint(a, ringRadius)
    ctx.drawRadialGradient(gradient([rgb(1, 1, 1, 0.95), ledColor(i, 0.95), ledColor(i, 0)], [0, 0.35, 1]),
                           startCenter: p, startRadius: 0, endCenter: p, endRadius: 26, options: [])
}
ctx.restoreGState()

let image = ctx.makeImage()!
let url = URL(fileURLWithPath: out)
let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("could not write \(out)") }
print("wrote \(out)")
