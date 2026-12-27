"""aoc-sound1 step 13 (ADV12-IMPLICIT-CAPTURE): the metamorphic class guard.

A VALUE binder may take a builtin's name (only a function-typed or applied one
is refused, ADV11). Renaming a binder does not change a program, so `verify`
must give the same verdict with the binder named like the builtin and with the
binder named `zzq`: the same exit code, solver verdict, `all_proved`,
body-faithful set, fallback set and refuted set.

The names are every dot-free name of `builtinEnv` (read from TypeCheck.hs, so a
new builtin joins the sweep by itself) plus the other names a reader matches by
spelling. Each name runs three programs: all GOOD shapes in one file, the shapes
over Result in a second, and all BAD shapes (each refuted) in a third. The names
in MUST also run an import.

A shape that itself APPLIES the name outside a type cannot be written with a
binder of that name (`builtin-redefinition`). Those pairs are listed in
APPLIED, and a cell checks that the list is exact and that each is refused.
"""
import functools
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

NEUTRAL = "zzq"

# The heads in these refinements are written by no function: the compiler folds
# them into clauses of functions whose scope holds the binder @.
TYPES = """(type Pos (where [p: int] (> p 0)))
(type Ne (where [s: string] (> (string-length s) 0)))
(type Nl (where [l: list[int]] (> (list-length l) 0)))
(type Cap (where [x: int] (= x (max x 0))))
(type Low (where [x: int] (= x (min x 9))))
(type Mag (where [x: int] (= x (abs x))))
(type Bnd (where [x: int] (and (>= x 0) (or (< x 10) (not (< x 99))))))
(type Pb (where [@: int] (> @ 0)))
(type Qb (where [@: Pb] (< @ 10)))
(type Rq (| Kq Qb) (| Nq))
(def-shell need-pos [x: Pos] -> int (post (= result 1)) 1)
(def-shell need-ne [s: Ne] -> int (post (= result 1)) 1)
(def-shell need-nl [l: Nl] -> int (post (= result 1)) 1)
(def-shell need-cap [x: Cap] -> int (post (= result 1)) 1)
(def-shell need-low [x: Low] -> int (post (= result 1)) 1)
(def-shell need-bnd [x: Bnd] -> int (post (= result 1)) 1)
(def-shell need-b8 [b: bytes[8]] -> int (post (= result 1)) 1)
"""

GOOD = {
    "param-int":    "(def-shell param-int [@: int x: Pos] -> int (pre (< x 100)) (post (>= result 1)) x)",
    "param-bool":   "(def-shell param-bool [@: bool x: Pos y: Pos] -> int (post (>= result 2)) (+ x y))",
    "param-self":   "(def-shell param-self [@: Pos x: int] -> int (pre (> x @)) (post (> result 1)) x)",
    "param-str":    "(def-shell param-str [@: int s: Ne] -> int (post (= result 1)) (need-ne s))",
    "param-list":   "(def-shell param-list [@: int l: Nl] -> int (post (= result 1)) (need-nl l))",
    "param-max":    "(def-shell param-max [@: int x: Cap] -> int (post (>= result 0)) x)",
    "param-min":    "(def-shell param-min [@: int x: Low] -> int (post (<= result 9)) x)",
    "param-abs":    "(def-shell param-abs [@: int x: Mag] -> int (pre (< x 50)) (post (>= result 0)) x)",
    "param-bnd":    "(def-shell param-bnd [@: int x: Bnd] -> int (post (>= result 0)) x)",
    "param-string": "(def-shell param-string [@: string x: Pos] -> int (post (>= result 1)) x)",
    "payload":      "(def-shell payload [r: Rq] -> int (post (< result 10)) (match r ((Kq v) v) ((Nq) 0)))",
    "payload-arm":  "(def-shell payload-arm [r: Rq] -> int (post (< result 10)) (match r ((Kq @) @) ((Nq) 0)))",
    "payload-ret":  "(def-shell payload-ret [@: int x: Pos] -> Rq (pre (< x 9)) (post true) (Kq x))",
    "ret":          "(def-shell ret [@: bool x: Pos] -> Pos (post (= result x)) x)",
    "ret-bnd":      "(def-shell ret-bnd [@: int x: int] -> Bnd (pre (= x 4)) (post (= result x)) x)",
    "ret-max":      "(def-shell ret-max [@: int x: int] -> Cap (pre (= x 4)) (post (= result x)) x)",
    "bytes-get":    "(def-shell bytes-get-7 [b: bytes[8] @: int] -> int (post (>= result 0)) (bytes-get b 7))",
    "bytes-ret":    "(def-shell bytes-ret [b: bytes[8] @: int] -> bytes[8] (post true) b)",
    "bytes-call":   "(def-shell bytes-call [b: bytes[8] @: int] -> int (post (= result 1)) (need-b8 (bytes-ret b @)))",
    # `wd-pre`: the pre reads b, so its definedness needs the length clause
    "bytes-wd":     "(def-shell bytes-wd [b: bytes[8] @: int x: Pos] -> int (pre (>= (bytes-get b 7) 0))"
                    " (post (>= result 1)) x)",
    "decreases":    "(def-shell decr [b: bytes[8] @: int] -> int (pre (>= @ 0)) (post (>= result 0)) (decreases @)"
                    " (if (> @ 1) (decr b (- @ 1)) 0))",
    "decreases-by": "(def-shell decr-by [n: Pos @: bool] -> int (pre (< n 100)) (post (>= result 0)) (decreases n)"
                    " (if (> n 1) (decr-by (- n 1) @) 0))",
    "callee-pre":   "(def-shell callee [@: int x: Pos] -> int (pre (> x @)) (post (> result @)) x)\n"
                    "(def-shell callee-pre [z: Pos] -> int (pre (> z 5)) (post (> result 5)) (callee 5 z))",
    "guard-int":    "(def-shell guard-int [@: int x: Pos] -> int (post (> result 0)) (if (> @ 0) @ x))",
    "guard-bool":   "(def-shell guard-bool [@: bool x: Pos] -> int (post (> result 0)) (if @ x 1))",
    "let":          "(def-shell let-b [x: Pos] -> int (post (> result 1)) (let [[@ (+ x 1)]] @))",
    "let-beside":   "(def-shell let-beside [x: Pos] -> int (post (= result 1)) (let [[@ (+ x 1)]] (need-pos @)))",
}

# In a program of their own: a file that mentions Result declares the solver
# constructors `ok` and `err` (see FQ_CTORS).
RESULT = {
    "res-payload":  "(def-shell res-payload [r: Result[Qb, string]] -> int (post (< result 10))"
                    " (match r ((Success @) @) ((Error e) 0)))",
    "res-param":    "(def-shell res-param [@: int r: Result[Qb, Pos]] -> int (post (< result 10))"
                    " (match r ((Success w) w) ((Error e) 0)))",
    # the binder stands inside the written clause, beside a folded refinement
    "res-cap":      "(def-shell res-cap [r: Result[int, int] x: Cap y: Low z: Mag] -> int"
                    " (pre (match r ((Success @) (> @ 3)) ((Error e) true))) (post (and (>= result 0) (<= y 9)))"
                    " (match r ((Success w) x) ((Error e) x)))",
    "res-clause":   "(def-shell mk-err [x: Pos] -> Result[int, int] (post (match result ((Success w) false)"
                    " ((Error e) (= e x)))) (err x))\n"
                    "(def-shell res-clause [x: Pos] -> Result[int, int]"
                    " (post (match result ((Success @) (> @ 0)) ((Error @) (= @ x)))) (mk-err x))",
}

# each is refuted: a lost obligation or a lost refinement shows as a missing name
BAD = {
    "caller":       "(def-shell f-pos [@: bool x: Pos] -> int (pre (< x 100)) (post (>= result 1)) x)\n"
                    "(def-shell x-caller [z: int] -> int (post (>= result 1)) (f-pos true z))",
    "caller-str":   "(def-shell f-ne [@: int s: Ne] -> int (post (= result 1)) 1)\n"
                    "(def-shell x-caller-str [z: int] -> int (post (= result 1)) (f-ne z \"\"))",
    "caller-list":  "(def-shell f-nl [@: int l: Nl] -> int (post (= result 1)) 1)\n"
                    "(def-shell x-caller-list [l: list[int]] -> int (post (= result 1)) (f-nl 0 l))",
    "caller-max":   "(def-shell f-cap [@: int x: Cap] -> int (post (= result 1)) 1)\n"
                    "(def-shell x-caller-max [z: int] -> int (post (= result 1)) (f-cap 0 z))",
    "caller-min":   "(def-shell f-low [@: int x: Low] -> int (post (= result 1)) 1)\n"
                    "(def-shell x-caller-min [z: int] -> int (post (= result 1)) (f-low 0 z))",
    "caller-here":  "(def-shell x-caller-here [@: int] -> int (post (= result 1)) (need-pos @))",
    "payload-ret":  "(def-shell x-payload-ret [@: int x: int] -> Rq (post true) (Kq x))",
    "ret":          "(def-shell x-ret [@: bool x: int] -> Pos (post (= result x)) x)",
    "ret-bnd":      "(def-shell x-ret-bnd [@: int x: int] -> Bnd (post (= result x)) x)",
    "bytes-get":    "(def-shell x-bytes-get [b: bytes[8] @: int] -> int (post (>= result 0)) (bytes-get b 8))",
    "decreases":    "(def-shell x-decr [b: bytes[8] @: int] -> int (post (>= result 0)) (decreases @)"
                    " (if (= @ 1) 0 (x-decr b (- @ 1))))",
    "guard":        "(def-shell x-guard [@: int x: Pos] -> int (post (> result 0)) (if (> @ 0) x @))",
    "let":          "(def-shell x-let [x: Pos] -> int (post (> result 2)) (let [[@ (+ x 1)]] @))",
    "match":        "(def-shell x-match [r: Rq] -> int (post (< result 9)) (match r ((Kq @) @) ((Nq) 0)))",
}

PROGRAMS = {"good": GOOD, "result": RESULT, "bad": BAD}

# name -> the shapes that apply it, so a binder of that name is refused there
APPLIED = {"bytes-get": ["bytes-get", "bytes-wd"]}

# A parser keyword: no binder can have it.
KEYWORDS = ["pair"]

# FQ-NAME-COLLIDE-1 (pre-existing on v0.49.0, fails closed and is disclosed):
# a parameter `ok` or `err` in a file that declares Result meets the solver
# constructor of that name, so its function's body VC is withdrawn with
# W-FQ-NAME-COLLIDE. Expected difference, in the RESULT program only.
FQ_CTORS = ["ok", "err"]

# ADV12-FQ-WORDS: `not` is an operator of the solver's input language, so a
# function whose constraint names a binder `not` is withdrawn with
# W-FQ-NAME-COLLIDE (FQ-RESERVED-NAME-1). Expected difference. `mod`, a reserved
# word there, is escaped since then and keeps the verdict; both have one cell
# of their own.
FQ_WORDS = ["mod", "not"]

MUST = ["and", "or", "not", "mod", "bytes-length", "string-length", "list-length", "first", "second",
        "max", "min", "abs", "ok", "err", "range"]

# matched by spelling, but not in builtinEnv ('TypeCheck.spelledNames')
SPELLED = ["rem", "cons", "nil", "runtime-error"]


def _builtin_names():
    src = (Path(__file__).resolve().parents[2] / "compiler/src/LLMLL/TypeCheck.hs").read_text()
    env = src[src.index("\nbuiltinEnv = "):]
    env = env[:re.search(r"\n\n[a-z-]", env[20:]).start() + 20]
    names = re.findall(r'^\s*[\[,]\s*\(\s*"([a-z][a-z0-9?-]*)"\s*,', env, re.M)
    return sorted(set(names) | set(SPELLED))


NAMES = _builtin_names()


def _sources(shapes, name):
    """The shapes with @ named `name`, without those that apply `name`."""
    skip = APPLIED.get(name, [])
    body = "\n".join(s for k, s in shapes.items() if k not in skip)
    return (TYPES + body + "\n").replace("@", name)


def _verify(files, entry="p.llmll"):
    with tempfile.TemporaryDirectory() as d:
        for f, text in files.items():
            (Path(d) / f).write_text(text)
        r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", entry], cwd=d,
                           capture_output=True, text=True, timeout=600)
    try:
        j = json.loads(r.stdout)
    except ValueError:
        return {"rc": r.returncode, "error": r.stdout + r.stderr}
    # one entry per failed obligation: its kind and the refuted function (x-...)
    refuted = sorted((str(g.get("kind")), fn) for g in j.get("diagnostics") or [] if g.get("severity") == "error"
                     for fn in set(re.findall(r"'(x-[a-z-]+)'", g["message"])) or {g["message"]})
    return {"rc": r.returncode, "verdict": j.get("solver_verdict"), "all_proved": j.get("all_proved"),
            "faithful": sorted(j.get("body_faithful") or []),
            "fallback": sorted(j.get("body_fallback") or []),
            "refuted": refuted,
            "messages": [] if j.get("solver_verdict") else [g.get("message") for g in j.get("diagnostics") or []],
            "unchecked": json.dumps(j.get("call_pre_unchecked"), sort_keys=True)}


@functools.lru_cache(maxsize=None)
def _neutral(which, skip):
    shapes = {k: s for k, s in PROGRAMS[which].items() if k not in skip}
    return _verify({"p.llmll": _sources(shapes, NEUTRAL)})


def test_sweep_names_cover_the_required_ones():
    assert len(NAMES) >= 75 and set(MUST) <= set(NAMES), NAMES


def test_sweep_neutral_programs_have_the_intended_verdicts():
    """The sweep compares against these, so a shape that says nothing is caught."""
    good = _neutral("good", ())
    assert (good["rc"], good["verdict"], good["all_proved"]) == (0, "safe", True), good
    assert good["fallback"] == [] and len(good["faithful"]) == GOOD_FUNCTIONS, good
    res = _neutral("result", ())
    assert (res["rc"], res["verdict"], res["all_proved"], res["fallback"]) == (0, "safe", True, []), res
    bad = _neutral("bad", ())
    assert (bad["rc"], bad["verdict"]) == (1, "refuted"), bad
    assert sorted({fn for _, fn in bad["refuted"]}) == sorted(re.findall(r"def-shell (x-[a-z-]+)", "\n".join(BAD.values()))), bad


GOOD_FUNCTIONS = len(re.findall(r"\(def-shell ", TYPES + "\n".join(GOOD.values())))


@pytest.mark.parametrize("which", sorted(PROGRAMS))
@pytest.mark.parametrize("name", [n for n in NAMES if n not in FQ_WORDS + KEYWORDS])
def test_sweep_value_binder_named_like_a_builtin_keeps_the_verdict(name, which):
    got = _verify({"p.llmll": _sources(PROGRAMS[which], name)})
    twin = _neutral(which, tuple(APPLIED.get(name, ())))
    if which == "result" and name in FQ_CTORS:
        assert (got["rc"], got["verdict"], got["all_proved"]) == (0, "safe", False), got
        assert got["fallback"] == ["res-param"], got
        assert sorted(got["faithful"] + got["fallback"]) == twin["faithful"], (got, twin)
    else:
        assert got == twin


@pytest.mark.parametrize("name", KEYWORDS)
def test_sweep_keyword_is_refused_as_a_binder(name):
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / "p.llmll").write_text(f"(def-shell f [{name}: int] -> int (post (= result 1)) 1)\n")
        r = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"], cwd=d,
                           capture_output=True, text=True, timeout=600)
    assert r.returncode == 1 and f"reserved word {name} used as identifier" in r.stdout + r.stderr


@pytest.mark.parametrize("name", FQ_WORDS)
def test_sweep_expected_difference_adv12_fq_words(name):
    """ADV12-FQ-WORDS: `mod` keeps the verdict of every program. For `not`, the
    functions that use the name are withdrawn and the others are still proved,
    never a full pass."""
    if name == "mod":
        for which in PROGRAMS:
            assert _verify({"p.llmll": _sources(PROGRAMS[which], name)}) == _neutral(which, ()), which
        return
    got, twin = _verify({"p.llmll": _sources(GOOD, name)}), _neutral("good", ())
    assert (got["rc"], got["verdict"], got["all_proved"]) == (0, "safe", False), got
    assert got["fallback"] and got["faithful"], got
    assert sorted(got["faithful"] + got["fallback"]) == twin["faithful"], (got, twin)
    # no wrong function is proved under this name
    bad = _verify({"p.llmll": _sources(BAD, name)})
    refuted = {fn for _, fn in bad["refuted"]}
    assert refuted | set(bad["fallback"]) >= {fn for _, fn in _neutral("bad", ())["refuted"]}, bad


def test_sweep_applied_list_is_exact_and_refused():
    # per definition: only one that holds the binder @ can capture the head.
    defs = [(k, d) for shapes in PROGRAMS.values() for k, s in shapes.items() for d in s.split("\n") if "@" in d]
    heads = {n: [k for k, d in defs if f"({n} " in d or f"({n})" in d] for n in NAMES}
    # `and`, `or`, `not` in prefix form are operator nodes, not applications.
    heads = {n: sorted(set(ks)) for n, ks in heads.items() if ks and n not in ("and", "or", "not")}
    assert heads == APPLIED
    for n, ks in APPLIED.items():
        for k in ks:
            shape = GOOD[k]
            got = _verify({"p.llmll": (TYPES.replace("@", "q") + shape + "\n").replace("@", n)})
            assert got["rc"] == 1 and "has the name of a builtin" in str(got), got


XMOD_LIB = """(export f-pos f-ne f-b8 give)
(type Pos (where [p: int] (> p 0)))
(type Ne (where [s: string] (> (string-length s) 0)))
(def-shell f-pos [@: int x: Pos] -> int (pre (< x 100)) (post (>= result 1)) x)
(def-shell f-ne [@: int s: Ne] -> int (post (= result 1)) 1)
(def-shell f-b8 [@: int b: bytes[8]] -> bytes[8] (post true) b)
(def-shell give [@: int x: Pos] -> Pos (post (= result x)) x)
"""
XMOD_MAIN = """(import lib)
(open lib)
(def-shell ok-pos [z: int] -> int (pre (= z 5)) (post (>= result 1)) (f-pos 0 (give 0 z)))
(def-shell ok-b8 [b: bytes[8]] -> int (post (>= result 0)) (let [[c (f-b8 0 b)]] (bytes-get c 7)))
(def-shell x-pos [z: int] -> int (post (>= result 1)) (f-pos 0 z))
(def-shell x-ne [z: int] -> int (post (= result 1)) (f-ne z ""))
"""


@functools.lru_cache(maxsize=None)
def _xmod(name):
    return _verify({"lib.llmll": XMOD_LIB.replace("@", name), "p.llmll": XMOD_MAIN})


@pytest.mark.parametrize("name", MUST)
def test_sweep_imported_callee_with_the_binder_keeps_the_verdict(name):
    """The binder stands in the imported module, so `mod` and `not` agree too."""
    twin = _xmod(NEUTRAL)
    assert twin["rc"] == 1 and {fn for _, fn in twin["refuted"]} == {"x-ne", "x-pos"}, twin
    assert "ok-pos" in twin["faithful"] and "ok-b8" in twin["faithful"], twin
    assert _xmod(name) == twin


# The issuing def's pre (the refined Code and the written bound) proves the
# premise `c >= 100` of the declared fact (RESP-FACT-1, its own emission site).
PREMISE = """(import wasi.io (capability stdout))
(import wasi.http (capability http))
(export)
(type Code (where [c: int] (>= c 100)))
(type Ctl (| Boot) (| Ran) (| Halt))
(def-shell answer [r: int c: Code @: int] -> ((int, Ctl), Command)
  (pre (<= c 599))
  (pair (pair r Ran) (wasi.http.response c "")))
(def-shell ran-step [p: Ctl x: Response] -> int
  (pre (= p Ran))
  (post (>= result 100))
  (match x ((RCode n) n) (_ 100)))
(def-shell step [s: (int, Ctl) input: string x: Response] -> ((int, Ctl), Command)
  (match (second s)
    ((Boot) (answer 0 200 0))
    ((Ran)  (pair (pair (ran-step Ran x) Halt) (wasi.io.stdout "done")))
    ((Halt) (pair (pair (first s) Halt) (wasi.io.stdout "")))))
(def-main :mode console
  :init (pair (pair 0 Boot) (wasi.io.stdout "start"))
  :step step
  :done? (fn [s: (int, Ctl)] (match (second s) ((Halt) true) (_ false))))
"""


@functools.lru_cache(maxsize=None)
def _premise(name):
    return _verify({"p.llmll": PREMISE.replace("@", name)})


@pytest.mark.parametrize("name", [n for n in MUST if n not in FQ_WORDS])
def test_sweep_resp_fact_premise_site_keeps_the_verdict(name):
    twin = _premise(NEUTRAL)
    assert (twin["rc"], twin["verdict"]) == (0, "safe"), twin
    assert _premise(name) == twin


@pytest.mark.parametrize("name", ["bytes-length", "string-length", "list-length", "first", "max", "range"])
def test_sweep_solver_input_is_the_same_up_to_the_binder_name(tmp_path, name):
    """Stronger than the verdict: the whole `.fq` file, qualifiers included. A
    qualifier's number, place and parameter order follow the order of the names."""
    def canon(line):
        q = re.match(r"qualif (.*?)_\d+\((.*?)\) (.*)", line)
        return f"qualif {q[1]}({', '.join(sorted(q[2].split(', ')))}) {q[3]}" if q else line
    def fq(n):
        (tmp_path / "p.llmll").write_text(_sources(GOOD, n))
        r = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll", "-o", "p.fq"], cwd=tmp_path,
                           capture_output=True, text=True, timeout=600)
        assert r.returncode == 0, r.stdout + r.stderr
        return (tmp_path / "p.fq").read_text()
    sym = name.replace("-", "_")
    twin, got = fq(NEUTRAL), fq(name)
    assert re.search(rf"\b{NEUTRAL}\b", twin) and re.search(rf"\b{sym}\b", got)
    norm = [sorted(map(canon, t.splitlines())) for t in (re.sub(rf"(\b|\b_bv_){sym}(?=\b|_\d)", rf"\1{NEUTRAL}", got), twin)]
    assert norm[0] == norm[1]
