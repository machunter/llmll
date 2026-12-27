"""SOUNDNESS-2 step 3 second re-check, finding R4 (a twin of R1).

A generic :step over a literal (list-empty) state may RETURN a state of a known type:
it takes list[a] and gives list[string]. The loop's state is then list[string], but the
slots were read at int, and generics they call were "proved" there: plain `verify`
printed the all-proved headline. v0.53.0 printed the warning headline and named them.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

HEAD = """(import wasi.io (capability stdout))
(def-shell ok1 [n: int] -> int (post (= result n)) n)
(def-shell k :type-params [(a ord)] [v: a] -> bool (post (= result true)) (= (compare v v) 0))
(def-shell c :type-params [(a ord)] [x: list[a]] -> bool (post true)
  (= (list-length (list-filter x (fn [v: a] (k v)))) 1))
"""
OUT = '(wasi.io.stdout "x")'
STEPS = {
    "result-string": ("console", f"[a] [s: list[a] l: string r: Response] (pair (list-append (list-empty) l) {OUT})"),
    "result-string-annotated": ("console", "[a] [s: list[a] l: string r: Response] -> (list[string], Command)"
                                           f" (pair (list-append (list-empty) l) {OUT})"),
    "result-line-of-another-parameter": ("console", "[a b] [s: list[a] l: b r: Response]"
                                                    f" (pair (list-append (list-empty) l) {OUT})"),
    "cli": ("cli", f'[a] [s: list[a] r: Response] (pair (list-append (list-empty) "q") {OUT})'),
}


@pytest.mark.parametrize("step", list(STEPS))
def test_R4_a_step_whose_result_fixes_the_state_leaves_no_slot_at_int(tmp_path, step):
    mode, g = STEPS[step]
    (tmp_path / "p.llmll").write_text(
        HEAD + f"(def-shell g :type-params {g})\n"
        + f"(def-main :mode {mode} :init (pair (list-empty) {OUT}) :step g :done? c)\n", encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=60)
    text = p.stdout + p.stderr
    assert "k@[int]" not in text and "c@[int]" not in text, text
    assert "\u2705" not in text, text
