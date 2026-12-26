"""VERDICT-FIXES-1 step 3, second re-check: variable-pattern arms and the plain-match count."""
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


@pytest.mark.parametrize("name", ["adv3_var_arm_result", "adv3_var_arm_payload"])
def test_w1_a_variable_arm_does_not_hide_a_rematch(tmp_path, name):
    # W1: correct code. The arm `(w ..)` renames the value, and the guard does not follow it.
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


def test_m3_two_plain_reading_matches_stay_proved(tmp_path):
    # Kills: the conjunct `count mScan > count (resolvedPlainScan <$> mBody)` removed.
    code, out = _verify(tmp_path, "adv3_plain_reads_apart")
    assert code == 0 and "✅" in out and "W-BODY-FALLBACK" not in out, out


def test_r3_two_unrelated_reads_one_through_ok_stay_proved(tmp_path):
    # LOW: the base proves this; drop it if the fallback is accepted.
    code, out = _verify(tmp_path, "adv3_ok_reads_apart")
    assert code == 0 and "✅" in out, out


# Added with the fix: a resolved match on the right side of a `let`. The bindings
# of its arm move out of the right side under fresh names.
@pytest.mark.parametrize("name", ["rhs_ok_unread", "rhs_ok_let", "rhs_ok_payload", "rhs_ok_inner_name", "rhs_ok_dead_alias"])
def test_a_resolved_match_on_a_let_right_side_is_proved(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "✅" in out and "W-BODY-FALLBACK" not in out, out


@pytest.mark.parametrize("name", [
    "rhs_bad_inner_name",   # the arm's own `n` is 7, not the parameter
    "rhs_bad_call_pre",     # the `pre` of a call in the arm is still owed
])
def test_a_wrong_let_right_side_is_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 1 and "REFUTED" in out, out
