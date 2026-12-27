"""NAME-RESOLVE-1 (release 1): names are resolved once and builtins are a typed node.

Step 2 (A1 part 1): the operator node `EOp` became the typed builtin node
`EPrim PrimOp PrimSrc`, and the JSON-AST loader refuses an "op" node whose name
is not one of the 16 schema operators (decision D4). A program that loads keeps
its output: the cells here check the S-expression / JSON-AST round trip, that
no internal representation leaks into any CLI text, and the D4 refusal on every
entry (verify, check, run, patch).

Rule: every SAFE cell has a refuted or renamed twin (here: the refused `abs`
op node against the `app` form and the 16th operator `mod`).
"""
import json
import os
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

TIMEOUT_S = 600
LEAK = re.compile(r"EPrim|PSource|PrimSrc|FormOp|FormApp|FormVar")
D4_ABS = "op 'abs' is not a JSON-AST operator"

OPS = ("(def-shell f [x: int] -> int (pre (>= x 0)) (post (> result x)) (+ (* 2 x) 1))\n"
       "(def-shell g [x: int] -> bool (post true) (and (>= x 0) (not (= x 3))))\n")
LEAK_SRC = ("(def-shell h [n: int] -> int (pre (> n 0)) (post (> result 0)) n)\n"
            "(def-shell c [x: int] -> int (post (> result 0)) (h x))\n"
            "(check \"p\" (for-all [a: int] (= (+ a 0) a)))\n")
MAIN = ("(def-shell ini [] -> (int, Command) (pair (a -5) (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int input: string r: Response] -> (int, Command) "
        "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        "(def-shell fin [s: int] -> bool (post true) true)\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")


def _w(tmp: Path, name: str, text: str) -> str:
    (tmp / name).write_text(text)
    return name


def _run(tmp: Path, *args: str, stdin: str = "") -> subprocess.CompletedProcess:
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args), cwd=tmp,
                          input=stdin, capture_output=True, text=True, timeout=TIMEOUT_S)


def _last_json(stdout: str) -> dict:
    lines = [ln for ln in stdout.splitlines() if ln.strip()]
    return json.loads(lines[-1])


def _vj(tmp: Path, name: str, *flags: str):
    p = _run(tmp, "--json", "verify", *flags, name)
    return p.returncode, _last_json(p.stdout)


def _v(n):
    return {"kind": "var", "name": n}


def _lit(k):
    return {"kind": "lit-int", "value": k}


def _op(o, *a):
    return {"kind": "op", "op": o, "args": list(a)}


def _app(f, *a):
    return {"kind": "app", "fn": f, "args": list(a)}


def _emit(tmp: Path, src: str, stem: str) -> dict:
    """`build --emit` of an S-expression program; the emitted JSON-AST document."""
    _w(tmp, stem + ".llmll", src)
    p = _run(tmp, "build", stem + ".llmll", "--emit")
    assert p.returncode == 0, p.stdout + p.stderr
    return json.loads((tmp / "generated" / stem / (stem + ".ast.json")).read_text())


def _a_json(tmp: Path, post: str, body, with_main: bool = False) -> str:
    """The ADV10S1 construction: def a with its body replaced by `body`."""
    src = "(def-shell a [x: int] -> int (post %s) (* x 1))\n" % post
    if with_main:
        src = "(import wasi.io (capability stdout))\n" + src + MAIN
    d = _emit(tmp, src, "s")
    for s in d["statements"]:
        if s.get("name") == "a":
            s["body"] = body
    return _w(tmp, "p.json", json.dumps(d))


def _a_index(tmp: Path) -> int:
    d = json.loads((tmp / "p.json").read_text())
    return next(i for i, s in enumerate(d["statements"]) if s.get("name") == "a")


# --- the typed node: round trip and no representation leak -------------------

def test_nr_emit_roundtrip_ops(tmp_path):
    _emit(tmp_path, OPS, "ops")
    shutil.copy(tmp_path / "generated" / "ops" / "ops.ast.json", tmp_path / "ops.ast.json")
    rc_s, s = _vj(tmp_path, "ops.llmll")
    rc_j, j = _vj(tmp_path, "ops.ast.json")
    assert rc_s == rc_j == 0, (s, j)
    for k in ("body_faithful", "body_fallback", "solver_verdict"):
        assert s.get(k) == j.get(k), (k, s.get(k), j.get(k))
    assert s.get("solver_verdict") == "safe", s
    assert set(s.get("body_faithful") or []) >= {"f", "g"}, s


def _leak_outputs(tmp: Path, json_mode: bool) -> list:
    _w(tmp, "leak.llmll", LEAK_SRC)
    pre = ["--json"] if json_mode else []
    runs = [_run(tmp, *pre, "check", "leak.llmll"),
            _run(tmp, *pre, "verify", "--trust-report", "leak.llmll"),
            _run(tmp, *pre, "test", "leak.llmll")]
    return [(p.args, p.stdout + p.stderr) for p in runs]


def test_nr_no_repr_leak_text(tmp_path):
    outs = _leak_outputs(tmp_path, False)
    for args, out in outs:
        assert out.strip(), args
        assert not LEAK.search(out), (args, out)


def test_nr_no_repr_leak_json(tmp_path):
    outs = _leak_outputs(tmp_path, True)
    for args, out in outs:
        assert out.strip(), args
        assert not LEAK.search(out), (args, out)


# --- D4: a JSON-AST "op" node outside the 16 schema operators ----------------

def test_nr_d4_verify_refused(tmp_path):
    f = _a_json(tmp_path, "(>= result 0)", _op("abs", _v("x")))
    rc, d = _vj(tmp_path, f)
    assert rc == 1, d
    assert d.get("kind") == "json-decode-error", d
    assert D4_ABS in d.get("message", ""), d
    assert "app" in d.get("message", ""), d


def test_nr_d4_check_refused(tmp_path):
    f = _a_json(tmp_path, "(>= result 0)", _op("abs", _v("x")))
    p = _run(tmp_path, "check", f)
    assert p.returncode == 1, p.stdout + p.stderr
    assert D4_ABS in p.stdout + p.stderr, p.stdout + p.stderr


def test_nr_d4_run_refused(tmp_path):
    f = _a_json(tmp_path, "(>= result 0)", _op("abs", _v("x")), with_main=True)
    p = _run(tmp_path, "run", f, stdin="\n")
    out = p.stdout + p.stderr
    assert p.returncode != 0, out
    assert D4_ABS in out, out
    assert "Postcondition" not in out, out


def test_nr_d4_op_mod_loads(tmp_path):
    # twin: mod is the 16th schema operator, absent from the S-expression set
    f = _a_json(tmp_path, "true", _op("mod", _v("x"), _lit(7)))
    rc, d = _vj(tmp_path, f)
    assert rc == 0, d
    assert d.get("solver_verdict") == "safe", d


def test_nr_d4_app_plus_ok(tmp_path):
    # twin: a builtin written as an "app" node loads, whatever its name
    f = _a_json(tmp_path, "(> result x)", _app("+", _v("x"), _lit(1)))
    rc, d = _vj(tmp_path, f)
    assert rc == 0, d
    assert "a" in (d.get("body_faithful") or []), d


def test_nr_d4_patch_refused(tmp_path):
    f = _a_json(tmp_path, "(>= result 0)", {"kind": "hole-named", "name": "b"})
    pointer = "/statements/%d/body" % _a_index(tmp_path)

    p = _run(tmp_path, "checkout", f, pointer)
    assert p.returncode == 0, p.stdout + p.stderr
    tok = json.loads(p.stdout)["token"]

    def patch(fill):
        _w(tmp_path, "req.json", json.dumps(
            {"token": tok, "patch": [{"op": "replace", "path": pointer, "value": fill}]}))
        return _run(tmp_path, "patch", f, "req.json")

    before = (tmp_path / f).read_bytes()
    bad = patch(_op("abs", _v("x")))
    assert bad.returncode != 0, bad.stdout + bad.stderr
    assert D4_ABS in bad.stdout + bad.stderr, bad.stdout + bad.stderr
    assert (tmp_path / f).read_bytes() == before, "the refused fill was written"
    good = patch(_app("abs", _v("x")))
    assert good.returncode == 0, good.stdout + good.stderr


# Step 3 (A1 part 2): D7, an interface method may not take a builtin's name.
IFACE_BAD = ("(def-interface I [abs (fn [int] -> int)])\n"
             "(def-shell f [x: int] -> int (post (>= result 0)) (abs x))\n")
IFACE_OK = IFACE_BAD.replace("[abs (fn", "[absq (fn")


def test_nr_d7_iface_refused(tmp_path):
    f = _w(tmp_path, "iface_bad.llmll", IFACE_BAD)
    p = _run(tmp_path, "check", f)
    out = p.stdout + p.stderr
    assert p.returncode == 1, out
    assert "interface 'I' method 'abs' has the name of a builtin" in out, out
    pj = _run(tmp_path, "--json", "check", f)
    assert pj.returncode == 1, pj.stdout + pj.stderr
    diags = _last_json(pj.stdout)["diagnostics"]
    assert [d["kind"] for d in diags] == ["builtin-redefinition"], diags


def test_nr_d7_iface_other_ok(tmp_path):
    f = _w(tmp_path, "iface_ok.llmll", IFACE_OK)
    p = _run(tmp_path, "check", f)
    assert p.returncode == 0, p.stdout + p.stderr


# --- A2: the verifier reads the resolved node ---------------------------------
# A compiler-written clause head is a builtin node, which no binder captures; a
# user function takes any name that is not a builtin's (`rem`, `cons`, `nil`,
# `runtime-error`). Each SAFE cell has a refuted or renamed twin.

AND_PARAM = ("(def-shell f [and: int b: bytes[4]] -> int (pre (>= and 0)) "
             "(post (>= result 0)) (bytes-get b 0))\n")
AND_TWIN = AND_PARAM.replace("[and:", "[aa:").replace("(>= and 0)", "(>= aa 0)")
LM = ("(def-shell f [xs: list[string]] -> int (post (= result %s)) "
      "(list-length (list-map xs string-length)))\n")
REM = "(def-shell rem [a: int b: int] -> int (post (= result 7)) 7)\n"
REMP = REM + "(def-shell c [x: int] -> int (post (= result %d)) (rem x 2))\n"
SHORT = ("(type Short (where [s: string] (< (string-length s) 4)))\n"
         "(def-shell g [s: Short] -> int (post true) 0)\n"
         "(def-shell c [string-length: int] -> int (post true) (g \"%s\"))\n")
SPELLED = ("(def-shell NAME [a: int b: int] -> int (post (= result (+ a b))) (+ a b))\n"
           "(def-shell c [x: int] -> int (post (= result %s)) (NAME x 1))\n")


def _verdict(tmp: Path, src: str, stem: str = "p"):
    rc, d = _vj(tmp, _w(tmp, stem + ".llmll", src))
    return rc, d, d.get("solver_verdict"), set(d.get("body_faithful") or [])


@pytest.mark.parametrize("src", [AND_PARAM, AND_TWIN], ids=["and_param", "and_twin"])
def test_nr_and_param_twin(tmp_path, src):
    rc, d, sv, faithful = _verdict(tmp_path, src)
    assert (rc, sv) == (0, "safe"), d
    assert "f" in faithful, d


def test_nr_list_map_value(tmp_path):
    rc, d, sv, faithful = _verdict(tmp_path, LM % "(list-length xs)")
    assert (rc, sv) == (0, "safe"), d
    assert "f" in faithful, d


def test_nr_list_map_value_bad(tmp_path):
    rc, d, sv, _ = _verdict(tmp_path, LM % "(+ 1 (list-length xs))")
    assert (rc, sv) == (1, "refuted"), d


def test_nr_user_rem_proved(tmp_path):
    rc, d, sv, faithful = _verdict(tmp_path, REMP % 7)
    assert (rc, sv) == (0, "safe"), d
    assert {"rem", "c"} <= faithful, d
    assert not d.get("body_fallback"), d


def test_nr_user_rem_refuted(tmp_path):
    rc, d, sv, _ = _verdict(tmp_path, REMP % 8)
    assert (rc, sv) == (1, "refuted"), d
    p = _run(tmp_path, "verify", "p.llmll")
    assert re.search(r"REFUTED[^\n]*: *c *$", p.stdout + p.stderr, re.M), p.stdout + p.stderr


def test_nr_user_rem_consumed_guarantee(tmp_path):
    d = _emit(tmp_path, REMP % 7, "r")
    i = next(k for k, s in enumerate(d["statements"]) if s.get("name") == "c")
    d["statements"][i]["body"] = _op("+", _app("rem", _v("x"), _lit(2)),
                                     {"kind": "hole-named", "name": "h"})
    f = _w(tmp_path, "h.ast.json", json.dumps(d))
    p = _run(tmp_path, "--json", "checkout", f, "/statements/%d/body/args/1" % i)
    assert p.returncode == 0, p.stdout + p.stderr
    got = _last_json(p.stdout)
    assert "rem" in json.dumps(got.get("consumed_guarantees")), got


def test_nr_type_predicate_under_binder(tmp_path):
    rc, d, sv, _ = _verdict(tmp_path, SHORT % "toolong", "bad")
    assert (rc, sv) == (1, "refuted"), d
    rc, d, sv, _ = _verdict(tmp_path, SHORT % "ok", "ok")
    assert (rc, sv) == (0, "safe"), d


@pytest.mark.parametrize("name", ["cons", "nil", "runtime-error"])
def test_nr_spelled_top_level(tmp_path, name):
    src = SPELLED.replace("NAME", name)
    rc, d, sv, faithful = _verdict(tmp_path, src % "(+ x 1)", "ok")
    assert (rc, sv) == (0, "safe"), d
    assert {name, "c"} <= faithful, d
    rc, d, sv, _ = _verdict(tmp_path, src % "x", "bad")
    assert (rc, sv) == (1, "refuted"), d


def test_nr_json_app_plus_same_as_sexp(tmp_path):
    src = "(def-shell f [x: int] -> int (post (> result x)) (+ x 1))\n"
    rc_s, s, _, _ = _verdict(tmp_path, src, "s")
    d = _emit(tmp_path, src, "s")
    next(x for x in d["statements"] if x.get("name") == "f")["body"] = _app("+", _v("x"), _lit(1))
    rc_j, j = _vj(tmp_path, _w(tmp_path, "j.ast.json", json.dumps(d)))
    assert rc_s == rc_j == 0, (s, j)
    for k in ("body_faithful", "solver_verdict"):
        assert s.get(k) == j.get(k), (k, s.get(k), j.get(k))
    assert s.get("solver_verdict") == "safe" and "f" in s.get("body_faithful"), s


# D6 measurement: `result` as a value binder outside a contract; B is `result`
# or, in the twin, `zz`.
RESULT_BINDERS = {
    "lambda": ("(def-shell f [x: int] -> int (post (= result (+ x 1))) "
               "(let [[g (fn [B: int] (+ B 1))]] (g x)))\n"),
    "for-all": "(check \"p\" (for-all [B: int] (= (+ B 0) B)))\n",
    "do": ("(import wasi.io (capability stdout))\n"
           "(def-shell f [x: int] -> (int, Command) (post (= (first result) x))\n"
           "  (do [B <- (pair x (wasi.io.stdout \"a\")) :discard]\n"
           "      (pair B (wasi.io.stdout \"b\"))))\n"),
}


@pytest.mark.parametrize("kind", list(RESULT_BINDERS))
def test_nr_result_binders(tmp_path, kind):
    seen = []
    for b in ("result", "zz"):
        f = _w(tmp_path, b.replace("result", "p") + ".llmll", RESULT_BINDERS[kind].replace("B", b))
        c = _run(tmp_path, "check", f)
        assert c.returncode == 0, c.stdout + c.stderr
        rc, d = _vj(tmp_path, f)
        seen.append((rc, _run(tmp_path, "test", f).returncode,
                     {k: d.get(k) for k in ("solver_verdict", "body_faithful", "body_fallback",
                                            "body_fallback_causes")}))
    assert seen[0] == seen[1]
    assert seen[0][0] == 0, seen


# --- release 1 closure: checker_soundness_version (23, now 25) ---------------------------

def test_nr_stamp(tmp_path):
    rc, d, sv, _ = _verdict(tmp_path, REMP % 7, "remp")
    assert (rc, sv) == (0, "safe"), d
    side = json.loads((tmp_path / "remp.llmll.verified.json").read_text())
    assert side.get("checker_soundness_version") == "25", side
