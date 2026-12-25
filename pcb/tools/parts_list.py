import collections, csv, datetime, html, json, os, re, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import circuit as C
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BOARDS = int(sys.argv[1]) if len(sys.argv) > 1 else 5
API = 'https://jlcpcb.com/api/overseas-pcb-order/v1/shoppingCart/smtGood/selectSmtComponentList'


def get(url, body=None):
    for k in range(5):
        try:
            r = urllib.request.Request(url, data=body, headers={'User-Agent': 'Mozilla/5.0', 'Content-Type': 'application/json'})
            return urllib.request.urlopen(r, timeout=30).read().decode('utf8', 'ignore')
        except Exception as e:
            err = e; time.sleep(2 + 3 * k)
    raise err


def live(c):
    d = json.loads(get(API, json.dumps(dict(keyword=c, currentPage=1, pageSize=10)).encode()))
    p = next(x for x in d['data']['componentPageInfo']['list'] if x['componentCode'] == c)
    t = html.unescape(re.sub(r'<[^>]+>', '|', re.sub(r'<script.*?</script>', '', get('https://jlcpcb.com/partdetail/' + c), flags=re.S)))
    t = re.sub(r'\|[\s|]*', '|', t)
    f = lambda k: (re.search(re.escape(k) + r'\|([^|]*)\|', t) or [0, '?'])[1].strip()
    tier = 'basic' if p['componentLibraryType'] == 'base' else 'preferred' if p.get('preferredComponentFlag') else 'extended'
    return dict(model=p['componentModelEn'], maker=p['componentBrandEn'], package=p['componentSpecificationEn'], stock=p['stockCount'], tier=tier,
                prices=p['componentPrices'], minimum=p.get('leastPatchNumber') or 0, loss=p.get('lossNumber') or 0,
                pcba=f('PCBA Type'), assembly=f('Assembly Type'), msl=f('MSL Level'))


g = collections.OrderedDict()
for p in C.parts:
    if p['lcsc']:
        g.setdefault(p['lcsc'], []).append(p)
with ThreadPoolExecutor(3) as ex:
    L = dict(zip(g, ex.map(live, g)))
rows = []
for c, ps in g.items():
    r, n = L[c], len(ps) * BOARDS
    buy = max(n + r['loss'], r['minimum'])
    pr = next(x['productPrice'] for x in r['prices'] if x['startNumber'] <= buy and (x['endNumber'] == -1 or buy <= x['endNumber']))
    rows.append(dict(Refs=' '.join(p['ref'] for p in ps), Part=ps[0]['mpn'] or ps[0]['value'], LCSC=c, Tier=r['tier'], PerBoard=len(ps), Needed=n, JLCPCBcharges=buy,
                     Stock=r['stock'], USDeach=pr, USDtotal=round(buy * pr, 2), HeightMax=C.HEIGHT[c], Footprint=ps[0]['fp'].split(':')[1],
                     PCBAtype=r['pcba'], Assembly=r['assembly'], MSL=r['msl'], JLCPCBmodel=r['model'], Maker=r['maker'], Package=r['package']))
with open(os.path.join(ROOT, f'PARTS-{BOARDS}-BOARDS.csv'), 'w', newline='') as f:
    w = csv.DictWriter(f, rows[0]); w.writeheader(); w.writerows(rows)
json.dump(dict(read=datetime.datetime.now().isoformat(timespec='minutes'), rows=rows), open(os.path.join(ROOT, 'tools', 'parts_live.json'), 'w'), indent=1)
for r in rows:
    print(' | '.join(str(v) for v in r.values()))
print('lines', len(rows), '| extended', sum(r['Tier'] == 'extended' for r in rows), '| preferred', sum(r['Tier'] == 'preferred' for r in rows),
      '| parts per board', sum(r['PerBoard'] for r in rows), '| parts cost', round(sum(r['USDtotal'] for r in rows), 2), 'USD')
print('not Economic:', [r['LCSC'] for r in rows if 'Economic' not in r['PCBAtype']], '| not SMT:', [(r['LCSC'], r['Assembly']) for r in rows if r['Assembly'] != 'SMT Assembly'],
      '| stock under 20 x need:', [r['LCSC'] for r in rows if r['Stock'] < 20 * r['Needed']])
