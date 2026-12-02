"""DIV-WD-REFUTE-LOST-1 (step 2), soundness adversary round 1.

* ADV-1 (HIGH, false refutation): a refute-only id that carries the
  abstraction mark refuted a fallback function, because the verdict layer
  reads the mark only for body-faithful functions.
* ADV-2: a ground-true refute-only prefix (1 >= 1) crashed the solver for the
  whole file.
* ADV-3 (mutant F1): the caller-side call-pre filter is untested.

The fix: the verdict layer drops a failing refute-only id that carries a mark
(abstraction, callee post unassumed, uncleared product) before its rule runs,
and the prefix rule drops conjuncts true on their face, keeping no copy when
none is left. Fixtures in fixtures/div_wd_adv/.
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

FIXTURES = Path(__file__).resolve().parent / "fixtures" / "div_wd_adv"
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


def _verify_vfo(tmp_path: Path, *names: str) -> None:
    _copy(tmp_path, "vfo.llmll", *names)
    p = _run(tmp_path, "--json", "verify", "vfo.llmll")
    assert p.returncode == 0, p.stdout[-2000:] + p.stderr[-1000:]


def test_adv1_abstraction_marked_refute_only_id_does_not_refute(tmp_path: Path) -> None:
    """ADV-1: s1 must not be refuted (before the fix: exit 1, refuted_fns ['s1'])."""
    _verify_vfo(tmp_path, "vgs.llmll")
    p = _run(tmp_path, "--json", "verify", "--trust-report", "vgs.llmll")
    doc = _last_json(p.stdout)
    assert "s1" not in _refuted(doc), p.stdout[-3000:]
    assert "s1c" not in _refuted(doc), p.stdout[-3000:]
    assert p.returncode == 0, p.stdout[-3000:]


def test_adv1_replay_s1_keeps_its_contract(tmp_path: Path) -> None:
    """ADV-1 replay: the run passes vfo.f's pre and returns 1."""
    _verify_vfo(tmp_path, "vgs.llmll", "vgs_main.llmll")
    out = tmp_path / "out"
    b = _run(tmp_path, "build", "vgs_main.llmll", "-o", str(out))
    assert b.returncode == 0, b.stdout[-2000:] + b.stderr[-2000:]
    exes = glob.glob(str(out / ".stack-work" / "install" / "*" / "*" / "*" / "bin" / "*"))
    assert len(exes) == 1, exes
    r = subprocess.run([exes[0]], input="x\n", capture_output=True, text=True, timeout=60)
    assert r.returncode == 0, r.stdout + r.stderr
    assert r.stdout.strip().splitlines()[0] == "1", r.stdout


def test_adv2_ground_true_prefix_does_not_crash_the_solver(tmp_path: Path) -> None:
    """ADV-2: before the fix the file stopped with solver_verdict 'error' and t2 lost its proof."""
    _verify_vfo(tmp_path, "vgt.llmll")
    p = _run(tmp_path, "--json", "verify", "--trust-report", "vgt.llmll")
    doc = _last_json(p.stdout)
    assert doc.get("solver_verdict") == "safe", p.stdout[-3000:] + p.stderr[-2000:]
    assert "t1" not in _refuted(doc), p.stdout[-3000:]
    assert "t2" in (doc.get("body_faithful") or []), p.stdout[-3000:]
    assert p.returncode == 0, p.stdout[-3000:]


def test_adv3_refused_post_keeps_no_refute_only_copy(tmp_path: Path) -> None:
    """ADV-3: kills mutant F1 (callPreIds = every id in the table)."""
    _copy(tmp_path, "mp.llmll")
    p = _run(tmp_path, "--json", "verify", "--trust-report", "mp.llmll")
    doc = _last_json(p.stdout)
    assert "k4" in (doc.get("body_fallback") or []), p.stdout[-3000:]
    assert "k4" not in _refuted(doc), p.stdout[-3000:]
