import AppKit
let old = CommandLine.arguments[1], new = CommandLine.arguments[2]
let Z = 50, S = 100*Z
func ras(_ file: String, grow: CGFloat = 0) -> [UInt8] { var buf = [UInt8](repeating: 0, count: S*S)
  let c = CGContext(data: &buf, width: S, height: S, bitsPerComponent: 8, bytesPerRow: S, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
  c.scaleBy(x: CGFloat(Z), y: CGFloat(Z)); c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1); c.setLineWidth(2*grow)
  let t = try! String(contentsOfFile: file, encoding: .utf8)
  for p in gerber(file) { c.addPath(p); c.fillPath(); if grow > 0 { c.addPath(p); c.strokePath() } }
  if t.contains("%LPC*%") && !file.contains("Mask") { c.setFillColor(gray: 0, alpha: 1) ; for p in clearRegions(t) { c.addPath(p); c.fillPath() } }
  return buf }
func clearRegions(_ t: String) -> [CGPath] { var o: [CGPath] = [], cl = false, q: CGMutablePath? = nil
  for l in t.split(separator: "\n") { if l == "%LPC*%" { cl = true }; if l == "%LPD*%" { cl = false }; guard cl else { continue }
    if l == "G36*" { q = CGMutablePath() } else if l == "G37*" { o.append(q!); q = nil } else if let q = q, l.hasPrefix("X") { let a = l.dropFirst().split(whereSeparator: { "YD*".contains($0) }); let p = CGPoint(x: Double(a[0])!/1e6, y: Double(a[1])!/1e6); if l.hasSuffix("D02*") { q.move(to: p) } else { q.addLine(to: p) } } }
  return o }
func box(_ on: (Int) -> Bool) -> String { var a=S,b=0,c=S,d=0,n=0; for y in 0..<S { for x in 0..<S where on(y*S+x) { a=min(a,x);b=max(b,x);c=min(c,y);d=max(d,y);n+=1 } }
  if n == 0 { return "none" }; let f = { (v:Int)->String in String(format:"%.2f", Double(v)/Double(Z)-50) }; return "x \(f(a))..\(f(b))  y \(f(S-1-d))..\(f(S-1-c))  area \(String(format:"%.2f",Double(n)/Double(Z*Z))) mm2" }
let fs = ras(new+"/coaster-F_Silkscreen.gto"), bsO = ras(old+"/coaster-B_Silkscreen.gbo"), bs = ras(new+"/coaster-B_Silkscreen.gbo")
let bmO = ras(old+"/coaster-B_Mask.gbs"), bm = ras(new+"/coaster-B_Mask.gbs"), bmg = ras(new+"/coaster-B_Mask.gbs", grow: 0.2), cu = ras(new+"/coaster-B_Cu.gbl")
print("front print extent       ", box { fs[$0] > 127 })
print("back print changed inside", box { (bs[$0] > 127) != (bsO[$0] > 127) })
print("back mask changed inside ", box { (bm[$0] > 127) != (bmO[$0] > 127) })
let logo = { (i: Int) -> Bool in let x = i%S, y = S-1-i/S; return x > 40*Z && x < 60*Z && y > 25*Z && y < 37*Z }
print("logo opening             ", box { logo($0) && bm[$0] > 127 })
print("logo (+0.2 mm) off copper", box { logo($0) && bmg[$0] > 20 && cu[$0] < 200 })
print("back print within 0.2 mm of an opening", box { bs[$0] > 127 && bmg[$0] > 127 && logo($0) })
func thin(_ a: [UInt8], _ rx: ClosedRange<Int>, _ ry: ClosedRange<Int>, _ w: Double) -> (Double) { let r = Int(w/2*Double(Z)); var e = Set<Int>(); var tot = 0
  var off: [(Int,Int)] = []; for i in -r...r { for j in -r...r where i*i+j*j <= r*r { off.append((i,j)) } }
  for y in ry { for x in rx { if a[(S-1-y)*S+x] > 127 { tot += 1; if off.allSatisfy({ a[(S-1-(y+$0.1))*S+x+$0.0] > 127 }) { for o in off { e.insert((y+o.1)*S+x+o.0) } } } } }
  return 100*(1-Double(e.count)/Double(tot)) }
for w in [0.15,0.2,0.25] { print(String(format: "share of ink thinner than %.2f mm: front %.1f%%  back %.1f%%", w, thin(fs, 38*Z...62*Z, 27*Z...32*Z, w), thin(bs, 40*Z...60*Z, 24*Z...28*Z, w))) }
