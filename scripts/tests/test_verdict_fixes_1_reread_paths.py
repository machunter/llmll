"""VERDICT-FIXES-1 step 3, third re-check: the variable-arm hole guard and the path count of `viaRereads`."""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

FIX = Path(__file__).resolve().parent / "fixtures" / "verdict_fixes_1"


def _verify(tmp_path, name):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", f"{name}.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout + p.stderr


def test_a_hole_after_a_variable_arm_keeps_the_body_unproved(tmp_path):
    # Kills: `not (any (hasHole . snd) rest)` removed from the variable-arm case of `resolveKnownResult`.
    code, out = _verify(tmp_path, "adv4_var_arm_dead_hole")
    assert code == 0 and "body-fallback: f" in out and "0 of 1" in out, out


def test_a_read_through_ok_and_then_a_plain_read_are_not_refuted(tmp_path):
    # Kills: `(+ p2) <$> v1` in `viaRereads.andThen` without the `p2`.
    code, out = _verify(tmp_path, "adv4_ok_then_plain")
    assert code == 0 and "REFUTED" not in out, out


@pytest.mark.parametrize("name", [
    "adv4_nested_tag_only",     # kills: `any reads arms` removed in `viaRereads`
    "adv4_plain_reads_nested",  # kills: a plain read counted as a read through `ok`
])
def test_matches_that_need_no_link_stay_proved(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "✅" in out and "body-fallback: f" not in out, out
