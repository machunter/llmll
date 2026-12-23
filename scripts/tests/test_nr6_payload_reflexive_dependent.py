"""Step-6 adversary F2 (PAYLOAD-REFL-DEPENDENT, pre-existing on 1315deb1).

A payload refinement may mention another parameter. The payload-subtyping check
compares the caller's and callee's predicates as TEXT, so `(< s cap)` under the
caller's `cap` and under the callee's `cap` count as one predicate although the
call passes a different value for `cap`. The obligation is skipped and `c` is
`verified`; at run time `(c 100 (ok 50))` returns 50."""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")
F = """(def-shell f [cap: int r: Result[(where [s: int] (< s cap)), string]] -> int
  (post (or (< result cap) (= result -1)))
  (match r ((Success k) k) ((Error e) -1)))
"""
Z = "z: Result[(where [s: int] (< s cap)), string]"
MK = """(def-shell mk [cap: int] -> Result[(where [s: int] (< s cap)), string]
  (post true) (if (> cap 5) (ok 5) (err "x")))
"""
SOURCES = {
    # (c 100 (ok 50)) returns 50
    "forwarded": F + f"(def-shell c [cap: int {Z}] -> int (post (< result 0)) (f 0 z))\n",
    "under-guard": F + f"(def-shell c [cap: int {Z}] -> int (post (< result 0)) (if (> cap 3) (f 0 z) -1))\n",
    # (c 100) returns 5
    "call-result": MK + F + "(def-shell c [cap: int] -> int (post (< result 0)) (f 0 (mk cap)))\n",
}


def _verify(tmp, src):
    (tmp / "p.llmll").write_text(src)
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "--strict-verified-core", "p.llmll"],
                       cwd=tmp, capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


@pytest.mark.parametrize("form", list(SOURCES))
def test_nr6_payload_reflexive_dependent_not_verified(tmp_path, form):
    rc, out = _verify(tmp_path, SOURCES[form])
    assert rc != 0, out


def test_nr6_payload_reflexive_same_argument_still_verified(tmp_path):
    """Control: the call passes the caller's own `cap`, so the texts agree in meaning."""
    src = F + f"(def-shell c [cap: int {Z}] -> int (post (or (< result cap) (= result -1))) (f cap z))\n"
    rc, out = _verify(tmp_path, src)
    assert rc == 0, out
