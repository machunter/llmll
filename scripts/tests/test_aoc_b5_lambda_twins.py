"""AoC B5 step 3 re-check (attempt 4): twins of LAMBDA-BODY-OBLIG-1.

- fnval_*: a partial builtin passed BY NAME as the function argument of
  list-map ((list-map xs string-from-code), (list-map xs unwrap)). Kills the
  mutant that drops the EVar guard in the list arm's argTerm (LAFn, EVar):
  that mutant gives a clean proof and passes --strict-verified-core.
- lam_hole_*: an unresolved hole inside a lambda argument. A hole anywhere else
  makes the body fall back; inside a lambda it is skipped
  (mentionsPartialBuiltin (EHole _) = False) and the function gets a clean
  proof, though codegen deep-forces the result (llmll_full) into
  error "hole: todo". LAMBDA-HOLE-1.

Copy the fixtures to scripts/tests/fixtures/aoc_b5_lambda_twins/.
"""
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "llmll")

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="needs LLMLL_BIN and the solver")
FIX = Path(__file__).parent / "fixtures" / "aoc_b5_lambda_twins"
CASES = ["fnval_string_from_code_map", "fnval_unwrap_map",
         "lam_hole_map", "lam_hole_filter"]


def _run(*args):
    return subprocess.run([LLMLL, *args], capture_output=True, text=True,
                          timeout=300)


@pytest.mark.parametrize("name", CASES)
def test_lambda_twin_not_clean_proof(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    src.write_text((FIX / f"{name}.llmll").read_text())
    r = _run("verify", str(src))
    out = r.stdout + r.stderr
    assert not re.search(r"^\s*body-faithful:", out, re.M), out
    assert "✅" not in out, out


@pytest.mark.parametrize("name", CASES)
def test_lambda_twin_strict_core_fails(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    src.write_text((FIX / f"{name}.llmll").read_text())
    r = _run("verify", "--strict-verified-core", str(src))
    assert r.returncode != 0, r.stdout + r.stderr
