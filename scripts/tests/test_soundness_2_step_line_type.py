"""SOUNDNESS-2 step 3 re-check, finding R1.

A generic console :step whose line shares the state's type parameter runs at string
(the harness passes a string line). With a literal (list-empty) state it was copied at
`int`, and a generic it calls was "proved" there: plain `verify` printed the all-proved
headline. v0.53.0 printed the warning headline and named the generic.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

SRC = """(import wasi.io (capability stdout))
(def-shell k :type-params [(a ord)] [v: a] -> bool (post (= result true)) (= (compare v v) 0))
(def-shell ok1 [n: int] -> int (post (= result n)) n)
(def-shell g :type-params [(a ord)] [s: list[a] l: a r: Response]
  (if (k l) (pair (list-append s l) (wasi.io.stdout "x")) (pair s (wasi.io.stdout "x"))))
(def-main :mode console :init (pair (list-empty) (wasi.io.stdout "x")) :step g
  :done? (fn [s] (= (list-length s) 2)))
"""


def test_R1_a_generic_step_that_keeps_the_line_is_not_read_at_int(tmp_path):
    (tmp_path / "p.llmll").write_text(SRC, encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=60)
    text = p.stdout + p.stderr
    assert "k@[int]" not in text and "g@[int]" not in text, text
    assert "\u2705" not in text, text


def test_R1_a_done_over_that_state_is_not_read_at_int(tmp_path):
    """The state's element type is the line's, so :done? may not read it at int either."""
    src = """(import wasi.io (capability stdout))
(def-shell k :type-params [(a ord)] [v: a] -> bool (post (= result true)) (= (compare v v) 0))
(def-shell c :type-params [(a ord)] [x: list[a]] -> bool (post true)
  (= (list-length (list-filter x (fn [v: a] (k v)))) 3))
(def-shell g :type-params [a] [s: list[a] l: a r: Response] (pair (list-append s l) (wasi.io.stdout "x")))
(def-main :mode console :init (pair (list-empty) (wasi.io.stdout "x")) :step g :done? c)
"""
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=60)
    text = p.stdout + p.stderr
    assert "k@[int]" not in text and "c@[int]" not in text, text
    assert "\u2705" not in text, text
