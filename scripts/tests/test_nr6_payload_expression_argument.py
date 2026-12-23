"""NAME-RESOLVE-1 step 6 re-check, R1 (PAYLOAD-INST-EXPR-ARG): a call result's
payload refinement that names a callee parameter, when that parameter's argument
is neither a variable nor an integer literal.

`instantiateRef` gives no reading, so the match on the result loses the callee's
fact while the caller stays body-faithful, and a TRUE post is reported REFUTED.
Kills that. Accepts either fix: a proof, or a fallback that names `c` assumed."""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

MK = """(def-shell mk [cap: int] -> Result[(where [s: int] (< s cap)), string]
  (post true) (if (> cap 5) (ok (- cap 1)) (err "x")))
"""
ARMS = "((Success k) k) ((Error e) -1)"
POST = "(post (or (< result (+ cap 7)) (= result -1)))"

TRUE_POSTS = {
    "match-call": MK + f"(def-shell c [cap: int] -> int {POST} (match (mk (+ cap 7)) {ARMS}))\n",
    "match-let": MK + f"(def-shell c [cap: int] -> int {POST} (let [(r (mk (+ cap 7)))] (match r {ARMS})))\n",
    "sum-type": """(type R (| A (where [s: int] (< s cap))) (| B int))
(def-shell mk [cap: int] -> R (post true) (A (- cap 1)))
(def-shell c [cap: int] -> int (post (< result (+ cap 7)))
  (match (mk (+ cap 7)) ((A k) k) ((B e) cap)))
""",
    "string-literal": f"""(def-shell mk [t: string] -> Result[(where [s: int] (< s (string-length t))), string]
  (post true) (if (> (string-length t) 0) (ok 0) (err "x")))
(def-shell c [t: string] -> int (post (< result 5)) (match (mk "abc") {ARMS}))
""",
}


@pytest.mark.parametrize("form", list(TRUE_POSTS))
def test_nr6_payload_expression_argument_not_refuted(tmp_path, form):
    (tmp_path / "p.llmll").write_text(TRUE_POSTS[form])
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=600)
    out = p.stdout + p.stderr
    assert "SOLVER ERROR" not in out and "p.llmll" in out, out
    assert p.returncode == 0 and "REFUTED" not in out, out
