import subprocess,os,re,tempfile
V='/Volumes/MindExt/tmp/vt1'; S={a:open(f'tasks/C1/{a}/start.llmll').read() for a in 'AB'}
def fn(t,name,*rs):
    i=t.index(f'(def-shell {name} ['); j=t.find('\n(def',i+5); j=len(t) if j<0 else j; b=t[i:j]
    for x,y in rs: assert x in b,(name,x); b=b.replace(x,y,1)
    return t[:i]+b+t[j:]
def al(t,x,y): assert x in t,x; return t.replace(x,y)
G=lambda c,k:f'(<= (- (first result) {c}) (- (second result) {k}))'
CW='(<= (- result cnt) (- (- w k) c))'
def many(t,names,*rs):
    for n in names: t=fn(t,n,*rs)
    return t
P={
'group: cwalk limit w in place of w-k-c':(lambda a:many(a,['cwalk','cwalk-at'],(CW,'(<= (- result cnt) w)')),lambda b:many(b,['cwalk','cwalk-at'],('(Added cnt (- (- w k) c))','(Added cnt w)'))),
'group: wwalk loses i<=result':(lambda a:many(a,['wwalk','wwalk-at'],('(<= i result)','(<= 0 result)')),lambda b:many(b,['wwalk','wwalk-at'],('-> (From i n)','-> (Upto n)'))),
'group: lwalk loses last<=result':(lambda a:many(a,['lwalk','lwalk-at'],('(<= last result)','(<= 0 result)')),lambda b:many(b,['lwalk','lwalk-at'],('-> (From last (- n w))','-> (Upto (- n w))'))),
'group: t2walk limit not tied to start':(lambda a:many(a,['t2walk','t2walk-next'],('(<= tot (first result))','(<= 0 (first result))')),None),
'group: c2 limit forgets the tilt, cap too':(lambda a:al(fn(a,'c2run',('(<= result (- (- w a) t))','(<= result (- w a))')),'(+ cap (- (- w a) t))','(+ cap (- w a))'),lambda b:al(fn(b,'c2run',('(Upto (- (- w a) t))','(Upto (- w a))')),'(+ cap (- (- w a) t))','(+ cap (- w a))')),
'group: cap adds w, not w-k':(lambda a:al(a,'(+ cap (- w k))','(+ cap w)'),lambda b:al(b,'(+ cap (- w k))','(+ cap w)')),
'global: Total loses its limit':(lambda a:al(a,'(and (<= 0 (first r)) (<= (first r) (second r)))','(and (<= 0 (first r)) (<= 0 (second r)))'),lambda b:al(b,'(and (<= 0 (first r)) (<= (first r) (second r)))','(and (<= 0 (first r)) (<= 0 (second r)))')),
'global: count may shrink':(lambda a:re.sub(r'\(and \(<= (cnt|tot) \(first result\)\)','(and (<= 0 (first result))',a),lambda b:al(b,'(where [r: (int, int)] (and (<= cnt (first r))','(where [r: (int, int)] (and (<= 0 (first r))')),
'global: limit may shrink':(lambda a:a.replace('(<= cap (second result))','(<= 0 (second result))'),lambda b:al(b,'(<= cap (second r))','(<= 0 (second r))')),
'global: Added forgets the old count':(lambda a:a.replace('(and (<= cnt result) (<= (- result cnt)','(and (<= 0 result) (<= (- result cnt)'),lambda b:al(b,'(and (<= cnt r) (<= (- r cnt) room))','(<= (- r cnt) room)')),
'global: Hit may be 0..1 -> up to 2':None,
}
P={k:v for k,v in P.items() if v and v[1]}
for k,(fa,fb) in P.items():
    out=[]
    for a,f in (('A',fa),('B',fb)):
        t=f(S[a]); assert t!=S[a]
        with tempfile.TemporaryDirectory(dir=V+'/ref/rev') as d:
            open(d+'/core.llmll','w').write(t)
            r=subprocess.run([V+'/tools/llmll','verify','--strict-verified-core','core.llmll'],cwd=d,env={**os.environ,'VT_ARM':a,'TMPDIR':d},capture_output=True,text=True)
            out.append(f"{a}={'proves' if r.returncode==0 else 'fails: '+' '.join(re.findall(r'REFUTED[^:]*: (.*)',r.stdout))[:60]} ({sum(x!=y for x,y in zip(t.split(chr(10)),S[a].split(chr(10))))} lines)")
    print(k,'|',' | '.join(out))
