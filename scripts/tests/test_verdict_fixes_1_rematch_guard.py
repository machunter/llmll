"""VERDICT-FIXES-1 step 3, re-check finding R1.

`unlinkedRematch` skips a parameter that the unrewritten body already matches
twice. The matches that `ok` and `err` add are then read with unrelated payloads,
and correct code is refuted. The base compiler falls back.
"""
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


@pytest.mark.parametrize("name", ["adv2_mixed_rematch", "adv2_mixed_branches"])
def test_r1_a_plain_rematch_does_not_switch_the_guard_off(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


def test_r1_a_plain_rematch_alone_stays_proved(tmp_path):
    # Stops a fix that falls back on every parameter matched twice.
    code, out = _verify(tmp_path, "adv2_plain_rematch")
    assert code == 0 and "✅" in out and "W-BODY-FALLBACK" not in out, out


def test_m1_a_recursive_sum_matched_twice_through_ok_is_not_refuted(tmp_path):
    # Kills: the TSumType arm of `unlinkedRematch` made False.
    code, out = _verify(tmp_path, "adv2_rec_rematch")
    assert code == 0 and "REFUTED" not in out, out


def test_m2_a_dead_list_payload_stays_linked_under_a_shadow(tmp_path):
    # Kills: `Map.notMember r env` put back into the link test of `sumArms`.
    code, out = _verify(tmp_path, "adv2_shadow_list_payload")
    assert code == 0 and "✅" in out, out


def test_r2_two_tag_only_matches_in_two_branches_stay_proved(tmp_path):
    # LOW: the base proves this; the guard falls back although no payload is read.
    code, out = _verify(tmp_path, "adv2_tag_only_branches")
    assert code == 0 and "✅" in out, out


# Added with the fix: two matches that both read the payload, one or both through `ok`.
@pytest.mark.parametrize("name", ["rematch_ok_plain_then_ok", "rematch_ok_alias", "rematch_ok_same", "rematch_ok_let"])
def test_two_reading_matches_through_ok_are_not_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out
