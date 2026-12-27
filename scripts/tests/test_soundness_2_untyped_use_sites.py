"""SOUNDNESS-2 step 3 re-check, findings R2 and R3: two arms of `Specialize.stmtUses`
that no test reached. `good` gives `c` a copy at int; the use of `c` on strings has none.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

G = ("(def-shell c :type-params [a] [x: a] -> bool (pre false) (post (= result true)) true)\n"
     "(def-shell good [n: int] -> bool (pre false) (post (= result true)) (c n))\n")
USE = '(list-length (list-filter (list-append (list-empty) "a") c))'
SITES = {
    "R2-top-level-expression": USE,
    "R3-post": f"(def-shell go [n: int] -> int (post (= {USE} 1)) n)",
    "R3-pre": f"(def-shell go [n: int] -> int (pre (= {USE} 1)) (post (= result n)) n)",
}


@pytest.mark.parametrize("site", list(SITES))
def test_a_use_by_name_at_an_unknown_type_is_reported_from_every_site(tmp_path, site):
    (tmp_path / "p.llmll").write_text(G + SITES[site] + "\n", encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "--strict-verified-core", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=60)
    text = p.stdout + p.stderr
    assert p.returncode == 1 and "a use of c in this file has no known type" in text, text
