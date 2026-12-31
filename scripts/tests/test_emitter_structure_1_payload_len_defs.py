"""EMITTER-STRUCTURE-1: the cone record of a returned payload holds the length
definitions of the body's calls (`crLenDefs`), as the record of the post does.

Without them the exact length of a built value reads as an abstraction. The
refutation of a payload that really breaks its refinement is then dropped, and
`verify` answers SAFE, partial, with exit 0."""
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

BIG = "(type Big (where [n: int] (> n 4)))\n"

# Each body returns a payload of length 4 for some input, and 4 > 4 is false.
PROGRAMS = {
    "bytes_make": BIG
    + "(def-shell f [n: int] -> Result[Big, string]\n"
    "  (pre (and (>= n 0) (<= n 255))) (post true)\n"
    "  (let [[s (bytes-make 4 n)]] (ok (bytes-length s))))\n",
    "string_concat": BIG
    + "(def-shell f [s: string t: string] -> Result[Big, string] (post true)\n"
    "  (let [[u (string-concat s t)]] (ok (string-length u))))\n",
}


@pytest.mark.parametrize("name", sorted(PROGRAMS))
def test_adv_es1d_s7_return_payload_keeps_length_definitions(tmp_path: Path, name: str) -> None:
    """ADV-ES1D-S7-1: fails when `crLenDefs` is dropped from the return-payload
    record in `emitBodyPost`."""
    (tmp_path / "p.llmll").write_text(PROGRAMS[name])
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll", "--fq-out", "p.fq"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    out = p.stdout + p.stderr
    assert p.returncode == 1, out
    assert "REFUTED (liquid-fixpoint): f" in out, out
    assert "the payload of the returned 'ok' does not satisfy its declared refinement" in out, out
    assert "abstraction fallback" not in out, out
