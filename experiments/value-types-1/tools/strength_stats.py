"""Analysis fixed in PLAN.md section 13. usage: strength_stats.py strength.json"""
import json, sys
from math import comb
O = json.load(open(sys.argv[1]))
def p(cells):
    """exact two-sided permutation test inside tasks; statistic: total successes in arm B. cells: [(a, na, b, nb)]"""
    d = {0: 1.0}
    for a, na, b, nb in cells:
        k = a + b; h = {x: comb(nb, x) * comb(na, k - x) / comb(na + nb, k) for x in range(max(0, k - na), min(k, nb) + 1)}; e = {}
        for s, q in d.items():
            for x, y in h.items(): e[s + x] = e.get(s + x, 0) + q * y
        d = e
    o = sum(c[2] for c in cells); return sum(q for q in d.values() if q <= d[o] * (1 + 1e-9))
M = {'closed': ('closed',), 'closed or tied': ('closed', 'tied')}; ps = {}
for m, ok in M.items():
    cells = []
    for t in ('H3', 'R1'):
        g = {a: [O[r]['level'] in ok for r in O if r.startswith(f'{t}-{a}')] for a in 'AB'}; c = (sum(g['A']), len(g['A']), sum(g['B']), len(g['B'])); cells.append(c)
        print(f'{m:15} {t}: contracts {c[0]}/{c[1]}, types {c[2]}/{c[3]}, p={p([c]):.4g}')
    ps[m] = p(cells); print(f'{m:15} both: contracts {sum(c[0] for c in cells)}/20, types {sum(c[2] for c in cells)}/20, p={ps[m]:.3g}')
s = sorted(ps.items(), key=lambda x: x[1]); h1 = min(1, 2 * s[0][1]); print('Holm:', {s[0][0]: h1, s[1][0]: max(h1, s[1][1])})
for t in ('H3', 'R1'):
    for a in 'AB':
        g = [O[r] for r in O if r.startswith(f'{t}-{a}')]; f = lambda k: sum(x[k] for x in g) / len(g)
        print(t, a, 'pass', sum(x['pass'] for x in g), 'right', all(x['right'] == x['tests'] for x in g), 'proof', sum(x['proof'] for x in g), f"cost {f('cost'):.3f} out {f('out_tokens'):.0f} failed verify {sum(x['verify_failed'] for x in g)} sec {f('seconds'):.0f}")
