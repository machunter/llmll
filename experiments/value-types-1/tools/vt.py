#!/usr/bin/env python3
"""VALUE-TYPES-1 wrapper. Rewrites types that take values into pre/post text, keeping line numbers.
Rules V1 to V6 of docs/design/value-param-types-proposal.md are enforced here."""
import re, sys
class VTError(Exception):
    def __init__(s, pos, msg): s.pos, s.msg = pos, msg
TOK = re.compile(r'(?P<ws>\s+)|(?P<com>;[^\n]*)|(?P<str>"(?:\\.|[^"\\])*")|(?P<p>[()\[\]])|(?P<a>[^\s()\[\]";]+)')
class N(list):
    """a bracketed form: [children], with span"""
    def __init__(s, o, a): super().__init__(); s.o, s.a, s.b = o, a, None
class A(str):
    def __new__(c, t, a, b): x = str.__new__(c, t); x.a, x.b = a, b; return x
def read(src):
    root = N('', 0); st = [root]; i = 0
    while i < len(src):
        m = TOK.match(src, i)
        if not m: raise VTError(i, 'unreadable character')
        k, t = m.lastgroup, m.group()
        if k == 'p':
            if t in '([': n = N(t, i); st[-1].append(n); st.append(n)
            else:
                if len(st) == 1 or {'(': ')', '[': ']'}[st[-1].o] != t: raise VTError(i, f"unexpected '{t}'")
                st.pop().b = i + 1
        elif k in ('a', 'str'): st[-1].append(A(t, i, i + len(t)))
        i = m.end()
    if len(st) > 1: raise VTError(st[-1].a, 'this bracket is not closed')
    root.b = len(src); return root
def show(e):
    if isinstance(e, str): return str(e)
    r = ''
    for x in e:
        s = show(x)
        r += s if not r or (isinstance(x, N) and x.o == '[' and r.endswith(('map', 'list', 'bytes'))) else ' ' + s
    return e.o + r + {'(': ')', '[': ']', '': ''}[e.o]
def mk(*xs):
    n = N('(', 0); n.extend(xs); return n
def sub(e, m):
    if isinstance(e, str): return m.get(str(e), e)
    n = N(e.o, e.a); n.b = e.b; n.extend(sub(x, m) for x in e); return n
def conj(cs):
    r = cs[-1]
    for c in reversed(cs[:-1]): r = mk('and', c, r)
    return r
def bindings(br):
    """[n: int b: (Buf n) m: map[int,int]] -> [(name, [type nodes])]"""
    out = []
    for x in br:
        if isinstance(x, str) and x.endswith(':'): out.append((str(x[:-1]), []))
        elif out: out[-1][1].append(x)
        elif isinstance(x, str): out.append((str(x), []))
    return out
DEFS = ('def', 'def-shell', 'letrec')
def forms(root):
    for f in root:
        if isinstance(f, N) and f and f[0] == 'module': yield from (x for x in f[1:] if isinstance(x, N))
        elif isinstance(f, N): yield f
def expand(src, look=None):
    """-> (new source, {function: [human description of each value type]}, used?)"""
    root = read(src); T = {}; enums = {}; plain = {}; edits = []; own = set(); ext = []; todo = [root]; seen = set()
    while todo:
        for f in forms(todo.pop()):
            if len(f) > 1 and f[0] in ('open', 'import') and isinstance(f[1], str) and str(f[1]) not in seen and look:
                seen.add(str(f[1])); t = look(str(f[1]))
                if t is not None: x = read(t); todo.append(x); ext += [g for g in forms(x) if g and g[0] == 'type']
    for f in forms(root):
        if f and f[0] == 'type' and len(f) > 2 and isinstance(f[1], N) and f[1]: own.add(str(f[1][0]))
    for f in ext + list(forms(root)):
        if f and f[0] == 'type' and len(f) > 2:
            if isinstance(f[1], N):
                h = f[1]
                if not (h and isinstance(h[0], str) and len(h) == 2 and isinstance(h[1], N) and h[1].o == '['):
                    raise VTError(h.a, 'a type with values is declared as (type (Name [p: int ...]) (where [x: Base] predicate))')
                if not (isinstance(f[2], N) and f[2] and f[2][0] == 'where'): raise VTError(f.a, f"type '{h[0]}' takes values, so its body must be a (where ...) type")
                T[str(h[0])] = (bindings(h[1]), f[2], f)
            elif isinstance(f[2], N) and f[2] and f[2][0] == '|':
                if all(len(a) == 2 for a in f[2:]):
                    for a in f[2:]: enums[str(a[1])] = str(f[1])
                    plain[str(f[1])] = 1
    for n, (ps, w, f) in T.items():
        for p, t in ps:
            if len(t) != 1 or not (t[0] in ('int', 'bool') or str(t[0]) in plain): raise VTError(f.a, f"parameter '{p}' of type '{n}' must be int, bool or an enum without payloads")
        if len(w) != 3: raise VTError(w.a, f"type '{n}': expected (where [x: Base] predicate)")
        (x, bt), = bindings(w[1])
        ok = {p for p, _ in ps} | {x} | set(enums) | {'true', 'false'}
        if x in {p for p, _ in ps}: raise VTError(w.a, f"type '{n}': the bound name '{x}' is also a parameter")
        def chk(e, head=False):
            if isinstance(e, str):
                if not head and not re.fullmatch(r'-?\d+|".*"', e) and str(e) not in ok: raise VTError(e.a, f"type '{n}': '{e}' is not the bound name or a parameter of the type")
            else:
                for i, y in enumerate(e): chk(y, i == 0)
        chk(w[2])
        if n in own: edits.append((f.a, f.b, re.sub(r'[^\n]', ' ', src[f.a:f.b])))
    def isv(t): return len(t) == 1 and isinstance(t[0], N) and t[0].o == '(' and t[0] and isinstance(t[0][0], str) and str(t[0][0]) in T
    def arg(e, names, self_):
        if isinstance(e, str):
            if re.fullmatch(r'-?\d+|true|false', e) or str(e) in enums: return
            if str(e) == self_: raise VTError(e.a, f"the type of '{self_}' cannot name '{self_}' itself")
            if str(e) in names: return
            raise VTError(e.a, f"'{e}' is not a parameter of this function; a type argument may use only parameters, literals, + - and * by a literal")
        if len(e) == 3 and e[0] in ('+', '-'): arg(e[1], names, self_); arg(e[2], names, self_); return
        if len(e) == 3 and e[0] == '*' and any(isinstance(z, str) and re.fullmatch(r'-?\d+', z) for z in e[1:]): arg(e[1], names, self_); arg(e[2], names, self_); return
        raise VTError(e.a, 'a type argument may use only parameters, literals, + - and * by a literal')
    def inst(t, v, depth=0):
        """type nodes, name -> (base type nodes, [conditions])"""
        if depth > 20: raise VTError(t[0].a, 'type declarations form a cycle')
        if not isv(t): return t, []
        u = t[0]; n = str(u[0]); ps, w, _ = T[n]
        if len(u) - 1 != len(ps): raise VTError(u.a, f"type '{n}' takes {len(ps)} value(s), and {len(u)-1} given")
        m = {p: a for (p, _), a in zip(ps, u[1:])}; (x, bt), = bindings(w[1])
        b, cs = inst([sub(z, m) for z in bt], v, depth + 1)
        return b, cs + [sub(w[2], {**m, x: v})]
    used = set(); info = {}
    for f in forms(root):
        if not f or f[0] not in DEFS or len(f) < 4: continue
        name = str(f[1]); br = next((x for x in f[2:] if isinstance(x, N) and x.o == '['), None)
        if br is None: continue
        bs = bindings(br); names = {n for n, _ in bs}; pre = []; post = []; d = []
        for v, t in bs:
            if isv(t):
                for a in t[0][1:]: arg(a, names, v)
                b, cs = inst(t, v); used.add(id(t[0])); pre += cs
                edits.append((t[0].a, t[0].b, ' '.join(show(z) for z in b).replace('map [', 'map['))); d.append(f"{v}: {show(t[0])}  needs  " + ' and '.join(show(c) for c in cs))
        i = f.index(br) + 1; end = br.b
        if i < len(f) and f[i] == '->':
            j = i + 1; rt = [f[j]]; j += 1
            if j < len(f) and isinstance(f[j], N) and f[j].o == '[' and isinstance(rt[0], str): rt.append(f[j]); j += 1
            end = rt[-1].b; i = j
            if isv(rt):
                for a in rt[0][1:]: arg(a, names, 'result')
                b, cs = inst(rt, 'result'); used.add(id(rt[0])); post += cs
                edits.append((rt[0].a, rt[0].b, ' '.join(show(z) for z in b))); d.append(f"result: {show(rt[0])}  needs  " + ' and '.join(show(c) for c in cs))
        if pre: edits.append((end, end, f" (pre {show(conj(pre))})"))
        if post:
            while i < len(f) and isinstance(f[i], N) and f[i] and f[i][0] == 'pre': end = f[i].b; i += 1
            edits.append((end, end, f" (post {show(conj(post))})"))
        if d: info[name] = d
    def scan(e):
        if isinstance(e, N):
            if e.o == '(' and e and isinstance(e[0], str) and str(e[0]) in T and id(e) not in used:
                raise VTError(e.a, f"type '{e[0]}' takes values, so it may be used only as the whole type of a function parameter or as the whole return type")
            for x in e: scan(x)
    for f in forms(root):
        if f and f[0] == 'type' and len(f) > 1 and isinstance(f[1], N): continue
        scan(f)
    out = []; last = 0
    for k, (a, b, s) in sorted(enumerate(edits), key=lambda z: (z[1][0], z[1][1], z[0])):
        out.append(src[last:a]); out.append(s); last = b
    return ''.join(out) + src[last:], info, bool(T)
if __name__ == '__main__':
    import os; D = os.path.dirname(sys.argv[1]) or '.'; s, info, _ = expand(open(sys.argv[1]).read(), lambda m: open(f'{D}/{m}.llmll').read() if os.path.exists(f'{D}/{m}.llmll') else None); print(s)
