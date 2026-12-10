"""AOC-B2b step 7, tests adopted from the step-7 quick adversary (F1).

Review 3 rule B1: adversary-adopted tests live in this unpinned file, outside
the exact-count rule.

ARM-BINDER-SHADOW (pre-existing on 0.46.0/0.46.1, found attacking step 7): the
arm binder `x` in `(match m ((Sub) 0) (x (if (= x Inst) 2 1)))` was read as
the outer parameter/let `x`, not as the scrutinee value.
  * EVar scrutinee ('desugarCtorValues' (b), buildChain dropped the PVar
    binding): a FALSE verified (param_shadow_bad, let_shadow_bad).
  * call scrutinee (left as EMatch, 'classifyNArmAdtArms' drops the binder):
    a FALSE refutation (call_shadow_ok), and a payload-sum call result read the
    outer name (callpay_*).

The fix (plan.md 'Operator amendment (adversary step 7)'): a catch-all binder
scopes over its arm body and is bound to the scrutinee value there. Where the
value binder is an int-sorted call result whose tag nothing links to it, the
match falls back instead (call_shadow_ok: not REFUTED, assumed).
"""
import os
import subprocess
from pathlib import Path

import pytest

FIX = Path(__file__).parent / "fixtures" / "adv7_shadow"


def _bin():
    b = os.environ.get("LLMLL_BIN")
    if not b:
        pytest.skip("LLMLL_BIN not set")
    return b


def _verify(tmp_path, name):
    src = tmp_path / name
    src.write_text((FIX / name).read_text())
    r = subprocess.run([_bin(), "verify", str(src)], cwd=tmp_path,
                       capture_output=True, text=True, timeout=600)
    return r.returncode, r.stdout + r.stderr


# --- adopted from the adversary report, names kept --------------------------

@pytest.mark.parametrize("name", ["param_shadow_bad.llmll", "let_shadow_bad.llmll"])
def test_adv7_arm_binder_shadow_not_verified(tmp_path, name):
    # t 3 returns 2 (the arm binder x is Inst), the post demands 1.
    code, out = _verify(tmp_path, name)
    assert "— SAFE" not in out or "assumed, not proved" in out, out
    assert "✅" not in out, out


def test_adv7_arm_binder_shadow_call_not_refuted(tmp_path):
    # The program meets its contract (t 7 = 2); it must not be REFUTED.
    code, out = _verify(tmp_path, "call_shadow_ok.llmll")
    assert "REFUTED" not in out, out


# --- twins (operator amendment) ----------------------------------------------

def test_adv7_arm_binder_shadow_ok_verified(tmp_path):
    # param_shadow_ok: the correct post for param_shadow_bad's body (t 3 Inst
    # = 2). It must not be refuted; with the binding it verifies.
    code, out = _verify(tmp_path, "param_shadow_ok.llmll")
    assert "REFUTED" not in out, out
    assert "param_shadow_ok.llmll — SAFE" in out and "✅" in out, out
    assert "assumed, not proved" not in out, out


def test_adv7_arm_binder_nonshadow_bad_not_safe(tmp_path):
    # The same wrong post with a binder `y` that shadows nothing.
    code, out = _verify(tmp_path, "nonshadow_bad.llmll")
    assert "✅" not in out, out
    assert "REFUTED" in out, out


def test_adv7_arm_binder_call_payload_bad_refuted(tmp_path):
    # Site (b) over a payload-sum call result: the binder x is (mk 3) = Ln 9,
    # so t 3 = 9, not the 3 the post demands.
    code, out = _verify(tmp_path, "callpay_bad.llmll")
    assert "✅" not in out, out
    assert "REFUTED" in out, out


def test_adv7_arm_binder_call_payload_ok_verified(tmp_path):
    code, out = _verify(tmp_path, "callpay_ok.llmll")
    assert "REFUTED" not in out, out
    assert "callpay_ok.llmll — SAFE" in out and "✅" in out, out
    assert "assumed, not proved" not in out, out
