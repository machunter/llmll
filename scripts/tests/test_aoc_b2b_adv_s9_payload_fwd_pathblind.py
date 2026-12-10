"""AoC B2b step 9 adversary run 6.

F1 (HIGH, PAYLOAD-FWD-PATH-BLIND): the run-5 rework of the COMP-4 (b) intro
obligation routes a *non-forwarded* argument to fallback, but a *forwarded*
parameter whose declared payload refinement differs from the callee's still
gets a `payload-sub:<callee>` constraint that is emitted outside the body VC
(no path guard, no match arm, no pre). When the caller only forwards the value
on a path where the callee's refinement holds (an `Error` arm, or under
`(if (> x 0) ...)`), the obligation `Nat <: Pos` is refuted anyway: a false
refutation. `llmll test` finds no counterexample.

The same program with an UNREFINED caller payload (`Result[int, int]`) is
routed to fallback by the rework, so weaker information gets the milder verdict.

Pre-existing on v0.46.1 (same REFUTED); reachable only with `Result` (user sums
are nominal, so a forwarded user-sum parameter is always reflexive).

M5 (MEDIUM, test gap): dropping the `blindRouted` arm of the fallback-cause
selection in `bfallback'` relabels a blind-routed function's cause as
`constraint-symbols-unbound`; no adopted test reads the cause.

Acceptable after a fix for F1: SAFE, or fallback (not verified, not refuted).
The bad twin (`(g r)` with no guard) must stay not verified.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
HEAD = ("(type Nat (where [x: int] (>= x 0)))\n"
        "(type Pos (where [x: int] (> x 0)))\n"
        "(def-shell g [r: Result[Pos, int]] -> int (post (> result 0)) "
        "(match r ((Success p) p) ((Error e) 1)))\n")

CALLERS = {
    # forwarded only where the ok payload is > 0, or where r is an Error
    "ok_guard_and_err": "(def-shell h [r: Result[Nat, int]] -> int (post (> result 0)) "
                        "(match r ((Success x) (if (> x 0) (g r) 1)) ((Error e) (g r))))\n",
    "err_arm_only": "(def-shell h [r: Result[Nat, int]] -> int (post (> result 0)) "
                    "(match r ((Error e) (g r)) ((Success x) 1)))\n",
    "err_param_guard": "(def-shell h [r: Result[int, Nat]] -> int (post (> result 0)) "
                       "(match r ((Error e) (if (> e 0) (g2 r) 1)) ((Success x) (g2 r))))\n",
}
G2 = ("(def-shell g2 [r: Result[int, Pos]] -> int (post (> result 0)) "
      "(match r ((Success p) 1) ((Error e) e)))\n")


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("caller", sorted(CALLERS))
def test_adv9r6_payload_fwd_pathblind_not_refuted(tmp_path, caller):
    (tmp_path / "p.llmll").write_text(HEAD + G2 + CALLERS[caller])
    _, out = _run(tmp_path, ["verify", "p.llmll"])
    assert "REFUTED" not in out, f"false refutation: h forwards r only where g's payload refinement holds\n{out}"


def test_adv9r6_payload_fwd_pathblind_bad_twin_not_verified(tmp_path):
    src = HEAD + "(def-shell h [r: Result[Nat, int]] -> int (post (> result 0)) (g r))\n"
    (tmp_path / "b.llmll").write_text(src)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "b.llmll"])
    assert rc != 0, f"(g r) with r = (ok 0) violates g's parameter type\n{out}"


def test_adv9r6_payload_fwd_pathblind_runtime_holds(tmp_path):
    src = (HEAD + CALLERS["ok_guard_and_err"]
           + '(check "h_ok" (for-all [n: int] (> (h (ok (if (< n 0) (- 0 n) n))) 0)))\n'
           + '(check "h_err" (for-all [n: int] (> (h (err n)) 0)))\n')
    (tmp_path / "t.llmll").write_text(src)
    _, out = _run(tmp_path, ["test", "t.llmll"])
    assert "Failed:  0" in out, out


def test_adv9r6_payload_blind_cause_label(tmp_path):
    """M5: a blind-routed caller is reported as a body fallback (construct
    payload-sub), not as an unbound-symbol fallback, in the strict message and
    in the trust report."""
    src = ("(type Pos (where [x: int] (> x 0)))\n"
           "(type Box (| B Pos) (| E))\n"
           "(def-shell g [b: Box] -> int (post (> result 0)) (match b ((B p) p) ((E) 1)))\n"
           "(def-shell h [n: int] -> int (post (> result 0)) (g (B 5)))\n")
    (tmp_path / "c.llmll").write_text(src)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "c.llmll"])
    assert rc != 0, out
    assert "h (body-outside-fragment)" in out, out
    assert "constraint-symbols-unbound" not in out, out
    _, out = _run(tmp_path, ["verify", "--trust-report", "c.llmll"])
    assert "body_fallback: body-outside-fragment; payload-sub" in out, out
