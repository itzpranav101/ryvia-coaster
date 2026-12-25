import os, sys, uuid, copy
sys.path.insert(0, os.path.dirname(__file__))
import circuit as C
import symlib
from sexp import Sym, dump

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
C.LIBS['coaster'] = os.path.join(ROOT, 'lib', 'coaster.kicad_sym')
U = lambda: str(uuid.uuid5(uuid.NAMESPACE_URL, 'coaster/' + '/'.join(map(str, _ctr.__next__()))))
import itertools
_ctr = ((i,) for i in itertools.count())
SHEET_UUID = str(uuid.uuid5(uuid.NAMESPACE_URL, 'coaster/root'))


def libpath(lib_id):
    nick = lib_id.split(':')[0]
    return C.LIBS.get(nick) or f'{C.SYMDIR}/{nick}.kicad_sym'


syms = {}
for p in C.parts + [dict(lib='power:PWR_FLAG')]:
    if p['lib'] not in syms:
        nick, name = p['lib'].split(':')
        syms[p['lib']] = symlib.load(libpath(p['lib']), name, nick)

BLOCKS = [('power', 'USB-C input, 3.3 V regulator'), ('mcu', 'ESP32-C3 module, boot/reset, test pads'),
          ('io', 'Click button, IR bottle sensor'), ('drv', 'LED rail switch, motor, buzzer'),
          ('ring', 'LED data buffer, 16 LEDs shining down')]
REGION = {'power': (20, 30, 200), 'mcu': (210, 30, 400), 'io': (410, 30, 580),
          'drv': (20, 200, 300), 'ring': (310, 200, 580)}
G = 2.54
snap = lambda v: round(v / G) * G


def ext(p):
    s = syms[p['lib']]
    x0, y0, x1, y1 = symlib.bbox(s)
    labw = 0
    for pin in symlib.pins(s):
        net = p['pins'].get(pin['number'])
        labw = max(labw, len(net or '') * 1.0 + 3)
        x0, x1 = min(x0, pin['x']), max(x1, pin['x'])
        y0, y1 = min(y0, pin['y']), max(y1, pin['y'])
    vert = lambda ang: max([4] + [len(p['pins'].get(q['number']) or '') * 1.0 + 3 for q in symlib.pins(s) if q['angle'] == ang])
    if p['lib'] == 'Mechanical:MountingHole':
        x1 += 9
    return x0 - labw, -y1 - vert(270), x1 + labw, -y0 + vert(90)


out = [Sym('kicad_sch'), [Sym('version'), 20250114], [Sym('generator'), 'coaster_gen'], [Sym('generator_version'), '10.0'],
       [Sym('uuid'), SHEET_UUID], [Sym('paper'), 'A2'],
       [Sym('title_block'), [Sym('title'), 'Smart water-bottle coaster'], [Sym('date'), '2026-12-23'], [Sym('rev'), 'E'],
        [Sym('comment'), 1, '2-layer 1.0 mm PCB, all parts on top, 3D-printed rounded square dish'],
        [Sym('comment'), 2, 'ESP32-C3 BLE, IR bottle sensor, 16 LEDs, button, motor, buzzer, USB-C']]]
lib_symbols = [Sym('lib_symbols')]
for k, s in syms.items():
    lib_symbols.append(s)
out.append(lib_symbols)
items = []


def eff(just=None, hide=False):
    e = [Sym('effects'), [Sym('font'), [Sym('size'), 1.27, 1.27]]]
    if just:
        e.append([Sym('justify')] + [Sym(j) for j in just])
    if hide:
        e.append([Sym('hide'), Sym('yes')])
    return e


def label(net, x, y, ang):
    just = {0: ['left', 'bottom'], 90: ['left', 'bottom'], 180: ['right', 'bottom'], 270: ['right', 'bottom']}[ang]
    items.append([Sym('label'), net, [Sym('at'), x, y, ang], eff(just), [Sym('uuid'), U()]])


def place(p, X, Y):
    s = syms[p['lib']]
    props = []
    ref_y, val_y = Y - (-symlib.bbox(s)[1] if False else 0), Y
    x0, y0, x1, y1 = symlib.bbox(s)
    rx = X + x1 + 1.5
    right = sum(1 for q in symlib.pins(s) if q['angle'] == 180 and q['x'] > 0)
    fx, ry, vy = X + x1 + 1, Y - 1.3, Y + 1.3
    if right > 2:
        fx, ry, vy = X + x0, Y - y1 - 5.1, Y - y1 - 2.5
    elif right:
        fx, ry, vy = X + 1.5, Y - max(y1, 2.54) - 1.6, Y + max(-y0, 2.54) + 1.6
    fields = [('Reference', p['ref'], fx, ry, False), ('Value', p['value'], fx, vy, False),
              ('Footprint', p['fp'], X, Y, True), ('Datasheet', '', X, Y, True)]
    if p.get('lcsc'):
        fields.append(('LCSC', p['lcsc'], X, Y, True))
    if p.get('mpn'):
        fields.append(('MPN', p['mpn'], X, Y, True))
    node = [Sym('symbol'), [Sym('lib_id'), p['lib']], [Sym('at'), X, Y, 0], [Sym('unit'), 1],
            [Sym('exclude_from_sim'), Sym('no')], [Sym('in_bom'), Sym('yes' if p.get('jlc', True) else 'no')],
            [Sym('on_board'), Sym('yes')], [Sym('dnp'), Sym('no')], [Sym('uuid'), p['uuid']]]
    for name, val, fx, fy, hide in fields:
        node.append([Sym('property'), name, val, [Sym('at'), fx, fy, 0], eff(['left'], hide)])
    seen = {}
    for pin in symlib.pins(s):
        node.append([Sym('pin'), pin['number'], [Sym('uuid'), U()]])
        px, py = X + pin['x'], Y - pin['y']
        key = (round(px, 2), round(py, 2))
        net = p['pins'].get(pin['number'], 'MISSING') if pin['number'] in p['pins'] else 'MISSING'
        if pin['number'].startswith('['):
            net = 'GND'
        if net == 'MISSING':
            if pin['type'] == 'no_connect':
                continue
            raise SystemExit(f"{p['ref']} pin {pin['number']} not in circuit")
        if key in seen:
            if seen[key] != net:
                raise SystemExit(f"{p['ref']} stacked pins differ {seen[key]} {net}")
            continue
        seen[key] = net
        if net is None:
            if pin['type'] != 'no_connect':
                items.append([Sym('no_connect'), [Sym('at'), px, py], [Sym('uuid'), U()]])
            continue
        label(net, px, py, int((pin['angle'] + 180) % 360))
    node.append([Sym('instances'), [Sym('project'), 'coaster', [Sym('path'), '/' + SHEET_UUID,
                                                                   [Sym('reference'), p['ref']], [Sym('unit'), 1]]]])
    items.append(node)


for blk, title in BLOCKS:
    x0, y0, x1 = REGION[blk]
    items.append([Sym('text'), title.upper(), [Sym('at'), x0, y0 - 8, 0],
                  [Sym('effects'), [Sym('font'), [Sym('size'), 2.5, 2.5], [Sym('bold'), Sym('yes')]], [Sym('justify'), Sym('left')]],
                  [Sym('uuid'), U()]])
    cx, cy, rowh = x0, y0, 0
    for p in [q for q in C.parts if q['block'] == blk]:
        p['uuid'] = str(uuid.uuid5(uuid.NAMESPACE_URL, 'coaster/sym/' + p['ref']))
        ex0, ey0, ex1, ey1 = ext(p)
        w, h = ex1 - ex0 + 4, ey1 - ey0 + 3
        if cx + w > x1:
            cx, cy, rowh = x0, cy + rowh, 0
        X, Y = snap(cx - ex0), snap(cy - ey0)
        place(p, X, Y)
        cx += w
        rowh = max(rowh, h)

drivers, sinks = set(), set()
for p in C.parts:
    for pin in symlib.pins(syms[p['lib']]):
        net = 'GND' if pin['number'].startswith('[') else p['pins'].get(pin['number'])
        if not net:
            continue
        if pin['type'] in ('power_out',):
            drivers.add(net)
        if pin['type'] == 'power_in':
            sinks.add(net)
fx = 30
for net in sorted(sinks - drivers):
    if net in drivers:
        continue
    p = dict(ref=f'#FLG{fx}', lib='power:PWR_FLAG', value='PWR_FLAG', fp='', lcsc='', pins={'1': net}, jlc=False,
             uuid=str(uuid.uuid5(uuid.NAMESPACE_URL, 'coaster/flag/' + net)))
    place(p, snap(fx), snap(395))
    items[-1][6] = [Sym('in_bom'), Sym('no')]
    items[-1][7] = [Sym('on_board'), Sym('no')]
    fx += 25

out.extend(items)
out.append([Sym('sheet_instances'), [Sym('path'), '/', [Sym('page'), '1']]])
open(os.path.join(ROOT, 'coaster.kicad_sch'), 'w').write(dump(out) + '\n')
open(os.path.join(ROOT, 'sym-lib-table'), 'w').write(
    '(sym_lib_table\n  (version 7)\n  (lib (name "coaster")(type "KiCad")(uri "${KIPRJMOD}/lib/coaster.kicad_sym")(options "")(descr ""))\n)\n')
open(os.path.join(ROOT, 'fp-lib-table'), 'w').write(
    '(fp_lib_table\n  (version 7)\n  (lib (name "coaster")(type "KiCad")(uri "${KIPRJMOD}/lib/coaster.pretty")(options "")(descr ""))\n)\n')
print('wrote schematic with', len(C.parts), 'parts; flags on', sorted(sinks - drivers))
