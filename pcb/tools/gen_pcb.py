import json, math, os, sys, uuid
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pcbnew
import circuit as C

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FPDIR = os.environ['KICAD10_FOOTPRINT_DIR']
OX, OY = 100.0, 100.0
mm = pcbnew.FromMM


def P(x, y):
    return pcbnew.VECTOR2I(mm(OX + x), mm(OY - y))


A0, EXP = 45.5, 2.9


def outline(n=120, a=A0):
    f = lambda c: math.copysign(abs(c) ** (2 / EXP), c) * a
    return [(f(math.cos(2 * math.pi * k / n)), f(math.sin(2 * math.pi * k / n))) for k in range(n)]


LED = {1: (42.34, 8.91, 3.0), 2: (38.56, 26.20, 25.6), 3: (26.20, 38.56, 64.4), 4: (8.91, 42.34, 87.0), 5: (-8.91, 42.34, 93.0),
       6: (-18.00, 40.30, 192.0), 7: (-40.30, 18.00, 78.0), 8: (-42.34, 8.91, 177.0), 9: (-42.34, -8.91, 183.0),
       10: (-38.56, -26.20, 205.6), 11: (-26.20, -38.56, 244.4), 12: (-8.91, -42.34, 267.0), 13: (8.91, -42.34, 273.0),
       14: (26.20, -38.56, 295.6), 15: (38.56, -26.20, 334.4), 16: (42.34, -8.91, 357.0)}
HOLES = {'H1': (31.75, 31.75), 'H2': (-31.75, -31.75), 'H3': (31.75, -31.75)}
RESTS = [(35.51, 14.35), (16.19, 34.71), (-35.51, 14.35), (-35.51, -14.35), (-14.97, -35.26), (14.97, -35.26), (35.51, -14.35)]


def loc(x, y, rot, lx, ly):
    """footprint-local point (KiCad sense, ly down) -> design frame"""
    a = math.radians(rot)
    return (x + lx * math.cos(a) + ly * math.sin(a), y + lx * math.sin(a) - ly * math.cos(a))


def L(i, lx, ly):
    x, y, t = LED[i]
    return loc(x, y, t - 90, lx, ly)


U1 = (-25.18, 25.18, 45)


def M(lx, ly):
    return loc(*U1, lx, ly)


PL = {
    'J1': (0, 42.82, 180), 'SW1': (0, -40.15, 0), 'U1': U1, 'D4': (0, 2.4, 0), 'Q7': (0, -2.4, 0),
    **{k: (*v, 0) for k, v in HOLES.items()},
    'R1': (0.2, 31.4, -90), 'R2': (-2.95, 36.5, 180), 'U9': (3.9, 33.0, -90), 'C37': (3.9, 36.12, 180), 'R36': (3.0, 30.0, 180),
    'R37': (7.3, 32.58, -90), 'C38': (8.35, 29.25, 0), 'C39': (9.5, 31.95, 90), 'R38': (11.8, 29.1, 0), 'U4': (20.5, 18.0, 270), 'C3': (15.2, 21.7, -90), 'C4': (25.85, 15.1, 0),
    'Q2': (21.5, 27.0, 0), 'C1': (25.3, 25.0, 0), 'C5': (21.5, 29.7, 0), 'C11': (17.4, 27.95, 0), 'R13': (17.4, 25.9, 0),
    'R14': (12.4, 22.3, 0), 'Q3': (8.6, 22.3, 0), 'R15': (8.6, 19.6, 0),
    'C7': (*M(-11.2, -4.95), -45), 'C6': (*M(-11.15, -1.05), -45), 'R3': (-26.3, 9.6, 180), 'C8': (-26.3, 7.0, 0), 'SW3': (-32.4, 7.0, 180),
    'R6': (-26.3, 3.0, 180), 'R4': (-26.3, 0.4, 180), 'SW2': (-32.4, 0.4, 180), 'R5': (-12.4, 17.0, 90),
    'TP1': (5.0, 22.0, 0), 'TP2': (1.0, 22.0, 0), 'TP3': (-3.0, 22.0, 0), 'TP4': (-7.0, 22.0, 0), 'TP5': (-11.0, 22.0, 0),
    'TP6': (33.6, -2.6, 0), 'TP7': (42.4, 0.6, 0), 'TP8': (-19.0, 8.6, 0),
    'Q6': (-8.7, 3.4, 0), 'R11': (-12.6, 3.4, -90), 'R9': (-8.6, -2.4, 180), 'R10': (-8.6, -5.0, 180), 'R12': (8.2, 2.4, 180), 'R27': (12.2, 2.4, 180),
    'U5': (33.5, 2.5, 0), 'C36': (36.6, 4.6, -90), 'R17': (36.4, -0.25, 0), 'R26': (30.1, 1.9, -90),
    'M1': (-25.0, -17.0, 0), 'D1': (-25.0, -11.0, 0), 'C2': (-29.2, -12.6, -90), 'Q4': (-20.4, -12.4, 180), 'R19': (-16.8, -12.9, 90),
    'BZ1': (25.0, -20.0, -90), 'R20': (29.9, -11.0, -90), 'D2': (24.5, -12.6, 180), 'Q5': (18.7, -12.2, 0), 'R22': (14.9, -11.9, -90),
}
INNER_X = {1: 0.5, 9: 0.5, 13: 0.5, 2: -0.7, 4: -0.4, 10: -0.7, 12: -0.7, 14: -0.7}
INNER = (1, 9, 13, 2, 4, 7, 10, 12, 14)
for i, (x, y, t) in LED.items():
    PL[f'LED{i}'] = (x, y, t - 90)
    if i == 7:
        PL['C26'] = (*L(7, -1.4, 3.0), t - 90)
    elif i in INNER:
        PL[f'C{19 + i}'] = (*L(i, INNER_X[i], 4.4), t - 180)
    else:
        PL[f'C{19 + i}'] = (*L(i, -5.2, 0.6), t)

FIXED, VIAS, ZONES = [], [], []


def T(net, layer, w, *pts):
    FIXED.append((net, layer, w, list(pts)))


def around(h, r, a0, a1, n=6):
    return [(HOLES[h][0] + r * math.cos(math.radians(a0 + (a1 - a0) * k / n)), HOLES[h][1] + r * math.sin(math.radians(a0 + (a1 - a0) * k / n))) for k in range(n + 1)]


VL, B = '+5V_LED', 3.05
T(VL, 0, 2.0, (6.05, 39.35), L(4, -2.725, B), L(4, 4, B), L(3, -5.2, B), L(3, 3.0, B), *around('H1', 4.6, 155, 295, 8), L(2, -2.725, B), L(2, 4, B),
  L(1, -5.2, B), L(1, 4, B), L(16, -5.2, B), L(16, 4, B), L(15, -5.2, B), L(15, 3.0, B), *around('H3', 4.6, 65, 205, 8), L(14, -2.725, B), L(14, 4, B),
  L(13, -5.2, B), L(13, 3.4, B), (3.6, -35.8), (-3.6, -35.8), L(12, -2.725, B), L(12, 4, B), L(11, -5.2, B), L(11, 3.0, B), *around('H2', 4.6, -25, 115, 8),
  L(10, -2.725, B), L(10, 4, B), L(9, -5.2, B), L(9, 4, B), L(8, -5.2, B), L(8, 3.6, B))
T(VL, 0, 2.0, (-6.05, 39.35), L(5, -2.725, B), L(5, -5.2, B), L(6, -2.725, B))
T(VL, 0, 1.2, L(6, -2.725, B), L(6, -5.2, B))
for i in LED:
    if i != 7:
        T(VL, 0, 0.8, L(i, -2.725, 0.755), L(i, -2.725, B))
        if i not in INNER:
            T(VL, 0, 0.9, L(i, -5.2, 1.55), L(i, -5.2, B))
T(VL, 0, 0.8, L(8, 3.6, B), (-39.7, 13.2), (-40.6, 13.65), (-42.9, 13.65), L(7, -2.35, 3.0)); T(VL, 0, 0.8, L(7, -2.35, 3.0), L(7, -2.725, 0.755))
for s in (1, -1):
    VIAS += [(VL, (s * 6.1, 39.75)), (VL, (s * 6.1, 38.85)), (VL, (s * 7.0, 39.0))]
    T(VL, 1, 0.9, (s * 7.0, 39.0), (s * 6.1, 38.85), (s * 6.1, 39.75)); T(VL, 1, 0.8, (s * 6.1, 39.75), (s * 5.85, 40.75), (s * 5.0, 41.55), (0, 41.55))

DO, DI = (-2.725, -0.755), (2.725, 0.755)
net_in = lambda i: f'LED{i}_DIN'
for i in (1, 3, 9, 11, 13, 15, 8):
    T(net_in(i + 1), 0, 0.2, L(i, *DO), L(i, -3.7, -0.6), L(i, -4.3, 0.6), L(i, -6.2, 0.6), L(i + 1, 3.9, 0.755), L(i + 1, *DI))
for i, h, a in ((2, 'H1', 45), (10, 'H2', 225), (14, 'H3', 315)):
    T(net_in(i + 1), 0, 0.2, L(i, *DO), *around(h, 4.25, a - 38, a + 38), L(i + 1, 3.9, 0.755), L(i + 1, *DI))
T(net_in(13), 0, 0.2, L(12, *DO), (-5.2, -42.3), (5.2, -42.3), L(13, *DI))
T(net_in(5), 0, 0.2, L(4, *DO), (5.4, 42.6)); VIAS += [(net_in(5), (5.4, 42.6)), (net_in(5), (-5.4, 42.6))]
T(net_in(5), 1, 0.2, (5.4, 42.6), (5.3, 42.5), (-5.3, 42.5), (-5.4, 42.6)); T(net_in(5), 0, 0.2, (-5.4, 42.6), L(5, *DI))
T(net_in(6), 0, 0.2, L(5, *DO), L(5, -3.7, -0.6), L(5, -4.3, 0.6), L(5, -6.0, 0.6), (-15.3, 42.7), (-15.7, 43.1), L(6, *DI))
T(net_in(7), 0, 0.2, L(6, *DO), M(11.0, -5.25), M(0.5, -5.25)); VIAS += [(net_in(7), M(0.5, -5.25)), (net_in(7), (-37.2, 15.4))]
T(net_in(7), 1, 0.2, M(0.5, -5.25), (-33.8, 17.9), (-37.2, 15.4)); T(net_in(7), 0, 0.2, (-37.2, 15.4), L(7, *DI))
T(net_in(8), 0, 0.2, L(7, *DO), (-43.55, 19.1), (-43.81, 18.5), (-44.13, 17.0), (-44.3, 15.6), (-44.3, 13.4), (-43.55, 12.65), (-42.2, 12.65), L(8, 3.3, 0.8), L(8, *DI))

for i in LED:
    if i not in (5, 6, 7, 8):
        T('GND', 0, 0.4, L(i, 2.725, -0.755), L(i, 4.0, -0.95)); VIAS.append(('GND', L(i, 4.0, -0.95)))
    if i in INNER and i != 7:
        T('GND', 0, 0.5, L(i, INNER_X[i], 5.35), L(i, INNER_X[i], 6.5)); VIAS.append(('GND', L(i, INNER_X[i], 6.5)))
    elif i != 7:
        T('GND', 0, 0.5, L(i, -5.2, -0.35), L(i, -5.2, -1.6)); VIAS.append(('GND', L(i, -5.2, -1.6)))
T('GND', 0, 0.4, L(6, 2.725, -0.755), L(6, 3.0, -2.0)); VIAS.append(('GND', L(6, 3.0, -2.0)))
T('GND', 0, 0.4, L(7, 2.725, -0.755), (-36.35, 17.3)); VIAS.append(('GND', (-36.35, 17.3)))
T('GND', 0, 0.4, L(7, -0.45, 3.0), L(7, 0.85, 3.0)); VIAS.append(('GND', L(7, 0.85, 3.0)))
T('GND', 0, 0.4, L(5, 2.725, -0.755), (-4.4, 43.6))
T('GND', 0, 0.4, L(8, 2.725, -0.755), L(8, 2.6, -1.9), L(8, 1.5, -2.35)); VIAS.append(('GND', L(8, 1.5, -2.35)))
for s in (1, -1):
    T('GND', 0, 0.35, (s * 3.25, 38.8), (s * 3.25, 39.45), (s * 4.2, 39.45))

T('USB_DP', 0, 0.2, (-0.75, 38.8), (-0.75, 34.7), (-1.35, 34.1), (-16.27, 34.1), M(8.75, 0)); T('USB_DP', 0, 0.2, (0.25, 38.8), (0.25, 37.75), (-0.75, 37.75))
T('USB_DN', 0, 0.2, (-0.25, 38.8), (-0.25, 39.8), (0.75, 39.8), (0.75, 37.45), (-0.35, 36.35), (-0.35, 34.55), (-1.2, 33.7), (-14.54, 33.7), M(8.75, 1.5))
T('CC1', 0, 0.2, (1.25, 38.8), (1.25, 32.7), (0.6, 32.35)); T('CC2', 0, 0.2, (-1.75, 38.8), (-1.75, 36.5), (-2.0, 36.5))

V3 = '+3V3'
T(V3, 0, 1.0, (13.0, 14.0), (-16.82, 14.0), M(-2.0, 8.5)); T(V3, 0, 0.8, M(-2, 8.5), M(-2, -5.0), M(-3, -6), M(-8.75, -6), M(-11.15, -6.3))
T(V3, 0, 0.5, M(-9.0, -6.2), M(-9.95, -5.4), M(-9.95, -2.6), M(-11.15, -2.0))
T(V3, 0, 0.6, (13.11, 10.0), (13.11, 2.4), (13.11, -2.4), (1.0, -2.4)); T(V3, 0, 0.5, (1.0, 14.0), (1.0, 22.0))
T('GND', 0, 0.4, M(-11.15, -4.0), M(-11.15, -3.2)); VIAS.append(('GND', M(-11.15, -3.05)))
T('GND', 0, 0.5, M(-11.15, -0.1), M(-11.15, 1.15)); VIAS.append(('GND', M(-11.15, 1.15)))
T('GND', 0, 0.4, M(-8.75, 6.0), M(-6.0, 6.0)); VIAS.append(('GND', M(-6.0, 6.0)))
U4x, U4y = PL['U4'][:2]
for x in (15.7, 17.0, 18.3, 19.6, 21.4, 22.7, 24.0):
    VIAS += [(V3, (x, U4y - 5.3)), (V3, (x, U4y - 6.6))]
VIAS += [(V3, (x, U4y - 1.05)) for x in (18.1, 19.3, 20.5, 21.7, 22.9)] + [(V3, (17.0, U4y - 2.1)), (V3, (17.0, U4y - 3.4)), (V3, (14.4, U4y - 6.6))]
T('GND', 0, 0.5, (26.8, 15.1), (27.0, 13.4)); T('GND', 0, 0.5, (26.8, 15.1), (27.0, 16.9)); VIAS += [('GND', (27.0, 13.4)), ('GND', (27.0, 16.9))]
for k in (-1.2, 0.2, 1.6):
    VIAS.append(('GND', M(3.15, k)))
VIAS += [('GND', M(k, 2.4)) for k in (0.4, 1.6, 2.8)] + [('GND', M(k, -2.0)) for k in (0.4, 1.6)]

VB, V5 = 'VBUS', '+5V'
T(VB, 0, 0.25, (2.95, 34.1), (2.95, 33.0), (4.85, 33.0), (4.85, 34.1))
T('GND', 0, 0.3, (3.9, 34.14), (3.9, 34.85), (3.0, 35.75))
T('ILIM', 0, 0.2, (3.9, 31.86), (3.9, 30.0)); T('VBUS_D', 0, 0.9, (7.3, 31.04), (7.4, 29.25)); T('VBUS_M', 0, 0.9, (9.3, 29.25), (9.5, 31.0))
T(V5, 0, 1.5, (22.4, 23.1), (26.2, 23.1), (28.4, 20.9), (28.4, -7.7), (29.9, -9.2))
T(V5, 0, 1.5, (5.0, 26.0), (5.0, 22.0)); T(V5, 0, 0.7, (20.36, 26.05), (20.36, 24.0))
T('LED_PG', 0, 0.3, (18.31, 25.9), (18.35, 27.95), (20.36, 27.95), (20.55, 29.7))
T(VB, 0, 0.5, (-2.45, 38.5), (-2.45, 37.9), (-2.85, 37.5)); VIAS += [(VB, (-2.85, 37.5)), (VB, (2.6, 37.5))]
T(VB, 1, 0.8, (-2.85, 37.5), (-1.9, 38.45), (-1.9, 40.05), (-1.45, 40.5), (1.45, 40.5), (1.9, 40.05), (1.9, 38.45), (2.6, 37.75), (2.6, 37.5))
T(VL, 0, 0.5, (34.64, 3.45), (34.64, 5.3), (35.0, 5.55), (36.6, 5.55), (39.0, 5.55))
T(VL, 0, 1.5, (-39.2, -11.1), (-29.2, -11.1), (-26.65, -11.0)); T(VL, 0, 1.0, (-26.65, -11.0), (-26.6, -14.5))
T('MOT_N', 0, 0.8, (-23.4, -14.5), (-23.35, -11.0)); T('MOT_N', 0, 0.8, (-23.35, -11.8), (-21.34, -12.4))
T('BUZ_P', 0, 0.6, (29.9, -12.4), (28.55, -13.4), (28.55, -16.45)); T('BUZ_P', 0, 0.6, (26.15, -12.6), (28.55, -13.4)); T('BUZ_N', 0, 0.6, (22.85, -12.6), (21.45, -14.0), (21.45, -16.45))
T('BUZ_N', 0, 0.6, (19.64, -12.2), (22.85, -12.6))
T('GND', 0, 0.3, (0, -38.6), (0, -37.75)); VIAS.append(('GND', (0, -37.75)))

RECT = lambda x0, y0, x1, y1: [(x0, y0), (x1, y0), (x1, y1), (x0, y1)]
ZONES += [(VB, 0, [(1.7, 39.5), (2.8, 39.5), (2.8, 38.4), (5.1, 38.2), (5.1, 37.0), (5.7, 36.8), (6.4, 34.6), (8.2, 34.6), (8.2, 33.3), (6.2, 33.3), (6.0, 33.5), (4.4, 33.5), (4.4, 37.2), (1.7, 37.2)]),
          (V5, 0, [(4.3, 32.3), (6.1, 32.3), (6.1, 27.9), (14.6, 27.9), (15.6, 28.9), (17.1, 28.9), (17.1, 25.0), (19.5, 25.0), (19.5, 26.6), (21.2, 26.6), (21.2, 24.3), (23.0, 24.0), (23.0, 22.5), (19.2, 22.5), (19.2, 20.5),
                   (17.2, 20.5), (17.2, 21.9), (14.2, 21.9), (14.2, 25.0), (3.8, 25.0), (3.8, 28.8), (4.3, 28.8)]),
          (VL, 0, [(21.75, 30.5), (24.6, 30.5), (28.0, 31.3), (28.2, 27.9), (26.3, 26.4), (24.7, 26.2), (24.7, 24.0), (23.2, 24.0), (23.2, 24.6), (21.75, 24.6)]),
          (V3, 0, [(8.5, U4y - 10.9), (26.4, U4y - 10.9), (26.4, U4y - 0.5), (21.6, U4y - 0.5), (21.6, U4y + 3.8), (19.6, U4y + 3.8), (19.6, U4y - 0.5), (8.5, U4y - 0.5)]),
          (V3, 1, RECT(8.9, U4y - 10.4, 26.0, U4y + 1.1))]
for i in LED:
    ZONES.append((VL, 0, [L(i, -3.6, 0.4), L(i, -2.2, 0.4), L(i, -2.2, 2.6), L(i, -3.6, 2.6)]))
NOTRACK_TOP = [RECT(-17.0, -23.2, 17.0, -15.2)]
NOTRACK_BOT = [RECT(-17.4, -23.6, 17.4, -14.8)]
NOSTITCH = RECT(-13.0, -28.4, 13.0, -23.0)
NAME_Y, NAME_H = -19.2, 5.8


def lib_dir(nick):
    return os.path.join(ROOT, 'lib', 'coaster.pretty') if nick == 'coaster' else os.path.join(FPDIR, nick + '.pretty')


def schematic_nets():
    from sexp import parse, find, find1
    n = parse(open(os.path.join(ROOT, 'coaster.net')).read())
    return {(find1(nd, 'ref')[1], find1(nd, 'pin')[1]): find1(net, 'name')[1] for net in find(find1(n, 'nets'), 'net') for nd in find(net, 'node')}


def poly_shape(b, layer, polyset, width=0.0):
    s = pcbnew.PCB_SHAPE(b, pcbnew.SHAPE_T_POLY)
    s.SetPolyShape(polyset); s.SetLayer(layer); s.SetWidth(mm(width)); s.SetFilled(True); b.Add(s)
    return s


def text(b, txt, x, y, h, layer, rot=0, mirror=False, thick=None):
    t = pcbnew.PCB_TEXT(b)
    t.SetText(txt); t.SetPosition(P(x, y)); t.SetLayer(layer)
    t.SetTextSize(pcbnew.VECTOR2I(mm(h), mm(h))); t.SetTextThickness(mm(thick or max(0.15, h * 0.15)))
    t.SetTextAngleDegrees(rot); t.SetMirrored(mirror)
    t.SetHorizJustify(pcbnew.GR_TEXT_H_ALIGN_CENTER); t.SetVertJustify(pcbnew.GR_TEXT_V_ALIGN_CENTER)
    b.Add(t)
    return t


def name_art(b, layer, x, y, h, mirror=False):
    art = json.load(open(os.path.join(ROOT, 'tools', 'name_art.json')))
    sx = -h if mirror else h
    for loops in art['letters']:
        area = lambda p: abs(sum(a[0] * c[1] - c[0] * a[1] for a, c in zip(p, p[1:] + p[:1])))
        ps = pcbnew.SHAPE_POLY_SET()
        for k, p in enumerate(sorted(loops, key=area, reverse=True)):
            if k == 0:
                ps.NewOutline()
            else:
                ps.NewHole()
            for px, py in p:
                v = P(x + sx * px, y + h * py)
                ps.Append(v.x, v.y, 0, k - 1)
        ps.Fracture()
        poly_shape(b, layer, ps)


def build():
    SN = schematic_nets()
    b = pcbnew.BOARD()
    b.SetCopperLayerCount(2)
    b.GetDesignSettings().SetBoardThickness(mm(1.0))
    b.GetDesignSettings().SetAuxOrigin(P(-50, -50))
    nets = {}

    def net(name):
        if name not in nets:
            nets[name] = pcbnew.NETINFO_ITEM(b, name); b.Add(nets[name])
        return nets[name]

    pts = outline()
    for p, q in zip(pts, pts[1:] + pts[:1]):
        s = pcbnew.PCB_SHAPE(b, pcbnew.SHAPE_T_SEGMENT)
        s.SetStart(P(*p)); s.SetEnd(P(*q)); s.SetLayer(pcbnew.Edge_Cuts); s.SetWidth(mm(0.1)); b.Add(s)

    assert set(PL) == set(C.BY_REF), set(PL) ^ set(C.BY_REF)
    for p in C.parts:
        nick, name = p['fp'].split(':')
        fp = pcbnew.FootprintLoad(lib_dir(nick), name)
        if fp is None:
            raise SystemExit('missing footprint ' + p['fp'])
        fp.SetReference(p['ref']); fp.SetValue(p['value']); fp.SetFPID(pcbnew.LIB_ID(nick, name))
        for k in ('lcsc', 'mpn'):
            if p.get(k):
                fp.SetField(k.upper(), p[k])
        fp.SetField('Datasheet', '')
        for fld in fp.GetFields():
            if fld.GetName() in ('LCSC', 'MPN', 'Datasheet'):
                fld.SetVisible(False); fld.SetLayer(pcbnew.F_Fab)
        fp.SetPath(pcbnew.KIID_PATH('/' + str(uuid.uuid5(uuid.NAMESPACE_URL, 'coaster/sym/' + p['ref']))))
        fp.SetSheetname('Root'); fp.SetSheetfile('coaster.kicad_sch')
        if not p.get('jlc', True):
            fp.SetExcludedFromBOM(True); fp.SetExcludedFromPosFiles(True)
        x, y, rot = PL[p['ref']]
        fp.SetPosition(P(x, y)); fp.SetOrientationDegrees(rot)
        for pad in fp.Pads():
            n = pad.GetNumber(); nn = SN.get((p['ref'], n))
            if n == '' or nn is None:
                continue
            if p['pins'].get(n) and nn.lstrip('/') != p['pins'][n]:
                raise SystemExit(f"netlist disagrees on {p['ref']}.{n}: {nn} vs {p['pins'][n]}")
            pad.SetNet(net(nn))
        b.Add(fp)
    return b, net


if __name__ == '__main__':
    b, net = build()
    out = os.path.join(ROOT, 'coaster.kicad_pcb')
    b.Save(out)
    print('saved', out, len(C.parts), 'items')
