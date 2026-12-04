"""AoC 2026 report, batch 2 (Days 3 and 4): verify and test verdicts on the witnesses.

Rows: PAIR-LET-LIT-1 (PLL), BUILTIN-PRE-LET-1 (BPL), REC-BOOL-LET-1 (RBL),
DECREASES-MSG-1 (DM), PBT-FUEL-MSG-1 (FM). Each cell copies a witness from
scripts/tests/fixtures/aoc2026/ into tmp_path and runs llmll there, so no
sidecar lands in the fixture tree. The verdict on main ec36e98d (0.44.0 plus
the loops-and-pairs fixes) is named in each cell's comment.
"""

import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"),
    reason="set LLMLL_BIN to a built llmll",
)

TIMEOUT_S = 300
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "aoc2026"


def _run(tmp_path: Path, rel: str, cmd: str, *args: str) -> subprocess.CompletedProcess:
    src = FIXTURES / rel
    shutil.copy(src, tmp_path / src.name)
    return subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + [cmd, *args, src.name],
        cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S,
    )


def _verify(tmp_path: Path, rel: str, *args: str) -> subprocess.CompletedProcess:
    return _run(tmp_path, rel, "verify", *args)


def _out(p: subprocess.CompletedProcess) -> str:
    return p.stdout + p.stderr


def _assert_clean_safe(p: subprocess.CompletedProcess, name: str) -> None:
    out = _out(p)
    assert p.returncode == 0, out
    assert f"✅ {name} — SAFE (liquid-fixpoint)" in out, out
    assert "W-BODY-FALLBACK" not in out and "W-FQ-FREEVAR" not in out, out
    assert "liquid-fixpoint: {" not in out, out  # no solver crash dump


def _assert_refuted(p: subprocess.CompletedProcess, fn: str) -> None:
    out = _out(p)
    assert p.returncode == 1, out
    assert f"body verification of '{fn}' failed" in out, out
    assert "liquid-fixpoint: {" not in out, out


# --- PAIR-LET-LIT-1 ----------------------------------------------------------

def test_pll1_let_of_a_pair_literal_then_projected(tmp_path):
    # ec36e98d: solver crash ("_bv_p_0" sorted int), exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/pll_lit.llmll"), "pll_lit.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/pll_lit_bug.llmll"), "g")


def test_pll2_let_of_a_pair_variable_then_projected(tmp_path):
    # ec36e98d: solver crash, exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/pll_var.llmll"), "pll_var.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/pll_var_bug.llmll"), "g")


# --- BUILTIN-PRE-LET-1 -------------------------------------------------------

def _assert_callpre_refuted(p: subprocess.CompletedProcess, builtin: str) -> None:
    out = _out(p)
    assert p.returncode == 1, out
    assert f"call-site precondition of '{builtin}' not satisfied" in out, out


def test_bpl1_let_bound_length_reaches_a_builtin_pre(tmp_path):
    # ec36e98d: "call-site precondition of 'bytes-make' not satisfied", exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/bpl_make.llmll"), "bpl_make.llmll")
    _assert_callpre_refuted(_verify(tmp_path, "verifier/bpl_make_bug.llmll"), "bytes-make")


def test_bpl2_through_a_chain_of_lets(tmp_path):
    # ec36e98d: refuted the same way; the fact is two binders away
    _assert_clean_safe(_verify(tmp_path, "verifier/bpl_chain.llmll"), "bpl_chain.llmll")


def test_bpl3_guarded_read_control(tmp_path):
    # ec36e98d: SAFE and refuted (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/bpl_get.llmll"), "bpl_get.llmll")
    _assert_callpre_refuted(_verify(tmp_path, "verifier/bpl_get_bug.llmll"), "bytes-get")



def test_bpl4_parameter_named_v_is_not_captured(tmp_path):
    # 566c5962 (step 2 alone): the solver crashed on a sort error, because the
    # injected strLen v was read as the lhs value variable. ec36e98d: SAFE.
    _assert_clean_safe(_verify(tmp_path, "verifier/bpl_vparam.llmll"), "bpl_vparam.llmll")

# --- REC-BOOL-LET-1 ----------------------------------------------------------

def _descent_errors(p: subprocess.CompletedProcess) -> list[str]:
    return sorted({line.split("'")[1] for line in _out(p).splitlines()
                   if line.startswith("error: descent-condition of '")})


def test_rbl1_let_bound_map_has_in_a_recursive_shell(tmp_path):
    # ec36e98d: W-FQ-FREEVAR naming _bv_h_0, body withdrawn, post assumed
    _assert_clean_safe(_verify(tmp_path, "verifier/i5_rec_bool_let.llmll"), "i5_rec_bool_let.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/rbl_bug.llmll"), "cnt")


def test_rbl2_its_measure_is_checked(tmp_path):
    # ec36e98d: the same loop with an unchanged index was SAFE (partial),
    # termination assumed; now the descent obligation is emitted and fails.
    p = _verify(tmp_path, "verifier/rbl_nodesc.llmll")
    assert p.returncode == 1, _out(p)
    assert _descent_errors(p) == ["cnt"], _out(p)


def test_rbl3_non_recursive_control(tmp_path):
    # ec36e98d: SAFE (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/i5_bool_let_ctrl.llmll"), "i5_bool_let_ctrl.llmll")


# --- DECREASES-MSG-1 and PBT-FUEL-MSG-1 ---------------------------------------

def test_dm1_nonnegativity_failure_says_so(tmp_path):
    # ec36e98d: "error: decreases-condition of 'walk' not verified (constraint #0)"
    p = _verify(tmp_path, "verifier/dm_nonneg.llmll")
    assert p.returncode == 1, _out(p)
    assert ("decreases-condition of 'walk' not verified: the measure may be negative "
            "where the pre holds") in _out(p), _out(p)


def test_dm2_descent_failure_says_so(tmp_path):
    # ec36e98d: "error: descent-condition of 'walk' not verified (constraint #4)"
    p = _verify(tmp_path, "verifier/dm_descent.llmll")
    assert p.returncode == 1, _out(p)
    assert ("descent-condition of 'walk' not verified: the measure does not decrease "
            "at a recursive call") in _out(p), _out(p)


def test_fm1_fuel_limit_is_named_in_the_skip(tmp_path):
    # ec36e98d: skipped, "likely unmodeled builtin or unreduced callee body"
    p = _run(tmp_path, "pbt/fm_deep.llmll", "test")
    out = _out(p)
    assert "Skipped: 1" in out, out
    assert "reached the evaluator's limit of 256 nested calls" in out, out
    assert "likely unmodeled builtin" not in out, out


def test_fm2_shallow_control_passes(tmp_path):
    # ec36e98d: passed (unchanged)
    p = _run(tmp_path, "pbt/fm_shallow.llmll", "test")
    assert p.returncode == 0 and "Skipped: 0" in _out(p), _out(p)


def test_fm3_partial_fuel_exhaustion_is_not_a_pass(tmp_path):
    # ec36e98d: "Passed: 1" and `tested` evidence for a property that is false
    # for every k >= 30 (the samples deep enough to break it ran out of fuel).
    p = _run(tmp_path, "pbt/fm_mixed.llmll", "test")
    out = _out(p)
    assert "Passed:  0" in out and "Skipped: 1" in out, out
    assert "reached the evaluator's limit of 256 nested calls and were not checked" in out, out
    for side in tmp_path.rglob("*.verified.json"):
        assert '"tested"' not in side.read_text(), side.read_text()
