"""Analysis fixed in REVIEW-PLAN.md section 7. usage: review_stats.py"""
import glob, json, os, random, statistics as st
E = os.path.dirname(os.path.dirname(os.path.realpath(__file__))); R = [json.load(open(f)) for f in glob.glob(E + '/review/runs/main-*/*.json')]
def perm(rs, key, n=20000):
    """two-sided permutation test inside each mistake, on the difference of means (types - contracts)"""
    rng = random.Random(1); ms = sorted({r['mistake'] for r in rs}); g = [([key(r) for r in rs if r['mistake'] == m and r['arm'] == 'A'], [key(r) for r in rs if r['mistake'] == m and r['arm'] == 'B']) for m in ms]
    d = lambda g: sum(st.mean(b) - st.mean(a) for a, b in g) / len(g); o = d(g); c = 0
    for _ in range(n):
        h = []
        for a, b in g: x = a + b; rng.shuffle(x); h.append((x[:len(a)], x[len(a):]))
        c += abs(d(h)) >= abs(o) - 1e-12
    return o, (c + 1) / (n + 1)
print('runs', len(R), 'no answer', sum(not r['answered'] for r in R), 'ends', {r['end'] for r in R}, 'models', {tuple(r['models']) for r in R}, 'cost', round(sum(r['cost'] for r in R), 2))
for name, ms in (('shared rule', 'M1 M2 M3 M4'), ('not shared', 'M5 M6 M7 M8'), ('correct', 'M0 M9'), ('all wrong', 'M1 M2 M3 M4 M5 M6 M7 M8'), ('all', 'M0 M1 M2 M3 M4 M5 M6 M7 M8 M9')):
    q = [r for r in R if r['mistake'] in ms.split()]
    for a in 'AB':
        z = [r for r in q if r['arm'] == a]; w = [r for r in z if r['rule']]
        print(f"{name:12} {a} n={len(z)} found {sum(r['found'] for r in w)}/{len(w)} place {sum(r['right_place'] for r in w)} false alarms {sum(r['false_alarms'] for r in z)} in {sum(r['false_alarms'] > 0 for r in z)} files | mean cost ${st.mean(r['cost'] for r in z):.4f} median ${st.median(r['cost'] for r in z):.4f} mean tokens {st.mean(r['out_tokens'] for r in z):.0f} median {st.median(r['out_tokens'] for r in z):.0f}")
    if name != 'correct': print('   found: diff %.3f p=%.3f' % perm([r for r in q if r['rule']], lambda r: float(r['found'])), end=' | ')
    print('   tokens: diff %.0f p=%.3f' % perm(q, lambda r: r['out_tokens']), '| cost: diff %.4f p=%.3f' % perm(q, lambda r: r['cost']))
for m in sorted({r['mistake'] for r in R}): print(m, *(f"{a}: found {sum(bool(r['found']) for r in R if r['mistake'] == m and r['arm'] == a)}/5 false {sum(r['false_alarms'] for r in R if r['mistake'] == m and r['arm'] == a)} tokens {st.median(r['out_tokens'] for r in R if r['mistake'] == m and r['arm'] == a):.0f}" for a in 'AB'))
for r in R:
    if r['found'] is False or r['false_alarms'] or not r['answered']: print('---', r['mistake'], r['arm'], 'rule', r['rule'], 'named', r['named'], r['text'][-900:].replace('\n', ' '))
