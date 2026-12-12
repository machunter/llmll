"""Soundness-adversary step 7 (aoc-b4) proposed cells.

ADV7-F1: CONTRACT-IF-1 owes the THEN arm's definedness obligation under the
guard (C ++ [G]). No existing cell or hspec example pins that context: hspec
C-1 checks only the else arm (its then arm is the literal 0), C-4 the guard,
and the pytest divisor fixtures (e4_clause_div*) all guard with `(>= d 0)`,
which does not give `d >= 1`, so they are ill-defined either way. Dropping
`c ++ [gt]` to `c` for the then arm survives every cell.
"""
import os
import pathlib
import shutil
import subprocess
import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")
FIX = pathlib.Path(__file__).resolve().parent / "fixtures" / "adv7_b4"


def _verify(tmp_path, name):
    src = FIX / name
    dst = tmp_path / name
    shutil.copy(src, dst)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=300)
    return p.returncode, p.stdout + p.stderr


def test_adv7_f1_then_arm_divisor_defined_under_guard(tmp_path):
    # Each arm's divisor is guarded by (> d 0) (then arm) or by the else of
    # (<= d 0): defined everywhere it is evaluated, so SAFE with no
    # ill-defined report. The then-arm mutant reports f (and q) ill-defined.
    rc, out = _verify(tmp_path, "wd_then.llmll")
    assert rc == 0, out
    assert "wd_then.llmll — SAFE" in out, out
    assert "ill-defined" not in out, out
    assert "not defined where it is evaluated" not in out, out
    assert "not proved defined" not in out, out


def test_adv7_f1_then_arm_divisor_ill_defined_twin(tmp_path):
    # Twin: guard (>= d 0) admits d = 0, so the then arm's (/ x d) is owed
    # and not proved: the post is reported ill-defined.
    rc, out = _verify(tmp_path, "wd_then_bug.llmll")
    assert rc != 0, out
    assert "needs (>= d 1)" in out, out
