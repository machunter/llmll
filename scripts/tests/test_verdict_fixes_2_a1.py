"""VERDICT-FIXES-2 step A1 (DIV-BRANCH-REFUTE-1): a guarded division in one
branch hid a failure in the other.

The solver proves `d >= 1` for the division under its guard. The native recheck
then assumed it for every constraint of the function, so the branch where `d` is
below 1 had no counterexample, and `verify` said "Native z3 found no
counterexample" with exit 0. The same happened when a function name read like a
definedness tag (`wd-f`).

Each cell writes its source in `tmp_path`.
"""
import json
import os
import re
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None
    or shutil.which("z3") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint and z3")

LIMIT_S = 60
G = "(def g [n: int] -> int (pre (>= n 1)) (post (>= result 1)) n)\n"
UP = "(def up [n: int] -> int (post (>= result n)) (+ n 1))\n"
# `h` is -1 at a divisor below 1.
H = ("(def-shell h [x: int d: int] -> int (post (and (or (>= d 1) (= result (- 0 1)))"
     " (or (< d 1) (= result (/ x d))))) (if (>= d 1) (/ x d) (- 0 1)))\n")
NOT_ZERO = "(and (>= x 0) (or (< d 0) (>= d 1)))"


def _branch(then, name="f", pre=NOT_ZERO, orelse="(h x d)"):
    return (H + G + f"(def-shell {name} [x: int d: int] -> int (pre {pre}) (post (>= result 0))"
            f" (if (>= d 1) {then} {orelse}))\n")


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout + p.stderr


def _verify(tmp_path, src):
    """The exit code and the functions that `verify` names as refuted."""
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    code, out = _run(tmp_path, "verify", "p.llmll")
    m = re.search(r"REFUTED \(liquid-fixpoint\): (.*)", out)
    return code, (m.group(1).split(", ") if m else []), out


@pytest.mark.parametrize("then, name", [
    ("1", "f"), ("(g d)", "f"),                 # controls: refuted before the fix
    ("(/ x d)", "f"), ("(mod x d)", "f"),
    ("(/ x d)", "wd-f"), ("(mod x d)", "wd-f"), ("(g d)", "wd-f"),
])
def test_a_guarded_division_does_not_hide_the_other_branch(tmp_path, then, name):
    code, refuted, out = _verify(tmp_path, _branch(then, name))
    assert (code, refuted) == (1, [name]), out


def test_a_function_named_like_a_tag_is_named_as_refuted(tmp_path):
    src = (G + "(def-shell h [x: int d: int] -> int (post (= result (/ x d)))"
           " (if (>= d 1) (/ x d) (- 0 1)))\n"
           "(def-shell wd-f [x: int d: int] -> int (pre (>= x 0)) (post (>= result 0))"
           " (if (>= d 1) (g d) (h x d)))\n")
    code, refuted, out = _verify(tmp_path, src)
    assert code == 1 and "wd-f" in refuted, out


def test_the_failure_is_found_when_zero_is_a_possible_divisor(tmp_path):
    """z3 may give d = 0 first, a model that the exact evaluation cannot read."""
    code, refuted, out = _verify(tmp_path, _branch("(/ x d)", pre="(>= x 0)"))
    assert (code, refuted) == (1, ["f"]), out


def test_a_refutation_at_a_positive_divisor_is_not_lost(tmp_path):
    """Refuted before the fix. With only the conditional query z3 gives d = 0,
    and the post divides by d, so that model cannot be read."""
    src = G + UP + H + (
        "(def-shell f [x: int d: int e: int s: string] -> int (pre (and (>= x 0) (>= d 0)))"
        " (post (and (>= result (- 0 1)) (or (< d 1) (= result (/ x d)))))"
        " (if (>= (up d) 1)"
        " (+ (/ e (up d)) (if (>= (+ (string-length s) 1) 1)"
        " (+ (mod 1 (+ (string-length s) 1)) 1) 2))"
        " (if (>= x 1) (g x) d)))\n")
    code, refuted, out = _verify(tmp_path, src)
    assert (code, refuted) == (1, ["f"]), out


@pytest.mark.parametrize("body", [
    "(if (>= d 1) (/ x d) (mod x (+ (* d d) 1)))",
    "(+ (let [(k d)] (if (>= k 1) (/ x k) 0)) (let [(j (* d d))] (if (>= j 1) 0 0)))",
])
def test_a_true_program_is_not_refuted(tmp_path, body):
    src = (f"(def-shell f [x: int d: int] -> int (pre (>= x 0))"
           f" (post (>= (* x x) (* result result))) {body})\n")
    code, refuted, out = _verify(tmp_path, src)
    assert (code, refuted) == (0, []), out


def test_patch_refuses_a_fill_that_fails_beside_a_guarded_division(tmp_path):
    (tmp_path / "full.llmll").write_text(_branch("(/ x d)"), encoding="utf-8")
    (tmp_path / "hole.llmll").write_text(_branch("(/ x d)", orelse="?h"), encoding="utf-8")
    docs = {}
    for n in ("full", "hole"):
        _run(tmp_path, "build", f"{n}.llmll", "--emit", "-o", f"out-{n}")
        docs[n] = json.loads((tmp_path / f"out-{n}" / f"{n}.ast.json").read_text(encoding="utf-8"))
    k = len(docs["hole"]["statements"]) - 1
    ptr = f"/statements/{k}/body/else_branch"
    (tmp_path / "q.ast.json").write_text(json.dumps(docs["hole"]), encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "--json", "checkout", "q.ast.json", ptr],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    fill = docs["full"]["statements"][k]["body"]["else_branch"]
    (tmp_path / "r.json").write_text(json.dumps(
        {"token": json.loads(p.stdout)["token"],
         "patch": [{"op": "replace", "path": ptr, "value": fill}]}), encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "--json", "patch", "q.ast.json", "r.json"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    assert (p.returncode, json.loads(p.stdout)["result"]) == (1, "PatchVerifyError"), p.stdout
