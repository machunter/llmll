"""VERDICT-FIXES-1 step 3, adversary finding F1 (SCRUT-RESULT-PARAM-LINK-1).

`resolveKnownResult` makes a match on `(ok p)` read the parameter `p` itself, but
the arm's payload is not tied to the value of `p`. Correct code that fell back
before is then refuted. Proving it and falling back are both right answers; a
refutation is not.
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


@pytest.mark.parametrize("name", [
    "adv_post_ok",       # the post reads the sum parameter's payload
    "adv_post_direct",   # the same with a direct `(match (ok b) ..)`
    "adv_pre_ok",        # the pre reads it
    "adv_err_side", "adv_nested_ok", "adv_alias_side", "adv_wild",
    "adv_list_payload",  # a sum with a nullary constructor
    "adv_callee",        # a call-site obligation from the caller's pre
    "adv_double_ok",     # two matches on one sum payload
    "adv_box_ok",
    "adv_rebuild",       # the arm rebuilds the value
])
def test_f1_correct_code_on_a_sum_parameter_in_ok_is_not_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


@pytest.mark.parametrize("name", [
    "adv_ok_letsame",    # nested matches on one Result parameter
    "adv_seq_ok",        # two matches in sequence
])
def test_f1_correct_code_on_a_result_parameter_in_ok_is_not_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


@pytest.mark.parametrize("name", ["adv_post_plain", "adv_enum", "adv_tag_ok"])
def test_f1_what_is_proved_today_stays_proved(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "✅" in out and "W-BODY-FALLBACK" not in out, out


def test_f1_another_parameter_in_ok_is_never_proved(tmp_path):
    # The post is about `b`; the body returns the payload of `c`.
    code, out = _verify(tmp_path, "adv_twoparams")
    assert "✅" not in out, out


# Added with the fix: the link must hold when a name is rebound, and only then.

@pytest.mark.parametrize("name", [
    "link_ok_shadow_ctor",   # the arm rebinds the parameter's name, then matches the payload
    "link_ok_same_name",     # `(Success b)` over `(ok b)`
    "link_ok_same_rebuild",
    "link_ok_res_post",      # a Result parameter matched once, read by the post
    "link_ok_list",          # adversary finding F2
    "link_ok_pat",           # a variable named `pat` beside a pair pattern (step 1 names)
])
def test_a_linked_payload_is_proved(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "✅" in out and "W-BODY-FALLBACK" not in out, out


@pytest.mark.parametrize("name", [
    "link_ok_shadow_let",
    "link_ok_rec_double",    # a recursive sum has no value to link two matches to
])
def test_correct_code_without_a_link_is_not_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "REFUTED" not in out, out


@pytest.mark.parametrize("name", [
    "link_bad_shadow_match",  # matches the shadow, not the parameter
    "link_bad_shadow_ctor",
    "link_bad_swap",          # `(ok c)` bound to a name spelled like the parameter `b`
    "link_bad_wrong",
    "link_bad_deadarm",       # only the arm that never runs reads `b`
])
def test_a_wrong_body_is_still_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 1 and "REFUTED" in out, out
