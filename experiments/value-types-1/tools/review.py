"""Review experiment. usage: review.py build | run REP ID... | report"""
import glob, json, os, random, re, subprocess, sys, tempfile, time, concurrent.futures as cf
EXP = os.path.dirname(os.path.dirname(os.path.realpath(__file__))); V = os.environ.get('VT_ROOT', '/Volumes/MindExt/tmp/vt1'); sys.path.insert(0, EXP + '/tools')
import vt
MODEL = os.environ.get('VT_MODEL', 'claude-sonnet-5-5')
def strip(t): return re.sub(r'\n{3,}', '\n\n', re.sub(r'^\s*;[^\n]*\n', '', t, flags=re.M))
BASE = {a: strip(open(f'{EXP}/tasks/C1/{a}/start.llmll').read()) for a in 'AB'}
def fn(t, name, x, y):
    i = t.index(f'(def-shell {name} ['); j = t.find('\n(def', i + 5); j = len(t) if j < 0 else j; assert x in t[i:j], (name, x)
    return t[:i] + t[i:j].replace(x, y, 1) + t[j:]
def many(t, names, x, y):
    for n in names: t = fn(t, n, x, y)
    return t
def al(t, x, y): assert x in t, x; return t.replace(x, y)
M = {  # mistake: (number of the broken rule, contracts, types)
 'M0': (None, lambda t: t, lambda t: t),
 'M9': (None, lambda t: t, lambda t: t),
 'M1': (10, lambda t: re.sub(r'\(and \(<= \(first result\) \(second result\)\) \(<= \(- \(first result\) (\w+)\) \(- \(second result\) (\w+)\)\)\)', '(<= (first result) (second result))', t), lambda t: al(t, '(and (<= (first r) (second r)) (<= (- (first r) cnt) (- (second r) cap)))', '(<= (first r) (second r))')),
 'M2': (3, lambda t: re.sub(r'\(and \(<= (cnt|tot) \(first result\)\)', '(and (<= 0 (first result))', t), lambda t: al(t, '(where [r: (int, int)] (and (<= cnt (first r))', '(where [r: (int, int)] (and (<= 0 (first r))')),
 'M3': (4, lambda t: al(t, '(= stride (+ w 1))', '(>= stride (+ w 1))'), lambda t: al(t, '(= s (+ w 1))', '(>= s (+ w 1))')),
 'M4': (7, lambda t: al(t, '(and (<= cnt result) (<= (- result cnt)', '(and (<= 0 result) (<= (- result cnt)'), lambda t: al(t, '(and (<= cnt r) (<= (- r cnt) room))', '(<= (- r cnt) room)')),
 'M5': (2, lambda t: many(t, ['wwalk', 'wwalk-at'], '(<= i result)', '(<= 0 result)'), lambda t: many(t, ['wwalk', 'wwalk-at'], '-> (From i n)', '-> (Upto n)')),
 'M6': (9, lambda t: many(t, ['lwalk', 'lwalk-at'], '(<= last result)', '(<= 0 result)'), lambda t: many(t, ['lwalk', 'lwalk-at'], '-> (From last (- n w))', '-> (Upto (- n w))')),
 'M7': (12, lambda t: al(fn(t, 'c2run', '(<= result (- (- w a) t))', '(<= result (- w a))'), '(+ cap (- (- w a) t))', '(+ cap (- w a))'), lambda t: al(fn(t, 'c2run', '(Upto (- (- w a) t))', '(Upto (- w a))'), '(+ cap (- (- w a) t))', '(+ cap (- w a))')),
 'M8': (6, lambda t: al(t, '(+ cap (- w k))', '(+ cap w)'), lambda t: al(t, '(+ cap (- w k))', '(+ cap w)'))}
def text(m, a): return M[m][1 if a == 'A' else 2](BASE[a])
def top(t): return {str(f[1]): f for f in vt.forms(vt.read(t)) if f and f[0] in vt.DEFS}
def eff(t):
    """function -> (effective pre, effective post, body) of a program without value types"""
    al_ = {str(f[1]): f[2] for f in vt.forms(vt.read(t)) if f and f[0] == 'type' and isinstance(f[2], vt.N) and f[2][0] == 'where'}; out = {}
    def preds(ty, v):
        r = []
        while len(ty) == 1 and isinstance(ty[0], str) and str(ty[0]) in al_:
            w = al_[str(ty[0])]; (x, b), = vt.bindings(w[1]); r.append(vt.sub(w[2], {x: v})); ty = b
        return r
    for n, f in top(t).items():
        i = next(k for k, x in enumerate(f) if isinstance(x, vt.N) and x.o == '['); pre = [p for v, ty in vt.bindings(f[i]) for p in preds(ty, v)]; post = preds([f[i + 2]], 'result')
        for c in f[i + 3:-1]:
            if c[0] == 'pre': pre.append(c[1])
            if c[0] == 'post': post.append(c[1])
        out[n] = (pre, post, vt.show(f[-1]))
    return out
def smt(e):
    if isinstance(e, str): return f'(- {e[1:]})' if re.fullmatch(r'-\d+', e) else str(e)
    if e[0] in ('first', 'second', 'bytes-length'): return f'|{vt.show(e)}|'
    return '(' + ' '.join([str(e[0])] + [smt(x) for x in e[1:]]) + ')'
def same(a, b):
    """the names of functions whose meaning differs"""
    A, B = eff(a), eff(vt.expand(b)[0]); bad = [n for n in A if A[n][2] != B.get(n, (0, 0, 0))[2]]; assert A.keys() == B.keys()
    for n in A:
        if n in ('cell-of', 'corners'): continue
        P = ['(and true ' + ' '.join(map(smt, x)) + ')' for x in (A[n][0], B[n][0], A[n][1], B[n][1])]
        vs = set(re.findall(r'\|[^|]*\||(?<![\w|(-])[a-zA-Z][\w-]*', ' '.join(P))) - {'true', 'false', 'and', 'or'}
        q = ''.join(f'(declare-const {v} Int)' for v in vs) + f'(assert (or (not (= {P[0]} {P[1]})) (and {P[0]} (not (= {P[2]} {P[3]})))))(check-sat)'
        r = subprocess.run(['z3', '-in'], input=q, capture_output=True, text=True).stdout.strip()
        if r != 'unsat': bad.append(f'{n}: {r[:100]}')
    return bad
def places(m, a):
    f = lambda t: {str(x[1][0] if isinstance(x[1], vt.N) else x[1]): vt.show(x) for x in vt.forms(vt.read(t)) if x and (x[0] in vt.DEFS or x[0] == 'type')}
    x, y = f(BASE[a]), f(text(m, a)); ch = {k for k in x if x[k] != y[k]}
    return ch | {k for k in x if any(re.search(rf'\({c} ', x[k]) for c in ch if c[0].isupper())}
def build():
    for m in M:
        for a in 'AB':
            t = text(m, a); d = f'{EXP}/review/files/{m}-{a}'; os.makedirs(d, exist_ok=True); open(d + '/core.llmll', 'w').write(t)
            with tempfile.TemporaryDirectory(dir=V) as w:
                open(w + '/core.llmll', 'w').write(t); r = subprocess.run([V + '/tools/llmll', 'verify', '--strict-verified-core', 'core.llmll'], cwd=w, env={**os.environ, 'VT_ARM': a, 'TMPDIR': w}, capture_output=True, text=True)
            print(m, a, 'proved' if r.returncode == 0 and '✅' in r.stdout else 'NOT PROVED', 'lines', len(t.split('\n')), 'changed', sum(x != y for x, y in zip(t.split('\n'), BASE[a].split('\n'))), sorted(places(m, a))[:9])
        print('   both arms mean the same:', same(text(m, 'A'), text(m, 'B')) or 'yes', '| differs from the correct program:', m == 'M0' or bool(same(text('M0', 'A'), text(m, 'B'))))
def prompt(m, a): return '# The language\n\n' + '\n'.join(open(f'{EXP}/guide/{f}.md').read() for f in ('common', a)) + '\n# The rules\n\n' + open(f'{EXP}/review/rules.md').read() + '\n# The program\n\n```\n' + text(m, a).strip() + '\n```\n\n# Your task\n\n' + open(f'{EXP}/review/question.md').read()
def one(x):
    m, a, rep = x; out = f'{EXP}/review/runs/{rep}/{m}-{a}.json'; os.makedirs(os.path.dirname(out), exist_ok=True)
    if os.path.exists(out): return
    with tempfile.TemporaryDirectory(dir=V) as w:
        t = time.time(); r = subprocess.run(['claude', '-p', '--model', MODEL, '--max-budget-usd', os.environ.get('VT_CAP', '0.5'), '--setting-sources', '', '--strict-mcp-config', '--tools', '', '--disable-slash-commands', '--no-session-persistence', '--output-format', 'json'],
            input=prompt(m, a), cwd=w, env={k: v for k, v in os.environ.items() if not k.startswith('CLAUDE')}, capture_output=True, text=True, timeout=900)
    j = json.loads(r.stdout); s = j.get('result') or ''; z = re.findall(r'\{"broken".*\}', s); b = None
    try: b = json.loads(z[-1])['broken']
    except Exception: pass
    R = M[m][0]; named = {int(e['rule']) for e in b} if b is not None else set(); wh = [str(q) for e in b or [] if int(e['rule']) == R for q in e['where']]
    json.dump({'mistake': m, 'arm': a, 'rule': R, 'answered': b is not None, 'found': None if R is None else R in named, 'false_alarms': len(named - {R}), 'named': sorted(named), 'where': wh, 'right_place': any(q in places(m, a) for q in wh) if wh else False,
        'cost': j.get('total_cost_usd'), 'out_tokens': j['usage']['output_tokens'], 'seconds': round(time.time() - t), 'models': list(j.get('modelUsage', {})), 'end': j.get('subtype'), 'text': s}, open(out, 'w'), indent=1)
def report(rep):
    rs = [json.load(open(f)) for f in sorted(glob.glob(f'{EXP}/review/runs/{rep}/*.json'))]
    for r in rs: print(r['mistake'], r['arm'], 'rule', r['rule'], 'found', r['found'], 'false', r['false_alarms'], 'named', r['named'], r['where'][:6], 'place', r['right_place'], '$%.3f' % r['cost'], r['out_tokens'], r['seconds'], 's', '' if r['answered'] else 'NO ANSWER', r['models'], r['end'])
    for a in 'AB': q = [r for r in rs if r['arm'] == a]; print(a, 'found', sum(bool(r['found']) for r in q), '/', sum(r['rule'] is not None for r in q), 'false alarms', sum(r['false_alarms'] for r in q), 'cost %.3f' % sum(r['cost'] for r in q), 'tokens', sum(r['out_tokens'] for r in q))
if __name__ == '__main__':
    if sys.argv[1] == 'build': build()
    elif sys.argv[1] == 'run':
        js = [(m, a, sys.argv[2]) for m in sys.argv[3:] for a in 'AB']; random.Random(sys.argv[2]).shuffle(js)
        with cf.ThreadPoolExecutor(int(os.environ.get('VT_PAR', '3'))) as ex: list(ex.map(one, js))
        report(sys.argv[2])
    else: report(sys.argv[2])
