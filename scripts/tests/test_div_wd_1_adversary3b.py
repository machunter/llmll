"""DIV-POST-WD-EVIDENCE-1, soundness adversary attempt 3 (second report).

A3-C2: the C1 fix removes from the proved-callee set only the names the ENTRY
module defines. An imported module (direct or transitive) that defines a local
`def-shell cq.cq` put the bare key "cq.cq" into the emitter's ContractEnv
(seedImportedContracts is dual-keyed, and Map.unions is left-biased in module
order), so the call `cq.cq` resolved to that asserted local function while
"cq.cq" was still in the proved set. k then assumed (0 - u) >= 1 beside its pre
u >= 1 and was verified, though its body returns 0 against (post (= result 99)).

A3-P1 (pre-existing on 0.43.1): the same collision with a plainly false local
post (= 1 0); the call cq.cq assumed it, and k was verified on 0.43.1 too.

AST-NAME-DOT-1 (plan amendment 2026-12-01, user decision): both parsers refuse
a dot in a binder name. The colliding modules (ab, ac) are refused at parse
with kind invalid-name, so no entry that imports them, directly or through am,
can be verified, and no run can start. These cells pin that refusal.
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


def _assert_dot_refusal(p: subprocess.CompletedProcess, module: str) -> None:
    doc = _last_json(p.stdout)
    verified = "k" in (doc.get("body_faithful") or []) and doc.get("solver_verdict") == "safe"
    assert not verified, p.stdout[-3000:]
    assert p.returncode != 0, p.stdout[-3000:]
    assert doc.get("kind") == "invalid-name", p.stdout[-3000:]
    assert doc.get("file") == module, p.stdout[-3000:]
    assert "function name 'cq.cq'" in doc.get("message", ""), p.stdout[-3000:]


@pytest.mark.parametrize("entry", ["ad", "ae"])
def test_dwa3b_imported_local_with_a_proved_import_name_is_not_proved(tmp_path: Path, entry: str) -> None:
    for f in ("cq.llmll", "ab.llmll", "am.llmll", "ad.llmll", "ae.llmll", "ae_run.llmll"):
        shutil.copy(FIXTURES / f, tmp_path / f)
    assert _run(tmp_path, "--json", "verify", "cq.llmll").returncode == 0
    p = _run(tmp_path, "--json", "verify", "--trust-report", entry + ".llmll")
    _assert_dot_refusal(p, "ab.llmll")
    assert not (tmp_path / (entry + ".llmll.verified.json")).exists()


def test_dwa3b_run_confirms_k_breaks_its_post(tmp_path: Path) -> None:
    """Was a run-time replay (ae.k 1 returns 0, not 99). The program is now
    refused at parse, so the run does not start."""
    for f in ("cq.llmll", "ab.llmll", "am.llmll", "ae.llmll", "ae_run.llmll"):
        shutil.copy(FIXTURES / f, tmp_path / f)
    t = _run(tmp_path, "test", "ae_run.llmll")
    assert t.returncode != 0, t.stdout[-2000:]
    assert "invalid-name: function name 'cq.cq'" in t.stdout + t.stderr, (t.stdout + t.stderr)[-2000:]


def test_dwa3p1_imported_local_shadowing_a_qualified_import_is_not_assumed(tmp_path: Path) -> None:
    """A3-P1 (pre-existing on 0.43.1): the call cq.cq must not assume the post of
    a different module's local function that happens to carry the text "cq.cq".
    Failed on 0.43.1 and on 441740a0; with AST-NAME-DOT-1 the colliding module
    ac is refused at parse."""
    for f in ("cq.llmll", "ac.llmll", "af.llmll"):
        shutil.copy(FIXTURES / f, tmp_path / f)
    assert _run(tmp_path, "--json", "verify", "cq.llmll").returncode == 0
    p = _run(tmp_path, "--json", "verify", "--trust-report", "af.llmll")
    _assert_dot_refusal(p, "ac.llmll")
    assert not (tmp_path / "af.llmll.verified.json").exists()


@pytest.mark.parametrize("module", ["ab", "ac"])
def test_dwa3b_dotted_local_module_is_refused_at_parse(tmp_path: Path, module: str) -> None:
    """AST-NAME-DOT-1: the colliding module itself is refused, with no sidecar,
    so its contract cannot enter any importer's contract table from the cache."""
    shutil.copy(FIXTURES / (module + ".llmll"), tmp_path / (module + ".llmll"))
    p = _run(tmp_path, "--json", "verify", module + ".llmll")
    assert p.returncode != 0, p.stdout[-3000:]
    doc = _last_json(p.stdout)
    assert doc.get("kind") == "invalid-name", p.stdout[-3000:]
    assert not (tmp_path / (module + ".llmll.verified.json")).exists()
