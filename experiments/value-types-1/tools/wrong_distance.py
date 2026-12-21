"""After the results, so exploratory: adds 1 to the distance argument at one call at a time, and asks the verifier. usage: wrong_distance.py OUT.json"""
import concurrent.futures as cf, json, os, subprocess, sys, tempfile
V = os.environ.get('VT_ROOT', '/Volumes/MindExt/tmp/vt1'); sys.path.insert(0, V + '/tools'); import vt
def calls(src, D):
    root = vt.read(src); fs = [f for f in vt.forms(root) if f and f[0] in vt.DEFS]; pos = {}
    for f in fs:
        br = next((x for x in f[2:] if isinstance(x, vt.N) and x.o == '['), []); ps = [p for p, _ in vt.bindings(br)]
        if D in ps: pos[str(f[1])] = ps.index(D) + 1
    out = []
    def walk(e, fn):
        if isinstance(e, vt.N) and e:
            if isinstance(e[0], str) and str(e[0]) in pos and len(e) > pos[str(e[0])]:
                x = e[pos[str(e[0])]]; t = src[x.a:x.b]; out.append((f'{fn}->{e[0]}', 'computed' if t != D else 'passed on', src[:x.a] + f'(+ {t} 1)' + src[x.b:]))
            for x in e: walk(x, fn)
    for f in fs: walk(f[-1], str(f[1]))
    return out
def ver(arm, s):
    with tempfile.TemporaryDirectory(dir=V + '/ref') as d:
        open(d + '/core.llmll', 'w').write(s); return subprocess.run([V + '/tools/llmll', 'verify', '--strict-verified-core', 'core.llmll'], cwd=d, env={**os.environ, 'VT_ARM': arm, 'TMPDIR': d}, capture_output=True, text=True, timeout=300).returncode != 0
J = [(f'{t}-{a}-s{i}', a, *c) for t, D in (('H3', 'stride'), ('R1', 'size')) for a in 'AB' for i in range(1, 11) for c in calls(open(f'{V}/runs/{t}-{a}-s{i}/core.llmll').read(), D)]
with cf.ThreadPoolExecutor(5) as ex: R = list(ex.map(lambda j: ver(j[1], j[4]), J))
json.dump([[*j[:4], r] for j, r in zip(J, R)], open(sys.argv[1], 'w'))
for t in ('H3', 'R1'):
    for a in 'AB':
        for k in ('computed', 'passed on'):
            x = [r for j, r in zip(J, R) if j[0].startswith(f'{t}-{a}') and j[3] == k]; print(t, a, k, f'caught {sum(x)} of {len(x)}')
