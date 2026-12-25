import copy
import os
from sexp import parse, find, find1, Sym

_cache = {}


def _lib(path):
    if path not in _cache:
        _cache[path] = parse(open(path, encoding='utf-8').read())
    return _cache[path]


def _raw(lib, name):
    for s in find(lib, 'symbol'):
        if s[1] == name:
            return s
    raise KeyError(name)


def load(path, name, lib_nick):
    """Return a flattened symbol S-expr named 'lib_nick:name'."""
    lib = _lib(path)
    s = copy.deepcopy(_raw(lib, name))
    ext = find1(s, 'extends')
    if ext:
        parent = load(path, ext[1], lib_nick)
        props = {p[1]: p for p in find(s, 'property')}
        out = [Sym('symbol'), name]
        for e in parent[2:]:
            if isinstance(e, list) and e and e[0] == 'property' and e[1] in props:
                out.append(props.pop(e[1]))
            elif isinstance(e, list) and e and e[0] == 'symbol':
                sub = copy.deepcopy(e)
                pname = parent[1].split(':')[-1]
                sub[1] = name + sub[1][len(pname):]
                out.append(sub)
            else:
                out.append(copy.deepcopy(e))
        for p in props.values():
            out.insert(2, p)
        s = out
    s[1] = name
    full = copy.deepcopy(s)
    full[1] = f'{lib_nick}:{name}'
    return full


def pins(sym):
    """List of dicts: number, name, type, x, y, angle, length (lib coords, y up)."""
    out = []
    for sub in find(sym, 'symbol'):
        for p in find(sub, 'pin'):
            at = find1(p, 'at')
            nm = find1(p, 'name')
            num = find1(p, 'number')
            ln = find1(p, 'length')
            hidden = any(isinstance(e, Sym) and e == 'hide' for e in p) or (
                find1(p, 'hide') is not None and find1(p, 'hide')[1] == 'yes')
            out.append(dict(number=str(num[1]), name=str(nm[1]), type=str(p[1]),
                            x=float(at[1]), y=float(at[2]), angle=float(at[3]) if len(at) > 3 else 0.0,
                            length=float(ln[1]) if ln else 0.0, hidden=hidden))
    return out


def bbox(sym):
    xs, ys = [], []
    for sub in find(sym, 'symbol'):
        for e in sub:
            if not isinstance(e, list):
                continue
            for pt in find(e, 'start') + find(e, 'end') + find(e, 'center') + find(e, 'at'):
                xs.append(float(pt[1])); ys.append(float(pt[2]))
            pts = find1(e, 'pts')
            if pts:
                for xy in find(pts, 'xy'):
                    xs.append(float(xy[1])); ys.append(float(xy[2]))
    return (min(xs), min(ys), max(xs), max(ys)) if xs else (-2.54, -2.54, 2.54, 2.54)


_E = '(effects (font (size 1.27 1.27)))'


def make_symbol(name, ref, descr, pinlist, fp, half=5.08):
    """pinlist: (number, name, type, side, offset) with side L/R/T/B. Pin numbers are the maker's."""
    pos = {'L': lambda o: (-half - 2.54, o, 0), 'R': lambda o: (half + 2.54, o, 180),
           'T': lambda o: (o, half + 2.54, 270), 'B': lambda o: (o, -half - 2.54, 90)}
    out = [f'  (symbol "{name}" (pin_names (offset 0.254)) (exclude_from_sim no) (in_bom yes) (on_board yes)']
    for k, v, x, y, hide in (('Reference', ref, half, half + 1.27, ''), ('Value', name, half, -half - 1.27, ''),
                             ('Footprint', fp, 0, 0, ' (hide yes)'), ('Datasheet', '', 0, 0, ' (hide yes)'),
                             ('Description', descr, 0, 0, ' (hide yes)')):
        out.append(f'    (property "{k}" "{v}" (at {x} {y} 0) (effects (font (size 1.27 1.27)){hide}))')
    out.append(f'    (symbol "{name}_0_1" (rectangle (start {-half} {half}) (end {half} {-half}) (stroke (width 0.254) (type default)) (fill (type background))))')
    out.append(f'    (symbol "{name}_1_1"')
    for num, nm, typ, side, off in pinlist:
        x, y, a = pos[side](off)
        out.append(f'      (pin {typ} line (at {x} {y} {a}) (length 2.54) (name "{nm}" {_E}) (number "{num}" {_E}))')
    return '\n'.join(out) + '))'


PROJECT_SYMBOLS = [
    ('SK6812MINI-EA', 'LED', 'OPSCO SK6812MINI-EA reverse-mount RGB LED: 1 VDD, 2 DOUT, 3 GND, 4 DIN',
     [('1', 'VDD', 'power_in', 'T', 0), ('2', 'DOUT', 'output', 'R', 0), ('3', 'GND', 'power_in', 'B', 0), ('4', 'DIN', 'input', 'L', 0)],
     'coaster:LED_SK6812MINI-EA_ReverseMount'),
    ('PT17-21C', 'Q', 'Everlight PT17-21C phototransistor: 1 emitter, 2 collector',
     [('1', 'E', 'passive', 'B', 0), ('2', 'C', 'passive', 'T', 0)], 'coaster:IR_0805_Everlight_17-21C'),
    ('MOTOR_SMD', 'M', 'KOTL Z3OC1T8219731 reflow vibration motor: 1 +, 2 -, MP housing (insulated)',
     [('1', '+', 'passive', 'T', 0), ('2', '-', 'passive', 'B', 0), ('MP', 'CASE', 'passive', 'R', 0)],
     'coaster:Motor_KOTL_Z3OC1T8219731'),
    ('TPS2553DBV', 'U', 'TI TPS2553-1 current-limited switch, latch-off, SOT-23-6 (DBV): 1 IN, 2 GND, 3 EN (high = on), 4 FAULT, 5 ILIM, 6 OUT',
     [('1', 'IN', 'power_in', 'L', 2.54), ('2', 'GND', 'power_in', 'B', 0), ('3', 'EN', 'input', 'L', -2.54), ('4', '~{FAULT}', 'open_collector', 'R', -2.54),
      ('5', 'ILIM', 'passive', 'R', 0), ('6', 'OUT', 'power_out', 'R', 2.54)], 'Package_TO_SOT_SMD:SOT-23-6'),
]

if __name__ == '__main__':
    path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'lib', 'coaster.kicad_sym')
    open(path, 'w').write('(kicad_symbol_lib (version 20241209) (generator "coaster_gen")\n'
                          + '\n'.join(make_symbol(*a) for a in PROJECT_SYMBOLS) + '\n)\n')
    print('wrote', path)
