"""VERDICT-FIXES-1: correct code that `verify` refuted, did not finish or stopped on.

Step 1 (LET-PAT-HANG-1): a `let` with one binding and a pattern head made the
emitter rewrite the same `let` without end, so `verify` printed nothing and its
memory grew. A pair pattern is now rewritten to `first` and `second` before the
emitter reads it, and each other pattern makes the body fall back with the
construct `let-pattern`.

Every cell runs under a 20 s limit: the base compiler does not finish on these
files. Each cell copies the fixtures into `tmp_path`, so no `.verified.json` is
written in the repo.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIMIT_S = 20
FIX = Path(__file__).resolve().parent / "fixtures" / "verdict_fixes_1"


def _verify(tmp_path, name, *flags):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", f"{name}.llmll", *flags],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout + p.stderr


def _json(tmp_path, name):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f"{name}.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, json.loads(p.stdout)


# ---- step 1: LET-PAT-HANG-1 --------------------------------------------------

@pytest.mark.parametrize("name", [
    "c_h1",              # the documented form: a pair parameter
    "c_h5",              # `_` alone
    "c_h6",              # nested pairs
    "pat_nested",        # nested on both sides, in a core `def`
    "pat_seq",           # a second pattern reads the names of the first
    "pat_shadow_param",  # the pattern swaps two parameters
    "pat_if_rhs",        # the right side is an `if`
    "pat_match_arm",     # inside a match arm
    "pat_call",          # over a call whose post gives `first` and `second`
    "pat_descent",       # a recursive call on a component owes its descent
    "map_no_capture",    # in front of a lifted map term
    "map_put_value",     # a component is a put value
])
def test_a_pair_pattern_is_proved(tmp_path, name):
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc == 0 and f"✅ {name}.llmll — SAFE" in out, out


@pytest.mark.parametrize("name", [
    "c_h1_wrong", "pat_seq_wrong", "pat_shadow_param_wrong", "pat_if_rhs_wrong",
    "pat_match_arm_wrong", "pat_descent_wrong",
    "map_key_shadow",    # the pattern shadows the key; the post names the parameter
])
def test_a_wrong_twin_is_refuted(tmp_path, name):
    rc, out = _verify(tmp_path, name)
    assert rc == 1 and f"❌ {name}.llmll — REFUTED" in out, out


# One file for each clause that looped: the body translator (c_h2 to c_h4), the
# map lift (kept_lift), its substitution (kept_subst) and the map-return chain
# (kept_map_return).
@pytest.mark.parametrize("name,fn", [
    ("c_h2", "a"), ("c_h3", "g"), ("c_h4", "g"), ("kept_in_branch", "a"),
    ("kept_dup_name", "f"), ("kept_lift", "f"), ("kept_subst", "f"),
    ("kept_map_return", "la"),
])
def test_another_pattern_falls_back(tmp_path, name, fn):
    rc, j = _json(tmp_path, name)
    assert rc == 0 and j["solver_verdict"] == "safe", j
    assert fn not in j["body_faithful"], j
    assert "let-pattern" in j["body_fallback_constructs"][fn], j
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc == 1 and "Refused by:" in out, out


@pytest.mark.parametrize("name", ["map_shadow", "map_component"])
def test_a_map_in_a_pair_finishes_and_falls_back(tmp_path, name):
    rc, out = _verify(tmp_path, name)
    assert rc == 0 and "1 assumed, not proved: la" in out, out


def test_the_right_side_is_evaluated_once(tmp_path):
    """The call on the right side owes its `pre` once, not once per component."""
    rc, out = _verify(tmp_path, "pat_call_pre_owed")
    assert rc == 1, out
    assert out.count("call-site precondition of 'mk' not satisfied in 'f'") == 1, out


def test_a_pattern_binder_does_not_capture_a_lifted_map_term(tmp_path):
    """`m2` holds the outer `k`; the pattern binds another `k` before `m2` is read.
    The program returns the outer `k`, so its post `(= result 7)` is false."""
    rc, out = _verify(tmp_path, "map_capture")
    assert "body-faithful: f" not in out and "— REFUTED" not in out, out
    assert rc == 0 and "1 assumed, not proved: f" in out, out


def test_a_pair_pattern_on_a_value_that_is_not_a_pair_falls_back(tmp_path):
    """`check` accepts it; the projection of an int would stop the solver."""
    rc, out = _verify(tmp_path, "pat_not_a_pair")
    assert rc == 0 and "SOLVER ERROR" not in out and "1 assumed, not proved: f" in out, out
