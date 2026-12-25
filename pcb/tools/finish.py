import math, os
import pcbnew
import gen_pcb as G
import circuit as C
TMP = os.path.join(G.ROOT, 'tools')
mm, ToMM, P = pcbnew.FromMM, pcbnew.ToMM, G.P
k2d = lambda v: (ToMM(v.x) - G.OX, G.OY - ToMM(v.y))


def zones(b, code):
    def z(net, lid, pts, prio, clr, full):
        q = pcbnew.ZONE(b)
        q.SetLayer(lid); q.SetNetCode(code[net]); q.SetAssignedPriority(prio)
        o = q.Outline(); o.NewOutline()
        for x, y in pts:
            o.Append(P(x, y))
        q.SetLocalClearance(mm(clr)); q.SetMinThickness(mm(0.2))
        q.SetThermalReliefGap(mm(0.25)); q.SetThermalReliefSpokeWidth(mm(0.5))
        q.SetPadConnection(pcbnew.ZONE_CONNECTION_FULL if full else pcbnew.ZONE_CONNECTION_THERMAL)
        q.SetIslandRemovalMode(pcbnew.ISLAND_REMOVAL_MODE_ALWAYS); b.Add(q)
    for i, (net, L, pts) in enumerate(G.ZONES):
        z(net, (pcbnew.F_Cu, pcbnew.B_Cu)[L], pts, 10 + i, 0.2, True)
    pts = G.outline(a=G.A0 - 0.35)
    for lid in (pcbnew.F_Cu, pcbnew.B_Cu):
        z('GND', lid, pts, 0, 0.2, False)
    for f in b.GetFootprints():
        for p in f.Pads():
            if p.GetNumber() in ('19', 'MP') and f.GetReference() in ('U1', 'M1'):
                p.SetLocalZoneConnection(pcbnew.ZONE_CONNECTION_FULL)
            if f.GetReference().startswith('LED') and p.GetNumber() == '3' or f.GetReference() == 'J1' and p.GetNumber() in ('A1', 'A12', 'B1', 'B12'):
                p.SetLocalZoneConnection(pcbnew.ZONE_CONNECTION_FULL)
    pcbnew.ZONE_FILLER(b).Fill(b.Zones())


def rect_set(x0, y0, x1, y1):
    ps = pcbnew.SHAPE_POLY_SET(); ps.NewOutline()
    for x, y in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
        ps.Append(P(x, y))
    return ps


def poly_set(pts):
    ps = pcbnew.SHAPE_POLY_SET(); ps.NewOutline()
    for x, y in pts:
        ps.Append(P(x, y))
    return ps


def grow(ps, d):
    ps.Inflate(mm(d), pcbnew.CORNER_STRATEGY_ROUND_ALL_CORNERS, mm(0.01))
    return ps


def window(i, d):
    return grow(poly_set([G.L(i, sx * 1.9, sy * 1.7) for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]), d)


def pads_set(b, d, bottom=False):
    ps = pcbnew.SHAPE_POLY_SET()
    for f in b.GetFootprints():
        for p in f.Pads():
            if p.IsOnLayer(pcbnew.B_Mask if bottom else pcbnew.F_Mask):
                q = pcbnew.SHAPE_POLY_SET()
                p.TransformShapeToPolygon(q, pcbnew.B_Cu if bottom else pcbnew.F_Cu, mm(d), mm(0.01), pcbnew.ERROR_OUTSIDE)
                ps.BooleanAdd(q)
    return ps


def reflector(b):
    """decision 12: white band on the underside, 0.2 to 6.5 mm inside the edge, 0.25 clear of windows, holes and bare pads"""
    band = grow(poly_set(G.outline(n=240)), -0.25)
    band.BooleanSubtract(grow(poly_set(G.outline(n=240)), -6.5))
    for i in G.LED:
        band.BooleanSubtract(window(i, 0.25))
    band.BooleanSubtract(pads_set(b, 0.25, True))
    for h in G.HOLES.values():
        band.BooleanSubtract(grow(rect_set(h[0] - 0.02, h[1] - 0.02, h[0] + 0.02, h[1] + 0.02), 1.65))
    area = band.Area() / 1e12
    band.Fracture()
    G.poly_shape(b, pcbnew.B_SilkS, band)
    print('white band', round(area), 'mm2')


LABEL = {'TP1': '5V', 'TP2': '3V3', 'TP3': 'GND', 'TP4': 'IO21', 'TP5': 'IO20', 'TP6': 'DIN', 'TP7': 'DOUT', 'TP8': 'IO6', 'SW2': 'BOOT', 'SW3': 'RESET'}


def lettering(b):
    G.name_art(b, pcbnew.F_SilkS, 0, G.NAME_Y, G.NAME_H)
    G.name_art(b, pcbnew.B_Mask, 0, G.NAME_Y, G.NAME_H, mirror=True)
    G.text(b, 'SMART COASTER', 0, -24.4, 1.6, pcbnew.F_SilkS, thick=0.24); G.text(b, 'REV E', 0, -27.0, 1.3, pcbnew.F_SilkS, thick=0.2)
    G.text(b, 'SMART COASTER  REV E', 0, -24.6, 1.4, pcbnew.B_SilkS, mirror=True, thick=0.21)
    for f in b.GetFootprints():
        for g in f.GraphicalItems():
            if g.GetLayer() == pcbnew.F_SilkS and g.GetClass() != 'PCB_TEXT' and 0 < g.GetWidth() < mm(0.15):
                g.SetWidth(mm(0.15))
    busy = pads_set(b, 0.2)
    for f in b.GetFootprints():
        busy.BooleanAdd(f.GetCourtyard(pcbnew.F_CrtYd))
        for g in f.GraphicalItems():
            if g.GetLayer() == pcbnew.F_SilkS:
                q = pcbnew.SHAPE_POLY_SET(); g.TransformShapeToPolygon(q, pcbnew.F_SilkS, mm(0.12), mm(0.01), pcbnew.ERROR_OUTSIDE); busy.BooleanAdd(q)
    for i in G.LED:
        busy.BooleanAdd(window(i, 0.3))
    for d in b.GetDrawings():
        if d.GetLayer() == pcbnew.F_SilkS:
            bb = d.GetBoundingBox(); (x0, y0), (x1, y1) = k2d(bb.GetPosition()), k2d(bb.GetEnd())
            busy.BooleanAdd(rect_set(x0 - 0.4, y1 - 0.4, x1 + 0.4, y0 + 0.4))
    for t in b.GetTracks():
        if t.GetClass() == 'PCB_VIA':
            x, y = k2d(t.GetPosition()); busy.BooleanAdd(rect_set(x - 0.2, y - 0.2, x + 0.2, y + 0.2))
    inside = grow(poly_set(G.outline(n=240)), -0.5)
    missing, small = [], []
    todo = []
    for f in b.GetFootprints():
        ref = f.GetReference(); f.Reference().SetVisible(False); f.Value().SetVisible(False)
        if ref[0] != 'H':
            todo.append((f, ref, ref)); 
            if ref in LABEL:
                todo.append((f, ref, LABEL[ref]))
    todo.sort(key=lambda t: (t[2] == t[1], len(t[1])))
    for f, ref, txt in todo:
        c = k2d(f.GetPosition()); cy = f.GetCourtyard(pcbnew.F_CrtYd).BBox(); (x0, y0), (x1, y1) = k2d(cy.GetPosition()), k2d(cy.GetEnd())
        if ref == 'U1':
            x0, x1, y0, y1 = -20, -20, 20, 20
        if txt != ref and ref.startswith('TP') is False:
            pass
        done = False
        for h, th in ((1.0, 0.15), (0.8, 0.13)):
            w = h * (0.88 * len(txt)) + 0.15; hh = h + 0.2; cand = []
            for rot, ww, hv in ((0, w, hh), (90, hh, w)):
                for gap in (0.05, 0.3, 0.7, 1.2, 2.0, 2.8):
                    ym, xm = (y0 + y1) / 2, (x0 + x1) / 2
                    for s in (0, 0.6, -0.6, 1.3, -1.3, 2, -2):
                        for q in ((xm + s, y0 + gap + hv / 2), (xm + s, y1 - gap - hv / 2), (x0 - gap - ww / 2, ym + s), (x1 + gap + ww / 2, ym + s)):
                            cand.append((gap + abs(s) * 0.5 + rot / 300, q, rot, ww, hv))
            for _, q, rot, ww, hv in sorted(cand):
                box = rect_set(q[0] - ww / 2, q[1] - hv / 2, q[0] + ww / 2, q[1] + hv / 2)
                t1 = pcbnew.SHAPE_POLY_SET(box); t1.BooleanIntersection(busy)
                if t1.OutlineCount():
                    continue
                t2 = pcbnew.SHAPE_POLY_SET(box); t2.BooleanSubtract(inside)
                if t2.OutlineCount():
                    continue
                if txt == ref:
                    t = f.Reference(); t.SetVisible(True); t.SetLayer(pcbnew.F_SilkS); t.SetPosition(P(*q)); t.SetKeepUpright(False)
                    t.SetTextSize(pcbnew.VECTOR2I(mm(h), mm(h))); t.SetTextThickness(mm(th)); t.SetTextAngleDegrees(rot)
                    t.SetHorizJustify(pcbnew.GR_TEXT_H_ALIGN_CENTER); t.SetVertJustify(pcbnew.GR_TEXT_V_ALIGN_CENTER)
                else:
                    G.text(b, txt, *q, h, pcbnew.F_SilkS, rot=rot, thick=th)
                busy.BooleanAdd(box); done = True
                if h < 1:
                    small.append(txt)
                break
            if done:
                break
        if not done:
            missing.append(txt)
    print('names at 0.8 mm:', small, '| no room for:', missing)


def islands(b, code, tie):
    gz = [z for z in b.Zones() if z.GetNetCode() == code['GND'] and z.GetAssignedPriority() == 0]
    pts = [(k2d(t.GetPosition())) for t in b.GetTracks() if t.GetClass() == 'PCB_VIA' and t.GetNetCode() == code['GND']]
    for f in b.GetFootprints():
        pts += [k2d(p.GetPosition()) for p in f.Pads() if p.HasHole() and p.GetNetCode() == code['GND']]
    n = 0
    for z in gz:
        ps = z.GetFilledPolysList(z.GetLayer()); tot = 0
        for i in range(ps.OutlineCount()):
            o = ps.Outline(i); tot += abs(o.Area()) / 1e12
            if not any(o.PointInside(P(*q)) for q in pts):
                poly = [k2d(o.CPoint(k)) for k in range(o.PointCount())]
                print('ground piece without via near', [round(v, 1) for v in poly[0]], round(abs(o.Area()) / 1e12, 1), 'mm2 -> via', tie(poly) if tie else None); n += 1
        print(b.GetLayerName(z.GetLayer()), 'ground', round(tot), 'mm2 of', round(abs(poly_set(G.outline(n=240)).Area()) / 1e12), 'mm2 board')
    if n:
        pcbnew.ZONE_FILLER(b).Fill(b.Zones())
    return n


def run(b, code, tie=None):
    zones(b, code)
    if islands(b, code, tie):
        islands(b, code, None)
    reflector(b)
    lettering(b)
    b.Save(os.path.join(G.ROOT, 'coaster.kicad_pcb'))
    p = os.path.join(G.ROOT, 'coaster.kicad_pcb'); s = open(p).read()
    if '(stackup' not in s:
        mask = lambda side: f'(layer "{side}.Mask" (type "{"Top" if side == "F" else "Bottom"} Solder Mask") (color "Black") (thickness 0.01))'
        silk = lambda side: f'(layer "{side}.SilkS" (type "{"Top" if side == "F" else "Bottom"} Silk Screen") (color "White"))'
        cu = lambda side: f'(layer "{side}.Cu" (type "copper") (thickness 0.035))'
        s = s.replace('(setup', '(setup\n\t\t(stackup ' + silk('F') + mask('F') + cu('F') + '(layer "dielectric 1" (type "core") (thickness 0.91) (material "FR4") (epsilon_r 4.5) (loss_tangent 0.02))'
                      + cu('B') + mask('B') + silk('B') + '(copper_finish "HASL"))', 1)
        open(p, 'w').write(s)
