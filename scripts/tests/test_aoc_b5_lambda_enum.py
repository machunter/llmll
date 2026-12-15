"""AoC B5 step 9 adversary (attempt 3): LAMBDA-ENUM-1, a twin of LAMBDA-MATCH-1.

`fnArgMayStop` (FixpointEmit.hs) reads the lambda AFTER `desugarCtorValues`
has lowered a nullary-constructor match to an if-chain whose LAST arm is the
bare else ("exhaustiveness is enforced by the type checker"). The type checker
does not enforce it when the scrutinee's type is unknown (a call to a `def`
with no return annotation, or a let-bound value of one), so a match that
misses a constructor reaches the guard as a total `if` and the list arm keeps
its length lemma. The function gets ✅ and passes --strict-verified-core; the
built program aborts with `non-exhaustive match`. v0.48.0 (base a57b9937)
falls back on every fixture here.

Copy the fixtures to scripts/tests/fixtures/aoc_b5_lambda_enum/.
"""
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "llmll")
FIX = Path(__file__).parent / "fixtures" / "aoc_b5_lambda_enum"
CASES = ["lam_enum_map", "lam_enum_filter", "lam_enum_sortby",
         "lam_enum_let_map", "lam_enum_single_arm"]
# the function under test in each fixture (mk is a helper and stays faithful)
FN = {"lam_enum_map": "lem", "lam_enum_filter": "lef", "lam_enum_sortby": "les",
      "lam_enum_let_map": "lel", "lam_enum_single_arm": "le1"}

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="needs LLMLL_BIN and the solver")


def _run(*args, **kw):
    return subprocess.run([LLMLL, *args], capture_output=True, text=True,
                          timeout=300, **kw)


@pytest.mark.parametrize("name", CASES)
def test_lambda_enum_1_not_clean_proof(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    r = _run("verify", str(src))
    out = r.stdout + r.stderr
    faithful = re.search(r"^\s*body-faithful:(.*)$", out, re.M)
    assert not (faithful and re.search(rf"\b{FN[name]}\b", faithful.group(1))), out
    assert "✅" not in out, out


@pytest.mark.parametrize("name", CASES)
def test_lambda_enum_1_strict_core_fails(name, tmp_path):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    r = _run("verify", "--strict-verified-core", str(src))
    assert r.returncode != 0, r.stdout + r.stderr


def test_lambda_enum_1_run_aborts_and_is_not_proved(tmp_path):
    src = tmp_path / "run_lam_enum_map.llmll"
    shutil.copy(FIX / "run_lam_enum_map.llmll", src)
    run = _run("run", str(src), input="\n", cwd=tmp_path)
    assert "non-exhaustive match" in run.stdout + run.stderr, run.stdout + run.stderr
    v = _run("verify", "--strict-verified-core", str(src), cwd=tmp_path)
    assert v.returncode != 0, v.stdout + v.stderr
    assert "✅" not in v.stdout + v.stderr
