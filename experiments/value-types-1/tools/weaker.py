"""Sketch of the alternative: which conditions of the old precondition does the new one no longer imply? usage: weaker.py OUT.json
Exploratory, on the 40 programs of PLAN.md section 13. Functions are matched by name, and parameters by name."""
import json, os, re, sys
from collections import Counter
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__))); import rule, vt
def pres(src, arm):
    t = vt.expand(src)[0] if arm == 'B' else src; fs = list(vt.forms(vt.read(t))); al = {str(f[1]): f[2] for f in fs if f and f[0] == 'type' and isinstance(f[2], vt.N) and f[2] and f[2][0] == 'where'}
    def cond(v, ty):
        w = al.get(str(ty[0])) if len(ty) == 1 and isinstance(ty[0], str) else None
        if w is None: return []
        (x, b), = vt.bindings(w[1]); return cond(v, b) + [vt.sub(w[2], {x: vt.A(v, 0, 0)})]
    def flat(e): return flat(e[1]) + flat(e[2]) if isinstance(e, vt.N) and e[0] == 'and' else [e]
    out = {}
    for f in fs:
        if f and f[0] in vt.DEFS:
            br = next(x for x in f[2:] if isinstance(x, vt.N) and x.o == '['); bs = vt.bindings(br)
            out[str(f[1])] = ([p for p, _ in bs], [c for e in [c for p, ty in bs for c in cond(p, ty)] + [x[1] for x in f[2:] if isinstance(x, vt.N) and x and x[0] == 'pre'] for c in flat(e)])
    return out
O = {}; tot = Counter()
for t, D in (('H3', 'stride'), ('R1', 'size')):
    for a in 'AB':
        old = pres(open(f'tasks/{t}/{a}/start/core.llmll').read(), a)
        for i in range(1, 11):
            new = pres(open(f'strength/{t}-{a}-s{i}/core.llmll').read(), a); lost = []
            for f, (ps, cs) in old.items():
                if f not in new: continue
                for c in cs:
                    env = set(); q = rule.enc(c, env); P = [rule.enc(x, env) for x in new[f][1]]
                    if not rule.unsat(env, *P, f'(not {q})'): lost.append((f, vt.show(c)))
            k = Counter(c for _, c in lost); d = [c for c in k if re.search(rf'\b{D}\b', c) and '=' in c and '+ w 1' in c + ('+ w 1' if '+ f 2' in c else '')]
            O[f'{t}-{a}-s{i}'] = lost; print(f'{t}-{a}-s{i}', 'warnings', len(lost), 'functions', len({f for f, _ in lost}), 'distinct', len(k), 'distance', sum(k[c] for c in d), '|', dict(k.most_common(5)))
json.dump(O, open(sys.argv[1], 'w'), indent=1)
