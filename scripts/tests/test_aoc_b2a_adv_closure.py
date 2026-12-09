"""AoC B2a adversary (step 5): FQ-CTOR-SYM-COLLIDE-1 closure under field sorts.

`cs_nested` declares W (a field of the colliding T) but no function uses W,
so removing the closure in `dataTouch` (`closed = seed`) leaves every existing
cell green: liquid-fixpoint accepts `data W` with a field of the undeclared
sort T and still answers SAFE. These cells make a function USE W, so the
closure is the only thing that routes it (W-FQ-NAME-COLLIDE, fallback).

Kills mutant M01 (closed = seed): there `g` is body-faithful, W stays in the
.fq with a field of sort T, and no W-FQ-NAME-COLLIDE line names `g`.
Gated on LLMLL_BIN.
"""

import os
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TD = "(type T (| Mu-a int) (| Mu_a int) (| Cc))\n"
W = "(type W (| Wr T) (| Wn int))\n"
U = "(def-shell u [n: int] -> int (post (>= result n)) (+ n 0))\n"
UB = "(def-shell u [n: int] -> int (post (> result n)) (+ n 0))\n"
G = "(def-shell g [w: W] -> W (post (= result w)) w)\n"


def _verify(tmp_path: Path, src: str):
    p = tmp_path / "m.llmll"
    p.write_text(src)
    fq = tmp_path / "m.fq"
    r = subprocess.run([os.environ["LLMLL_BIN"], "verify", "m.llmll", "-o", str(fq)],
                       cwd=tmp_path, capture_output=True, text=True, timeout=300)
    return r.returncode, r.stdout + r.stderr, (fq.read_text() if fq.exists() else "")


def _line(out, prefix):
    for l in out.splitlines():
        if l.strip().startswith(prefix):
            return l.split(":", 1)[1]
    return ""


def test_b2a_adv_cs_nested_used_falls_back(tmp_path):
    code, out, fq = _verify(tmp_path, TD + W + G + U)
    assert code == 0, out
    assert "SOLVER ERROR" not in out, out
    assert "g" in _line(out, "body-fallback:").replace(",", " ").split(), out
    assert "u" in _line(out, "body-faithful:").replace(",", " ").split(), out
    assert any("W-FQ-NAME-COLLIDE: 'g'" in l for l in out.splitlines()), out
    assert "assumed, not proved: g" in out, out
    # W holds T, so W leaves the file with T
    assert "data W" not in fq and "data T" not in fq, fq


def test_b2a_adv_cs_nested_used_bad_still_refuted(tmp_path):
    code, out, fq = _verify(tmp_path, TD + W + G + UB)
    assert code == 1, out
    assert "— REFUTED" in out and "SOLVER ERROR" not in out, out
    assert "g" in _line(out, "body-fallback:").replace(",", " ").split(), out
