"""AoC B4 step 1, STRLIT-LET-FACT-1: a string literal bound by a `let`, or by
the fresh `let` that R1 (IF-ARG-1) lifts an argument `if` into, gets the same
facts a literal in the goal gets: its code-point length (`strLen`) and its
distinctness from every other literal. Both facts are read from the env
binders the constraint reads. A string-literal `let` binder is sorted at Str.

Adversary report F1-F3 (loop-runs/aoc-b4/step-1/attempt-1/adversary-quick):
on the base an argument `if` with literal arms fell back, a let-bound literal
was REFUTED for a true post (F2), and `(let [(s "ab")] ...)` crashed the solver
with `Cannot unify int with Str` (F3).

Mutations this file kills: drop the env-binder literal collection ->
strlit_let and strlit_ifarg REFUTED; inject a wrong length (|s|+1) -> the
SAFE cells REFUTED or the bug twins SAFE; drop the Str sort -> strlit_let1 and
strlit_distinct SOLVER ERROR.

Every SAFE cell has a REFUTED twin, and each twin a PBT_FAIL cell. Every cell
copies its program into `tmp_path`, so no `.verified.json` lands in the repo.
"""
import os
import pathlib
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
B4 = pathlib.Path(__file__).resolve().parent / "fixtures" / "aoc_b4"

SAFE_FORBID = ["assumed, not proved", "W-BODY-FALLBACK", "exceeded 4096 path limit",
               "SOLVER ERROR", "ERROR:", "Cannot unify", "W-FQ-FREEVAR", "REFUTED"]


def _run(tmp_path, args, name):
    shutil.copy(B4 / name, tmp_path / name)
    r = subprocess.run([os.environ["LLMLL_BIN"], *args, name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _faithful(out):
    names = set()
    for ln in out.splitlines():
        s = ln.strip()
        if s.startswith("body-faithful:"):
            names.update(x.strip() for x in s.split(":", 1)[1].split(","))
    return names


def _safe(tmp_path, name):
    code, out = _run(tmp_path, ["verify"], name)
    assert code == 0, out
    assert "— SAFE" in out, out
    for bad in SAFE_FORBID:
        assert bad not in out, (bad, out)
    assert "f" in _faithful(out), out


def _refuted(tmp_path, name):
    code, out = _run(tmp_path, ["verify"], name)
    assert code == 1, out
    assert "— REFUTED" in out, out
    assert "SOLVER ERROR" not in out and "Cannot unify" not in out, out
    assert "f" in _faithful(out), out


def _pbt_fail(tmp_path, name):
    code, out = _run(tmp_path, ["test"], name)
    assert code == 1, out
    assert "❌ Failed:  1" in out, out


# ---- adversary cells (names kept), expectations raised to SAFE ---------------

@pytest.mark.parametrize("name", ["strlit_ifarg.llmll", "strlit_ifarg_nested.llmll"])
def test_strlit_ifarg_not_refuted(tmp_path, name):
    # post (>= result 2) holds on both arms ("ab", "abc"): SAFE, body-faithful.
    _safe(tmp_path, name)


def test_strlit_let_not_refuted(tmp_path):
    # (let [(s (if c "ab" "abc"))] (string-length s)): REFUTED on the base (F2).
    _safe(tmp_path, "strlit_let.llmll")


def test_strlit_ifarg_pbt_passes(tmp_path):
    code, out = _run(tmp_path, ["test"], "strlit_ifarg_pbt.llmll")
    assert code == 0 and "Failed:  0" in out, out


# ---- STRLIT-LET-FACT-1 cells ------------------------------------------------

def test_strlit_let1_safe(tmp_path):
    # (let [(s "ab")] (string-length s)) with post (= result 2): a solver crash
    # on the base (F3, let binder sorted int).
    _safe(tmp_path, "strlit_let1.llmll")


def test_strlit_ifarg_bug_refuted(tmp_path):
    _refuted(tmp_path, "strlit_ifarg_bug.llmll")


def test_strlit_ifarg_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, "strlit_ifarg_bug.llmll")


def test_strlit_let_bug_refuted(tmp_path):
    _refuted(tmp_path, "strlit_let_bug.llmll")


def test_strlit_let_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, "strlit_let_bug.llmll")


def test_strlit_let1_bug_refuted(tmp_path):
    _refuted(tmp_path, "strlit_let1_bug.llmll")


def test_strlit_let1_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, "strlit_let1_bug.llmll")


def test_strlit_distinct_safe(tmp_path):
    # (let [(a "x") (b "y")] (= a b)) is false: the distinctness fact proves it.
    _safe(tmp_path, "strlit_distinct.llmll")


def test_strlit_distinct_bug_refuted(tmp_path):
    _refuted(tmp_path, "strlit_distinct_bug.llmll")


def test_strlit_distinct_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, "strlit_distinct_bug.llmll")
