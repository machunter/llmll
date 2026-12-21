"""Plants one bug at a time in the function bodies and asks the verifier. usage: mutate.py core.llmll ARM"""
import json, os, subprocess, sys, tempfile, concurrent.futures as cf
here = os.environ.get("VT_ROOT", "/Volumes/MindExt/tmp/vt1") + "/tools"; sys.path.insert(0, here); import vt
FLIP = {'>=': '>', '>': '>=', '<': '<=', '<=': '<'}
def mutants(src, only=None):
    root = vt.read(src); out = []
    def walk(e, fn, guard=False):
        if not isinstance(e, vt.N) or not e: return
        h = e[0] if isinstance(e[0], str) else None
        if h == 'bytes-get' and len(e) == 3:
            i = e[2]; t = src[i.a:i.b]
            out.append((fn, 'read one to the right', i.a, i.b, f'(+ {t} 1)')); out.append((fn, 'read one to the left', i.a, i.b, f'(- {t} 1)'))
        if guard and h in FLIP: out.append((fn, f'{h} becomes {FLIP[h]}', e[0].a, e[0].b, FLIP[h]))
        if h in fns:
            for x in e[1:]:
                if isinstance(x, vt.N) and len(x) == 3 and x[0] == '+' and x[2] == '1': out.append((fn, 'a step of 2 in place of 1', x[2].a, x[2].b, '2'))
        for k, x in enumerate(e): walk(x, fn, guard and h in ('and', 'or', 'not') or (h == 'if' and k == 1))
    defs = [f for f in vt.forms(root) if f and f[0] in vt.DEFS]; fns = {str(f[1]) for f in defs}
    for f in defs:
        if only is None or str(f[1]) in only: walk(f[-1], str(f[1]))
    return [(fn, d, src[:a] + t + src[b:]) for fn, d, a, b, t in out]
ORDER = ('grid', 'part1', 'part2', 'core')
def names(d): return {str(f[1]) for x in ORDER if os.path.exists(f'{d}/{x}.llmll') for f in vt.forms(vt.read(open(f'{d}/{x}.llmll').read())) if f and f[0] in vt.DEFS}
def run(src, m, arm):
    with tempfile.TemporaryDirectory(dir=os.environ.get('TMPDIR')) as d:
        for x in ORDER:
            if os.path.exists(f'{src}/{x}.llmll'): open(f'{d}/{x}.llmll', 'w').write(m[3] if x == m[0] else open(f'{src}/{x}.llmll').read())
        r = 0
        for x in ORDER:
            if r == 0 and os.path.exists(f'{d}/{x}.llmll'):
                try: r = subprocess.run([here + '/llmll', 'verify', '--strict-verified-core', x + '.llmll'], cwd=d, env={**os.environ, 'VT_ARM': arm, 'TMPDIR': d}, capture_output=True, text=True, timeout=300).returncode
                except subprocess.TimeoutExpired: r = 124
        return m[1], m[2], r
def score(src, arm, only=None):
    ms = [(x, *m) for x in ORDER if os.path.exists(f'{src}/{x}.llmll') for m in mutants(open(f'{src}/{x}.llmll').read(), only)]
    with cf.ThreadPoolExecutor(4) as ex: rs = list(ex.map(lambda m: run(src, m, arm), ms))
    return {'planted': len(rs), 'caught': sum(r[2] != 0 for r in rs), 'missed': [f'{a}: {b}' for a, b, c in rs if c == 0]}
if __name__ == '__main__': print(json.dumps(score(sys.argv[1], sys.argv[2])))
