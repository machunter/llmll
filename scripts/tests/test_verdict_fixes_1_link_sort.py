"""VERDICT-FIXES-1 step 3, fifth re-check: the match link of a payload declared at another sort."""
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


# Finding N1: dropping the link refutes correct code. A fallback is accepted, a refutation is not.
@pytest.mark.parametrize("name", [
    "adv6_id_nested", "adv6_id_box", "adv6_id_box_error", "adv6_arm_known", "adv6_call_pre"])
def test_correct_code_on_an_unlinked_payload_is_not_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


def test_a_nested_result_on_the_error_side_does_not_stop_the_solver(tmp_path):
    # Kills: the sort check of the link reads the Success payload only.
    # The arm reads the nested payload, so the body falls back (decided 2026-12-26).
    code, out = _verify(tmp_path, "adv6_error_sort")
    assert code == 0 and "REFUTED" not in out and "SOLVER ERROR" not in out, out


def test_a_payload_read_through_two_oks_and_then_plainly_is_not_refuted(tmp_path):
    # Kills: `via` marks a name that already carries `viaMark`.
    code, out = _verify(tmp_path, "adv6_ok_of_ok_payload")
    assert code == 0 and "REFUTED" not in out, out
