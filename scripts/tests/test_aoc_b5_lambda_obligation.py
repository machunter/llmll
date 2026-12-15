"""AoC B5 adversary (step 3, attempt 3): LAMBDA-BODY-OBLIG-1.

A list arm with a function argument (list-map, list-filter, list-sort-by)
translates since LIST-LEN-AXIOM-1 and never translates a lambda argument's
body. A partial builtin inside that body (/, mod, bytes-get) would lose its
call-pre obligation with no 'call-pre unchecked' mark, so the arm falls back
on such an argument. Each fixture's lambda needs a precondition the function
does not establish, so the verdict must not be a clean proof: the obligation
must be refuted, or the call marked unchecked / the body fall back (strict
gate fails).
"""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

FIX = Path(__file__).parent / "fixtures" / "aoc_b5_lambda"
CASES = ["lam_div_map", "lam_div_filter", "lam_div_sortby", "lam_mod_map",
         "lam_bget_map", "lam_div_map_range"]

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="needs LLMLL_BIN and the solver")


def _verify(tmp_path, name, *flags):
    src = tmp_path / f"{name}.llmll"
    shutil.copy(FIX / f"{name}.llmll", src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "verify", *flags, src.name],
                       cwd=tmp_path, capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", CASES)
def test_lambda_body_oblig_1_not_clean_proof(tmp_path, name):
    rc, out = _verify(tmp_path, name)
    assert "✅" not in out, out
    assert ("REFUTED" in out or "call-pre unchecked" in out
            or "assumed, not proved" in out), out


@pytest.mark.parametrize("name", CASES)
def test_lambda_body_oblig_1_strict_core_fails(tmp_path, name):
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc != 0, out
