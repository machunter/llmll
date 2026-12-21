"""Base programs and operator solutions of the four harder change tasks. usage: make_hard.py TASKSDIR"""
import os, re, sys
T = sys.argv[1]
def w(p, t): os.makedirs(os.path.dirname(p), exist_ok=True); open(p, 'w').write(t)
def rep(t, *rs):
    for a, b, n in rs:
        assert t.count(a) == n, (a, t.count(a)); t = t.replace(a, b)
    return t
FORMS = ['(= stride (+ w 1))', '(= (- stride w) 1)', '(= w (- stride 1))', '(= (+ 1 w) stride)', '(and (< w stride) (<= stride (+ w 1)))', '(= (- stride 1) w)']
def split(t, vary):
    """H1: the Day 3 program in four files"""
    b = t[t.index('(module core') + len('(module core'):t.index('(export answer1')].strip()
    i = b.index(';; ─── Innermost loop'); j = b.index(';; ═══ Part 2')
    g, p1, p2 = b[:i].strip(), b[i:j].strip(), b[j:].strip()
    if vary:
        k = [0]
        def f(m): k[0] += 1; return FORMS[(k[0] - 1) % len(FORMS)]
        g, p1, p2 = (re.sub(re.escape(FORMS[0]), f, x) for x in (g, p1, p2)); assert k[0] >= 12
    head = ';; Counts squares of trees in a grid. Cells are read in place, and row offsets are carried from row to row.\n'
    im = lambda *m: ''.join(f'(import {x})\n(open {x})\n' for x in m)
    return {'grid': f';; The cells and the shape of the grid.\n(module grid\n\n{g}\n)\n', 'part1': f'{head};; This file: squares with horizontal and vertical sides (answer1).\n(module part1\n{im("grid")}\n{p1}\n)\n',
            'part2': f'{head};; This file: squares at any rotation (answer2).\n(module part2\n{im("grid")}\n{p2}\n)\n'}
def two(x): return (x.replace('(= stride (+ w 1))', '(= stride (+ w 2))').replace('(= s (+ w 1))', '(= s (+ w 2))').replace('(= (- stride w) 1)', '(= (- stride w) 2)').replace('(= w (- stride 1))', '(= w (- stride 2))').replace('(= (+ 1 w) stride)', '(= (+ 2 w) stride)')
    .replace('(and (< w stride) (<= stride (+ w 1)))', '(= stride (+ w 2))').replace('(= (- stride 1) w)', '(= (- stride 2) w)').replace(' n w (+ w 1) (+ w 1) 0)', ' n w (+ w 2) (+ w 2) 0)').replace(' n w (+ w 1) last 1 (+ w 1) 0 0)', ' n w (+ w 2) last 1 (+ w 2) 0 0)'))
w(f'{T}/H1/main.llmll', rep(open(f'{T}/common/main.llmll').read(), ('(import core)', '(import part1)\n(import part2)', 1), ('core.answer1', 'part1.answer1', 1), ('core.answer2', 'part2.answer2', 1)))
for a in 'AB':
    s = open(f'{T}/C1/{a}/start.llmll').read()
    for f, t in split(s, a == 'A').items(): w(f'{T}/H1/{a}/start/{f}.llmll', t); w(f'{T}/H1/{a}/ref/{f}.llmll', two(t))
    for h in ('H2', 'H3', 'H4'): w(f'{T}/{h}/{a}/start/core.llmll', s)
def sig(t, name, *rs):
    """replacements inside one function only"""
    i = t.index(f'(def-shell {name} ['); j = t.find('\n(def', i + 5); j = len(t) if j < 0 else j
    return t[:i] + rep(t[i:j], *rs) + t[j:]
def h2(t, a):
    i = t.index('(def cell-of'); j = t.index(';; ─── Grid shape')
    t = t[:i] + '''(def cell-of [code: int] -> Cell
  (post (and (=> (= code 35) (= result Tree)) (and (=> (= code 79) (= result Old)) (=> (and (not (= code 35)) (not (= code 79))) (= result Ground)))))
  (if (= code 35) Tree (if (= code 79) Old Ground)))

;; 0: not a square. 1: a square. 2: a square with an old tree.
(def corners [a: Cell b: Cell c: Cell d: Cell] -> Hit
  (post (and (=> (or (= a Ground) (or (= b Ground) (or (= c Ground) (= d Ground)))) (= result 0)) (=> (> result 0) (not (= a Ground)))))
  (if (or (= a Ground) (or (= b Ground) (or (= c Ground) (= d Ground)))) 0
    (if (or (= a Old) (or (= b Old) (or (= c Old) (= d Old)))) 2 1)))

''' + t[j:]
    t = rep(t, ('(type Cell (| Tree) (| Ground))', '(type Cell (| Tree) (| Old) (| Ground))', 1), ('(and (>= h 0) (<= h 1))', '(and (>= h 0) (<= h 2))', 1),
        ('(+ cap (- w k))', '(+ cap (* 2 (- w k)))', 1), ('(+ cap (- (- w a) t))', '(+ cap (* 2 (- (- w a) t)))', 1),
        ('(if (= (bytes-get buf i) 35)', '(if (or (= (bytes-get buf i) 35) (= (bytes-get buf i) 79))', 1), ('(if (= (bytes-get buf (+ off c)) 35)', '(if (or (= (bytes-get buf (+ off c)) 35) (= (bytes-get buf (+ off c)) 79))', 1),
        ('            (let [[h (if (and (= q 35) (and (= x 35) (= y 35))) 1 0)]]\n', '            (let [[h (corners (cell-of (bytes-get buf (+ off d))) (cell-of q) (cell-of x) (cell-of y))]]\n', 1))
    if a == 'A': t = rep(t, ('(<= (- result cnt) (- (- w k) c))', '(<= (- result cnt) (* 2 (- (- w k) c)))', 2), ('(<= (- result cnt) (- (- w a) c))', '(<= (- result cnt) (* 2 (- (- w a) c)))', 2), ('(<= result (- (- w a) t))', '(<= result (* 2 (- (- w a) t)))', 1))
    else: t = rep(t, ('(<= (- r cnt) room)', '(<= (- r cnt) (* 2 room))', 1), ('-> (Upto (- (- w a) t))', '-> (Upto (* 2 (- (- w a) t)))', 1))
    return t
def h3(t, a):
    B = a == 'B'; i = t.index(';; ═══ Part 2'); p, q = t[:i], t[i:]
    FIND = ('''(def-shell find [b: (Buf n) n: int i: (Upto n)] -> (Upto n)
''' if B else '''(def-shell find [b: bytes n: int i: Ix] -> Ix
  (pre (and (<= n (bytes-length b)) (<= i n)))
  (post (<= result n))
''') + '''  (decreases (- n i))
  (if (>= i n) i (if (= (bytes-get b i) 61) i (find b n (+ i 1)))))

'''
    if B: t2 = rep(p, ('(= n (bytes-length b))', '(<= n (bytes-length b))', 1), ('(type (Stride [w: int]) (where [s: int] (= s (+ w 1))))\n', '(type (Stride [w: int]) (where [s: int] (= s (+ w 1))))\n(type (WideStride [w: int]) (where [s: int] (= s (+ w 2))))\n(type (Over [w: int]) (where [s: int] (> s w)))\n', 1))
    else: t2 = p.replace('(= n (bytes-length b))', '(<= n (bytes-length b))')
    q = q.replace('(= n (bytes-length buf))', '(<= n (bytes-length buf))')
    for f in ('lwalk', 'lwalk-at'): t2 = sig(t2, f, *([('stride: (Stride w)', 'stride: (Over w)', 1)] if B else [('(= stride (+ w 1))', '(< w stride)', 1)]))
    t2 = rep(t2, (';; (count, cap) for the input', FIND + ';; (count, cap) for the input', 1)); t2 = sig(t2, 'solve', ('[[n (bytes-length b)]]', '[[n (find b (bytes-length b) 0)]]', 1))
    q = q.replace('stride: (Stride w)', 'stride: (WideStride w)').replace('(= stride (+ w 1))', '(= stride (+ w 2))')
    for f in ('r2run', 't2walk', 't2walk-next', 't2run', 'a2walk', 'a2walk-next'):
        q = sig(q, f, *([('last: (Row n w) ', 'last: (Row n w) s: (Upto last) ', 1)] if B else [('last: Ix ', 'last: Ix s: Ix ', 1), ('(pre (and ', '(pre (and (<= s last) (and ', 1)]))
        if not B:
            k = q.index(f'(def-shell {f} ['); e = q.index('\n', q.index('(pre ', k)); q = q[:e] + ')' + q[e:]
    q = rep(q, ('(r2walk buf n w stride last a t aS tS 0 0 0)', '(r2walk buf n w stride last a t aS tS s 0 0)', 1), ('(r2run buf n w stride last a t aS tS)', '(r2run buf n w stride last s a t aS tS)', 1), ('(t2walk-next buf n w stride last a', '(t2walk-next buf n w stride last s a', 1),
        ('(t2walk buf n w stride last a', '(t2walk buf n w stride last s a', 2), ('(t2run buf n w stride last a', '(t2run buf n w stride last s a', 1), ('(a2walk-next buf n w stride last a', '(a2walk-next buf n w stride last s a', 1), ('(a2walk buf n w stride last (', '(a2walk buf n w stride last s (', 1),
        ('(lwalk buf n w (+ w 1) (+ w 1) 0)', '(lwalk buf n w (+ w 2) (+ s (+ w 2)) s)', 1), ('(a2walk buf n w (+ w 1) last 1 (+ w 1) 0 0)', '(a2walk buf n w (+ w 2) last s 1 (+ w 2) 0 0)', 1))
    q = sig(q, 'grid2-run', *([('w: (From 1 n)', 'w: Side s: (Row n w)', 1)] if B else [('n: int w: int', 'n: int w: int s: Ix', 1), ('(<= w n)', '(<= (+ s w) n)', 1)]))
    q = sig(q, 'solve2', ('    (let [[w (wwalk buf n 0)]]\n      (if (< w 1)\n          (pair 0 0)\n          (grid2-run buf n w)))', '    (let [[e (find buf n 0)]]\n      (if (>= (+ e 2) n) (pair 0 0)\n        (let [[z (wwalk buf n (+ e 2))]]\n          (if (< (- z (+ e 2)) 1)\n              (pair 0 0)\n              (grid2-run buf n (- z (+ e 2)) (+ e 2))))))', 1))
    return t2 + q
def h4(t, a):
    CLEAR = ';; 1 if each cell from q up to end (not included), in steps of `step`, is not a tree.\n' + ('(def-shell clear [b: (Buf n) n: int q: (Upto (+ end step)) end: (Upto n) step: Side] -> Hit\n' if a == 'B' else
        '(def-shell clear [b: bytes n: int q: Ix end: Ix step: Side] -> Hit\n  (pre (and (= n (bytes-length b)) (and (<= end n) (<= q (+ end step)))))\n') + '  (decreases (- (+ end step) q))\n  (if (>= q end) 1 (if (= (bytes-get b q) 35) 0 (clear b n (+ q step) end step))))\n\n'
    t = rep(t, (';; ─── Innermost loop', CLEAR + ';; ─── Innermost loop', 1), ('(cwalk-at b n w k offA offB c cnt h)', '''(if (= h 1)
                    (let [[e1 (clear b n (+ (+ offA c) 1) (+ (+ offA c) k) 1)]]
                      (let [[e2 (clear b n (+ (+ offB c) 1) (+ (+ offB c) k) 1)]]
                        (let [[e3 (clear b n (+ (+ offA c) stride) (+ offB c) stride)]]
                          (let [[e4 (clear b n (+ (+ (+ offA c) k) stride) (+ (+ offB c) k) stride)]]
                            (let [[g (if (and (= e1 1) (and (= e2 1) (and (= e3 1) (= e4 1)))) 1 0)]]
                              (cwalk-at b n w stride k offA offB c cnt g))))))
                    (cwalk-at b n w stride k offA offB c cnt 0))''', 1), ('(cwalk b n w k offA offB (+ c 1)', '(cwalk b n w stride k offA offB (+ c 1)', 1), ('(cwalk b n w k offA offB 0 0)', '(cwalk b n w stride k offA offB 0 0)', 1))
    for f in ('cwalk', 'cwalk-at'):
        t = sig(t, f, ('w: int k: Side', 'w: int stride: Side k: Side', 1), *([('offA: (Row n w) offB: (Row n w)', 'offA: (Upto offB) offB: (Row n w)', 1)] if a == 'B' else [('(<= (+ offA w) n)', '(<= offA offB)', 1)]))
    return t
for a in 'AB':
    s = open(f'{T}/C1/{a}/start.llmll').read()
    for h, f in (('H2', h2), ('H3', h3), ('H4', h4)): w(f'{T}/{h}/{a}/ref/core.llmll', f(s, a))
