"""AoC 2026 report, batch 3: spec, codegen and verify-headline witnesses.

Rows: SPEC-PRE-1 (SP), UPPER-BINDER-1 (UB), VERIFY-NOVERDICT-HEADLINE-1 (NV),
NOPOST-CALLPRE-HEADLINE-1 (NC), CORE-GATE-LAMBDA-SKIP-1 (CG). Each cell that
reads a witness copies it from scripts/tests/fixtures/aoc2026/ into tmp_path
and runs llmll there, so no sidecar or build output lands in the fixture tree.
The behaviour on main 480a046c (0.44.1) is named in each cell's comment.
"""

import json
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"),
    reason="set LLMLL_BIN to a built llmll",
)

TIMEOUT_S = 300
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "aoc2026"


def _bin() -> list:
    return shlex.split(os.environ["LLMLL_BIN"])


def _out(p: subprocess.CompletedProcess) -> str:
    return p.stdout + p.stderr


# --- SPEC-PRE-1 --------------------------------------------------------------

BYTES_SET_PRE = ("(bytes-set b i v) needs (and (<= 0 i) (< i (bytes-length b))"
                 " (<= 0 v) (<= v 255))")


def test_sp1_spec_prints_the_pre_of_a_partial_builtin():
    # 480a046c: one signature line per builtin, no pre; no "pre" key in --json
    txt = subprocess.run(_bin() + ["spec"], capture_output=True, text=True,
                         timeout=TIMEOUT_S)
    assert txt.returncode == 0, _out(txt)
    lines = txt.stdout.splitlines()
    i = next(k for k, ln in enumerate(lines) if ln.startswith("bytes-set "))
    assert lines[i] == "bytes-set             : bs → int → int → bs", lines[i]
    assert lines[i + 1] == " " * 24 + "pre: " + BYTES_SET_PRE, lines[i + 1]
    js = subprocess.run(_bin() + ["spec", "--json"], capture_output=True,
                        text=True, timeout=TIMEOUT_S)
    assert js.returncode == 0, _out(js)
    doc = json.loads(js.stdout)
    by_name = {e["name"]: e for e in doc["builtins"]}
    assert by_name["bytes-set"]["pre"] == BYTES_SET_PRE
    assert "pre" not in by_name["bytes-length"]
