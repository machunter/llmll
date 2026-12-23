"""NAME-RESOLVE-1 step 6 re-check, R2: guards of the F2 fix that no test pinned.

unreadable-argument: pins the fallback for an argument with no reading (it kills
  no single mutant: the payload-sub-blind clause tag alone forces the fallback).
function-parameter: kills the removal of the `rpFnParams` arm of `atParam`.
"""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

R = "Result[(where [s: int] (< s cap)), string]"
F = f"""(def-shell f [cap: int r: {R}] -> int
  (post (or (< result cap) (= result -1))) (match r ((Success k) k) ((Error e) -1)))
"""


def _verify(tmp, src):
    (tmp / "p.llmll").write_text(src)
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
                       cwd=tmp, capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


def test_nr6_payload_unreadable_argument_not_verified(tmp_path):
    # (c 100 (ok 50)) passes 50 where f asks for a payload below 50, and returns 50
    rc, out = _verify(tmp_path, F + f"""(def-shell c [cap: int z: {R}] -> int
  (post (or (< result (- cap 50)) (= result -1))) (f (- cap 50) z))
""")
    assert "SOLVER ERROR" not in out and "p.llmll" in out, out
    assert "body-fallback: c" in out or "REFUTED (liquid-fixpoint): c" in out, out


def test_nr6_payload_function_parameter_same_type_verified(tmp_path):
    rc, out = _verify(tmp_path, f"""(def-shell c [cap: int g: (fn [{R}] -> int) z: {R}] -> int
  (post true) (g z))
""")
    assert rc == 0 and "p.llmll \u2014 SAFE (liquid-fixpoint)\n" in out, out
