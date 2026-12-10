"""AoC B2b step 9 adversary run 4, F2 (PAYLOAD-INTRO-ARITY): a payload
refinement is assumed where a sum value is matched, but obliged where it is
built only for a sum of exactly two payload-carrying arms.

`(type Pos (where [x: int] (> x 0)))` `(type Box (| B Pos) (| E))`. A match
`((B p) p)` on a Box parameter assumes `p > 0` (the COMP-4 (b) refinement env,
used by every n-arm clause). The matching obligation at the call that passes a
Box (`payload-sub:<callee>`) comes from `FixpointEmit.payloadArms`, which
returns arms only for `Result` and for `TSumType [(c1, Just t1), (c2, Just t2)]`.
Any other shape (a nullary arm beside the payload arm, three or more arms)
gets no obligation, so `(g (B -5))` is accepted and `h` is a false `verified`
(also under --strict-verified-core). `llmll test` finds the counterexample n = 0.

- Local sums: pre-existing on v0.46.1 (same verdicts).
- Imported sums: on v0.46.1 already reachable with `(open lib)` and a bare `B`;
  this branch (step 4, XMOD-CTOR-POST-1 qualified constructor values) adds
  the qualified spelling `lib.B`, which v0.46.1 sent to fallback (`app:lib.B`).

Every bad cell must not pass --strict-verified-core. The forwarding control
(a Box parameter passed straight on) must stay verified, and the two-payload
control must stay refuted.
"""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
POS = "(type Pos (where [x: int] (> x 0)))\n"

SHAPES = {
    "mixed2": ("(| B Pos) (| E)", "((B p) p) ((E) 1)"),
    "pay3": ("(| B Pos) (| D int) (| F int)", "((B p) p) ((D k) 1) ((F k) 1)"),
    "mixed3": ("(| B Pos) (| E) (| F)", "((B p) p) ((E) 1) ((F) 1)"),
}

CALLERS = {
    "let": "(def-shell h [n: int] -> int (post (> result 0)) (let [[b (B n)]] (g b)))\n",
    "direct": "(def-shell h [n: int] -> int (post (> result 0)) (g (B (- 0 5))))\n",
    "via_return": ("(def-shell mk [n: int] -> Box (post true) (B n))\n"
                   "(def-shell h [n: int] -> int (post (> result 0)) (g (mk n)))\n"),
}


def _lib(shape):
    ty, arms = SHAPES[shape]
    return (POS + f"(type Box {ty})\n"
            f"(def-shell g [b: Box] -> int (post (> result 0)) (match b {arms}))\n")


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("caller", sorted(CALLERS))
@pytest.mark.parametrize("shape", sorted(SHAPES))
def test_adv9r4_payload_intro_local_not_verified(tmp_path, shape, caller):
    (tmp_path / "p.llmll").write_text(_lib(shape) + CALLERS[caller])
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "p.llmll"])
    assert rc != 0, f"false verified: a Box built with a non-positive payload reached g\n{out}"


@pytest.mark.parametrize("spelling", ["qualified", "open"])
@pytest.mark.parametrize("shape", sorted(SHAPES))
def test_adv9r4_payload_intro_imported_not_verified(tmp_path, shape, spelling):
    (tmp_path / "plib.llmll").write_text(_lib(shape))
    rc, out = _run(tmp_path, ["verify", "plib.llmll"])
    assert rc == 0 and "SAFE" in out, out          # g itself is correct
    if spelling == "qualified":
        src = ("(import plib)\n"
               "(def-shell h [n: int] -> int (post (> result 0)) (plib.g (plib.B n)))\n")
    else:
        src = ("(import plib)\n(open plib)\n"
               "(def-shell h [n: int] -> int (post (> result 0)) (plib.g (B n)))\n")
    (tmp_path / "puse.llmll").write_text(src)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "puse.llmll"])
    assert rc != 0, f"false verified across modules ({spelling})\n{out}"


@pytest.mark.parametrize("shape", sorted(SHAPES))
def test_adv9r4_payload_intro_runtime_counterexample(tmp_path, shape):
    src = (_lib(shape) + CALLERS["let"]
           + '(check "h" (for-all [n: int] (> (h n) 0)))\n')
    (tmp_path / "r.llmll").write_text(src)
    _, out = _run(tmp_path, ["test", "r.llmll"])
    assert "counterexample" in out, out


def test_adv9r4_payload_intro_controls(tmp_path):
    """Forwarding a Box parameter stays verified; the two-payload shape is not verified.

    Step 9 run 5 (PAYLOAD-INTRO-PATH-BLIND): an argument that is not a forwarded
    parameter routes the caller to fallback (Refused by: payload-sub) instead of
    a path-blind refutation, so the two-payload let caller is unproved, not REFUTED.
    """
    fwd = _lib("pay3") + "(def-shell h [b: Box] -> int (post (> result 0)) (g b))\n"
    (tmp_path / "f.llmll").write_text(fwd)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "f.llmll"])
    assert rc == 0, out
    two = (POS + "(type Box (| B Pos) (| D int))\n"
           "(def-shell g [b: Box] -> int (post (> result 0)) (match b ((B p) p) ((D k) 1)))\n"
           + CALLERS["let"])
    (tmp_path / "t.llmll").write_text(two)
    rc, out = _run(tmp_path, ["verify", "t.llmll"])
    assert "Refused by: payload-sub" in out and "assumed, not proved: h" in out, out
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "t.llmll"])
    assert rc != 0, out
