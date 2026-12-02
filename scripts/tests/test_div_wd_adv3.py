"""DIV-WD-REFUTE-LOST-1 (step 2), soundness adversary round 3.

The fix pass drops a failing refute-only id that carries a mark before the
verdict rule runs (AbstractionVerdict.applyAbstractionVerdict, `silent`). Only
the abstraction disjunct was pinned (test_adv1, ADV-U1). These cells pin the
other three:

* S2: the callee-post-unassumed disjunct. Without it, cpm.u1 is refuted, but
  the run passes ff's pre (pos-only always returns >= 1): a false refutation.
* S3: the product-mark disjunct. Without it, pz.z1 is refuted, but the run
  passes vfo.f's pre (u * v >= 9 when u + v >= 10): a false refutation.
* S4: the `not cleared` conjunct. With it gone, a product-marked id that the
  native recheck cleared (a validated counterexample) stops refuting: py.z2
  loses its true refutation, while its twin z2c keeps it.

Fixtures in fixtures/div_wd_adv3/.
"""

from __future__ import annotations

import glob
import json
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "div_wd_adv3"
TIMEOUT_S = 600

pytestmark = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(
        shutil.which("liquid-fixpoint") is None and shutil.which("fixpoint") is None,
        reason="needs liquid-fixpoint on PATH",
    ),
    pytest.mark.skipif(shutil.which("z3") is None, reason="needs z3 on PATH"),
]


def _run(cwd: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args), cwd=str(cwd),
                          capture_output=True, text=True, timeout=TIMEOUT_S)


def _last_json(stdout: str) -> dict:
    lines = [ln for ln in stdout.splitlines() if ln.strip()]
    return json.loads(lines[-1])


def _refuted(doc: dict) -> set:
    tr = doc.get("trust_report") or {}
    tr = json.loads(tr) if isinstance(tr, str) else tr
    return set(tr.get("refuted_fns") or [])


def _copy(tmp_path: Path, *names: str) -> None:
    for n in names:
        shutil.copy(FIXTURES / n, tmp_path / n)


def _verify(tmp_path: Path, name: str) -> tuple:
    p = _run(tmp_path, "--json", "verify", "--trust-report", name)
    return p, _last_json(p.stdout)


def _replay(tmp_path: Path, main: str) -> str:
    out = tmp_path / "out"
    b = _run(tmp_path, "build", main, "-o", str(out))
    assert b.returncode == 0, b.stdout[-2000:] + b.stderr[-2000:]
    exes = glob.glob(str(out / ".stack-work" / "install" / "*" / "*" / "*" / "bin" / "*"))
    assert len(exes) == 1, exes
    r = subprocess.run([exes[0]], input="x\n", capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    return r.stdout.strip().splitlines()[0]


def test_adv3_s2_post_unassumed_refute_only_id_does_not_refute(tmp_path: Path) -> None:
    """S2: u1's refute-only id carries the callee-post-unassumed mark; u1 falls back."""
    _copy(tmp_path, "cpm.llmll")
    p, doc = _verify(tmp_path, "cpm.llmll")
    assert "u1" not in _refuted(doc), p.stdout[-3000:]
    assert "u1" in (doc.get("body_fallback") or []), p.stdout[-3000:]
    assert doc.get("solver_verdict") == "safe", p.stdout[-3000:]
    assert p.returncode == 0, p.stdout[-3000:]


def test_adv3_s2_replay_u1_passes_the_callee_pre(tmp_path: Path) -> None:
    """S2 replay: u1 0 and u1 -5 both return 1, so a refutation of u1 is false."""
    _copy(tmp_path, "cpm.llmll", "cpm_main.llmll")
    assert _run(tmp_path, "verify", "cpm.llmll").returncode == 0
    assert _replay(tmp_path, "cpm_main.llmll") == "2"


def test_adv3_s3_product_marked_refute_only_id_does_not_refute(tmp_path: Path) -> None:
    """S3: z1's refute-only id is product-marked and not cleared; z1 falls back."""
    _copy(tmp_path, "vfo.llmll", "pz.llmll")
    assert _run(tmp_path, "verify", "vfo.llmll").returncode == 0
    p, doc = _verify(tmp_path, "pz.llmll")
    assert "z1" not in _refuted(doc), p.stdout[-3000:]
    assert "z1c" not in _refuted(doc), p.stdout[-3000:]
    assert "z1" in (doc.get("body_fallback") or []), p.stdout[-3000:]
    assert p.returncode == 0, p.stdout[-3000:]


def test_adv3_s3_replay_z1_passes_the_callee_pre(tmp_path: Path) -> None:
    """S3 replay: z1 at u = 1, v = 9 (the product minimum) and at 5, 5 returns 1."""
    _copy(tmp_path, "vfo.llmll", "pz.llmll", "pz_main.llmll")
    assert _run(tmp_path, "verify", "vfo.llmll").returncode == 0
    assert _replay(tmp_path, "pz_main.llmll") == "2"


def test_adv3_s4_cleared_product_marked_refute_only_id_refutes(tmp_path: Path) -> None:
    """S4: the recheck validated the counterexample u = v = 1, so z2 is refuted with z2c."""
    _copy(tmp_path, "vfo.llmll", "py.llmll")
    assert _run(tmp_path, "verify", "vfo.llmll").returncode == 0
    p, doc = _verify(tmp_path, "py.llmll")
    assert {"z2", "z2c"} <= _refuted(doc), p.stdout[-3000:]
    assert p.returncode == 1, p.stdout[-3000:]
