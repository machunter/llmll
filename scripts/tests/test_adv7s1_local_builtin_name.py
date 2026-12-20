"""aoc-sound1 step 7 adversary, finding F1 (pre-existing, CRITICAL).

Class: a body call whose head is a LOCAL binder (a `let` binder or a `match`
payload binder) of function type, spelled like a builtin, is translated as the
builtin, so the builtin's reflection (`strLen >= 0`, `bytesLen`, the
`bytes-get` 0..255 range, `listLen`) is assumed for an arbitrary function and
the function verifies. At run time the call goes to the local (codegen
resolves the binding), and the post fails. AoC S1 step 4 (B5-ADV-RESIDUE-1
item 4, D6 a) keyed the classification on the binding only for
function-typed PARAMETERS (`fnParamCallees`); the let/match twins stay open.
A let-bound lambda is masked by the lambda refusal; a function obtained from
a call (`(mks 0)`, `(f 0)`) or a constructor payload is not.

The verify cells failed on v0.49.0 (the program was ✅) and pass since aoc-sound1
step 8 (amendment 2: a local binder named like a builtin is not read as the
builtin). The replay cells pass before and after the fix: they show the
counterexample (the post is violated at run time).

Step 12 (operator amendment 7) refuses the class at check: a function-typed or
applied binder may not take a builtin's name (`builtin-redefinition`). Every
case below is now refused, so both cells of each case assert the refusal; the
two controls, whose binders have other names, keep their verdicts.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

TIMEOUT_S = 600

MK = ("(type Box (| Fn (fn [string] -> int)) (| Nope))\n"
      "(def-shell mks [u: int] -> (fn [string] -> int) (fn [x: string] -1))\n"
      "(def-shell mkb [u: int] -> (fn [bytes] -> int) (fn [x: bytes] -1))\n"
      "(def-shell mkl [u: int] -> (fn [list[int]] -> int) (fn [x: list[int]] -1))\n"
      "(def-shell mkg [u: int] -> (fn [bytes int] -> int) (fn [x: bytes i: int] 300))\n")

# (name, the function under test, a call that violates its post at run time)
CASES = {
    "let_string_length": (
        "(def-shell a [s: string] -> int (post (>= result 0)) "
        "(let [[string-length (mks 0)]] (string-length s)))\n",
        '(a "x")'),
    "let_bytes_length": (
        "(def-shell a [b: bytes] -> int (post (>= result 0)) "
        "(let [[bytes-length (mkb 0)]] (bytes-length b)))\n",
        "(a (bytes-make 2 0))"),
    "let_list_length": (
        "(def-shell a [xs: list[int]] -> int (post (>= result 0)) "
        "(let [[list-length (mkl 0)]] (list-length xs)))\n",
        "(a (list-empty))"),
    "let_bytes_get": (
        "(def-shell a [b: bytes] -> int (pre (> (bytes-length b) 0)) (post (<= result 255)) "
        "(let [[bytes-get (mkg 0)]] (bytes-get b 0)))\n",
        "(a (bytes-make 2 0))"),
    "match_binder": (
        "(def-shell a [bx: Box s: string] -> int (post (>= result 0)) "
        "(match bx ((Fn string-length) (string-length s)) ((Nope) 0)))\n",
        '(a (Fn (mks 0)) "x")'),
    "let_from_param_call": (
        "(def-shell a [f: (fn [int] -> (fn [string] -> int)) s: string] -> int (post (>= result 0)) "
        "(let [[string-length (f 0)]] (string-length s)))\n",
        '(a (fn [u: int] (mks 0)) "x")'),
    "let_post_eq": (
        "(def-shell a [s: string] -> int (post (= result (string-length s))) "
        "(let [[string-length (mks 0)]] (string-length s)))\n",
        '(a "x")'),
}

MAIN = ("(def-shell ini [] -> (int, Command) (pair {call} (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int input: string r: Response] -> (int, Command) "
        "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        "(def-shell fin [s: int] -> bool (post true) true)\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")


def _bin():
    return os.environ["LLMLL_BIN"]


# the binder each case holds under a builtin's name
BINDER = {c: c.split("_", 1)[1].replace("_", "-") for c in CASES}
BINDER.update(match_binder="string-length", let_from_param_call="string-length",
              let_post_eq="string-length")


@pytest.mark.parametrize("case", sorted(CASES))
def test_adv7s1_local_builtin_name_not_verified(tmp_path, case, assert_binder_refused):
    fn, _ = CASES[case]
    (tmp_path / "p.llmll").write_text(MK + fn)
    assert_binder_refused(tmp_path, "p.llmll", BINDER[case])


def test_adv7s1_local_builtin_name_control_f(tmp_path):
    # the same call through a local named f refuses (app:f): the twin that is right today
    src = MK + ("(def-shell a [s: string] -> int (post (>= result 0)) "
                "(let [[f (mks 0)]] (f s)))\n")
    (tmp_path / "p.llmll").write_text(src)
    r = subprocess.run([_bin(), "--json", "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    d = json.loads(r.stdout)
    assert d.get("all_proved") is not True, d
    assert "a" in d["body_fallback"], d



def test_adv7s1_local_global_name_control(tmp_path):
    # aoc-sound1 step 8 twin (amendment 2): a let or match binder spelled like a
    # user-defined global function `g` (whose post is >= 0) is the local, not `g`.
    # A control: v0.49.0 already falls back here (measured), and the fix keeps it.
    base = MK + "(def-shell g [s: string] -> int (post (>= result 0)) 0)\n"
    fns = [
        "(def-shell a [s: string] -> int (post (>= result 0)) "
        "(let [[g (mks 0)]] (g s)))\n",
        "(def-shell a [bx: Box s: string] -> int (post (>= result 0)) "
        "(match bx ((Fn g) (g s)) ((Nope) 0)))\n",
    ]
    for fn in fns:
        (tmp_path / "p.llmll").write_text(base + fn)
        r = subprocess.run([_bin(), "--json", "verify", "p.llmll"], cwd=tmp_path,
                           capture_output=True, text=True, timeout=TIMEOUT_S)
        d = json.loads(r.stdout)
        assert d.get("all_proved") is not True, (fn, d)
        assert "a" in d["body_fallback"], (fn, d)
        assert "g" in d.get("body_faithful", []), (fn, d)

@pytest.mark.parametrize("case", sorted(CASES))
def test_adv7s1_local_builtin_name_replay(tmp_path, case, assert_binder_refused):
    fn, call = CASES[case]
    src = ("(import wasi.io (capability stdout))\n" + MK + fn
           + MAIN.replace("{call}", call))
    (tmp_path / "m.llmll").write_text(src)
    assert_binder_refused(tmp_path, "m.llmll", BINDER[case])
