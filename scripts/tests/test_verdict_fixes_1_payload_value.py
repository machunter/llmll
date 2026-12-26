"""VERDICT-FIXES-1 step 3, sixth re-check: a goal that needs the payload of an ill-sorted match link."""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

FIX = Path(__file__).resolve().parent / "fixtures" / "verdict_fixes_1"


# Finding N1b: the link `r = ok (ok_0 r)` does not mention the payload binder, so a goal
# that needs its value is refuted. A proof or a fallback is accepted, a refutation is not.
@pytest.mark.parametrize("name", [
    "adv7_payload_tag", "adv7_payload_eq_box", "adv7_payload_err_tag", "adv7_payload_pair"])
def test_correct_code_that_reads_an_ill_sorted_payload_is_not_refuted(tmp_path, name):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", f"{name}.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=60)
    out = p.stdout + p.stderr
    assert p.returncode == 0 and "REFUTED" not in out, out
