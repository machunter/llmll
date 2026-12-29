"""EMITTER-STRUCTURE-1 step 3, adversary findings ADV-ES3-1 and ADV-ES3-2.

ADV-ES3-1. A call whose let-bound value goes on after the call, such as
`(let [(x (+ 1 (np a)))] ...)`, is rebuilt by FixpointEmit's `graftFrom`. No test
failed when that rebuild dropped the call's translated arguments ('cvArgs'). The
congruence pass then reads two calls with different arguments as one call, and
`differ` is reported as proved. The descent walk loses the argument too, and
refutes a loop that does decrease.

ADV-ES3-2. The emitter reads the measure map AFTER its constructor references are
marked ('peMeasures = measureMap', not 'keMeasureMap ke'). No test told the two
apart. Unmarked, the nullary constructor `B` in a measure becomes a free variable
and the warning names it.
"""
import os
import shutil
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN") or shutil.which("llmll")
pytestmark = pytest.mark.skipif(not LLMLL or not shutil.which("fixpoint"), reason="needs llmll and fixpoint")

NP = "(def-shell np [x: int] -> int x)\n"


def verify(tmp_path, src):
    (tmp_path / "m.llmll").write_text(src)
    p = subprocess.run([LLMLL, "verify", "m.llmll"], cwd=tmp_path, capture_output=True, text=True, timeout=120)
    return p.returncode, p.stdout + p.stderr


def test_adv_es3_1_grafted_calls_with_different_arguments_are_not_one_call(tmp_path):
    code, out = verify(tmp_path, NP + (
        "(def-shell differ [a: int b: int] -> int (post (= result 0))\n"
        "  (let [(x (+ 1 (np a)))] (let [(z (+ 1 (np b)))] (- x z))))\n"))
    assert code == 1, out
    assert "REFUTED" in out and "differ" in out, out


def test_adv_es3_1_grafted_calls_with_equal_arguments_are_one_call(tmp_path):
    code, out = verify(tmp_path, NP + (
        "(def-shell same [a: int] -> int (post (= result 0))\n"
        "  (let [(x (+ 1 (np a)))] (let [(z (+ 1 (np a)))] (- x z))))\n"))
    assert code == 0, out
    assert "SAFE" in out and "assumed, not proved: same" not in out, out


def test_adv_es3_1_a_grafted_recursive_call_keeps_the_argument_that_decreases(tmp_path):
    code, out = verify(tmp_path, (
        "(def-shell f [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (decreases n)\n"
        "  (if (= n 0) 0 (let [(x (+ 1 (f (- n 1))))] x)))\n"))
    assert code == 0, out
    assert "descent-condition" not in out, out


def test_adv_es3_2_a_constructor_in_a_measure_is_not_a_free_variable(tmp_path):
    _, out = verify(tmp_path, (
        "(type T (| A int) (| B) (| D int))\n"
        "(def-shell f [t: T n: int] -> int (pre (>= n 0)) (post (>= result 0))\n"
        "  (decreases (if (= t B) 0 n))\n"
        "  (if (<= n 0) 0 (match t ((B) 0) (_ (f t (- n 1))))))\n"))
    assert "naming B" not in out, out
