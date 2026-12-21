"""Scores the row-distance rule in a final program with z3. usage: rule.py TASK ARM core.llmll
For each function with a distance parameter (stride or size), given its full precondition:
  closed  the distance can only be one that the formats allow (H3: w+1, w+2; R1: f+2, f+4)
  tied    not closed, but the other parameters fix the distance to one value
  loose   neither
A program is closed if every such function is closed, tied if every one is closed or tied, else loose.
A function that has no distance parameter but takes the extra part (g) is scored on w+g in the same way.
A program where no function is found, or where a distance-like parameter has another name, is marked for reading by hand."""
import json, os, re, subprocess, sys
sys.path.insert(0, os.path.dirname(os.path.realpath(__file__))); import vt
CFG = {'H3': ('stride', 'w', (1, 2)), 'R1': ('size', 'f', (2, 4))}
def enc(e, env, ren={}):
    if isinstance(e, str):
        if re.fullmatch(r'-\d+', e): return f'(- {e[1:]})'
        if re.fullmatch(r'\d+|true|false', e): return str(e)
        n = ren.get(str(e), str(e)); env.add(n); return f'|{n}|'
    if str(e[0]) in ('bytes-length', 'first', 'second'): n = str(e[0]) + '_' + vt.show(e[1]); env.add(n); return f'|{n}|'
    assert str(e[0]) in ('+', '-', '*', '=', '<', '<=', '>', '>=', 'and', 'or', 'not', '=>'), vt.show(e)
    return '(' + ' '.join([str(e[0])] + [enc(x, env, ren) for x in e[1:]]) + ')'
def unsat(env, *cs):
    q = ''.join(f'(declare-const |{v}| Int)\n' for v in sorted(env)) + ''.join(f'(assert {c})\n' for c in cs) + '(check-sat)\n'
    r = subprocess.run(['z3', '-in', '-T:20'], input=q, capture_output=True, text=True).stdout.strip(); assert r in ('sat', 'unsat'), r + q; return r == 'unsat'
def score(task, arm, src):
    D, W, ok = CFG[task]; t = vt.expand(src)[0] if arm == 'B' else src; fs = list(vt.forms(vt.read(t)))
    al = {str(f[1]): f[2] for f in fs if f and f[0] == 'type' and isinstance(f[2], vt.N) and f[2] and f[2][0] == 'where'}
    def cond(v, ty, depth=0):
        ty = ty[0] if len(ty) == 1 else None
        w = al.get(str(ty)) if isinstance(ty, str) else ty if isinstance(ty, vt.N) and ty and ty[0] == 'where' else None
        if w is None or depth > 9: return []
        (x, base), = vt.bindings(w[1]); return cond(v, base, depth + 1) + [vt.sub(w[2], {x: vt.A(v, 0, 0)})]
    out = {}; note = []
    for f in fs:
        if not f or f[0] not in vt.DEFS: continue
        br = next((x for x in f[2:] if isinstance(x, vt.N) and x.o == '['), None)
        if br is None: continue
        bs = vt.bindings(br); ps = [p for p, _ in bs]; name = str(f[1])
        cs = [c for p, ty in bs for c in cond(p, ty)] + [x[1] for x in f[2:] if isinstance(x, vt.N) and x and x[0] == 'pre']
        env = {D, W}; P = [enc(c, env) for c in cs]
        if D in ps and W in ps: pass
        else:
            extra = [p for p in ps if p not in ('b', 'buf', 'n', 'e', W) and re.fullmatch(r'g|gap|extra|nl|nls|trail\w*|sep|tail|eol|step|stride|size|rowlen|pitch', p)]
            if extra: note.append(f'{name}: {" ".join(extra)} without {D}/{W}')
            continue
        assert not unsat(env, *P), name
        if unsat(env, *P, *[f'(not (= (- |{D}| |{W}|) {k}))' for k in ok]): r = 'closed'
        else: r = 'tied' if unsat(env | {'d2'}, *P, *[enc(c, env, {D: 'd2'}) for c in cs], f'(not (= |{D}| d2))') else 'loose'
        out[name] = r
    v = list(out.values()); return {'level': 'READ' if not v else 'loose' if 'loose' in v else 'tied' if 'tied' in v else 'closed', 'functions': out, 'notes': note}
if __name__ == '__main__': print(json.dumps(score(sys.argv[1], sys.argv[2], open(sys.argv[3]).read())))
