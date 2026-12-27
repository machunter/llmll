"""PAYLOAD-FACT-DROP-1 (step 4), soundness adversary: finding F1.

A definition or a callee post that reads the payload `k` and another value `m`
must not make `m` depend on `k`. Every program here breaks its post whatever `k`
is, so it stays REFUTED. Needs LLMLL_BIN, liquid-fixpoint and z3.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

T = "(type S4 (where [s: int] (< s 4)))"
NK = T + "(def-shell nk [n: int] -> Result[S4, string] (ok 3))"
ADD = "(def-shell add [x: int z: int] -> int (post (= result (+ x z))) (+ x z))"
SIG = "(def-shell c [b: bool n: int%s] -> int (post (<= result n)) (let [[m (+ n 9)]] %s))"
CALL = "(match (nk n) ((Success k) %s) ((Error e) n))"
NEST = "(match r ((Success q) (match q ((Success k) %s) ((Error e) n))) ((Error e) n))"
NESTED = " r: Result[Result[S4, string], string]"


def _verify(tmp_path, src):
    (tmp_path / "p.llmll").write_text(src)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout + p.stderr


@pytest.mark.parametrize("defs,extra,scr,arm", [
    (NK, "", CALL, "(let [[y (+ k m)]] m)"),
    (NK, "", CALL, "(let [[y (+ k m)]] (if b (- y 20) m))"),
    (NK + ADD, "", CALL, "(let [[y (add k m)]] (if b (- y 20) m))"),
    (T, NESTED, NEST, "(let [[y (+ k m)]] (if b (- y 20) m))"),
], ids=["unread-let", "one-branch", "callee-post", "nested-payload"])
def test_f1_a_let_that_reads_the_payload_does_not_hide_a_refutation(tmp_path, defs, extra, scr, arm):
    rc, out = _verify(tmp_path, defs + SIG % (extra, scr % arm))
    assert rc == 1 and "❌ p.llmll — REFUTED (liquid-fixpoint): c" in out, out


def test_f1_control_a_value_defined_from_the_payload_still_falls_back(tmp_path):
    """The twin: here the result is defined from `k`, so the mark is right."""
    src = NK + ("(def-shell c [n: int] -> int (post (< result (+ n 13))) (let [[m (+ n 9)]] "
                "(match (nk n) ((Success k) (let [[y (+ k m)] [w (+ y 0)]] w)) ((Error e) n))))")
    rc, out = _verify(tmp_path, src)
    assert rc == 0 and "abstraction fallback: c (payload-fact:nk)" in out, out
