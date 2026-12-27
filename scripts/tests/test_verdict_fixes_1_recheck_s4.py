"""PAYLOAD-FACT-DROP-1 (step 4), re-check: parts of the payload cone that no
Python cell covers. Needs LLMLL_BIN, liquid-fixpoint and z3."""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

H = "(type S4 (where [s: int] (< s 4)))(def-shell mk [n: int] -> Result[S4, string] (ok 3))"
RET = "(def-shell c [n: int] -> Result[int, string] (post (match result ((Success v) %s) ((Error e) %s))) (let [[r (mk n)]] (match r ((Success k) r) ((Error e) r))))"

MARKED = {
    # up: the value that holds the payload (kills: no step from a payload to its value)
    "the-value-itself": RET % ("(< v 4)", "true"),
    # down through a link: another payload of a value that depends on this one
    "a-copy-of-the-value":
        "(def-shell idr [r: Result[int, string]] -> Result[int, string] (post (= result r)) r)"
        "(def-shell c [n: int] -> int (post (< result 4)) (let [[r (mk n)] [q (idr r)]] (match r ((Success k)"
        " (match q ((Success j) j) ((Error e) 0))) ((Error e) 0))))",
    # a congruence fact between two calls defines each result from its arguments
    "congruence-only": "(def-shell up [x: int] -> int (post true) x)"
        "(def-shell c [n: int] -> int (post (= result 0)) (match (mk n) ((Success k) (- (up k) (up 3))) ((Error e) 0)))",
}


def _verify(tmp_path, src):
    (tmp_path / "p.llmll").write_text(src)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout + p.stderr


@pytest.mark.parametrize("name", list(MARKED))
def test_a_value_that_depends_on_the_payload_is_marked(tmp_path, name):
    rc, out = _verify(tmp_path, H + MARKED[name])
    assert rc == 0 and "abstraction fallback: c (payload-fact:mk)" in out, out


def test_a_link_of_the_arm_not_taken_joins_nothing(tmp_path):
    """The Error arm breaks its post whatever the Success payload is."""
    rc, out = _verify(tmp_path, H + RET % ("true", "false"))
    assert rc == 1 and "REFUTED (liquid-fixpoint): c" in out, out
