import os, sys, csv, subprocess, zipfile, collections, glob, json, math, tempfile
sys.path.insert(0, os.path.dirname(__file__))
import circuit as C
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'jlcpcb')
K = os.environ['KCLI']
os.makedirs(OUT, exist_ok=True)
TMP = tempfile.TemporaryDirectory()
G = TMP.name
pcb = os.path.join(ROOT, 'coaster.kicad_pcb')
run = lambda *a: subprocess.run([K, *a], check=True, capture_output=True, text=True)
run('pcb', 'export', 'gerbers', '--layers', 'F.Cu,B.Cu,F.Paste,B.Paste,F.Silkscreen,B.Silkscreen,F.Mask,B.Mask,Edge.Cuts',
    '--subtract-soldermask', '--no-x2', '--use-drill-file-origin', '-o', G + '/', pcb)
run('pcb', 'export', 'drill', '--format', 'excellon', '--excellon-units', 'mm', '--excellon-separate-th', '--drill-origin', 'plot',
    '-o', G + '/', pcb)
zp = os.path.join(OUT, 'coaster_revE_gerbers.zip')
with zipfile.ZipFile(zp, 'w', zipfile.ZIP_DEFLATED) as z:
    for f in sorted(glob.glob(G + '/*')):
        if f.endswith('.gbrjob'):
            os.remove(f); continue
        z.write(f, os.path.basename(f))

groups = collections.OrderedDict()
for p in C.parts:
    if not p.get('jlc', True) or not p['lcsc']:
        continue
    key = p['lcsc']
    g = groups.setdefault(key, dict(value=p['value'], fp=p['fp'].split(':')[1], refs=[], mpn=p['mpn']))
    g['refs'].append(p['ref'])
with open(os.path.join(OUT, 'coaster_revE_BOM.csv'), 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['Comment', 'Designator', 'Footprint', 'LCSC Part #', 'Quantity'])
    for lc, g in groups.items():
        w.writerow([g['mpn'] or g['value'], ','.join(g['refs']), g['fp'], lc, len(g['refs'])])

tmp = os.path.join(G, '_pos.csv')
run('pcb', 'export', 'pos', '--format', 'csv', '--units', 'mm', '--side', 'front', '--exclude-dnp', '--use-drill-file-origin', '-o', tmp, pcb)
FIX = json.load(open(os.path.join(ROOT, 'tools', 'jlc_rotations.json')))


def placed(r):
    ref, fp, a = r['Ref'], FP_OF[r['Ref']], math.radians(float(r['Rot']))
    ox, oy = FIX['offset'].get(fp, (0, 0))
    turn = FIX['rotation_by_part'].get(ref, FIX['rotation'].get(fp, 0))
    return (float(r['PosX']) + ox * math.cos(a) + oy * math.sin(a), float(r['PosY']) + ox * math.sin(a) - oy * math.cos(a), (float(r['Rot']) + turn) % 360)


FP_OF = {p['ref']: p['fp'].split(':')[1] for p in C.parts}
jlc_refs = {p['ref'] for p in C.parts if p.get('jlc', True) and p['lcsc']}
rows = list(csv.DictReader(open(tmp)))
with open(os.path.join(OUT, 'coaster_revE_CPL.csv'), 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['Designator', 'Mid X', 'Mid Y', 'Layer', 'Rotation'])
    for r in rows:
        if r['Ref'] in jlc_refs:
            w.writerow([r['Ref'], '%.3fmm' % placed(r)[0], '%.3fmm' % placed(r)[1], 'Top', '%.2f' % placed(r)[2]])
print('gerber files:', zipfile.ZipFile(zp).namelist())
print('BOM lines', len(groups), 'parts', sum(len(g['refs']) for g in groups.values()), '| CPL rows', sum(1 for r in rows if r['Ref'] in jlc_refs))
missing = jlc_refs - {r['Ref'] for r in rows}
print('in BOM but not in CPL:', missing)
