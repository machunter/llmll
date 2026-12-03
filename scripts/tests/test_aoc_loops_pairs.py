"""AoC 2026 report, loops-and-pairs batch: verify verdicts on the witnesses.

Rows: MAP-PUT-NEG-1 (MPN), DESCENT-SCC-1 (DSC), PAIR-LET-SORT-1 (PLS),
PAIR-NEST-PROJ-1 (PNP). Each cell copies a witness from
scripts/tests/fixtures/aoc2026/ into tmp_path and runs `llmll verify` there,
so the .verified.json sidecar never lands in the fixture tree. The value each
witness gave on main 50cf2f9c (v0.44.0 plus PBT-CALLEE-PRE-1) is named in the
cell's comment.
"""

import json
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


def _verify(tmp_path: Path, rel: str, *args: str) -> subprocess.CompletedProcess:
    src = FIXTURES / rel
    shutil.copy(src, tmp_path / src.name)
    return subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + list(args) + ["verify", src.name],
        cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S,
    )


def _out(p: subprocess.CompletedProcess) -> str:
    return p.stdout + p.stderr


def _assert_clean_safe(p: subprocess.CompletedProcess, name: str) -> None:
    out = _out(p)
    assert p.returncode == 0, out
    assert f"✅ {name} — SAFE (liquid-fixpoint)" in out, out
    assert "W-BODY-FALLBACK" not in out, out
    assert "liquid-fixpoint: {" not in out, out  # no solver crash dump


def _assert_refuted(p: subprocess.CompletedProcess, fn: str) -> None:
    out = _out(p)
    assert p.returncode == 1, out
    assert f"body verification of '{fn}' failed" in out, out
    assert "liquid-fixpoint: {" not in out, out


# --- MAP-PUT-NEG-1 -----------------------------------------------------------

def test_mpn1_map_put_negative_value_is_safe(tmp_path):
    # 50cf2f9c: solver crash "Operands have different types ... Map_store m_val k - 1", exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_map_put_neg.llmll"), "i3_map_put_neg.llmll")


def test_mpn2_map_put_positive_control_is_safe(tmp_path):
    # 50cf2f9c: SAFE (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_map_put_pos.llmll"), "i3_map_put_pos.llmll")


def test_mpn3_negative_value_is_read_back_exactly(tmp_path):
    # 50cf2f9c: both crashed. The stored value is -1, not dropped or misread:
    # the post naming -1 proves, the post naming -2 is refuted.
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_map_put_neg_get.llmll"), "i3_map_put_neg_get.llmll")
    p = _verify(tmp_path, "verifier/i3_map_put_neg_bug.llmll")
    _assert_refuted(p, "put-neg")


def test_mpn4_negative_literal_shapes(tmp_path):
    # 50cf2f9c: (- x -1), (* x -1) and (if c -1 0) were SAFE; (pair -1 x)
    # crashed the solver ("pair2 - (1 x)").
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_neg_args.llmll"), "i3_neg_args.llmll")

