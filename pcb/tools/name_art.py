import json, os
from matplotlib.font_manager import FontProperties
from matplotlib.textpath import TextPath
fp = FontProperties(fname='/System/Library/Fonts/Supplemental/DIN Alternate Bold.ttf')
cap = TextPath((0, 0), 'N', size=100, prop=fp).get_extents().height
x, out = 0.0, []
for i, ch in enumerate('PRANAV'):
    t = TextPath((0, 0), ch, size=100, prop=fp)
    e = t.get_extents()
    polys = [[((px - e.x0) / cap + x, py / cap) for px, py in p] for p in t.to_polygons(closed_only=True)]
    out.append(polys)
    x += e.width / cap + (-0.10 if 'PRANAV'[i:i + 2] == 'AV' else 0.15 if ch in 'AV' or 'PRANAV'[i + 1:i + 2] in ('A', 'V') else 0.22)
w = x - (0.15)
out = [[[(round(a - w / 2, 4), round(b - 0.5, 4)) for a, b in p] for p in L] for L in out]
json.dump(dict(width=round(w, 4), letters=out), open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'name_art.json'), 'w'))
print('width / cap height', w, [len(L) for L in out])
