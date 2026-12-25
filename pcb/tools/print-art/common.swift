import AppKit
import CoreText
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
func ctx(_ w: Int, _ h: Int) -> CGContext { CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w*4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)! }
func rgb(_ v: CGFloat) -> CGColor { CGColor(srgbRed: v, green: v, blue: v, alpha: 1) }
func save(_ c: CGContext, _ p: String) { try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p)) }
func load(_ p: String) -> CGImage { NSBitmapImageRep(data: NSImage(contentsOfFile: p)!.tiffRepresentation!)!.cgImage! }
func sf(_ s: String, _ w: NSFont.Weight, tracking: CGFloat = 0) -> CGPath {
  let f = NSFont.systemFont(ofSize: 100, weight: w) as CTFont
  let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f, .kern: tracking]))
  let p = CGMutablePath()
  for r in CTLineGetGlyphRuns(line) as! [CTRun] { for i in 0..<CTRunGetGlyphCount(r) { var g = CGGlyph(); var q = CGPoint(); CTRunGetGlyphs(r, CFRange(location: i, length: 1), &g); CTRunGetPositions(r, CFRange(location: i, length: 1), &q)
    let rf = (CTRunGetAttributes(r) as NSDictionary)[kCTFontAttributeName] as! CTFont
    if let gp = CTFontCreatePathForGlyph(rf, g, nil) { p.addPath(gp, transform: CGAffineTransform(translationX: q.x, y: q.y)) } } }
  return p }
func fit(_ p: CGPath, w: CGFloat, cx: CGFloat, cy: CGFloat) -> CGPath { let b = p.boundingBoxOfPath; let s = w/b.width
  var t = CGAffineTransform(translationX: cx, y: cy).scaledBy(x: s, y: s).translatedBy(x: -b.midX, y: -b.midY); return p.copy(using: &t)! }
func st(_ p: CGPath, _ w: CGFloat, cap: CGLineCap = .round, join: CGLineJoin = .round) -> CGPath { p.copy(strokingWithWidth: w, lineCap: cap, lineJoin: join, miterLimit: 10) }
func poly(_ a: [(CGFloat,CGFloat)]) -> CGPath { let p = CGMutablePath(); p.addLines(between: a.map{CGPoint(x:$0.0,y:$0.1)}); return p }
func circ(_ x: CGFloat,_ y: CGFloat,_ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x:x-r,y:y-r,width:2*r,height:2*r), transform: nil) }
func rr(_ x: CGFloat,_ y: CGFloat,_ w: CGFloat,_ h: CGFloat,_ r: CGFloat) -> CGPath { CGPath(roundedRect: CGRect(x:x,y:y,width:w,height:h), cornerWidth:r, cornerHeight:r, transform:nil) }
let U: CGFloat = 100
func S(_ p: CGPath) -> CGPath { var t = CGAffineTransform(scaleX: U, y: U); return p.copy(using: &t)! }
func logo(_ n: Int) -> CGPath {
  switch n {
  case 0:
    return st(S(circ(0.05, 0.19, 0.235)), 0.15*U).union(st(S(poly([(-0.185,0.19),(-0.185,-0.425)])), 0.15*U)).union(S(circ(0.05,0.19,0.08)))
  case 1:
    let t = st(S(poly([(-0.24,-0.36),(-0.24,0.30),(-0.12,0.42),(0.16,0.42),(0.30,0.28),(0.30,0.09),(0.16,-0.05),(0.03,-0.05)])),0.12*U, cap: .butt, join: .miter)
    let pads = S(circ(-0.24,-0.38,0.125)).union(S(circ(-0.01,-0.05,0.125)))
    return t.union(pads).subtracting(S(circ(-0.24,-0.38,0.055))).subtracting(S(circ(-0.01,-0.05,0.055)))
  case 2:
    var c = S(rr(-0.36,-0.36,0.72,0.72,0.13))
    for i in 0..<3 { let q = CGFloat(i-1)*0.21
      c = c.union(S(rr(-0.5,q-0.04,0.2,0.08,0.03))).union(S(rr(0.3,q-0.04,0.2,0.08,0.03))).union(S(rr(q-0.04,-0.5,0.08,0.2,0.03))).union(S(rr(q-0.04,0.3,0.08,0.2,0.03))) }
    let P = st(S(poly([(-0.12,-0.21),(-0.12,0.19),(0.03,0.19)])),0.105*U,cap:.butt,join:.miter).union(st(S({let p=CGMutablePath(); p.move(to:CGPoint(x:-0.12,y:0.19)); p.addLine(to:CGPoint(x:0.03,y:0.19)); p.addArc(center:CGPoint(x:0.03,y:0.07),radius:0.12,startAngle:.pi/2,endAngle:-.pi/2,clockwise:true); p.addLine(to:CGPoint(x:-0.12,y:-0.05)); return p}()),0.105*U,cap:.butt))
    return c.subtracting(P)
  default:
    let p = CGMutablePath(); p.addArc(center: .zero, radius: 0.44, startAngle: -0.45, endAngle: -0.95, clockwise: false)
    let f = CTFontCreateWithName("SnellRoundhand-Black" as CFString, 100, nil); var ch: [UniChar] = Array("P".utf16), g: [CGGlyph] = [0]; CTFontGetGlyphsForCharacters(f,&ch,&g,1)
    let P = fit(CTFontCreatePathForGlyph(f,g[0],nil)!, w: 60, cx: -1.5, cy: 0.0)
    return st(S(p),0.065*U).union(P).union(st(P,2)).union(S(circ(0.44*cos(0.70),-0.44*sin(0.70),0.055)))
  } }
func place(_ p: CGPath, h: CGFloat, cx: CGFloat, cy: CGFloat, mirror: Bool = false) -> CGPath { let b = p.boundingBoxOfPath; let s = h/b.height
  var t = CGAffineTransform(translationX: cx, y: cy).scaledBy(x: mirror ? -s : s, y: s).translatedBy(x: -b.midX, y: -b.midY); return p.copy(using: &t)! }
func gerber(_ file: String) -> [CGPath] {
  var out: [CGPath] = [], ap: [Int: CGFloat] = [:], cur = 10, x: CGFloat = 0, y: CGFloat = 0, mode = 1, region = false, rp = CGMutablePath(), macro = false
  var clear = false
  for raw in try! String(contentsOfFile: file, encoding: .utf8).split(separator: "\n") { let l = String(raw)
    if l.hasPrefix("%AM") { macro = true }; if macro { if l.hasSuffix("%") { macro = false }; continue }
    if l.hasPrefix("%ADD") { let n = Int(l.dropFirst(4).prefix(2))!; let rest = l.dropFirst(6); if rest.hasPrefix("C,") { ap[n] = CGFloat(Double(rest.dropFirst(2).prefix{ $0.isNumber || $0=="." })!) }; continue }
    if l.hasPrefix("%LPC") { clear = true }; if l.hasPrefix("%LPD") { clear = false }
    if clear && !l.hasPrefix("%") && !l.hasPrefix("D") { continue }
    if l.hasPrefix("%") || l.hasPrefix("G04") { continue }
    if l.hasPrefix("G36") { region = true; rp = CGMutablePath(); continue }; if l.hasPrefix("G37") { region = false; out.append(rp); continue }
    if l == "G01*" { mode = 1; continue }; if l == "G02*" { mode = 2; continue }; if l == "G03*" { mode = 3; continue }
    if l.hasPrefix("D"), let n = Int(l.dropFirst().dropLast()) { cur = n; continue }
    guard l.hasPrefix("X") || l.hasPrefix("Y") else { continue }
    var v: [Character: CGFloat] = [:], k: Character = " ", s = "", d = ""
    for c in l { if "XYIJD*".contains(c) { if k == "D" { d = s } else if k != " " { v[k] = CGFloat(Double(s)!)/1e6 }; k = c; s = "" } else { s.append(c) } }
    let nx = v["X"] ?? x, ny = v["Y"] ?? y
    if d == "02" { if region { rp.move(to: CGPoint(x:nx,y:ny)) } }
    else if d == "01" { let q = CGMutablePath(); q.move(to: CGPoint(x:x,y:y))
      func seg(_ q: CGMutablePath) { if mode == 1 { q.addLine(to: CGPoint(x:nx,y:ny)) } else { let c = CGPoint(x: x+(v["I"] ?? 0), y: y+(v["J"] ?? 0)); let a = atan2(y-c.y,x-c.x); var b = atan2(ny-c.y,nx-c.x); if abs(nx-x)+abs(ny-y) < 1e-6 { b = a + (mode==3 ? 2 : -2) * .pi }; q.addArc(center: c, radius: hypot(x-c.x,y-c.y), startAngle: a, endAngle: b, clockwise: mode == 2) } }
      if region { seg(rp) } else { seg(q); out.append(st(q, max(0.01, ap[cur] ?? 0.01))) } }
    else if d == "03", let r = ap[cur] { out.append(circ(nx,ny,r/2)) }
    x = nx; y = ny }
  return out }
let K: CGFloat = 15.86
func black(_ c: CGContext) { let n = c.width*c.height; let d = c.data!.bindMemory(to: UInt8.self, capacity: n*4)
  for i in 0..<n { let r = Int(d[i*4]), g = Int(d[i*4+1]), b = Int(d[i*4+2]); if r < 75 && r >= b { let v = UInt8((r+g+b)/3*2/3); d[i*4]=v; d[i*4+1]=v; d[i*4+2]=v } } }
