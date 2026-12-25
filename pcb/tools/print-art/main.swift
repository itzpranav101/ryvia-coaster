import AppKit
let old = CommandLine.arguments[1], new = CommandLine.arguments[2], R = CommandLine.arguments[3]
func rd(_ f: String) -> [String] { try! String(contentsOfFile: old+"/coaster-"+f, encoding: .utf8).components(separatedBy: "\n") }
func wr(_ f: String, _ l: [String]) { try! l.joined(separator: "\n").write(toFile: new+"/coaster-"+f, atomically: true, encoding: .utf8) }
func co(_ p: CGPoint) -> String { "X\(Int((p.x*1e6).rounded()))Y\(Int((p.y*1e6).rounded()))" }
func mix(_ a: CGPoint,_ b: CGPoint,_ t: CGFloat) -> CGPoint { CGPoint(x: a.x+(b.x-a.x)*t, y: a.y+(b.y-a.y)*t) }
func contours(_ p: CGPath) -> [[CGPoint]] { var o: [[CGPoint]] = [], c: [CGPoint] = []
  p.applyWithBlock { e in let q = e.pointee.points; let l = c.last ?? .zero
    switch e.pointee.type {
    case .moveToPoint: if c.count > 2 { o.append(c) }; c = [q[0]]
    case .addLineToPoint: c.append(q[0])
    case .addQuadCurveToPoint: for i in 1...12 { let t = CGFloat(i)/12; c.append(mix(mix(l,q[0],t), mix(q[0],q[1],t), t)) }
    case .addCurveToPoint: for i in 1...12 { let t = CGFloat(i)/12; let m1 = mix(l,q[0],t), m2 = mix(q[0],q[1],t), m3 = mix(q[1],q[2],t); c.append(mix(mix(m1,m2,t), mix(m2,m3,t), t)) }
    case .closeSubpath: if c.count > 2 { o.append(c) }; c = []
    @unknown default: break } }
  if c.count > 2 { o.append(c) }; return o }
func area(_ c: [CGPoint]) -> CGFloat { var s: CGFloat = 0; for i in c.indices { let a = c[i], b = c[(i+1)%c.count]; s += a.x*b.y-b.x*a.y }; return s/2 }
func inside(_ p: CGPoint, _ c: [CGPoint]) -> Bool { let q = CGMutablePath(); q.addLines(between: c); q.closeSubpath(); return q.contains(p, using: .evenOdd) }
func text(_ p: CGPath, mirror: Bool) -> [String] {
  var t = CGAffineTransform(a: mirror ? -1 : 1, b: 0, c: 0, d: 1, tx: 50, ty: 50)
  let cs = contours(p.normalized(using: .winding).copy(using: &t)!); var dark: [String] = [], clear: [String] = []
  for (i,c) in cs.enumerated() { let hole = cs.enumerated().filter { $0.offset != i && abs(area($0.element)) > abs(area(c)) && inside(c[0], $0.element) }.count % 2 == 1
    var r = ["G36*", co(c[0])+"D02*", "G01*"]; for q in c.dropFirst() + [c[0]] { r.append(co(q)+"D01*") }; r.append("G37*")
    if hole { clear += r } else { dark += r } }
  return ["%LPD*%","D10*"] + dark + ["%LPC*%"] + clear + ["%LPD*%"] }
let front = fit(sf("SMART COASTER",.semibold,tracking:6), w: 22, cx: 0, cy: -20.5)
let back = fit(sf("made by pranav",.medium,tracking:1), w: 17.5, cx: 0, cy: -24.2)
var f = rd("F_Silkscreen.gto"); let fh = Array(f[..<f.firstIndex { $0.contains("APERTURE LIST") }!])
wr("F_Silkscreen.gto", fh + ["G04 APERTURE LIST*","%ADD10C,0.000000*%","G04 APERTURE END LIST*"] + text(front, mirror: false) + ["M02*",""])
var b = rd("B_Silkscreen.gbo"); let i37 = b.firstIndex(of: "G37*")!
let firstComp = b.firstIndex(of: "D12*")!
wr("B_Silkscreen.gbo", Array(b[...i37]) + text(back, mirror: true) + ["%LPC*%"] + Array(b[firstComp...]))
let s: CGFloat = 6.4/104, cx: CGFloat = 50, cy: CGFloat = 50 - 18.2 - 13*s
func P(_ r: CGFloat,_ a: CGFloat) -> CGPoint { CGPoint(x: cx + r*s*cos(a * .pi/180), y: cy + r*s*sin(a * .pi/180)) }
var m = rd("B_Mask.gbs"); let end = m.firstIndex { $0.contains("APERTURE END LIST") }!, comp = m.firstIndex(of: "D11*")!
func ap(_ n: Int,_ d: CGFloat) -> String { String(format: "%%ADD%dC,%.6f*%%", n, d*s) }
var logo = ["G01*","D16*"]
for a: CGFloat in [90,210,330] { logo += [co(P(22,a))+"D02*", co(P(50,a))+"D01*"] }
let st0 = P(22,0); let r = Int((22*s*1e6).rounded())
logo += [co(st0)+"D02*","G75*","G03*",co(P(22,180))+"I\(-r)J0D01*",co(st0)+"I\(r)J0D01*","G01*","D17*",co(P(0,0))+"D03*","D18*"]
for a: CGFloat in [90,210,330] { logo.append(co(P(52,a))+"D03*") }
wr("B_Mask.gbs", Array(m[..<end]) + [ap(16,15),ap(17,15),ap(18,26)] + [m[end]] + logo + Array(m[comp...]))
