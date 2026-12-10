"""AoC B2b step 9 full adversary (attempt 1, snapshot 2d65f7eb), finding
M-RESPV (MEDIUM, test gap): the Response fact refinements are marked for
constructor references with their binder bound
(FixpointEmit `respRefs = ... markCtorRefs ctorSet (Set.singleton xb) p`,
UPPER-BINDER-VERIFY-1). Every fact's binder is `v` (RespFact fact table), and
a constructor may be spelled `v` (the checker accepts lowercase constructors).
Mutant m7 (`Set.singleton xb` -> `Set.empty`) survives every existing test,
and turns this program from SAFE into a false REFUTED of ran-step: the fact
`v >= 100` is read as a statement about the constructor `v`.

Fails on m7 (REFUTED: ran-step); passes on the change (SAFE, as the plain
RESP-FACT-1 witness).

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL_BIN = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL_BIN, reason="LLMLL_BIN not set")

FIX = Path(__file__).parent / "fixtures" / "aoc_b2b_adv9"


def test_adv9_respfact_ctor_named_v_keeps_fact(tmp_path):
    shutil.copy(FIX / "respfact_ctor_v.llmll", tmp_path / "w.llmll")
    r = subprocess.run([LLMLL_BIN, "verify", "w.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    assert "REFUTED" not in out and "SOLVER ERROR" not in out, out
    assert "— SAFE" in out, out
    assert "ran-step" not in [ln for ln in out.splitlines() if "body-fallback" in ln], out
