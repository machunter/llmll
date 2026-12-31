"""EMITTER-STRUCTURE-1: a post over map components that nothing declares sends
the function to fallback before `emitBodyPost` writes anything."""
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(shutil.which("fixpoint") is None, reason="needs fixpoint on PATH"),
]

# `mke` has no declared result, so the sort of its value is not a map's, and
# the post of `usem` reads `result$has`, which no binder declares.
SRC = """(def-shell mke [k: int] (map-empty))
(def-shell usem [k: int] -> map[int,int] (post (map-has result k)) (mke k))
(def ok1 [x: int] -> int (post (= result x)) x)
"""


def test_adv_es1d_s7_unbound_map_result_emits_no_body_post(tmp_path: Path) -> None:
    """ADV-ES1D-S7-2: fails when the driver calls `emitBodyPost` in spite of
    `unboundMapResult`. The free-name filter then withdraws the constraint, so
    the verdict is the same, but with a W-FQ-FREEVAR warning and binders and a
    constraint id that belong to nothing."""
    (tmp_path / "u.llmll").write_text(SRC)
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "u.llmll", "--fq-out", "u.fq"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    out = p.stdout + p.stderr
    assert p.returncode == 0, out
    assert "map-result-components-unbound" in out, out
    assert "1 assumed, not proved: usem" in out, out
    assert "W-FQ-FREEVAR" not in out, out
    # The one constraint is that of `ok1`, and it has the first id.
    fq = (tmp_path / "u.fq").read_text()
    assert [ln.strip() for ln in fq.splitlines() if ln.strip().startswith("id ")] == ["id 0"], fq
