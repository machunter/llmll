"""Examples and hidden tests. The answers come from this file, and not from LLMLL. usage: tests.py TASK OUTDIR"""
import os, random, sys
def n1(g):
    h, w = len(g), len(g[0]) if g else 0
    a = sum(1 for r in range(1, h-1) for c in range(1, w-1) if all(g[y][x] == '#' for y, x in ((r, c), (r-1, c), (r+1, c), (r, c-1), (r, c+1))))
    return a, max((sum(g[r][c] == '#' for r in range(h)) for c in range(w)), default=0)
def c1(g):
    h, w = len(g), len(g[0]) if g else 0; T = lambda r, c: 0 <= r < h and 0 <= c < w and g[r][c] == '#'
    p1 = p2 = 0
    for r in range(h):
        for c in range(w):
            if T(r, c):
                for a in range(1, w):
                    for b in range(0, h):
                        if T(r+b, c+a) and T(r+a+b, c+a-b) and T(r+a, c-b): p2 += 1; p1 += b == 0
    return p1, p2
def sq(g, hit):
    """sum of hit(corner cells, sides are clear) for squares at any rotation -> (axis sum, all)"""
    h, w = len(g), len(g[0]) if g else 0; p1 = p2 = 0; at = lambda r, c: g[r][c] if 0 <= r < h and 0 <= c < w else '.'
    for r in range(h):
        for c in range(w):
            for a in range(1, w):
                for b in range(0, h):
                    k = [at(r, c), at(r+b, c+a), at(r+a+b, c+a-b), at(r+a, c-b)]
                    if '.' in k: continue
                    p2 += hit(k)
                    if b == 0 and (hit is not CLEAR or not any(x != '.' for j in range(1, a) for x in (at(r, c+j), at(r+a, c+j), at(r+j, c), at(r+j, c+a)))): p1 += hit(k)
    return p1, p2
CLEAR = lambda k: 1
OLD = lambda k: 2 if 'O' in k else 1
def h3(p): return c1(p[0])[0], c1(p[1])[1]
def grids(rng, k, big):
    out = [[], ['#'], ['.'], ['#'*7], ['#']*6, ['##']*2, ['###']*3, ['#'*6]*6, ['.'*5]*4, ['#'*2]*7, ['#'*7]*2]
    while len(out) < k:
        h, w = rng.randint(1, big), rng.randint(1, big); d = rng.choice([.3, .6, .8, .9, .95])
        out.append([''.join('#' if rng.random() < d else '.' for _ in range(w)) for _ in range(h)])
    return out
two = lambda g, rng: '\n\n'.join(g) + ('' if not g else rng.choice(['\n\n', '\n\n', '', '\n\n\n\n']))
one = lambda g, rng: ''.join(r + '\n' for r in g)
def r1(tables):
    act = [t for t in tables]; rows = [sum(r) for t in act for r, a in t if a]
    cols = [sum(r[c] for r, a in t if a) for t in act for c in range(len(t[0][0]))]
    return max(rows, default=0), max(cols, default=0)
def r1_enc(p, rng):
    x = lambda t, g: ''.join(''.join(map(str, r)) + ('A' if a else rng.choice('-BZ0')) + (('%02d' % rng.randint(0, 99)) if g else '') + '\n' for r, a in t)
    return x(p[0], 0) + '=\n' + x(p[1], 1)
def r1_tables(rng, k):
    def t(f, m, p): return [([rng.randint(0, 9) for _ in range(f)], rng.random() < p) for _ in range(m)]
    return [(t(*a), t(*b)) for a, b in ([((1, 1, 1), (1, 1, 1)), ((1, 1, 0), (1, 1, 0)), ((1, 1, 1), (9, 6, 1)), ((9, 6, 1), (1, 1, 1))] + [tuple((rng.randint(1, 9), rng.randint(1, 9), rng.choice([.2, .6, 1])) for _ in 'ab') for _ in range(k)])][:k]
TASKS = {'R1': (r1, 0, r1_enc), 'H1': (c1, 9, two), 'H2': (lambda g: sq(g, OLD), 8, one), 'H4': (lambda g: sq(g, CLEAR), 8, one),
         'H3': (h3, 8, lambda p, rng: one(p[0], rng) + '=\n' + ''.join(r + '\n\n' for r in p[1])),
         'N1': (n1, 14, lambda g, rng: ''.join(r + '\n' for r in g)),
         'C1': (c1, 9, lambda g, rng: '\n\n'.join(g) + ('' if not g else rng.choice(['\n\n', '\n\n', '', '\n\n\n\n'])))}
def make(task, out):
    f, big, enc = TASKS[task]; rng = random.Random(20261219)
    for kind, gs in (('hidden', r1_tables(rng, 45)), ('examples', [([([1, 2, 3], True), ([9, 9, 9], False), ([4, 0, 5], True)], [([7, 1], True), ([0, 8], True)]), ([([2, 2], True)], [([1, 1, 1, 9], False), ([3, 4, 0, 1], True), ([0, 5, 2, 2], True)])])) if task == 'R1' else (('hidden', grids(rng, 45, big)), ('examples', [['.#...', '###.#', '.####', '.###.', '..#..'], ['#.#.#', '.###.', '#.#.#', '.#.#.', '#.#.#'], ['#####']*4])):
        os.makedirs(f'{out}/{kind}', exist_ok=True)
        if task == 'H2': gs = [[''.join('O' if x == '#' and rng.random() < .25 else x for x in r) for r in g] for g in gs]
        if task == 'H3': gs = [(g, k) for g, k in zip([g for g in gs if g], reversed([g for g in gs if g]))]
        for i, g in enumerate(gs):
            open(f'{out}/{kind}/{i+1}.txt', 'w', newline='').write(enc(g, rng)); open(f'{out}/{kind}/{i+1}.expected', 'w').write('%d\n%d\n' % f(g))
if __name__ == '__main__': make(sys.argv[1], sys.argv[2])
