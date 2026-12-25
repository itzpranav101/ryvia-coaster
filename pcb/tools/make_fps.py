import os, sys, uuid

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from sexp import Sym, dump, find, find1, parse

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LIB = os.path.join(ROOT, 'lib', 'coaster.pretty')


class F:
    def __init__(s, name, descr, ref='REF**', yref=0, yval=0):
        s.name, s.n = name, 0
        s.o = [f'(footprint "{name}" (version 20241229) (generator "coaster_fps") (layer "F.Cu") (descr "{descr}")',
               f'  (property "Reference" "{ref}" (at 0 {yref} 0) (layer "F.SilkS") {s.u()} (effects (font (size 0.8 0.8) (thickness 0.12))))',
               f'  (property "Value" "{name}" (at 0 {yval} 0) (layer "F.Fab") {s.u()} (effects (font (size 0.8 0.8) (thickness 0.12))))',
               '  (attr smd)']

    def u(s):
        s.n += 1
        return f'(uuid "{uuid.uuid5(uuid.NAMESPACE_URL, s.name + str(s.n))}")'

    def pad(s, num, x, y, w, h, layers='"F.Cu" "F.Mask" "F.Paste"', rr=0.15):
        s.o.append(f'  (pad "{num}" smd roundrect (at {x:.4g} {y:.4g}) (size {w:.4g} {h:.4g}) (layers {layers}) (roundrect_rratio {rr}) {s.u()})')

    def line(s, layer, *p, w=0.12):
        for a, b in zip(p, p[1:]):
            s.o.append(f'  (fp_line (start {a[0]:.5g} {a[1]:.5g}) (end {b[0]:.5g} {b[1]:.5g}) (stroke (width {w}) (type solid)) (layer "{layer}") {s.u()})')

    def rect(s, layer, x0, y0, x1, y1, w=0.05):
        s.line(layer, (x0, y0), (x1, y0), (x1, y1), (x0, y1), (x0, y0), w=w)

    def arc(s, layer, a, m, b, w):
        s.o.append(f'  (fp_arc (start {a[0]:.5g} {a[1]:.5g}) (mid {m[0]:.5g} {m[1]:.5g}) (end {b[0]:.5g} {b[1]:.5g}) (stroke (width {w}) (type solid)) (layer "{layer}") {s.u()})')

    def text(s, t, layer, x, y):
        s.o.append(f'  (fp_text user "{t}" (at {x} {y} 0) (layer "{layer}") {s.u()} (effects (font (size 0.8 0.8) (thickness 0.12))))')

    def circle(s, layer, x, y, r):
        s.o.append(f'  (fp_circle (center {x} {y}) (end {x + r} {y}) (stroke (width 0.1) (type solid)) (fill yes) (layer "{layer}") {s.u()})')

    def save(s):
        open(os.path.join(LIB, s.name + '.kicad_mod'), 'w').write('\n'.join(s.o) + '\n)\n')
        print('wrote', s.name)


def led():
    """Reverse mount: the light face goes down into the board hole. The datasheet's TOP VIEW is the light side
    (1 VDD top left, 2 DOUT bottom left, 3 GND bottom right, 4 DIN top right). Seen from the component side it is
    mirrored; turned 180 degrees that gives 1 bottom left, 2 top left, 3 top right, 4 bottom right, as below."""
    f = F('LED_SK6812MINI-EA_ReverseMount', 'OPSCO SK6812MINI-EA, reverse mount, light through a 3.8 x 3.4 mm board hole; 1.4 mm high above the board', yref=-2.6, yval=2.6)
    for n, x, y in (('1', -1, 1), ('2', -1, -1), ('3', 1, -1), ('4', 1, 1)):
        f.pad(n, 2.725 * x, 0.755 * y, 0.85, 0.82)
    X, Y, R, k = 1.9, 1.7, 0.5, 0.5 * (1 - 2 ** -0.5)
    for a, b in (((-X + R, -Y), (X - R, -Y)), ((X, -Y + R), (X, Y - R)), ((X - R, Y), (-X + R, Y)), ((-X, Y - R), (-X, -Y + R))):
        f.line('Edge.Cuts', a, b, w=0.1)
    for sx, sy in ((1, -1), (1, 1), (-1, 1), (-1, -1)):
        f.arc('Edge.Cuts', (sx * (X - R), sy * Y), (sx * (X - k), sy * (Y - k)), (sx * X, sy * (Y - R)), 0.1)
    f.rect('F.CrtYd', -3.45, -1.95, 3.45, 1.95)
    f.rect('F.Fab', -1.6, -1.4, 1.6, 1.4, 0.1)
    f.line('F.Fab', (-1.6, 0.9), (-1.1, 1.4), w=0.1)
    f.circle('F.SilkS', -3.65, 0.755, 0.12)
    f.save()


def motor():
    """Origin = middle of the land pattern. The weight turns past the end of the pads, 0.2 mm above the board (nominal).
    Terminal + is left, - is right when the weight points down (both makers' bottom views, mirrored)."""
    f = F('Motor_KOTL_Z3OC1T8219731', 'KOTL Z3OC1T8219731 / LEADER LD-SM-430 reflow vibration motor, 11 x 4.6 x 3.6 mm; weight end is +Y', yref=-4.8, yval=8.4)
    o = -3.475
    f.pad('1', -1.6, o + 1.0, 1.0, 1.6)
    f.pad('2', 1.6, o + 1.0, 1.0, 1.6)
    f.pad('MP', 0, o + 1.55, 1.0, 1.6, '"F.Cu" "F.Mask"', 0)
    f.pad('MP', 0, o + 4.55, 3.4, 4.4, '"F.Cu" "F.Mask"', 0)
    f.pad('', 0, o + 1.55, 0.8, 1.4, '"F.Paste"')
    for x in (-0.85, 0.85):
        for y in (-1.45, 0, 1.45):
            f.pad('', x, o + 4.55 + y, 1.4, 1.2, '"F.Paste"')
    f.rect('F.Fab', -2.0, o, 2.0, o + 6.7, 0.1)
    f.rect('F.Fab', -1.7, o + 7.5, 1.7, o + 10.5, 0.1)
    f.line('F.CrtYd', (-2.55, o - 0.6), (2.55, o - 0.6), (2.55, o + 7.2), (2.2, o + 7.2), (2.2, o + 11.1), (-2.2, o + 11.1), (-2.2, o + 7.2), (-2.55, o + 7.2), (-2.55, o - 0.6), w=0.05)
    f.line('F.SilkS', (-2.45, o + 2.1), (-2.45, o + 6.8), (-2.2, o + 6.8)); f.line('F.SilkS', (2.45, o + 2.1), (2.45, o + 6.8), (2.2, o + 6.8))
    f.text('+', 'F.SilkS', -2.75, o + 0.9)
    f.text('SPINS', 'F.Fab', 0, o + 9.0)
    f.save()


def ir():
    f = F('IR_0805_Everlight_17-21C', 'Everlight HIR17-21C (1 cathode, 2 anode) and PT17-21C (1 emitter, 2 collector), 2.0 x 1.25 x 1.0 mm, lens up', yref=-1.5, yval=1.5)
    f.pad('1', -1.0, 0, 0.8, 1.25); f.pad('2', 1.0, 0, 0.8, 1.25)
    f.rect('F.CrtYd', -1.75, -0.9, 1.65, 0.9); f.rect('F.Fab', -1.0, -0.625, 1.0, 0.625, 0.1)
    f.line('F.Fab', (-0.6, -0.625), (-0.6, 0.625), w=0.1)
    f.line('F.SilkS', (-1.64, -0.8), (-1.64, 0.8))
    f.save()


def testpad():
    f = F('TestPad_D1.5mm', 'bare round test pad, 1.5 mm', yref=-1.6, yval=1.6)
    f.o[3] = '  (attr exclude_from_pos_files exclude_from_bom)'
    f.o.append(f'  (pad "1" smd circle (at 0 0) (size 1.5 1.5) (layers "F.Cu" "F.Mask") {f.u()})')
    f.o.append(f'  (fp_circle (center 0 0) (end 1.25 0) (stroke (width 0.05) (type solid)) (fill no) (layer "F.CrtYd") {f.u()})')
    f.save()


def hole():
    """Screw hole, not plated. Rule area keeps copper and parts out to radius 3.4 on both layers (case-interface.md section 3)."""
    f = F('Hole_2.4mm_bare', '2.4 mm bare screw hole, copper and parts kept out to radius 3.4', yref=-4.2, yval=4.2)
    f.o[3] = '  (attr exclude_from_pos_files exclude_from_bom)'
    f.o.append(f'  (pad "" np_thru_hole circle (at 0 0) (size 2.4 2.4) (drill 2.4) (layers "*.Cu" "*.Mask") {f.u()})')
    from math import cos, pi, sin
    pts = ' '.join(f'(xy {3.4 * cos(k * pi / 18):.4f} {3.4 * sin(k * pi / 18):.4f})' for k in range(36))
    f.o.append(f'  (zone (net 0) (net_name "") (layers "F.Cu" "B.Cu") {f.u()} (hatch edge 0.5) (connect_pads (clearance 0)) (min_thickness 0.25)'
               ' (keepout (tracks not_allowed) (vias not_allowed) (pads allowed) (copperpour not_allowed) (footprints not_allowed))'
               f' (fill (thermal_gap 0.5) (thermal_bridge_width 0.5)) (polygon (pts {pts})))')
    f.o.append(f'  (fp_circle (center 0 0) (end 3.4 0) (stroke (width 0.05) (type solid)) (fill no) (layer "F.CrtYd") {f.u()})')
    f.save()


def stock(lib, n, name):
    fp = parse(open(os.path.join(os.environ['KICAD10_FOOTPRINT_DIR'], lib + '.pretty', n + '.kicad_mod'), encoding='utf-8').read())
    fp[1] = name
    for p in find(fp, 'property'):
        if p[1] == 'Value':
            p[2] = name
    return fp


def nosilk(fp):
    """drop stock outline strokes that come closer than 0.15 to a pad, a peg hole or the board edge"""
    fp[:] = [e for e in fp if not (isinstance(e, list) and e[0] == 'fp_line' and find1(e, 'layer')[1] == 'F.SilkS')]


def put(fp, name):
    open(os.path.join(LIB, name + '.kicad_mod'), 'w').write(dump(fp) + '\n')
    print('wrote', name)


def setp(p, at=None, size=None, drill=None):
    if at:
        find1(p, 'at')[1:] = list(at)
    if size:
        find1(p, 'size')[1:] = list(size)
    if drill:
        find1(p, 'drill')[1:] = list(drill)


def wroom():
    """Stock part, stock antenna keep-out, stock paste windows; only the 12 vias inside the ground pad go."""
    fp = stock('RF_Module', 'ESP32-C3-WROOM-02', 'ESP32-C3-WROOM-02')
    fp[:] = [e for e in fp if not (isinstance(e, list) and e[0] == 'pad' and find1(e, 'drill'))]
    put(fp, 'ESP32-C3-WROOM-02')


def usb():
    """Shell rings 0.25 all round (JLCPCB recommended; the drawing's own pads give 0.15, KiCad's 0.20, minimum 0.18),
    front slots 1.4 long as drawn, pegs 0.60, paste on the shell legs, board edge line on Dwgs.User at y = 3.19."""
    name = 'USB_C_HRO_TYPE-C-31-M-12'
    fp = stock('Connector_USB', 'USB_C_Receptacle_HRO_TYPE-C-31-M-12', name)
    for p in find(fp, 'pad'):
        x, y = map(float, find1(p, 'at')[1:3])
        if p[1] == 'SH':
            rear = y < 0
            setp(p, (4.325 if x > 0 else -4.325, -3.13 if rear else 1.05), (1.1, 2.2 if rear else 1.9), (Sym('oval'), 0.6, 1.7 if rear else 1.4))
            find1(p, 'layers')[1:] = ['*.Cu', '*.Mask', 'F.Paste']
        elif p[1] == '':
            setp(p, None, (0.6, 0.6), (0.6,))
    nosilk(fp)
    fp.append(parse('(fp_line (start -4.4 3.19) (end 4.4 3.19) (stroke (width 0.1) (type solid)) (layer "Dwgs.User") (uuid "5c1c8d8e-0000-4000-8000-000000000001"))'))
    put(fp, name)


def alps():
    """Pads trimmed so copper stays 0.2 or more from the two peg holes; Alps' 'prohibited area of copper tracks' as a rule area."""
    name = 'SW_Alps_SKRTLAE010'
    fp = stock('Button_Switch_SMD', 'SW_Push_1P1T-MP_NO_Horizontal_Alps_SKRTLAE010', name)
    for p in find(fp, 'pad'):
        x = float(find1(p, 'at')[1])
        s = 1 if x > 0 else -1
        if p[1] == '1':
            setp(p, (s * 1.16, -0.9), (0.62, 1.8))
        elif p[1] == 'MP':
            setp(p, (s * 1.85, 1.075), (1.3, 0.85))
    nosilk(fp)
    fp.append(parse('(zone (net 0) (net_name "") (layer "F.Cu") (uuid "5c1c8d8e-0000-4000-8000-000000000002") (hatch edge 0.5) (connect_pads (clearance 0)) (min_thickness 0.25)'
                    ' (keepout (tracks not_allowed) (vias not_allowed) (pads allowed) (copperpour not_allowed) (footprints allowed))'
                    ' (fill (thermal_gap 0.5) (thermal_bridge_width 0.5)) (polygon (pts (xy -1 0.3) (xy 1 0.3) (xy 1 1.5) (xy -1 1.5))))'))
    put(fp, name)


SILVER, BLACK, WHITE, BLUE = (0.75, 0.75, 0.77), (0.08, 0.08, 0.08), (0.92, 0.92, 0.9), (0.2, 0.25, 0.4)
BLOCKS = {
    'USB_C_HRO_TYPE-C-31-M-12': [(-4.47, -3.65, 0, 4.47, 3.65, 3.26, SILVER), (-3.6, 3.65, 0.8, 3.6, 3.68, 2.5, BLACK), (-3.2, -4.4, 0, 3.2, -3.65, 0.25, SILVER)],
    'SW_Alps_SKRTLAE010': [(-2.25, -1.2, 0, 2.25, 1.2, 3.3, SILVER), (-1.1, 1.2, 1.0, 1.1, 2.05, 2.4, BLACK)],
    'Buzzer_MLT-8530': [(-4.25, -4.25, 0, 4.25, 4.25, 3.0, BLACK), (-1, 4.25, 1.0, 1, 4.28, 2.0, WHITE)],
    'Motor_KOTL_Z3OC1T8219731': [(-2.0, -3.475, 0, 2.0, 3.2, 3.6, SILVER), (-1.6, 4.0, 0.3, 1.6, 7.0, 3.4, BLUE)],
    'LED_SK6812MINI-EA_ReverseMount': [(-1.6, -1.4, -0.6, 1.6, 1.4, 1.4, WHITE), (-2.7, -1.05, 0, 2.7, -0.45, 0.15, SILVER), (-2.7, 0.45, 0, 2.7, 1.05, 0.15, SILVER)],
    'IR_0805_Everlight_17-21C': [(-1.0, -0.62, 0, 1.0, 0.62, 0.4, WHITE), (-0.55, -0.6, 0.4, 0.55, 0.6, 1.0, BLUE)]}


def blocks():
    os.makedirs(os.path.join(ROOT, 'lib', '3d'), exist_ok=True)
    for n, bs in BLOCKS.items():
        o = ['#VRML V2.0 utf8']
        for x0, y0, z0, x1, y1, z1, c in bs:
            t = [((x0 + x1) / 2, -(y0 + y1) / 2, (z0 + z1) / 2), (x1 - x0, y1 - y0, z1 - z0)]
            f = lambda v: ' '.join('%.5f' % (q / 2.54) for q in v)
            o.append('Transform { translation %s children Shape { appearance Appearance { material Material { diffuseColor %s specularColor 0.2 0.2 0.2 } } geometry Box { size %s } } }' % (f(t[0]), '%g %g %g' % c, f(t[1])))
        open(os.path.join(ROOT, 'lib', '3d', n + '.wrl'), 'w').write('\n'.join(o) + '\n')
        p = os.path.join(LIB, n + '.kicad_mod'); fp = parse(open(p, encoding='utf-8').read())
        fp[:] = [e for e in fp if not (isinstance(e, list) and e[0] == 'model')]
        fp.append(parse('(model "${KIPRJMOD}/lib/3d/%s.wrl" (offset (xyz 0 0 0)) (scale (xyz 1 1 1)) (rotate (xyz 0 0 0)))' % n))
        open(p, 'w').write(dump(fp) + '\n')


if __name__ == '__main__':
    for f in (led, motor, ir, testpad, hole, wroom, usb, alps):
        f()
    blocks()
