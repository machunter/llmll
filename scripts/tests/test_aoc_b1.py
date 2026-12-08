"""AoC batch B1: strict-gate and call-pre holes (end-to-end cells).

Step 1, STRICT-LETREC-1: a letrec has no body VC, so it is recorded as a body
fallback and `--strict-verified-core` fails it. Its cause is decided over its
body: an unfilled hole first, then an absent post, then body-outside-fragment.

Step 2, SELFCALL-HEADLINE-1 / MAIN-CALLPRE-1 / XMOD-STRICT-CALLPRE-1: the one
unchecked call-pre list gains self-edges (caller with no body VC, or a self
reference as a value or in a lambda), `def-main -> f` edges, and the edges
inside reached imported functions. Text output only: the headline and the
`call-pre unchecked:` line. The strict gate and `--json` follow in steps 3-4.

Step 3, LAMBDA-CALLPRE-STRICT-1 (and the gate halves of MAIN-CALLPRE-1 and
XMOD-STRICT-CALLPRE-1): `--strict-verified-core` fails with cause
`call_pre_unchecked` on every listed edge whose caller is not already a body
fallback of this run.
"""
import json
import os
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")

L3 = ("(letrec need [n: int] (pre (>= n 0)) (post (>= result 0)) :decreases n "
      "(if (<= n 0) 0 (+ 1 (need (- n 1)))))\n"
      "(letrec lr [n: int] (pre (>= n 0)) :decreases n "
      "(if (<= n 0) (need (- 0 1)) (lr (- n 1))))\n")


def _w(tmp, name, text):
    p = tmp / name
    p.write_text(text)
    return p


def _run(tmp, *args):
    return subprocess.run([LLMLL, *args], cwd=tmp, capture_output=True, text=True)


def test_b1_letrec_strict_message(tmp_path):
    _w(tmp_path, "l3.llmll", L3)
    p = _run(tmp_path, "--grammar", "legacy", "verify", "--strict-verified-core", "l3.llmll")
    assert p.returncode == 1, p.stdout + p.stderr
    assert ("ERROR: --strict-verified-core: 2 function(s) fell back from body-faithful "
            "verification: need (body-outside-fragment), lr (no-post; call-pre unchecked: need)"
            ) in p.stdout, p.stdout


def test_b1_letrec_fallback_json(tmp_path):
    _w(tmp_path, "l3.llmll", L3)
    p = _run(tmp_path, "--json", "--grammar", "legacy", "verify", "l3.llmll")
    d = json.loads(p.stdout)
    assert d["body_fallback"] == ["need", "lr"], d
    assert d["body_fallback_causes"] == {"need": "body-outside-fragment", "lr": "no-post"}, d
    assert d["body_fallback_constructs"] == {}, d


def test_b1_letrec_hole_cause(tmp_path):
    # A hole body with no post: the hole is decided before the absent post.
    _w(tmp_path, "lh.llmll", "(letrec hh [n: int] (pre (>= n 0)) :decreases n ?todo)\n")
    p = _run(tmp_path, "--json", "--grammar", "legacy", "verify", "lh.llmll")
    d = json.loads(p.stdout)
    assert d["body_fallback"] == ["hh"], d
    assert d["body_fallback_causes"] == {"hh": "unfilled-hole"}, d
    s = _run(tmp_path, "--grammar", "legacy", "verify", "--strict-verified-core", "lh.llmll")
    assert s.returncode == 1, s.stdout + s.stderr
    assert "hh (unfilled-hole)" in s.stdout, s.stdout


MAIN_TAIL = ('(def-shell fin [s: int] -> bool (post true) (>= s 1))\n'
             '(def-main :mode cli :init (pair 0 (wasi.io.stdout (int-to-string {e}))) '
             ':step {step} :done? fin)\n')
STEP_LAMBDA = '(fn [s: int r: Response] (pair (+ s 1) (wasi.io.stdout "|")))'
NEED = "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
X4I = "(import lib)\n(def-shell top [n: int] -> int (post true) (+ n (lib.wrapi 3)))\n"
WRAPI_FAITHFUL = "(def-shell wrapi [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (need (+ 1 n)))\n"


def _headline(p):
    return next(l for l in p.stdout.splitlines() if "SAFE (liquid-fixpoint)" in l)


def test_b1_selfcall_headline(tmp_path):
    # F4: a no-post shell's self-call breaks its own pre; nothing checks it.
    _w(tmp_path, "a1.llmll", NEED +
       "(def-shell rec [s: string] -> int (pre (> (string-length s) 0)) "
       "(if (= (string-length s) 1) 1 (rec \"\")))\n")
    p = _run(tmp_path, "verify", "a1.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert h.startswith("\u26a0\ufe0f  a1.llmll"), h
    assert h.endswith("; 1 call-pre unchecked: rec -> rec"), h
    assert "   call-pre unchecked: rec -> rec" in p.stdout, p.stdout


def test_b1_selfcall_value(tmp_path):
    # A body-faithful function passing itself as a value: the body VC checks
    # nothing at that use, so the self-edge is listed.
    _w(tmp_path, "sv.llmll",
       "(def-shell min2-by [le: (fn [int int] -> bool) a: int b: int] -> int "
       "(post (or (= result a) (= result b))) (if (le a b) a b))\n"
       "(def-shell walk [x: int y: int] -> bool (pre (> x 0)) (post true) (= 0 (min2-by walk x y)))\n")
    p = _run(tmp_path, "verify", "sv.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    assert "walk -> walk" in _headline(p), p.stdout
    # Control: a direct self-call in a body-faithful function is checked by
    # its body VC and is not listed.
    _w(tmp_path, "sd.llmll",
       "(def-shell down [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (decreases n) "
       "(if (= n 0) 0 (down (- n 1))))\n")
    d = _run(tmp_path, "verify", "sd.llmll")
    assert d.returncode == 0, d.stdout + d.stderr
    assert "call-pre unchecked" not in d.stdout, d.stdout
    assert _headline(d).startswith("\u2705"), d.stdout


def test_b1_main_headline(tmp_path):
    # F3: def-main :init calls need with a violating argument.
    _w(tmp_path, "a2b.llmll", "(import wasi.io (capability stdout))\n" + NEED
       + MAIN_TAIL.format(e="(need (- 0 5))", step=STEP_LAMBDA))
    p = _run(tmp_path, "verify", "a2b.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert "\u2705" not in p.stdout, p.stdout
    assert "call-pre unchecked: def-main -> need" in h, h


def test_b1_main_step_named(tmp_path):
    # A :step named function with a pre: the harness calls it on run-time state.
    _w(tmp_path, "ms.llmll", "(import wasi.io (capability stdout))\n"
       "(def-shell st [s: int r: Response] -> (int, Command) (pre (>= s 0)) "
       "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
       + MAIN_TAIL.format(e="7", step="st"))
    p = _run(tmp_path, "verify", "ms.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    assert "1 call-pre unchecked: def-main -> st" in _headline(p), p.stdout


def test_b1_xmod_headline(tmp_path):
    # F2: the imported no-post wrapper calls need unchecked; the entry reaches it.
    _w(tmp_path, "lib.llmll", NEED + "(def-shell wrapi [n: int] -> int (need (- 0 (+ 1 n))))\n")
    _w(tmp_path, "x4i.llmll", X4I)
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "x4i.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert "\u2705" not in h, h
    assert "1 call-pre unchecked: lib.wrapi -> lib.need" in h, h
    # Control: a body-faithful, verified wrapper's direct call is checked by
    # its own body VC, so the importer keeps the check mark.
    c = tmp_path / "ctl"
    c.mkdir()
    _w(c, "lib.llmll", NEED + WRAPI_FAITHFUL)
    _w(c, "x4i.llmll", X4I)
    assert _run(c, "verify", "lib.llmll").returncode == 0
    q = _run(c, "verify", "x4i.llmll")
    assert q.returncode == 0, q.stdout + q.stderr
    assert _headline(q).startswith("\u2705"), q.stdout


def test_b1_xmod_unreached(tmp_path):
    # lib holds a second unchecked edge in a function x4i never reaches.
    _w(tmp_path, "lib.llmll", NEED + WRAPI_FAITHFUL
       + "(def-shell other [n: int] -> int (need (- 0 n)))\n")
    _w(tmp_path, "x4i.llmll", X4I)
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "x4i.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    assert "lib.other" not in p.stdout, p.stdout
    assert _headline(p).startswith("\u2705"), p.stdout


def test_b1_xmod_stale_sidecar(tmp_path):
    # lib.wrapi is edited after its sidecar was written: no body VC is claimed
    # for it any more, so its full edge set is listed.
    _w(tmp_path, "lib.llmll", NEED + WRAPI_FAITHFUL)
    _w(tmp_path, "x4i.llmll", X4I)
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    _w(tmp_path, "lib.llmll", NEED + WRAPI_FAITHFUL.replace("(+ 1 n)", "(+ 2 n)"))
    p = _run(tmp_path, "verify", "x4i.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert "\u2705" not in h, h
    assert "call-pre unchecked: lib.wrapi -> lib.need" in h, h


STRICT_PREFIX = "ERROR: --strict-verified-core: "
LAMBDA = ("(def-shell pos-le [x: int y: int] -> bool (pre (> x 0)) (post true) (<= x y))\n"
          "(def-shell min2-by [le: (fn [int int] -> bool) a: int b: int] -> int "
          "(post (or (= result a) (= result b))) (if (le a b) a b))\n"
          "(def-shell user [a: int b: int] -> int (post (or (= result a) (= result b))) "
          "(min2-by (fn [x: int y: int] (pos-le x y)) a b))\n")


def test_b1_lambda_strict(tmp_path):
    # LAMBDA-CALLPRE-STRICT-1: a body-faithful caller whose call into a
    # pre-carrying function sits in a lambda. Nothing checks that pre.
    _w(tmp_path, "lam.llmll", LAMBDA)
    p = _run(tmp_path, "verify", "--strict-verified-core", "lam.llmll")
    assert p.returncode == 1, p.stdout + p.stderr
    assert (STRICT_PREFIX + "1 call(s) are not checked against the callee's pre: "
            "user -> pos-le\n") in p.stdout, p.stdout
    # Control: only direct calls in body-faithful functions; their body VCs
    # check the pre, so the gate passes.
    _w(tmp_path, "ctl.llmll", NEED +
       "(def-shell k [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (need (+ n 1)))\n")
    c = _run(tmp_path, "verify", "--strict-verified-core", "ctl.llmll")
    assert c.returncode == 0, c.stdout + c.stderr
    assert STRICT_PREFIX not in c.stdout, c.stdout
    # A fallback caller is reported once, by the fallback entry (F1 shape).
    _w(tmp_path, "l3.llmll", L3)
    f = _run(tmp_path, "--grammar", "legacy", "verify", "--strict-verified-core", "l3.llmll")
    assert f.returncode == 1, f.stdout + f.stderr
    assert [l for l in f.stdout.splitlines() if l.startswith(STRICT_PREFIX)] == [
        STRICT_PREFIX + "2 function(s) fell back from body-faithful verification: "
        "need (body-outside-fragment), lr (no-post; call-pre unchecked: need)"], f.stdout


def test_b1_strict_main_xmod(tmp_path):
    # F3 shape: def-main :init calls need with a violating argument.
    _w(tmp_path, "a2b.llmll", "(import wasi.io (capability stdout))\n" + NEED
       + MAIN_TAIL.format(e="(need (- 0 5))", step=STEP_LAMBDA))
    m = _run(tmp_path, "verify", "--strict-verified-core", "a2b.llmll")
    assert m.returncode == 1, m.stdout + m.stderr
    assert (STRICT_PREFIX + "1 call(s) are not checked against the callee's pre: "
            "def-main -> need\n") in m.stdout, m.stdout
    # F2 shape: the reached imported no-post wrapper calls need unchecked.
    _w(tmp_path, "lib.llmll", NEED + "(def-shell wrapi [n: int] -> int (need (- 0 (+ 1 n))))\n")
    _w(tmp_path, "x4i.llmll", X4I)
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    x = _run(tmp_path, "verify", "--strict-verified-core", "x4i.llmll")
    assert x.returncode == 1, x.stdout + x.stderr
    assert (STRICT_PREFIX + "1 call(s) are not checked against the callee's pre: "
            "lib.wrapi -> lib.need\n") in x.stdout, x.stdout
    j = _run(tmp_path, "--json", "verify", "--strict-verified-core", "x4i.llmll")
    assert j.returncode == 1, j.stdout + j.stderr
    d = json.loads(j.stdout)
    assert d["strict_errors"] == [{
        "cause": "call_pre_unchecked", "fns": ["lib.wrapi"],
        "msg": "1 call(s) are not checked against the callee's pre: lib.wrapi -> lib.need"}], d
