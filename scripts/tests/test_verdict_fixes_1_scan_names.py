"""VERDICT-FIXES-1 step 3, fourth re-check: names in the `viaRereads` and `resolvedForScan` scans."""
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


def test_two_reads_through_a_late_variable_arm_are_not_refuted(tmp_path):
    # Kills: `viaRereads` binds a variable arm as a shadow, not as an alias of the scrutinee.
    code, out = _verify(tmp_path, "adv5_late_var_arm")
    assert code == 0 and "REFUTED" not in out, out


def test_an_arm_binder_named_like_the_parameter_keeps_the_proof(tmp_path):
    # Kills: `resolvedScanWith` does not rename a binder that captures a parameter's name.
    code, out = _verify(tmp_path, "adv5_arm_shadows_param")
    assert code == 0 and "✅" in out and "body-fallback: f" not in out, out


# Added with the fix: a Result inside a Result parameter, matched twice through `ok`.
@pytest.mark.parametrize("name", [
    "nest_ok_let", "nest_ok_var", "nest_ok_inner",
    "nest_ok_two_binders",                  # the same payload under two names
    "nest_ok_tag_let", "nest_ok_tag_var",   # only the arm matters, no payload is read
])
def test_a_nested_result_matched_twice_through_ok_is_not_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


@pytest.mark.parametrize("name", [
    "nest_proved_once",
    "nest_proved_sort",  # a link to a nested payload is ill-sorted: it stopped the solver
])
def test_a_nested_result_matched_once_is_proved(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "✅" in out and "W-BODY-FALLBACK" not in out, out
