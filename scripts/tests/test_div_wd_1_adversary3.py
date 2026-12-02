"""DIV-POST-WD-EVIDENCE-1, soundness adversary attempt 3.

C1: a local function that carries the qualified name of a proved import
(`(def-shell cq.cq ...)` next to `(import cq)`) must not inherit the import's
proved status. On da9ea421 k was verified (exit 0) though its body returns 0
against (post (= result 99)); on 0.43.1 (and on the mutant that always assumes
d /= 0) k is refuted.

AST-NAME-DOT-1 (plan amendment 2026-12-01, user decision): both parsers now
refuse a dot in a binder name, so the witness is refused at parse with kind
invalid-name and never reaches the verifier or the run time. The emitter's
entry-name subtraction stays as belt-and-braces; hspec DW-A3-1 pins it on an
AST built without the parser.
"""

from __future__ import annotations

import json
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
FIXTURES = REPO_ROOT / "scripts" / "tests" / "fixtures" / "div_wd_1"

pytestmark = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(
        shutil.which("liquid-fixpoint") is None and shutil.which("fixpoint") is None,
        reason="needs liquid-fixpoint on PATH",
    ),
]


def _run(cwd: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args), cwd=str(cwd),
                          capture_output=True, text=True, timeout=600)


def _last_json(stdout: str) -> dict:
    return json.loads([ln for ln in stdout.splitlines() if ln.strip()][-1])


def test_dwa3_local_def_with_a_proved_import_name_is_not_proved(tmp_path: Path) -> None:
    for f in ("cq.llmll", "sh3.llmll", "sh3_run.llmll"):
        shutil.copy(FIXTURES / f, tmp_path / f)
    assert _run(tmp_path, "--json", "verify", "cq.llmll").returncode == 0
    p = _run(tmp_path, "--json", "verify", "--trust-report", "sh3.llmll")
    doc = _last_json(p.stdout)
    verified = "k" in (doc.get("body_faithful") or []) and doc.get("solver_verdict") == "safe"
    assert not verified, p.stdout[-3000:]
    assert p.returncode != 0, p.stdout[-3000:]
    # AST-NAME-DOT-1: the refusal is the parse refusal of the dotted local name.
    assert doc.get("kind") == "invalid-name", p.stdout[-3000:]
    assert "function name 'cq.cq'" in doc.get("message", ""), p.stdout[-3000:]
    assert not (tmp_path / "sh3.llmll.verified.json").exists()
    # The run cannot start either: the program is refused before it is built.
    t = _run(tmp_path, "test", "sh3_run.llmll")
    assert t.returncode != 0, t.stdout[-2000:]
    assert "invalid-name: function name 'cq.cq'" in t.stdout + t.stderr, (t.stdout + t.stderr)[-2000:]
