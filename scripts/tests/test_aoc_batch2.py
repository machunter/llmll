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
