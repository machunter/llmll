"""AoC B5 step 9 adversary (attempt 3): one cell per conjunct of the
`fnArgMayStop` allow-list that no test pinned. Each fixture puts a construct
that may stop (a division by a free d, a refutable let pattern, a literal
payload pattern) under one allow-list rule (an application argument, an if,
a pair, a let right side, a match scrutinee, a catch-all arm body, a pair
pattern with a literal, a Success payload literal). Dropping that one
conjunct of the guard makes the fixture verify ✅ (mutants M3 M6 M7 M9 M10
M12 M14 M17 M22 in the adversary report); the unmutated change falls back.

Copy the fixtures to scripts/tests/fixtures/aoc_b5_lambda_allowlist/.
"""
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "llmll")
FIX = Path(__file__).parent / "fixtures" / "aoc_b5_lambda_allowlist"
CASES = ["lam_app_arg", "lam_if", "lam_pair", "lam_refutable_let",
         "lam_let_rhs", "lam_scrut", "lam_arm", "lam_pair_lit_let",
         "lam_success_lit"]

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="needs LLMLL_BIN and the solver")


def _run(*args):
    return subprocess.run([LLMLL, *args], capture_output=True, text=True,
                          timeout=300)


@pytest.mark.parametrize("name", CASES)
def test_lambda_allowlist_conjunct_not_clean_proof(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    r = _run("verify", str(src))
    out = r.stdout + r.stderr
    assert not re.search(r"^\s*body-faithful:.*\blm\b", out, re.M), out
    assert "✅" not in out, out


@pytest.mark.parametrize("name", CASES)
def test_lambda_allowlist_conjunct_strict_core_fails(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    r = _run("verify", "--strict-verified-core", str(src))
    assert r.returncode != 0, r.stdout + r.stderr
