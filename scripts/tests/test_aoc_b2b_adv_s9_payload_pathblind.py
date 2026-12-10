"""AoC B2b step 9 adversary run 5, F2 (PAYLOAD-INTRO-PATH-BLIND): the COMP-4 (b)
intro obligation `payload-sub:<callee>` does not read the value actually built.

For an argument that is not a forwarded parameter, the obligation is
`{v | true} <: {v | p(v)}`, with no facts about the payload. It is emitted outside
the body VC, so the call's path guards and the caller's pre are not in it either.
A correct call such as `(g (B 5))`, `(g (B n))` under `(pre (> n 0))` or under
`(if (> n 0) ...)` is reported REFUTED ("payload subtyping ... not satisfied"),
with `solver_verdict: refuted` and exit 1. `llmll test` finds no counterexample.

- Two-payload user sums and Result: pre-existing on v0.46.1 (same REFUTED).
- Mixed (`(| B Pos) (| E)`) and three-arm sums: v0.46.1 gave SAFE; the
  PAYLOAD-INTRO-ARITY fix (payloadArms widened to n-arm sums) makes them
  REFUTED. That is the new part.

Acceptable after a fix: SAFE, or a fallback (not verified, not refuted).
Not acceptable: REFUTED. The bad twins (payload may be <= 0) stay covered by
test_aoc_b2b_adv_s9_payload_intro.py, which must keep passing.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
POS = "(type Pos (where [x: int] (> x 0)))\n"

# shape -> (type decl, g's match arms, constructor of a positive payload)
SHAPES = {
    "mixed2": ("(type Box (| B Pos) (| E))\n", "((B p) p) ((E) 1)", "B"),
    "pay3": ("(type Box (| B Pos) (| D int) (| F int))\n", "((B p) p) ((D k) 1) ((F k) 1)", "B"),
    "mixed3": ("(type Box (| B Pos) (| E) (| F))\n", "((B p) p) ((E) 1) ((F) 1)", "B"),
    "two_payload": ("(type Box (| B Pos) (| D int))\n", "((B p) p) ((D k) 1)", "B"),
}

CALLERS = {
    "literal": "(def-shell h [n: int] -> int (post (> result 0)) (g ({C} 5)))\n",
    "pre": "(def-shell h [n: int] -> int (pre (> n 0)) (post (> result 0)) (g ({C} n)))\n",
    "branch": "(def-shell h [n: int] -> int (post (> result 0)) (if (> n 0) (g ({C} n)) 1))\n",
    "let_literal": "(def-shell h [n: int] -> int (post (> result 0)) (let [[b ({C} 7)]] (g b)))\n",
}


def _src(shape, caller):
    ty, arms, c = SHAPES[shape]
    return (POS + ty
            + f"(def-shell g [b: Box] -> int (post (> result 0)) (match b {arms}))\n"
            + CALLERS[caller].replace("{C}", c))


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("caller", sorted(CALLERS))
@pytest.mark.parametrize("shape", sorted(SHAPES))
def test_adv9r5_payload_pathblind_not_refuted(tmp_path, shape, caller):
    (tmp_path / "p.llmll").write_text(_src(shape, caller))
    _, out = _run(tmp_path, ["verify", "p.llmll"])
    assert "REFUTED" not in out, f"false refutation: the built payload is positive\n{out}"


@pytest.mark.parametrize("caller", sorted(CALLERS))
def test_adv9r5_payload_pathblind_result_not_refuted(tmp_path, caller):
    src = (POS + "(def-shell g [r: Result[Pos, int]] -> int (post (> result 0)) "
           "(match r ((Success p) p) ((Error e) 1)))\n"
           + CALLERS[caller].replace("{C}", "ok"))
    (tmp_path / "r.llmll").write_text(src)
    _, out = _run(tmp_path, ["verify", "r.llmll"])
    assert "REFUTED" not in out, f"false refutation: the built ok payload is positive\n{out}"


@pytest.mark.parametrize("shape", sorted(SHAPES))
def test_adv9r5_payload_pathblind_runtime_holds(tmp_path, shape):
    """The program the verifier refutes runs to its post on every input."""
    src = _src(shape, "branch") + '(check "h" (for-all [n: int] (> (h n) 0)))\n'
    (tmp_path / "t.llmll").write_text(src)
    _, out = _run(tmp_path, ["test", "t.llmll"])
    assert "counterexample" not in out and "Failed:  0" in out, out


@pytest.mark.parametrize("spelling", ["qualified", "open"])
@pytest.mark.parametrize("shape", sorted(SHAPES))
def test_adv9r5_payload_pathblind_imported_not_refuted(tmp_path, shape, spelling):
    ty, arms, _ = SHAPES[shape]
    (tmp_path / "plib.llmll").write_text(
        POS + ty + f"(def-shell g [b: Box] -> int (post (> result 0)) (match b {arms}))\n")
    _run(tmp_path, ["verify", "plib.llmll"])
    if spelling == "qualified":
        src = "(import plib)\n(def-shell h [n: int] -> int (post (> result 0)) (plib.g (plib.B 5)))\n"
    else:
        src = "(import plib)\n(open plib)\n(def-shell h [n: int] -> int (post (> result 0)) (plib.g (B 5)))\n"
    (tmp_path / "puse.llmll").write_text(src)
    _, out = _run(tmp_path, ["verify", "puse.llmll"])
    assert "REFUTED" not in out, f"false refutation across modules ({spelling})\n{out}"
