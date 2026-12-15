"""PRE-EXISTING (v0.48.0 too), ENUM-MATCH-EXHAUST-1: a match on a call to a
`def` with no return annotation, missing a constructor, is lowered by
`desugarCtorValues` (nullary) or `classifyNArmAdtArms` (payload) with the
last arm as the else, on the type checker's promise of exhaustiveness that
`TypeCheck.checkExhaustive` does not keep for an unknown scrutinee type. The
function verifies ✅ and passes --strict-verified-core; the run aborts with
`non-exhaustive match`. Fixed in AoC B5 step 9 (operator amendment 11): an
incomplete match is no longer lowered, so the function falls back and the
strict core fails.

Copy the fixtures to scripts/tests/fixtures/enum_match_exhaust/.
"""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "llmll")
FIX = Path(__file__).parent / "fixtures" / "enum_match_exhaust"

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="needs LLMLL_BIN and the solver")


def _run(*args, **kw):
    return subprocess.run([LLMLL, *args], capture_output=True, text=True,
                          timeout=300, **kw)


@pytest.mark.parametrize("name", ["run_body_enum_direct", "run_body_payload_direct"])
def test_enum_match_exhaust_1_run_aborts(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    run = _run("run", str(src), input="\n", cwd=tmp_path)
    assert "non-exhaustive match" in run.stdout + run.stderr


@pytest.mark.parametrize("name", ["body_enum_direct", "body_payload_direct"])
def test_enum_match_exhaust_1_strict_core_fails(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    r = _run("verify", "--strict-verified-core", str(src))
    assert r.returncode != 0, r.stdout + r.stderr
