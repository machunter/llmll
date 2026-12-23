"""NAME-RESOLVE-1 step 6, Amendment 8 F3 (REPR-LEAK-WEAKNESS), its `llmll test`
twin: a counterexample whose value is not a literal was printed with Haskell
`show` (PBT.formatExpr), e.g. `p = EPair (ELit (LitInt 0)) (ELit (LitInt 1))`."""
import os
import re
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")


def test_nr6_pair_counterexample_no_repr_leak(tmp_path):
    (tmp_path / "p.llmll").write_text(
        "(def-shell f [p: (int, int)] -> int (post true) (first p))\n"
        '(check "x" (for-all [p: (int, int)] (> (f p) 1000000)))\n')
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["test", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=600)
    out = p.stdout + p.stderr
    assert re.search(r"counterexample: p = \(pair -?\d+ -?\d+\)", out), out
    assert not re.search(r"EPair|ELit|LitInt", out), out
