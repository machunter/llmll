"""Builds the base programs of the change tasks on Day 3 solution C: one for each arm, with the same bodies and comments.
usage: make_c_base.py SOLUTION HEADERS OUTDIR"""
import re, sys
src, hdr, out = open(sys.argv[1]).read(), open(sys.argv[2]).read(), sys.argv[3]
def end(s, i):
    d = 0; q = False
    while True:
        c = s[i]
        if c == ';' : i = s.index('\n', i)
        elif c in '([': d += 1
        elif c in ')]':
            d -= 1
            if d == 0: return i + 1
        i += 1
a = src.index(';; ─── Domain types'); z = src.index(';; ─── Solution ───')
body = src[a:z]
body = body.replace('solve [s: string]', 'solve [b: bytes]').replace('solve2 [s: string]', 'solve2 [buf: bytes]')
body = body.replace("""  (let [[b (bytes-from-string s)]]
    (let [[n (bytes-length b)]]
      (let [[w (wwalk b n 0)]]
        (if (< w 1)
            (pair 0 0)
            (grid-run b n w))))))""", """  (let [[n (bytes-length b)]]
    (let [[w (wwalk b n 0)]]
      (if (< w 1)
          (pair 0 0)
          (grid-run b n w)))))""").replace("""  (let [[buf (bytes-from-string s)]]
    (let [[n (bytes-length buf)]]
      (let [[w (wwalk buf n 0)]]
        (if (< w 1)
            (pair 0 0)
            (grid2-run buf n w))))))""", """  (let [[n (bytes-length buf)]]
    (let [[w (wwalk buf n 0)]]
      (if (< w 1)
          (pair 0 0)
          (grid2-run buf n w)))))""")
assert 'bytes-from-string' not in body
for old, new in (('count-squares [s: string]', 'answer1 [b: bytes]'), ('(first (solve s))', '(first (solve b))'), ('count-tilted [s: string]', 'answer2 [b: bytes]'), ('(first (solve2 s))', '(first (solve2 b))'),
                 ('for the input string', 'for the input'), (', which\n;; avoids the false cross-function descent obligation (feedback I1).', '.'), (' Lean signature so\n;; ground cells cost one small call.', '')):
    assert old in body, old; body = body.replace(old, new)
body = body.rstrip() + '\n\n(export answer1 answer2)'
intro = """;; Counts squares of trees in a grid. answer1: squares with horizontal and vertical sides.
;; answer2: squares at any rotation.
;; The input is the text of the grid. Cells are read in place, at offset row*(w+1)+col.
;; Row offsets are carried from row to row, so all index arithmetic is linear.
(module core

"""
def wr(arm, t):
    t = intro + t + ')\n'
    import os; os.makedirs(f'{out}/{arm}', exist_ok=True); open(f'{out}/{arm}/core.llmll', 'w').write(t)
TOT = '  (post (and (<= 0 (first result)) (<= (first result) (second result))))\n'
total = ";; A count and an upper limit for it.\n(type Total (where [r: (int, int)] (and (<= 0 (first r)) (<= (first r) (second r)))))\n"
mark = ';; ─── Cell decoding'
# arm A: the original contracts, with the plain type that is possible today
A = body.replace(mark, total + '\n' + mark)
A = re.sub(r'-> \(int, int\)\n((?:  \(pre [^\n]*\n)?)' + re.escape(TOT), r'-> Total\n\1', A)
A = A.replace('-> Count\n  (post (>= result 0))\n', '-> Count\n')
wr('A', A)
# arm B: the same bodies with the new signatures
lines = hdr.split('\n'); B = body
DOC = {'Buf': 'The whole input, and its length n.', 'Upto': 'A number from 0 to hi.', 'From': 'A number from lo to hi.', 'Row': 'The offset of a row of width w that is inside the input of length n.',
       'Stride': 'The distance from one row to the next.', 'AtLeast': 'A number that is not negative and not less than lo.', 'Added': 'A count that was cnt before, and that grew by at most room.',
       'Total': 'A count and an upper limit for it.', 'Grown': 'A count and its limit after a loop. They were cnt and cap before it. The count grew by no more than the limit did.'}
tn = lambda l: re.match(r'[(]type [(]?(\w+)', l).group(1)
types = ''.join(';; ' + DOC[tn(l)] + '\n' + l + '\n' for l in lines if l.startswith('(type'))
n = 0
for l in lines:
    if not l.startswith('(sig '): continue
    name = l.split()[1]; new = {'count-squares': 'answer1', 'count-tilted': 'answer2'}.get(name, name)
    sig = l[5:-1].replace(name, new, 1)
    if name in ('solve', 'count-squares'): sig = sig.replace('[s: string]', '[b: bytes]')
    if name == 'solve2': sig = sig.replace('[s: string]', '[buf: bytes]')
    if name == 'count-tilted': sig = sig.replace('[s: string]', '[b: bytes]')
    sig = sig.replace(' (pre ', '\n  (pre ')
    i = B.index(f'(def-shell {new} ['); j = i + len(f'(def-shell {new} ')
    j = end(B, j); m = re.compile(r' -> ').match(B, j); j = m.end()
    j = end(B, j) if B[j] == '(' else re.compile(r'\S+').match(B, j).end()
    while True:
        m = re.compile(r'\s*(?=\((pre|post) )').match(B, j)
        if not m: break
        j = end(B, m.end())
    B = B[:i] + '(def-shell ' + sig + B[j:]; n += 1
B = B.replace(mark, types + '\n' + mark)
wr('B', B); print('signatures replaced', n)
