"""Recheck of LAMBDA-BYTES-LEN-1 step 4 (attempt 3), finding R1.

A warning emitted while typing a lambda body (`n1 > n0` in inferExpr ELambda
counts warnings, not only errors) makes a USED unannotated parameter inert, so
the step 2 guard is skipped and the A1 class reopens. The base (ade224a3)
refuses both programs at check.
"""
import os, shutil, subprocess
from pathlib import Path
import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

BIN = os.environ.get("LLMLL_BIN", "llmll")
FIX = Path(__file__).parent / "fixtures" / "lambda_bytes_len_1"


def _cli(cwd, *args, stdin=None):
    p = subprocess.run([BIN, *args], cwd=cwd, input=stdin, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


@pytest.mark.parametrize("name", ["r1_await_wrap", "r1_trustgap_wrap"])
def test_r1_warning_in_body_keeps_guard(tmp_path, name):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    if name == "r1_trustgap_wrap":
        shutil.copy(FIX / "r1_tg_lib.llmll", tmp_path)
        _cli(tmp_path, "verify", "r1_tg_lib.llmll")  # sidecar -> asserted -> trust-gap warning
    rc, out = _cli(tmp_path, "check", f"{name}.llmll")
    assert rc == 1, out
    assert "expected bytes[16], got a value with no declared type" in out, out


def test_r1_trustgap_never_runs_wrapped(tmp_path):
    for f in ("r1_tg_lib.llmll", "r1_trustgap_wrap.llmll"):
        shutil.copy(FIX / f, tmp_path)
    _cli(tmp_path, "verify", "r1_tg_lib.llmll")
    rc, out = _cli(tmp_path, "verify", "r1_trustgap_wrap.llmll")
    assert "\u2705" not in out, out
    rc, out = _cli(tmp_path, "run", "r1_trustgap_wrap.llmll", stdin="x\n")
    assert "WRAPPED-true" not in out, out
