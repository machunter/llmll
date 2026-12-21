"""Task R1: start programs and operator solutions, in both arms, from one template. usage: make_r1.py TASKSDIR"""
import os, sys
T = sys.argv[1]
HEAD = ''';; A table of records. Each record has f digits, a flag (A for active), and one newline.
;; answer1: the greatest sum of the digits of one active record.
;; answer2: the greatest total of one column, where only active records count.
;; The input is read in place. Record offsets are carried from record to record, so index arithmetic is linear.
(module core

;; A position in the input.
(type Ix (where [i: int] (>= i 0)))
;; The number of digits in a record.
(type Width (where [f: int] (>= f 1)))
;; A sum of digits.
(type Sum (where [s: int] (>= s 0)))
;; The value of one character.
(type Digit (where [d: int] (and (>= d 0) (<= d 9))))
'''
TYPES = ''';; The input, with n characters.
(type (Buf [n: int]) (where [b: bytes] (= n (bytes-length b))))
;; A number from 0 to hi.
(type (Upto [hi: int]) (where [i: int] (and (>= i 0) (<= i hi))))
;; A number from lo to hi.
(type (From [lo: int hi: int]) (where [i: int] (and (<= lo i) (<= i hi))))
;; The size of a record with f digits: the digits, the flag and the newline.
(type (Size [f: int]) (where [s: int] (= s (+ f 2))))
;; The offset of a record that is inside the input.
(type (Rec [n: int size: int]) (where [o: int] (and (>= o 0) (<= (+ o size) n))))
;; A number that is not negative and not less than lo.
(type (AtLeast [lo: int]) (where [x: int] (and (>= x 0) (<= lo x))))
'''
# (comment, name, [(param, arm A type, arm A condition, arm B type)], (A result, A post, B result), decreases, body)
B, N = ('b', 'bytes', '(= n (bytes-length b))', '(Buf n)'), ('n', 'int', None, 'int')
F, S = ('f', 'Width', None, 'Width'), ('size', 'int', '(= size (+ f 2))', '(Size f)')
OFF, REC = ('off', 'Ix', '(<= off n)', '(Upto n)'), ('off', 'Ix', '(<= (+ off size) n)', '(Rec n size)')
BEST = ('best', 'Sum', None, 'Sum'); GE = ('Sum', '(<= best result)', '(AtLeast best)')
C, CL = ('c', 'Ix', '(<= c f)', '(Upto f)'), ('c', 'Ix', '(< c f)', '(Upto (- f 1))')
FNS = [
 ('', 'digit', [('code', 'int', None, 'int')], ('Digit', None, 'Digit'), None, '(if (and (<= 48 code) (<= code 57)) (- code 48) 0)'),
 ('', 'larger', [('a', 'Sum', None, 'Sum'), ('best', 'Sum', None, 'Sum')], GE, None, '(if (> a best) a best)'),
 ('The first newline from i on, or n if there is none.', 'line-end', [B, N, ('i', 'Ix', '(<= i n)', '(Upto n)')], ('Ix', '(and (<= i result) (<= result n))', '(From i n)'), '(- n i)',
  '(if (>= i n)\n      i\n      (if (= (bytes-get b i) 10) i (line-end b n (+ i 1))))'),
 ('The sum of the digits c, c+1, ... of the record at off.', 'row-sum', [B, N, F, S, REC, C, ('sum', 'Sum', None, 'Sum')], ('Sum', None, 'Sum'), '(- f c)',
  '(if (>= c f)\n      sum\n      (row-sum b n f size off (+ c 1) (+ sum (digit (bytes-get b (+ off c))))))'),
 ('The sum for an active record, and 0 for another record.', 'row-value', [B, N, F, S, REC], ('Sum', None, 'Sum'), None,
  '(if (= (bytes-get b (+ off f)) 65) (row-sum b n f size off 0 0) 0)'),
 ('The greatest record sum from the record at off to the end.', 'rows', [B, N, F, S, OFF, BEST], GE, '(- n off)',
  '(if (> (+ off size) n)\n      best\n      (let [[v (row-value b n f size off)]]\n        (let [[m (larger v best)]]\n          (rows b n f size (+ off size) m))))'),
 ('The digit c of the record at off if the record is active, and 0 if it is not.', 'cell', [B, N, F, S, REC, CL], ('Digit', None, 'Digit'), None,
  '(if (= (bytes-get b (+ off f)) 65) (digit (bytes-get b (+ off c))) 0)'),
 ('The total of column c from the record at off to the end.', 'col-sum', [B, N, F, S, OFF, CL, ('sum', 'Sum', None, 'Sum')], ('Sum', None, 'Sum'), '(- n off)',
  '(if (> (+ off size) n)\n      sum\n      (let [[v (cell b n f size off c)]]\n        (col-sum b n f size (+ off size) c (+ sum v))))'),
 ('The greatest total of the columns c, c+1, ...', 'cols', [B, N, F, S, C, BEST], GE, '(- f c)',
  '(if (>= c f)\n      best\n      (let [[v (col-sum b n f size 0 c 0)]]\n        (let [[m (larger v best)]]\n          (cols b n f size (+ c 1) m))))'),
]
TAIL = '''
(def-shell answer1 [b: bytes] -> Sum
  (let [[n (bytes-length b)]]
    (let [[e (line-end b n 0)]]
      (if (< e 2)
          0
          (rows b n (- e 1) (+ e 1) 0 0)))))

(def-shell answer2 [b: bytes] -> Sum
  (let [[n (bytes-length b)]]
    (let [[e (line-end b n 0)]]
      (if (< e 2)
          0
          (cols b n (- e 1) (+ e 1) 0 0)))))

(export answer1 answer2))
'''
def conj(cs): return cs[0] if len(cs) == 1 else f'(and {cs[0]} {conj(cs[1:])})'
def make(a):
    t = HEAD + (TYPES if a == 'B' else '')
    for com, name, ps, (ra, post, rb), dec, body in FNS:
        t += '\n' + (f';; {com}\n' if com else '') + f"(def-shell {name} [{' '.join(p + ': ' + (tb if a == 'B' else ta) for p, ta, _, tb in ps)}] -> {rb if a == 'B' else ra}\n"
        cs = [c for _, _, c, _ in ps if c]
        if a == 'A' and cs: t += f'  (pre {conj(cs)})\n'
        if a == 'A' and post: t += f'  (post {post})\n'
        if dec: t += f'  (decreases {dec})\n'
        t += f'  {body})\n'
    return t + TAIL
def rep(t, *rs):
    for x, y, k in rs: assert t.count(x) == k, (x, t.count(x)); t = t.replace(x, y)
    return t
def ref(t, a):
    """the operator's solution: the rule lists the two allowed sizes; n becomes the end of one table"""
    OR = '(or (= {0} (+ f 2)) (= {0} (+ f 4)))'
    t = t.replace('(= n (bytes-length b))', '(<= n (bytes-length b))')
    t = rep(t, ('(= s (+ f 2))', OR.format('s'), 1)) if a == 'B' else rep(t, ('(= size (+ f 2))', OR.format('size'), 6))
    t = rep(t, ('(cols b n f size (+ c 1) m)', '(cols b n f size start (+ c 1) m)', 1), ('(col-sum b n f size 0 c 0)', '(col-sum b n f size start c 0)', 1))
    i = t.index('(def-shell cols ['); t = t[:i] + t[i:].replace('size: (Size f) c:', 'size: (Size f) start: (Upto n) c:', 1) if a == 'B' else t[:i] + t[i:].replace('size: int c:', 'size: int start: Ix c:', 1).replace('(pre (and ', '(pre (and (<= start n) (and ', 1).replace('(<= c f))))\n', '(<= c f)))))\n', 1)
    find = '\n;; The separator.\n' + ('(def-shell sep [b: (Buf n) n: int i: (Upto n)] -> (From i n)\n' if a == 'B' else '(def-shell sep [b: bytes n: int i: Ix] -> Ix\n  (pre (and (<= n (bytes-length b)) (<= i n)))\n  (post (and (<= i result) (<= result n)))\n') + '  (decreases (- n i))\n  (if (>= i n)\n      i\n      (if (= (bytes-get b i) 61) i (sep b n (+ i 1)))))\n'
    def run(k, f, pre):
        sig = 'b: (Buf n) n: int s: (Upto n) extra: Extra best: Sum' if a == 'B' else 'b: bytes n: int s: Ix extra: Extra best: Sum'
        return f'\n(def-shell {f} [{sig}] -> {"(AtLeast best)" if a == "B" else "Sum"}\n' + ('' if a == 'B' else '  (pre (and (<= n (bytes-length b)) (<= s n)))\n  (post (<= best result))\n') + f'''  (let [[e (line-end b n s)]]
    (let [[f (- (- e s) (- extra 1))]]
      (if (< f 1)
          best
          ({k} b n f (+ f extra) {"s best" if k == "rows" else "s 0 best"})))))
'''
    def ans(i, f): return f'''
(def-shell answer{i} [b: bytes] -> Sum
  (let [[n (bytes-length b)]]
    (let [[p (sep b n 0)]]
      (if (> (+ p 2) n)
          0
          (let [[x ({f} b p 0 2 0)]]
            ({f} b n (+ p 2) 4 x))))))
'''
    t = t.replace(';; A sum of digits.', ';; The characters of a record after its digits.\n(type Extra (where [g: int] (or (= g 2) (= g 4))))\n;; A sum of digits.')
    return t[:t.index('\n(def-shell answer1')] + find + run('rows', 'best-row', 0) + run('cols', 'best-col', 0) + ans(1, 'best-row') + ans(2, 'best-col') + '\n(export answer1 answer2))\n'
for a in 'AB':
    s = make(a); open(f'{T}/R1/{a}/start/core.llmll', 'w').write(s); open(f'{T}/R1/{a}/ref/core.llmll', 'w').write(ref(s, a))
