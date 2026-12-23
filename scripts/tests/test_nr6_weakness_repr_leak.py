"""NAME-RESOLVE-1 release 1, step-6 adversary F3 (REPR-LEAK-WEAKNESS):
`verify --weakness-check` prints a contract with Haskell `show` (app/Main.hs,
checkWeaknessCandidate), so the builtin node's constructors reach the user."""
import os
import re
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")
LEAK = re.compile(r"EPrim|PSource|PrimSrc|FormOp|FormApp|FormVar|EOp |EVar |ELit ")


@pytest.mark.parametrize("pre", [[], ["--json"]], ids=["text", "json"])
def test_nr6_weakness_check_no_repr_leak(tmp_path, pre):
    (tmp_path / "w.llmll").write_text(
        "(def-shell f [k: int] -> int (pre (>= k 0)) (post (>= result 0)) (+ k 1))\n")
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + pre + ["verify", "--weakness-check", "w.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=600)
    out = p.stdout + p.stderr
    assert "Spec weakness detected" in out, out
    assert "(>= result 0)" in out, out
    assert not LEAK.search(out), out
