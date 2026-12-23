"""NAME-RESOLVE-1 step 6 re-check (attempt 4), S1: legs of PAYLOAD-FACT-UNREAD
that no test pinned. Every post is true. On the mutant the function is REFUTED;
with the leg in place it falls back, naming `payload-sub`.

error-arm:       `$err` in the Result clause's `unread`
else-branch:     the else leg of `readsUnreadPayload`
if-let-params:   the seed `graftFrom (unreadRefs refG)` (a parameter leaf)
if-let-alias:    `reP`'s walk over the path's own let bindings
"""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

W = "(where [s: int] (< (abs s) 4))"
SUM = f"(type R (| A {W}) (| B int))\n"
VAL = "(post (and (= y y) (and (= z z) (< result 4))))"
ARMS = "((A k) k) ((B e) 0)"

PROGRAMS = {
    "error-arm": f"(def-shell mk [n: int] -> Result[int, {W}] (post true) (if (> n 0) (ok 1) (err 3)))\n"
                 "(def-shell f [n: int] -> int (post (< result 4))\n"
                 "  (match (mk n) ((Success k) 0) ((Error e) e)))\n",
    "else-branch": f"(def-shell f [y: Result[{W}, string] b: bool] -> int (post (< result 4))\n"
                   "  (if b 1 (match y ((Success k) k) ((Error e) 0))))\n",
    "if-let-params": SUM + f"(def-shell f [y: R z: R b: bool] -> int {VAL}\n"
                           f"  (let [(q (if b y z))] (match q {ARMS})))\n",
    "if-let-alias": SUM + f"(def-shell f [y: R z: R b: bool] -> int {VAL}\n"
                          f"  (let [(q (if b (let [(m y)] m) (let [(n z)] n)))] (match q {ARMS})))\n",
}


@pytest.mark.parametrize("form", list(PROGRAMS))
def test_nr6_payload_unread_mark_leg_falls_back(tmp_path, form):
    (tmp_path / "p.llmll").write_text(PROGRAMS[form])
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=600)
    out = p.stdout + p.stderr
    assert p.returncode == 0 and "REFUTED" not in out and "SOLVER ERROR" not in out, out
    assert "'f' fell back" in out and "Refused by: payload-sub." in out, out
