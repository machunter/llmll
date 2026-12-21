import sys
A=''';; Operator's solution.
(module core
(type Nat (where [v: int] (>= v 0)))
(def-shell width [b: bytes n: int i: Nat] -> Nat
  (pre (and (= n (bytes-length b)) (<= i n)))
  (post (<= result n))
  (decreases (- n i))
  (if (>= i n) i (if (= (bytes-get b i) 10) i (width b n (+ i 1)))))
(def-shell tree [b: bytes n: int p: Nat] -> int
  (pre (and (= n (bytes-length b)) (< p n)))
  (post (and (<= 0 result) (<= result 1)))
  (if (= (bytes-get b p) 35) 1 0))
(def-shell plus [b: bytes n: int s: Nat p: int] -> int
  (pre (and (= n (bytes-length b)) (and (<= 1 s) (and (<= s p) (< (+ p s) n)))))
  (post (and (<= 0 result) (<= result 1)))
  (let [[up (tree b n (- p s))]]
    (let [[lf (tree b n (- p 1))]]
      (let [[mid (tree b n p)]]
        (let [[rt (tree b n (+ p 1))]]
          (let [[dn (tree b n (+ p s))]]
            (if (= (+ up (+ lf (+ mid (+ rt dn)))) 5) 1 0)))))))
(def-shell plus-row [b: bytes n: int w: int s: Nat off: Nat c: Nat cnt: Nat] -> Nat
  (pre (and (= n (bytes-length b)) (and (= s (+ w 1)) (and (<= s off) (and (<= (+ off (+ s w)) n) (and (<= 1 c) (<= c (- w 1))))))))
  (post (<= cnt result))
  (decreases (- w c))
  (if (>= c (- w 1)) cnt
    (let [[h (plus b n s (+ off c))]]
      (plus-row b n w s off (+ c 1) (+ cnt h)))))
(def-shell plus-rows [b: bytes n: int w: int s: Nat off: Nat cnt: Nat] -> Nat
  (pre (and (= n (bytes-length b)) (and (<= 2 w) (and (= s (+ w 1)) (and (<= s off) (<= off (+ n s)))))))
  (post (<= cnt result))
  (decreases (- (+ n s) off))
  (if (> (+ off (+ s w)) n) cnt
    (let [[c2 (plus-row b n w s off 1 cnt)]]
      (plus-rows b n w s (+ off s) c2))))
(def-shell col [b: bytes n: int w: int s: Nat c: Nat off: Nat cnt: Nat] -> Nat
  (pre (and (= n (bytes-length b)) (and (< c w) (and (= s (+ w 1)) (<= off (+ n s))))))
  (post (<= cnt result))
  (decreases (- (+ n s) off))
  (if (> (+ off w) n) cnt
    (let [[h (tree b n (+ off c))]]
      (col b n w s c (+ off s) (+ cnt h)))))
(def-shell cols [b: bytes n: int w: int s: Nat c: Nat best: Nat] -> Nat
  (pre (and (= n (bytes-length b)) (and (= s (+ w 1)) (<= c w))))
  (post (<= best result))
  (decreases (- w c))
  (if (>= c w) best
    (let [[k (col b n w s c 0 0)]]
      (let [[m (if (> k best) k best)]]
        (cols b n w s (+ c 1) m)))))
(def-shell answer1 [b: bytes] -> Nat
  (let [[w (width b (bytes-length b) 0)]]
    (if (< w 2) 0 (plus-rows b (bytes-length b) w (+ w 1) (+ w 1) 0))))
(def-shell answer2 [b: bytes] -> Nat
  (let [[w (width b (bytes-length b) 0)]]
    (cols b (bytes-length b) w (+ w 1) 0 0)))
(export answer1 answer2))
'''
import re
B=A
H={'width':'[b: (Buf n) n: int i: (Upto n)] -> (Upto n)','tree':'[b: (Buf n) n: int p: (Upto (- n 1))] -> Bit','plus':'[b: (Buf n) n: int s: (From 1 p) p: (Upto (- (- n s) 1))] -> Bit',
'plus-row':'[b: (Buf n) n: int w: int s: (Stride w) off: (From s (- (- n s) w)) c: (From 1 (- w 1)) cnt: Nat] -> (Least cnt)',
'plus-rows':'[b: (Buf n) n: int w: (Least 2) s: (Stride w) off: (From s (+ n s)) cnt: Nat] -> (Least cnt)',
'col':'[b: (Buf n) n: int w: int s: (Stride w) c: (Upto (- w 1)) off: (Upto (+ n s)) cnt: Nat] -> (Least cnt)',
'cols':'[b: (Buf n) n: int w: int s: (Stride w) c: (Upto w) best: Nat] -> (Least best)'}
for k,h in H.items():
    B,m=re.subn(r'\(def-shell '+k+r' \[[^\n]*\n(  \((pre|post) [^\n]*\n)+','(def-shell '+k+' '+h.replace('\\','')+'\n',B); assert m==1,k
B=B.replace('(type Nat (where [v: int] (>= v 0)))\n','''(type Nat (where [v: int] (>= v 0)))
(type Bit (where [v: int] (and (<= 0 v) (<= v 1))))
(type (Buf [n: int]) (where [b: bytes] (= n (bytes-length b))))
(type (Upto [hi: int]) (where [v: Nat] (<= v hi)))
(type (From [lo: int hi: int]) (where [v: int] (and (<= lo v) (<= v hi))))
(type (Least [lo: int]) (where [v: Nat] (<= lo v)))
(type (Stride [w: int]) (where [s: Nat] (= s (+ w 1))))
''')
for a,t in (('A',A),('B',B)): open(f'{sys.argv[1]}/N1/{a}/ref/core.llmll','w').write(t)
for a in 'AB':
    t=open(f'{sys.argv[1]}/C1/{a}/start.llmll').read()
    t=t.replace('(= stride (+ w 1))','(= stride (+ w 2))').replace('(= s (+ w 1))','(= s (+ w 2))').replace('b n w (+ w 1) (+ w 1) 0)','b n w (+ w 2) (+ w 2) 0)').replace('b n w (+ w 1) last 1 (+ w 1) 0 0)','b n w (+ w 2) last 1 (+ w 2) 0 0)').replace('buf n w (+ w 1) (+ w 1) 0)','buf n w (+ w 2) (+ w 2) 0)').replace('buf n w (+ w 1) last 1 (+ w 1) 0 0)','buf n w (+ w 2) last 1 (+ w 2) 0 0)')
    open(f'{sys.argv[1]}/C1/{a}/ref/core.llmll','w').write(t)
