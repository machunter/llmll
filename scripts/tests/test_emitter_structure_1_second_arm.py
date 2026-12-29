"""EMITTER-STRUCTURE-1 step 2, adversary finding ADV-ES2-1.

FixpointEmit.buildOpaqueSumBranch calls `inArm` once per arm, so that a nested
match knows the declared type of the arm's payload. test_verdict_fixes_1.py
(c_p4*) covers the first arm only. Without the call for the second arm, a payload
fact that nothing proves is not marked, and the body is REFUTED instead of
"not proved". Both arms are run here, so neither call site can be lost.
"""
import os
import shutil
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN") or shutil.which("llmll")

HEAD = "(type S4 (where [s: int] (< s 4)))\n"
INNER_PAIR = "(match (first w) ((Success k) k) ((Error f) 0))"
INNER = "(match w ((Success k) k) ((Error f) 0))"


@pytest.mark.skipif(not LLMLL or not shutil.which("fixpoint"), reason="needs llmll and fixpoint")
@pytest.mark.parametrize("sig,arms", [
    pytest.param("Result[string, (Result[S4, string], int)]",
                 f"((Success e) 0) ((Error w) {INNER_PAIR})", id="error-arm-pair"),
    pytest.param("Result[string, Result[S4, string]]",
                 f"((Success e) 0) ((Error w) {INNER})", id="error-arm-result"),
    pytest.param("Result[(Result[S4, string], int), string]",
                 f"((Success w) {INNER_PAIR}) ((Error e) 0)", id="success-arm-pair"),
    pytest.param("Result[Result[S4, string], string]",
                 f"((Success w) {INNER}) ((Error e) 0)", id="success-arm-result"),
])
def test_adv_es2_1_each_arm_of_a_result_parameter_knows_its_payload_type(tmp_path, sig, arms):
    src = tmp_path / "m.llmll"
    src.write_text(f"{HEAD}(def-shell c [r: {sig}] -> int (post (< result 4)) (match r {arms}))\n")
    p = subprocess.run([LLMLL, "verify", "m.llmll"], cwd=tmp_path, capture_output=True, text=True, timeout=120)
    out = p.stdout + p.stderr
    assert p.returncode == 0, out
    assert "REFUTED" not in out, out
    assert "payload-fact:r" in out, out
