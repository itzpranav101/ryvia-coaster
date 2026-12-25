import heapq, math, os, sys, time
from array import array
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pcbnew
import gen_pcb as G

mm, ToMM = pcbnew.FromMM, pcbnew.ToMM
PITCH, X0, Y0 = 0.125, -46.0, -46.0
NX = NY = int(92 / PITCH)
N = NX * NY
CLR, HW = 0.18, 0.1
WIDTH = {'VBUS': 0.8, 'VBUS_D': 0.4, 'VBUS_M': 0.8, '+5V': 0.8, '+5V_LED': 0.8, '+3V3': 0.4, 'IR_A': 0.4, 'IR_K': 0.4, 'IR_R': 0.4, 'MOT_N': 0.6, 'BUZ_N': 0.5, 'BUZ_P': 0.5}
VIA_D, VIA_DRILL = 0.6, 0.3
VIA_COST, BOTTOM_COST = 12.0, 1.7
WALL = 5.8

owner = [array('h', [0]) * N for _ in range(2)]
cu = [array('h', [0]) * N for _ in range(2)]
novia = bytearray(N)
soft = [array('f', [1.0]) * N, array('f', [BOTTOM_COST]) * N]
VIAS, TRACKS, VIA_LIST, HOLES = {}, [], [], []

b = pcbnew.LoadBoard(os.path.join(G.ROOT, 'coaster.kicad_pcb'))
code = {str(k).lstrip('/'): v.GetNetCode() for k, v in b.GetNetInfo().NetsByName().items()}
name_of = {v: k for k, v in code.items()}
GND = code['GND']
d2k = G.P
k2d = lambda v: (ToMM(v.x) - G.OX, G.OY - ToMM(v.y))
cell = lambda x, y: (int(round((x - X0) / PITCH)), int(round((y - Y0) / PITCH)))
cxy = lambda i, j: (X0 + i * PITCH, Y0 + j * PITCH)
key = lambda p: cell(*p)[1] * NX + cell(*p)[0]


def cells(bbox, e):
    i0, j0 = cell(bbox[0] - e, bbox[1] - e); i1, j1 = cell(bbox[2] + e, bbox[3] + e)
    for j in range(max(j0, 0), min(j1 + 1, NY)):
        for i in range(max(i0, 0), min(i1 + 1, NX)):
            yield j * NX + i, X0 + i * PITCH, Y0 + j * PITCH


def mark(layer, dist, bbox, net, cu_r, zone_r):
    """net None = blocked for all. Copper of a net keeps other nets zone_r away."""
    ow, c = owner[layer], cu[layer]
    for k, x, y in cells(bbox, zone_r + PITCH):
        d = dist(x, y)
        if d > zone_r:
            continue
        if net is None:
            ow[k] = -1; continue
        if d <= cu_r:
            c[k] = net; ow[k] = net
        elif ow[k] == 0:
            ow[k] = net
        elif ow[k] != net:
            ow[k] = -1 if c[k] == 0 else ow[k]


def seg_dist(a, c):
    dx, dy = c[0] - a[0], c[1] - a[1]
    l2 = dx * dx + dy * dy
    def f(x, y):
        t = 0 if l2 == 0 else max(0, min(1, ((x - a[0]) * dx + (y - a[1]) * dy) / l2))
        return math.hypot(x - a[0] - t * dx, y - a[1] - t * dy)
    return f


def add_track(layer, a, c, w, net):
    f, h = seg_dist(a, c), w / 2
    mark(layer, lambda x, y: max(0, f(x, y) - h), (min(a[0], c[0]) - h, min(a[1], c[1]) - h, max(a[0], c[0]) + h, max(a[1], c[1]) + h), net, PITCH * 0.6, CLR + HW)
    TRACKS.append((layer, a, c, w, net))


def add_via(p, net):
    r = VIA_D / 2
    for L in (0, 1):
        mark(L, lambda x, y: max(0, math.hypot(x - p[0], y - p[1]) - r), (p[0] - r, p[1] - r, p[0] + r, p[1] + r), net, PITCH * 0.6, CLR + HW)
    i, j = cell(*p)
    for dj in (-1, 0, 1):
        for di in (-1, 0, 1):
            VIAS[(j + dj) * NX + i + di] = net
    VIA_LIST.append((p, net)); HOLES.append((p[0], p[1], VIA_DRILL / 2))


hole_ok = lambda p, gap=0.32: all(math.hypot(p[0] - x, p[1] - y) >= VIA_DRILL / 2 + r + gap for x, y, r in HOLES)


def in_poly(x, y, poly):
    s = False
    for (ax, ay), (bx, by) in zip(poly, poly[1:] + poly[:1]):
        if (ay > y) != (by > y) and x < (bx - ax) * (y - ay) / (by - ay) + ax:
            s = not s
    return s


def poly_dist(poly):
    segs = [seg_dist(a, c) for a, c in zip(poly, poly[1:] + poly[:1])]
    return lambda x, y: 0.0 if in_poly(x, y, poly) else min(f(x, y) for f in segs)


bbox_of = lambda pts: (min(p[0] for p in pts), min(p[1] for p in pts), max(p[0] for p in pts), max(p[1] for p in pts))

edge = [seg_dist(a, c) for a, c in zip(G.outline(), G.outline()[1:] + G.outline()[:1])]
val = lambda x, y: (abs(x) / G.A0) ** G.EXP + (abs(y) / G.A0) ** G.EXP


def edge_dist(x, y):
    v = val(x, y)
    if v >= 1:
        return 0.0
    if v < 0.80:
        return 9.0
    a = math.atan2(math.copysign(abs(y) ** (G.EXP / 2), y), math.copysign(abs(x) ** (G.EXP / 2), x)) / (2 * math.pi) * 120
    return min(edge[(int(a) + d) % 120](x, y) for d in (-2, -1, 0, 1, 2))


for j in range(NY):
    for i in range(NX):
        x, y = cxy(i, j)
        if edge_dist(x, y) < 0.32 + HW:
            owner[0][j * NX + i] = owner[1][j * NX + i] = -1
for n in G.LED:
    x0, y0, t = G.LED[n]
    a = math.radians(t - 90)
    def f(x, y, x0=x0, y0=y0, ca=math.cos(a), sa=math.sin(a)):
        u, v = (x - x0) * ca + (y - y0) * sa, -(x - x0) * sa + (y - y0) * ca
        return max(0, math.hypot(max(abs(u) - 1.4, 0), max(abs(v) - 1.2, 0)) - 0.5)
    for L in (0, 1):
        mark(L, f, (x0 - 2.6, y0 - 2.6, x0 + 2.6, y0 + 2.6), None, 0, 0.31 + HW)
ANT = [G.M(-14, -7.1), G.M(14, -7.1), G.M(14, -18.1), G.M(-14, -18.1)]
for L in (0, 1):
    mark(L, poly_dist(ANT), bbox_of(ANT), None, 0, HW)
    for h in G.HOLES.values():
        mark(L, lambda x, y, h=h: max(0, math.hypot(x - h[0], y - h[1]) - 3.42), (h[0] - 3.4, h[1] - 3.4, h[0] + 3.4, h[1] + 3.4), None, 0, HW)
sw = [G.loc(*G.PL['SW1'], *q) for q in ((-1, 0.3), (1, 0.3), (1, 1.5), (-1, 1.5))]
mark(0, poly_dist(sw), bbox_of(sw), None, 0, HW)
for L, boxes in ((0, G.NOTRACK_TOP), (1, G.NOTRACK_BOT)):
    for q in boxes:
        mark(L, poly_dist(q), bbox_of(q), None, 0, HW)
for k, x, y in cells((-WALL, -WALL, WALL, WALL), 0):
    if math.hypot(x, y) < WALL:
        owner[1][k] = -1
SENSOR = [k for k, x, y in cells((-9, -9, 9, 9), 0) if math.hypot(x, y) < 8]
for k, x, y in cells((-20, 20, 24, 41), 0):
    if (y > 32.5 and x < 2.5) or (x > 0 and 25 < y < 38) or (14 < x and 20 < y < 28):
        soft[1][k] = 4.0
for k, x, y in cells((-20, 32.6, 7.5, 41.5), 0):
    soft[1][k] = 40.0

PADS = []
for fp in b.GetFootprints():
    for pad in fp.Pads():
        net, ctr = pad.GetNetCode() or None, k2d(pad.GetPosition())
        layers = [L for L, lid in ((0, pcbnew.F_Cu), (1, pcbnew.B_Cu)) if pad.IsOnLayer(lid)]
        bb = pad.GetBoundingBox()
        box = (*k2d(pcbnew.VECTOR2I(bb.GetLeft(), bb.GetBottom())), *k2d(pcbnew.VECTOR2I(bb.GetRight(), bb.GetTop())))
        if pad.HasHole():
            d = pad.GetDrillSize(); dx, dy = ToMM(d.x) / 2, ToMM(d.y) / 2
            r, s = min(dx, dy), max(dx, dy) - min(dx, dy)
            ends = [(ctr[0], ctr[1] + k * s) for k in (1, -1)]
            npth = pad.GetAttribute() == pcbnew.PAD_ATTRIB_NPTH
            f = seg_dist(*ends)
            for L in (0, 1):
                mark(L, lambda x, y: max(0, f(x, y) - r), box, None if npth else net, -1, (0.22 if npth else 0.36) + HW)
            HOLES.append((ctr[0], ctr[1], r)); HOLES.extend((e[0], e[1], r) for e in ends)
            if npth:
                continue
        for L in layers:
            poly = pad.GetEffectivePolygon((pcbnew.F_Cu, pcbnew.B_Cu)[L], pcbnew.ERROR_INSIDE)
            o = poly.Outline(0)
            pts = [k2d(o.CPoint(k)) for k in range(o.PointCount())]
            f = poly_dist(pts)
            mark(L, f, box, net if net else None, 0.0, CLR + HW)
            for k, x, y in cells(box, 0.8):
                if f(x, y) < VIA_D / 2 + 0.2:
                    novia[k] = 1
            if L == 0:
                PADS.append((fp.GetReference(), pad, net, layers, ctr, pts))
        if len(layers) == 2 and net:
            VIAS[key(ctr)] = net
print('pads ready', len(PADS), time.strftime('%X'), flush=True)


def free_disk(L, p, r, net):
    for k, x, y in cells((p[0] - r, p[1] - r, p[0] + r, p[1] + r), 0):
        if math.hypot(x - p[0], y - p[1]) <= r and owner[L][k] not in (0, net):
            return False
    return True


def free_seg(L, a, c, net, r=0.0):
    n = max(2, int(math.dist(a, c) / (PITCH / 2)))
    return all(free_disk(L, (a[0] + (c[0] - a[0]) * k / n, a[1] + (c[1] - a[1]) * k / n), r, net) for k in range(n + 1))


for net, L, w, pts in G.FIXED:
    for a, c in zip(pts, pts[1:]):
        if a != c:
            add_track(L, a, c, w, code[net])
for net, p in G.VIAS:
    if novia[key(p)]:
        print('hand via close to a pad:', net, [round(v, 2) for v in p])
    add_via(p, code[net])
for net, L, poly in G.ZONES:
    n, f = code[net], poly_dist(poly)
    for k, x, y in cells(bbox_of(poly), 0.4):
        d = f(x, y)
        if d <= CLR + HW and owner[L][k] in (0, n):
            owner[L][k] = n
            if d <= 0:
                cu[L][k] = n


MOVES = [(1, 0, 1.0), (-1, 0, 1.0), (0, 1, 1.0), (0, -1, 1.0), (1, 1, 1.414), (1, -1, 1.414), (-1, 1, 1.414), (-1, -1, 1.414)]
_D = {}


def disk(r):
    if r not in _D:
        n = int(math.ceil(r / PITCH))
        _D[r] = [dj * NX + di for dj in range(-n, n + 1) for di in range(-n, n + 1) if (di or dj) and math.hypot(di, dj) * PITCH <= r + PITCH * 0.75]
    return _D[r]


def passable(L, k, net, wide):
    ow = owner[L]
    if ow[k] != 0 and ow[k] != net:
        return False
    if wide:
        for dk in disk(wide):
            o = ow[k + dk]
            if o != 0 and o != net:
                return False
    return True


def via_ok(k, net):
    if novia[k]:
        return False
    p = cxy(k % NX, k // NX)
    return hole_ok(p) and free_disk(0, p, 0.28, net) and free_disk(1, p, 0.28, net)


def components(net):
    left, comps = {(L, k) for L in (0, 1) for k in range(N) if cu[L][k] == net}, []
    while left:
        s = left.pop(); comp, stack = [s], [s]
        while stack:
            L, k = stack.pop()
            nb = [(L, k + d) for d in (1, -1, NX, -NX, NX + 1, -NX - 1, NX - 1, 1 - NX)]
            if VIAS.get(k) == net:
                nb.append((1 - L, k))
            for q in nb:
                if q in left:
                    left.remove(q); comp.append(q); stack.append(q)
        comps.append(comp)
    return comps


def astar(net, src, dst, wide, limit=900000):
    goal = set(dst)
    tx = [cxy(k % NX, k // NX) for _, k in dst[::max(1, len(dst) // 30)]]
    rad = 0.5 if len(dst) > 30 else 0.1

    def h(k):
        x, y = cxy(k % NX, k // NX)
        return max(0, min(math.hypot(x - a, y - c) for a, c in tx) - rad) / PITCH
    heap, g, prev, pops = [], {}, {}, 0
    for s in src:
        g[s] = 0.0; heapq.heappush(heap, (h(s[1]), 0.0, s))
    while heap:
        _, gc, s = heapq.heappop(heap)
        if gc > g[s]:
            continue
        if s in goal:
            path = [s]
            while path[-1] in prev:
                path.append(prev[path[-1]])
            return path[::-1]
        pops += 1
        if pops > limit:
            return None
        L, k = s
        for di, dj, c in MOVES:
            k2 = k + di + dj * NX
            s2 = (L, k2)
            if s2 not in goal and not passable(L, k2, net, wide):
                continue
            if di and dj and not (passable(L, k + di, net, 0) and passable(L, k + dj * NX, net, 0)):
                continue
            ng = gc + c * soft[L][k2]
            if ng < g.get(s2, 1e18):
                g[s2] = ng; prev[s2] = s; heapq.heappush(heap, (ng + h(k2), ng, s2))
        s2, ng = (1 - L, k), gc + VIA_COST
        if ng < g.get(s2, 1e18) and (VIAS.get(k) == net or (passable(1 - L, k, net, wide) and via_ok(k, net))):
            g[s2] = ng; prev[s2] = s; heapq.heappush(heap, (ng + h(k), ng, s2))
    return None


def tidy(L, pts, net, w):
    """replace grid staircases by the longest clear 45-degree bends"""
    ok = lambda u, v: u == v or free_seg(L, cxy(*u), cxy(*v), net, w / 2 - HW + 0.06)
    out, i = [pts[0]], 0
    while i < len(pts) - 1:
        a = pts[i]
        for j in range(len(pts) - 1, i, -1):
            c = pts[j]; dx, dy = c[0] - a[0], c[1] - a[1]; m = min(abs(dx), abs(dy))
            sx, sy = (dx > 0) - (dx < 0), (dy > 0) - (dy < 0)
            hit = next((q for q in ((a[0] + sx * m, a[1] + sy * m), (c[0] - sx * m, c[1] - sy * m)) if j == i + 1 or (ok(a, q) and ok(q, c))), None)
            if hit:
                break
        out += [hit, c] if j > i + 1 else [c]
        i = j
    out = [p for k, p in enumerate(out) if k == 0 or p != out[k - 1]]
    return out


def commit(path, net, w):
    runs, run = [], [path[0]]
    for q in path[1:]:
        if q[0] != run[-1][0]:
            runs.append(run)
            if VIAS.get(q[1]) != net:
                add_via(cxy(q[1] % NX, q[1] // NX), net)
            run = [q]
        else:
            run.append(q)
    runs.append(run)
    for run in runs:
        pts = [(k % NX, k // NX) for _, k in run]
        keep = pts[:1] + [m for a, m, c in zip(pts, pts[1:], pts[2:]) if (m[0] - a[0], m[1] - a[1]) != (c[0] - m[0], c[1] - m[1])] + pts[-1:]
        keep = tidy(run[0][0], keep, net, w)
        for u, v in zip(keep, keep[1:]):
            if u != v:
                add_track(run[0][0], cxy(*u), cxy(*v), w, net)


def route_net(name):
    net, w = code[name], WIDTH.get(name, 0.2)
    for k in SENSOR:
        soft[0][k] = 1.0 if name in ('IR_K', 'IR_A', 'IR_R', 'PT_OUT', '+3V3') else 5.0
    for _ in range(40):
        comps = components(net)
        if len(comps) <= 1:
            return True
        comps.sort(key=len)
        dst = [c for comp in comps[1:] for c in comp]
        for ww in [q for q in (w, 0.4, 0.2) if q <= w]:
            path = astar(net, comps[0], dst, round(ww / 2 - HW, 3))
            if path:
                break
        if not path:
            return False
        if ww < w:
            print('   ', name, 'narrowed to', ww)
        commit(path, net, ww)
    return False


def fan_out():
    n, bad = 0, []
    for ref, pad, net, layers, ctr, pts in PADS:
        if net != GND or layers != [0] or ref.startswith('LED') or (ref, pad.GetNumber()) in (('U1', '19'), ('M1', 'MP'), ('SW1', '2')) or ref.startswith('TP'):
            continue
        if any(q == GND and in_poly(t[1][0], t[1][1], pts) for t in TRACKS for q in [t[4]]):
            continue
        hit = None
        for dist in (0.9, 1.05, 1.2, 1.35, 1.5, 1.7, 1.9, 2.2, 2.6):
            for k in range(24):
                a = math.radians(k * 15 + 0)
                v = (ctr[0] + dist * math.cos(a), ctr[1] + dist * math.sin(a))
                if not novia[key(v)] and hole_ok(v) and free_disk(0, v, 0.28, GND) and free_disk(1, v, 0.28, GND) and free_seg(0, ctr, v, GND, 0.06):
                    hit = v; break
            if hit:
                break
        if hit:
            add_track(0, ctr, hit, 0.3, GND); add_via(hit, GND); n += 1
        else:
            bad.append(f'{ref}.{pad.GetNumber()}')
    print('ground fan-out vias', n, 'without via:', bad, flush=True)


def snapshot(path):
    out = bytearray(N * 3)
    for j in range(NY):
        for i in range(NX):
            k, px = j * NX + i, ((NY - 1 - j) * NX + i) * 3
            c0, c1 = cu[0][k], cu[1][k]
            col = (40, 40, 40) if owner[0][k] == -1 and owner[1][k] == -1 else (255, 255, 255)
            if c0: col = (200, 40, 40) if c0 != GND else (130, 60, 60)
            if c1: col = (40, 80, 220) if c1 != GND else (60, 60, 130)
            out[px:px + 3] = bytes(col)
    open(path, 'wb').write(b'P6 %d %d 255\n' % (NX, NY) + bytes(out))


if __name__ == '__main__':
    import finish
    if '--early' in sys.argv:
        snapshot(finish.TMP + '/grid.ppm'); sys.exit()
    first = ['LED1_DIN', 'IR_K', 'IR_A', 'IR_R', 'ILIM', '+3V3']
    for n in first:
        print(n, route_net(n), flush=True)
    fan_out()
    has = {p[2] for p in PADS}
    span = lambda n: (lambda ps: max(p[0] for p in ps) - min(p[0] for p in ps) + max(p[1] for p in ps) - min(p[1] for p in ps))([p[4] for p in PADS if p[2] == code[n]])
    order = first + [n for n in ('LED_PG', 'LED_PGD', 'BOOT', 'IO8', 'PT_OUT', 'LED_DATA', 'IO6', 'IR_EN', 'EN') if n in code]
    order += sorted((n for n in code if n and n != 'GND' and code[n] in has and n not in order and not n.startswith('unconnected')), key=span)
    if os.environ.get('ORDER'):
        o = os.environ['ORDER'].split(','); order = o + [n for n in order if n not in o]
    failed = []
    for n in order:
        t = time.time(); ok = route_net(n)
        if time.time() - t > 1 or not ok:
            print(f'{n:14s} {"ok" if ok else "FAILED"} {time.time() - t:5.1f}s', flush=True)
        if not ok:
            failed.append(n)
    st = 0
    for gy in range(-16, 17):
        for gx in range(-16, 17):
            p = (gx * 3 + (1.5 if gy % 2 else 0), gy * 2.8)
            if val(*p) < 0.93 and not in_poly(*p, G.NOSTITCH) and not novia[key(p)] and hole_ok(p, 0.8) and free_disk(0, p, 0.5, GND) and free_disk(1, p, 0.5, GND):
                add_via(p, GND); st += 1
    print('stitching vias', st, '| tracks', len(TRACKS), '| vias', len(VIA_LIST), '| FAILED:', failed, flush=True)
    for L, a, c, w, net in TRACKS:
        t = pcbnew.PCB_TRACK(b)
        t.SetStart(d2k(*a)); t.SetEnd(d2k(*c)); t.SetWidth(mm(w)); t.SetLayer((pcbnew.F_Cu, pcbnew.B_Cu)[L]); t.SetNetCode(net); b.Add(t)
    for p, net in VIA_LIST:
        v = pcbnew.PCB_VIA(b)
        v.SetPosition(d2k(*p)); v.SetWidth(mm(VIA_D)); v.SetDrill(mm(VIA_DRILL)); v.SetNetCode(net); b.Add(v)

    def tie(pts):
        f, best = poly_dist(pts), None
        bb = bbox_of(pts)
        for k, x, y in cells(bb, 0):
            p = (x, y)
            if in_poly(x, y, pts) and not novia[k] and hole_ok(p) and free_disk(0, p, 0.28, GND) and free_disk(1, p, 0.28, GND):
                d = min(seg_dist(a, c)(x, y) for a, c in zip(pts, pts[1:] + pts[:1]))
                if best is None or d > best[0]:
                    best = (d, p)
        if best:
            v = pcbnew.PCB_VIA(b); v.SetPosition(d2k(*best[1])); v.SetWidth(mm(VIA_D)); v.SetDrill(mm(VIA_DRILL)); v.SetNetCode(GND); b.Add(v)
            HOLES.append((*best[1], VIA_DRILL / 2)); VIA_LIST.append((best[1], GND))
        return best
    finish.run(b, code, tie)
