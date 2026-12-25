import math, os, re, sys
import pcbnew
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
b = pcbnew.LoadBoard(os.path.join(ROOT, 'coaster.kicad_pcb'))
bb = b.GetBoardEdgesBoundingBox().GetCenter()
fp = {f.GetReference(): f for f in b.GetFootprints()}
net = lambda ref, pin: next(p.GetNetname().lstrip('/') for p in fp[ref].Pads() if p.GetNumber() == pin)
h = open(os.path.join(ROOT, 'firmware/src/board_layout.h')).read(); m = open(os.path.join(ROOT, 'firmware/src/main.cpp')).read()
rows = re.findall(r'\{\s*([\d.]+)f,\s*(\d+)\},\s*//\s*LED(\d+)\s*\(\s*(-?[\d.]+),\s*(-?[\d.]+)\)', h)
bad, worst = 0, 0.0
assert len(rows) == 16, len(rows)
for k, (deg, trim, i, x, y) in enumerate(rows, 1):
    p = fp['LED' + i].GetPosition(); px, py = pcbnew.ToMM(p.x - bb.x), pcbnew.ToMM(bb.y - p.y)
    a = math.degrees(math.atan2(-px, -py)) % 360
    worst = max(worst, abs(a - float(deg)))
    chain = net('LED' + i, '4') == f'LED{k}_DIN' and net('LED' + i, '2') == (f'LED{k + 1}_DIN' if k < 16 else 'LED_DOUT')
    if int(i) != k or abs(a - float(deg)) > 0.05 or abs(px - float(x)) > 0.01 or abs(py - float(y)) > 0.01 or not chain:
        bad += 1; print('DIFFERENT: LED', i, deg, round(a, 2), (round(px, 2), round(py, 2)), 'chain ok' if chain else 'chain wrong')
IO = {0: '18', 1: '17', 3: '15', 4: '3', 5: '4', 6: '5', 7: '6', 10: '10', 20: '11', 21: '12'}
WANT = {'PIN_MOTOR': 'MOTOR', 'PIN_BUZZER': 'BUZZER', 'PIN_BUTTON': 'BTN', 'PIN_PT': 'PT_OUT', 'PIN_IR_EN': 'IR_EN', 'PIN_FREE_A': 'IO6',
        'PIN_FREE_B': 'RXD', 'PIN_LED_DATA': 'LED_DATA', 'PIN_LED_PWR': 'LED_EN', 'PIN_PT_RANGE': 'PT_RANGE'}
for name, want in WANT.items():
    io = int(re.search(name + r' = (\d+)', m).group(1)); got = net('U1', IO[io])
    if got != want:
        bad += 1; print('DIFFERENT:', name, io, got, want)
print(f'16 LEDs, largest angle difference {worst:.3f} degrees; {len(WANT)} pins; {bad} differences')
sys.exit(bad > 0)
