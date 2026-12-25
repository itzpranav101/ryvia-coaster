import CoreText
import Metal
import Synchronization
import UIKit

struct DiscText: Equatable {
    var big = ""
    var small = ""
    var arc: Double?
    var arcColour = SIMD3<Float>(1, 1, 1)
    var sign: String?
    static let blank = DiscText()
}

final class DiscFace {
    static let pixels = 1280
    let texture: MTLTexture
    private(set) var changing: Set<Int> = [], isWritten = false
    private let queue: MTLCommandQueue
    private var layers: [Layer]
    private let slices: [MTLTexture], sheets: [Sheet], pile = Pile()

    private struct Layer {
        var shown = DiscText.blank, before = DiscText.blank
        var began: Double = -10
        var drawnAt: Double = -1, dirty = true
        var whole = true
    }
    private struct Sheet { let memory: MTLBuffer, canvas: CGContext }
    private nonisolated final class Pile: Sendable { let free = Mutex([0, 1, 2]) }
    private static let rollTime = 0.42

    init?(device: MTLDevice, queue: MTLCommandQueue, count: Int) {
        let n = Self.pixels, d = MTLTextureDescriptor()
        d.textureType = .type2DArray; d.pixelFormat = .rgba8Unorm; d.width = n; d.height = n
        d.arrayLength = max(count, 2); d.mipmapLevelCount = 6; d.usage = .shaderRead; d.storageMode = .private
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        slices = (0..<d.arrayLength).compactMap { t.makeTextureView(pixelFormat: d.pixelFormat, textureType: .type2D, levels: 0..<d.mipmapLevelCount, slices: $0..<$0 + 1) }
        sheets = (0..<3).compactMap { _ in
            guard let m = device.makeBuffer(length: n * n * 4, options: .storageModeShared), let c = CGContext(data: m.contents(), width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            return Sheet(memory: m, canvas: c)
        }
        guard slices.count == d.arrayLength, sheets.count == 3 else { return nil }
        texture = t; self.queue = queue; layers = Array(repeating: Layer(), count: d.arrayLength)
    }

    func set(_ text: DiscText, on layer: Int, at time: Double) {
        var text = text; text.arc = text.arc.map { ($0 * 1440).rounded() / 1440 }
        guard layers.indices.contains(layer), layers[layer].shown != text else { return }
        let old = layers[layer].shown
        if old.big != text.big || old.small != text.small { layers[layer].before = old; layers[layer].began = time }
        layers[layer].whole = layers[layer].whole || old.small != text.small || old.arc != text.arc || old.arcColour != text.arcColour || old.sign != text.sign
        layers[layer].shown = text; layers[layer].dirty = true
    }

    func update(at time: Double, seen: (Int) -> Bool = { _ in true }) -> Bool {
        var busy = false, commands: MTLCommandBuffer?, blit: MTLBlitCommandEncoder?, used: [Int] = []
        changing = []
        for i in layers.indices {
            let rolling = time - layers[i].began < Self.rollTime + 0.03
            guard rolling || layers[i].dirty, seen(i) else { continue }
            busy = busy || rolling; changing.insert(i)
            guard time - layers[i].drawnAt > 1 / 65 else { continue }
            guard let sheet = pile.free.withLock({ $0.popLast() }) else { busy = true; continue }
            used.append(sheet)
            if commands == nil { commands = queue.makeCommandBuffer(); blit = commands?.makeBlitCommandEncoder() }
            let progress = min(1, (time - layers[i].began) / Self.rollTime), area = draw(layers[i], on: sheets[sheet].canvas, progress: progress), row = Self.pixels * 4
            blit?.copy(from: sheets[sheet].memory, sourceOffset: area.origin.y * row + area.origin.x * 4, sourceBytesPerRow: row, sourceBytesPerImage: row * area.size.height, sourceSize: area.size, to: texture, destinationSlice: i, destinationLevel: 0, destinationOrigin: area.origin)
            blit?.generateMipmaps(for: slices[i])
            layers[i].drawnAt = time; layers[i].dirty = rolling; layers[i].whole = rolling && layers[i].before.small != layers[i].shown.small
        }
        blit?.endEncoding(); isWritten = !used.isEmpty
        let pile = pile, done = used
        if let commands { commands.addCompletedHandler { @Sendable _ in pile.free.withLock { $0 += done } }; commands.commit() } else if !done.isEmpty { pile.free.withLock { $0 += done } }
        return busy
    }

    private static func bigFont(_ size: CGFloat) -> UIFont {
        let f = UIFont.systemFont(ofSize: size, weight: .thin, width: .expanded)
        return UIFont(descriptor: f.fontDescriptor.addingAttributes([.featureSettings: [[UIFontDescriptor.FeatureKey.type: kNumberSpacingType, .selector: kMonospacedNumbersSelector]]]), size: size)
    }
    private static func ease(_ t: Double) -> CGFloat { let u = 1 - min(max(t, 0), 1); return CGFloat(1 - u * u * u * u) }

    private func draw(_ l: Layer, on c: CGContext, progress: Double) -> MTLRegion {
        let n = Self.pixels, s = CGFloat(n)
        let area = l.whole ? CGRect(x: 0, y: 0, width: s, height: s) : CGRect(x: s * 0.10, y: s * 0.15, width: s * 0.80, height: s * 0.65).integral
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x: 0, y: s); c.scaleBy(x: 1, y: -1)
        c.clip(to: area); c.clear(area)
        UIGraphicsPushContext(c); defer { UIGraphicsPopContext() }
        let p = Self.ease(progress)
        if let arc = l.shown.arc {
            let r = s * 0.452, k = l.shown.arcColour, top = max(k.x, max(k.y, k.z), 0.001)
            c.setLineCap(.round); c.setLineWidth(s * 0.0055)
            c.setStrokeColor(UIColor(white: 1, alpha: 0.10).cgColor); c.addArc(center: CGPoint(x: s / 2, y: s / 2), radius: r, startAngle: 0, endAngle: .pi * 2, clockwise: false); c.strokePath()
            if arc > 0.002 {
                func up(_ v: Float) -> CGFloat { CGFloat(pow(v / top, 1 / 2.2)) * 0.8 + 0.2 }
                c.setStrokeColor(UIColor(red: up(k.x), green: up(k.y), blue: up(k.z), alpha: 1).cgColor)
                c.addArc(center: CGPoint(x: s / 2, y: s / 2), radius: r, startAngle: .pi / 2, endAngle: .pi / 2 + .pi * 2 * CGFloat(min(arc, 1)), clockwise: false); c.strokePath()
            }
        }
        let middle = l.shown.small.isEmpty ? s * 0.5 : s * 0.455
        roll(from: l.before.big, to: l.shown.big, middle: middle, p: p, in: c)
        fade(from: l.before, to: l.shown, p: p)
        if let name = l.shown.sign, let i = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: s * 0.05, weight: .regular))?.withTintColor(UIColor(white: 1, alpha: 0.42)) {
            i.draw(at: CGPoint(x: s / 2 - i.size.width / 2, y: s * 0.835 - i.size.height / 2))
        }
        return MTLRegionMake2D(Int(area.minX), Int(area.minY), Int(area.width), Int(area.height))
    }

    private func roll(from old: String, to new: String, middle: CGFloat, p: CGFloat, in c: CGContext) {
        let s = CGFloat(Self.pixels), room = s * 0.72
        func font(_ t: String) -> UIFont {
            let f = Self.bigFont(s * 0.232), w = (t as NSString).size(withAttributes: [.font: f, .kern: -s * 0.006]).width
            return w > room ? Self.bigFont(s * 0.232 * room / w) : f
        }
        func width(_ t: Character, _ f: UIFont) -> CGFloat { (String(t) as NSString).size(withAttributes: [.font: f, .kern: -s * 0.006]).width }
        func put(_ ch: Character, _ x: CGFloat, _ y: CGFloat, _ f: UIFont, _ a: CGFloat) {
            guard a > 0.01 else { return }
            (String(ch) as NSString).draw(at: CGPoint(x: x, y: y - f.lineHeight / 2 + (ch == ":" ? -f.pointSize * 0.055 : 0)), withAttributes: [.font: f, .kern: -s * 0.006, .foregroundColor: UIColor(white: 1, alpha: a)])
        }
        let sameShape = old.count == new.count && zip(old, new).allSatisfy { (a: Character, b: Character) -> Bool in a.isNumber ? b.isNumber : a == b }
        let fn = font(new), a = Array(new), total = a.reduce(0) { $0 + width($1, fn) }, travel = fn.lineHeight * 0.42
        var x = (s - total) / 2
        if sameShape, p < 1 {
            for (o, k) in zip(old, a) {
                if o == k { put(k, x, middle, fn, 1) } else { put(o, x, middle - travel * p, fn, 1 - min(p * 1.7, 1)); put(k, x, middle + travel * (1 - p), fn, p) }
                x += width(k, fn)
            }
        } else {
            if p < 1 { let fo = font(old), b = Array(old), t = b.reduce(0) { $0 + width($1, fo) }; var ox = (s - t) / 2; for k in b { put(k, ox, middle - travel * 0.35 * p, fo, 1 - min(p * 2, 1)); ox += width(k, fo) } }
            for k in a { put(k, x, middle + travel * 0.35 * (1 - p), fn, p); x += width(k, fn) }
        }
    }
    private func fade(from old: DiscText, to new: DiscText, p: CGFloat) {
        let s = CGFloat(Self.pixels)
        func put(_ d: DiscText, _ a: CGFloat) {
            guard !d.small.isEmpty, a > 0.01 else { return }
            let alone = d.big.isEmpty, f = alone ? UIFont.systemFont(ofSize: s * 0.082, weight: .light, width: .expanded) : UIFont.systemFont(ofSize: s * 0.062, weight: .regular)
            let style = NSMutableParagraphStyle(); style.alignment = .center; style.lineSpacing = s * 0.004
            let looks: [NSAttributedString.Key: Any] = [.font: f, .paragraphStyle: style, .foregroundColor: UIColor(white: 1, alpha: (alone ? 0.9 : 0.64) * a)], t = d.small as NSString
            let h = t.boundingRect(with: CGSize(width: s * 0.76, height: s), options: .usesLineFragmentOrigin, attributes: looks, context: nil).height
            t.draw(with: CGRect(x: s * 0.12, y: alone ? s * 0.5 - h / 2 : s * 0.635 - f.lineHeight / 2, width: s * 0.76, height: h + 4), options: .usesLineFragmentOrigin, attributes: looks, context: nil)
        }
        if old.small == new.small, old.big.isEmpty == new.big.isEmpty { put(new, 1) } else { put(old, 1 - min(p * 2, 1)); put(new, p) }
    }
}
