"""AoC B5 step 9 adversary: LAMBDA-MATCH-1, a twin of LAMBDA-BODY-OBLIG-1 /
LAMBDA-HOLE-1.

The list arms (list-map, list-filter, list-sort-by) never translate their
function argument; `mentionsPartialBuiltin` is the only guard that makes a
lambda whose run can stop fall back. It knows partial builtins and holes,
but not a `match` whose arms do not cover every value (an int, bool or
string literal pattern with no catch-all arm). The type checker accepts such
a match, the codegen compiles it to `error "non-exhaustive match"`, and the
same match written directly in a body falls back (`match-arm-shape`). Inside
a lambda argument it was skipped, so the function got a clean ✅ proof and
passed --strict-verified-core, while the built program aborts on [0 1].
v0.48.0 (base a57b9937) falls back on every fixture here.

Copy the fixtures to scripts/tests/fixtures/aoc_b5_lambda_match/.
"""
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "llmll")
FIX = Path(__file__).parent / "fixtures" / "aoc_b5_lambda_match"
CASES = ["lam_match_int_map", "lam_match_bool_map", "lam_match_str_map",
         "lam_match_int_filter", "lam_match_int_sortby",
         "lam_match_nested_let_map"]

pytestmark = pytest.mark.skipif(shutil.which(LLMLL) is None and not Path(LLMLL).exists(),
                                reason="LLMLL_BIN not available")


def _run(*args, **kw):
    return subprocess.run([LLMLL, *args], capture_output=True, text=True,
                          timeout=300, **kw)


@pytest.mark.parametrize("name", CASES)
def test_lambda_match_1_not_clean_proof(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    src.write_text((FIX / f"{name}.llmll").read_text())
    r = _run("verify", str(src))
    out = r.stdout + r.stderr
    assert not re.search(r"^\s*body-faithful:", out, re.M), out
    assert "✅" not in out, out


@pytest.mark.parametrize("name", CASES)
def test_lambda_match_1_strict_core_fails(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    src.write_text((FIX / f"{name}.llmll").read_text())
    r = _run("verify", "--strict-verified-core", str(src))
    assert r.returncode != 0, r.stdout + r.stderr


def test_lambda_match_1_run_aborts_and_is_not_proved(tmp_path):
    """Differential execution: the program aborts at run time, so the
    verifier must not report its function proved."""
    src = tmp_path / "run_lam_match.llmll"
    src.write_text((FIX / "run_lam_match.llmll").read_text())
    run = _run("run", str(src), input="\n", cwd=tmp_path)
    assert "non-exhaustive match" in (run.stdout + run.stderr), run.stdout + run.stderr
    v = _run("verify", "--strict-verified-core", str(src), cwd=tmp_path)
    assert v.returncode != 0, v.stdout + v.stderr
    assert "✅" not in v.stdout + v.stderr
