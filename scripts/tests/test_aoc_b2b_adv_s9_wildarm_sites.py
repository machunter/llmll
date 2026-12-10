"""AoC B2b step 9 adversary run 4, M-WILDARM-CS2 / M-WILDARM-CS3.

ARM-BINDER-SHADOW (step 7 adversary fix): a final catch-all arm binder `k`
denotes the scrutinee value inside its arm, whatever outer name it shadows.
`FixpointEmit.bindWildArm` does that binding at three call sites of the
opaque-sum match translation:

  CS1  the parameter-seeded n-arm clause            (match s ...)          s a sum parameter
  CS2  the MATCH-SCRUT-BIND clause, variable target  (let [[s u]] (match s ...))  s a let that shadows a parameter
  CS3  the MATCH-SCRUT-BIND clause, pair projection  (match (first p) ...)

The adopted step-7 tests reach only CS1 (and the desugarCtorValues site). A
mutant that drops the binding at CS2 or at CS3 (replace the call by
`Just mWild`) passes every existing pytest cell (test_aoc_b2b.py,
test_aoc_b2b_adv_s7.py, _adv_s9.py, _adv_s2.py: 212 passed) and gives a false
`verified` on the *_bad cells and a false refutation on the *_ok cells below.

Each *_bad post is false at run time (`llmll test` counterexample n = 0), so it
must never pass --strict-verified-core. Each *_ok post is true, so it must
never be REFUTED.
"""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
SH = "(type Sh (| Pt) (| Ln int) (| Sq int))\n"

BAD = {
    # CS1: a sum parameter scrutinee; the catch-all k shadows the parameter k (pre k = Pt).
    "cs1": "(def-shell t [s: Sh k: Sh] -> int (pre (= k Pt)) (post (= result 9)) "
           "(match s ((Pt) 9) (k (match k ((Ln n) n) ((Sq n) 9) ((Pt) 9)))))\n",
    # CS2: the scrutinee is a let that shadows the parameter s.
    "cs2": "(def-shell t [s: Sh k: Sh u: Sh] -> int (pre (= k Pt)) (post (= result 9)) "
           "(let [[s u]] (match s ((Pt) 9) (k (match k ((Ln n) n) ((Sq n) 9) ((Pt) 9))))))\n",
    # CS3: the scrutinee is a pair projection.
    "cs3": "(def-shell t [p: (Sh, int) k: Sh] -> int (pre (= k Pt)) (post (= result 9)) "
           "(match (first p) ((Pt) 9) (k (match k ((Ln n) n) ((Sq n) 9) ((Pt) 9)))))\n",
}

OK = {
    "cs1": "(def-shell t [s: Sh k: Sh] -> int (post (= result 9)) "
           "(match s ((Pt) 9) (k (match k ((Ln n) 9) ((Sq n) 9) ((Pt) 0)))))\n",
    "cs2": "(def-shell t [s: Sh k: Sh u: Sh] -> int (post (= result 9)) "
           "(let [[s u]] (match s ((Pt) 9) (k (match k ((Ln n) 9) ((Sq n) 9) ((Pt) 0))))))\n",
    "cs3": "(def-shell t [p: (Sh, int) k: Sh] -> int (post (= result 9)) "
           "(match (first p) ((Pt) 9) (k (match k ((Ln n) 9) ((Sq n) 9) ((Pt) 0)))))\n",
}

RUNTIME = {
    "cs2": '(check "t" (for-all [n: int] (= (t Pt Pt (Ln n)) 9)))\n',
    "cs3": '(check "t" (for-all [n: int] (= (t (pair (Ln n) 0) Pt) 9)))\n',
}


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("site", sorted(BAD))
def test_adv9r4_wildarm_site_bad_not_verified(tmp_path, site):
    (tmp_path / "b.llmll").write_text(SH + BAD[site])
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "b.llmll"])
    assert rc != 0, f"false verified at {site}: the catch-all binder read the outer name\n{out}"


@pytest.mark.parametrize("site", sorted(OK))
def test_adv9r4_wildarm_site_ok_not_refuted(tmp_path, site):
    (tmp_path / "o.llmll").write_text(SH + OK[site])
    rc, out = _run(tmp_path, ["verify", "o.llmll"])
    assert "REFUTED" not in out, f"false refutation at {site}\n{out}"


@pytest.mark.parametrize("site", sorted(RUNTIME))
def test_adv9r4_wildarm_site_bad_runtime_counterexample(tmp_path, site):
    """The *_bad posts are false at run time, so the bad cells are real bugs if verified."""
    (tmp_path / "r.llmll").write_text(SH + BAD[site] + RUNTIME[site])
    _, out = _run(tmp_path, ["test", "r.llmll"])
    assert "counterexample" in out, out
