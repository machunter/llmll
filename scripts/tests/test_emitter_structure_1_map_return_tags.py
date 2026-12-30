"""EMITTER-STRUCTURE-1, soundness adversary ADV-ES1C-S4-2: the clause tags of the map-return chain.

`FixpointEmit` builds the clause tags of a map-returning body at its own sites,
apart from the general path. Two of them had no test: the callee named by a
call's precondition (`MRCall`), and the arm named by a refuted body post. A
swapped arm or a wrong callee name keeps the verdict and misdirects the reader.
"""

from __future__ import annotations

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

SIG = "[m: map[int,int] a: int] -> map[int,int]"
POST = "(post (map-has result a))"


def _verify(tmp_path: Path, src: str) -> str:
    (tmp_path / "p.llmll").write_text(src)
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    out = p.stdout + p.stderr
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out
    return out


@pytest.mark.parametrize("body,arm,other", [
    ("(if (> a 9) m (map-put m a 1))", "then", "else"),
    ("(if (> a 9) (map-put m a 1) m)", "else", "then"),
])
def test_adv_es1c_s4_2_map_return_refutation_names_the_failing_arm(tmp_path: Path, body: str, arm: str, other: str) -> None:
    out = _verify(tmp_path, f"(def-shell f {SIG} {POST} {body})\n")
    assert f"body verification of 'f' failed ({arm}-branch does not satisfy postcondition)" in out, out
    assert f"({other}-branch" not in out, out


@pytest.mark.parametrize("body", ["(map-put (needm m a) a 2)", "(let [[q (needm m a)]] (map-put q a 2))"])
def test_adv_es1c_s4_2_map_return_call_pre_names_the_callee(tmp_path: Path, body: str) -> None:
    out = _verify(
        tmp_path,
        f"(def-shell needm {SIG} (pre (map-has m a)) {POST} (map-put m a 1))\n"
        f"(def-shell f {SIG} {POST} {body})\n",
    )
    assert "call-site precondition of 'needm' not satisfied in 'f'" in out, out
