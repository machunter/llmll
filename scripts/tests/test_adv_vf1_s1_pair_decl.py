"""VERDICT-FIXES-1 step 1, adversary finding ADV-VF1S1-PAIR-DECL.

`moduleUsesPairs` decides if the `.fq` file declares `data Pair2`. It reads the
bodies before `lowerPatternLets`, and it does not see a pair pattern. When the
only pair in the module is a pattern over a call to a function parameter, the
lowered body names `pair2_0` with no declaration, and the solver stops: nothing
in the file is proved. The same body with `first` is proved.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

GOOD = "(def-shell good [n: int] -> int (post (= result n)) n)\n"
HEAD = "(def-shell f [x: int g: (fn [int] -> (int, int))] -> int (post (>= result 0)) "


@pytest.mark.parametrize("body", [
    "(let [((pair a b) (g x))] (if (> a 0) a 0)))",
    "(let [(t (g x)) (a (first t))] (if (> a 0) a 0)))",
], ids=["pattern", "first_twin"])
def test_adv_vf1s1_pair_decl_for_a_pattern_over_a_function_parameter(tmp_path, body):
    (tmp_path / "p.llmll").write_text(GOOD + HEAD + body + "\n")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=20)
    out = p.stdout + p.stderr
    assert "SOLVER ERROR" not in out, out
    assert p.returncode == 0 and "✅ p.llmll — SAFE" in out, out
