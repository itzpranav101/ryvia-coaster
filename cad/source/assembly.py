# puts the whole coaster together: the four case parts, the board and every part on it
# the board outline, holes and part positions are read straight from pcb/coaster.kicad_pcb
# the parts on the board are simple shapes with the right outside size, not detailed models
#
#   pip install cadquery
#   python cad/source/assembly.py
import os, re
import cadquery as cq

HERE = os.path.dirname(os.path.abspath(__file__))
CAD = os.path.dirname(HERE)
PCB = os.path.join(os.path.dirname(CAD), 'pcb', 'coaster.kicad_pcb')

BOARD_BOTTOM, BOARD_THICK = 3.0, 1.0      # the board sits on the base
TOP = BOARD_BOTTOM + BOARD_THICK
CENTRE = 100.0                            # middle of the board in the kicad file

BLACK, WHITE, METAL = cq.Color(.07, .07, .08), cq.Color(.93, .93, .91), cq.Color(.75, .76, .78)
TAN, BLUE, GREEN = cq.Color(.72, .62, .47), cq.Color(.15, .2, .35), cq.Color(.05, .22, .14)
SILVER = cq.Color(.80, .81, .83)


# ---- read the kicad file
def read(path):
    tok = re.findall(r'"(?:[^"\\]|\\.)*"|\(|\)|[^\s()]+', open(path).read())
    stack = [[]]
    for t in tok:
        if t == '(':
            stack.append([])
        elif t == ')':
            x = stack.pop()
            stack[-1].append(x)
        else:
            stack[-1].append(t.strip('"'))
    return stack[0][0]


def every(node, key):
    return [x for x in node if isinstance(x, list) and x and x[0] == key]


def first(node, key):
    return (every(node, key) or [None])[0]


def nums(node):
    return [float(v) for v in node[1:]]


def edges(node, prefix):
    out = []
    for e in node:
        if isinstance(e, list) and e and e[0] in (prefix + '_line', prefix + '_arc'):
            if first(e, 'layer')[1] == 'Edge.Cuts':
                p = {k: nums(first(e, k))[:2] for k in ('start', 'mid', 'end') if first(e, k)}
                out.append(p)
    return out


def wire(list_of_edges, move):
    made = []
    for e in list_of_edges:
        a, b = cq.Vector(*move(e['start'])), cq.Vector(*move(e['end']))
        if 'mid' in e:
            made.append(cq.Edge.makeThreePointArc(a, cq.Vector(*move(e['mid'])), b))
        else:
            made.append(cq.Edge.makeLine(a, b))
    return cq.Wire.assembleEdges(made)


# ---- simple shapes for the parts, standing on z = 0, y up
def box(w, d, h, x=0, y=0, z=0):
    return cq.Workplane('XY', origin=(x, y, z)).rect(w, d).extrude(h)


def chip(w, d, h, pads):
    legs = [box(min(pw, 1.0), pd * .75, .15, px, -py) for px, py, pw, pd in pads]
    return [(box(w, d, h - .1, z=.1), BLACK)] + [(l, METAL) for l in legs]


def two_ends(l, w, h, colour):
    e = l * .2
    return [(box(l - 2 * e, w, h), colour), (box(e, w, h, -(l - e) / 2), METAL), (box(e, w, h, (l - e) / 2), METAL)]


def shape(ref, lib, pads):
    name = lib.split(':')[1]
    if name.startswith('C_0805'):
        return two_ends(2.0, 1.25, 1.25, TAN)
    if name.startswith('C_1206'):
        return two_ends(3.2, 1.6, 1.6, TAN)
    if name.startswith('R_0805'):
        return two_ends(2.0, 1.25, .5, BLACK)
    if name.startswith('R_1206'):
        return two_ends(3.2, 1.6, .55, BLACK)
    if name.startswith('D_SOD-123'):
        return two_ends(3.6, 1.0, .15, METAL) + [(box(2.7, 1.6, 1.0, z=.15), BLACK)]
    if name == 'SOT-23':
        return chip(1.3, 2.9, 1.1, pads)
    if name in ('SOT-23-5', 'SOT-23-6'):
        return chip(1.6, 2.9, 1.15, pads)
    if name.startswith('SOT-223'):
        return chip(3.5, 6.5, 1.6, pads)
    if name.startswith('SW_SPST'):
        return [(box(3.9, 3.0, 1.5), METAL), (cq.Workplane('XY', origin=(0, 0, 1.5)).circle(.9).extrude(.5), BLACK)]
    if name.startswith('IR_0805'):
        return [(box(2.0, 1.24, .4), WHITE), (box(1.1, 1.2, .6, z=.4), BLUE)]
    if name.startswith('LED_SK6812'):      # hangs through its window and shines down
        return [(box(3.2, 2.8, 2.0, z=-.6), WHITE), (box(5.4, .6, .15, y=.75), METAL), (box(5.4, .6, .15, y=-.75), METAL)]
    if name.startswith('ESP32'):
        return [(box(18, 20, .8, y=3.1), GREEN), (box(15.8, 13.6, 2.4, y=.3, z=.8).edges('|Z').fillet(.5), METAL)]
    if name.startswith('SW_Alps'):
        return [(box(4.5, 2.4, 3.3), METAL), (box(2.2, .85, 1.4, y=-1.625, z=1.0), BLACK)]
    if name.startswith('Motor'):
        return [(box(4.0, 6.68, 3.6, y=.14), METAL), (box(3.2, 3.0, 3.1, y=-5.5, z=.3), BLUE)]
    if name.startswith('USB_C'):
        shell = cq.Workplane('XZ', origin=(0, 3.65, 1.63)).rect(8.94, 3.26).extrude(7.3).edges('|Y').fillet(1.5)
        hole = cq.Workplane('XZ', origin=(0, -3.65, 1.63)).rect(8.34, 2.56).extrude(-6.2).edges('|Y').fillet(1.2)
        return [(shell.cut(hole), METAL), (box(6.7, 4.5, .7, y=-.8, z=1.28), BLACK)]
    if name.startswith('Buzzer'):
        return [(box(8.5, 8.5, 3.0).edges('|Z').fillet(.4), BLACK)]
    return []                              # test pads and screw holes have nothing standing on them


# ---- the board
def build():
    pcb = read(PCB)
    board_xy = lambda p: (p[0] - CENTRE, CENTRE - p[1])
    prints = every(pcb, 'footprint')
    outline = wire(edges(pcb, 'gr'), board_xy)
    board = cq.Workplane(obj=cq.Solid.extrudeLinear(outline, [], cq.Vector(0, 0, BOARD_THICK)))
    whole = cq.Assembly(name='ryvia')
    electronics = cq.Assembly(name='circuit_board')
    placed = {}
    cutters = []
    for f in prints:
        at = nums(first(f, 'at')) + [0]
        x, y, turn = at[0] - CENTRE, CENTRE - at[1], at[2]
        ref = [p[2] for p in every(f, 'property') if p[1] == 'Reference'][0]
        here = cq.Location(cq.Vector(x, y, 0), cq.Vector(0, 0, 1), turn)
        window = edges(f, 'fp')
        if window:
            w = wire(window, lambda p: (p[0], -p[1]))
            cutters.append(cq.Solid.extrudeLinear(w, [], cq.Vector(0, 0, BOARD_THICK)).moved(here))
        pads = []
        for p in every(f, 'pad'):
            pat, size, drill = nums(first(p, 'at')), nums(first(p, 'size')), first(p, 'drill')
            pads.append((pat[0], pat[1], size[0], size[1]))
            if drill:
                d = [float(v) for v in drill[1:] if isinstance(v, str) and v != 'oval']
                hole = cq.Workplane('XY', origin=(pat[0], -pat[1], 0))
                hole = hole.slot2D(max(d), min(d), 90 if d[1] > d[0] else 0) if len(d) > 1 else hole.circle(d[0] / 2)
                cutters.append(hole.extrude(BOARD_THICK).val().moved(here))
        bits = shape(ref, f[1], pads)
        if bits:
            part = cq.Assembly(name=ref)
            for i, (s, colour) in enumerate(bits):
                part.add(s, name=f'{ref}_{i}', color=colour)
            electronics.add(part, name=ref, loc=cq.Location(cq.Vector(0, 0, TOP)) * here)
            placed[ref] = (x, y, turn, [s.val() for s, _ in bits])
    board = cq.Workplane(obj=board.val().cut(*cutters))
    electronics.add(board, name='board', color=BLACK, loc=cq.Location(cq.Vector(0, 0, BOARD_BOTTOM)))
    whole.add(electronics, name='circuit_board')
    case = (('shell', '1_shell_SILVER', SILVER), ('top_disc', '2_top-disc_BLACK-infrared', BLACK),
            ('button', '3_button_SILVER', SILVER), ('base', '4_base_WHITE', WHITE))
    for name, file, colour in case:
        whole.add(cq.importers.importStep(os.path.join(CAD, file + '.step')), name=name, color=colour)
    return whole, board, placed


if __name__ == '__main__':
    whole, board, placed = build()
    out = os.path.join(CAD, 'ryvia-full-assembly.step')
    whole.export(out)
    print(len(placed), 'parts on the board, saved', os.path.basename(out))
