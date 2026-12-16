"""aoc-sound1 step 8 adversary: twins of F1 (a local binder spelled like a
builtin is read as the builtin).

* F8-M5 (surviving mutant): a `let` binder applied in a LATER binding's
  right-hand side (`(let [[string-length (mk 0)] [r (string-length s)]] r)`).
  The step's own cells apply the binder only in the let BODY, so a walk that
  forgets to give a right-hand side the earlier binders' heads survives them
  and verifies these programs (false ✅).
* F8-MOD: a `let` or `match` binder named `mod`. `mod` is on the callee arm's
  exclusion list, a different route from the reflected builtins the step's
  cells use; v0.49.0 verified it (false ✅).
* F8-PARAM-MOD (pre-existing, CRITICAL): a function-typed PARAMETER named
  `mod`. The body callee arm skips names in its operator list (`mod`, `rem`,
  ...), so the parameter never reaches 'fnParamCallees' and the call is read
  as the builtin `mod` (result in [0, 5)). The program verifies, and the run
  violates the post. Strict xfail until the parameter twin is fixed.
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
      "(type IBox (| IFn (fn [int int] -> int)) (| INope))\n"
      "(def-shell mks [u: int] -> (fn [string] -> int) (fn [x: string] -1))\n"
      "(def-shell mkb [u: int] -> (fn [bytes] -> int) (fn [x: bytes] -1))\n"
      "(def-shell mkl [u: int] -> (fn [list[int]] -> int) (fn [x: list[int]] -1))\n"
      "(def-shell mkg [u: int] -> (fn [bytes int] -> int) (fn [x: bytes i: int] 300))\n"
      "(def-shell mkm [u: int] -> (fn [int int] -> int) (fn [x: int y: int] -1))\n")

LETSEQ = {
    "string_length": "(def-shell a [s: string] -> int (post (>= result 0)) "
                     "(let [[string-length (mks 0)] [r (string-length s)]] r))\n",
    "bytes_length": "(def-shell a [b: bytes] -> int (post (>= result 0)) "
                    "(let [[bytes-length (mkb 0)] [r (bytes-length b)]] r))\n",
    "list_length": "(def-shell a [xs: list[int]] -> int (post (>= result 0)) "
                   "(let [[list-length (mkl 0)] [r (list-length xs)]] r))\n",
    "bytes_get": "(def-shell a [b: bytes] -> int (pre (> (bytes-length b) 0)) (post (<= result 255)) "
                 "(let [[bytes-get (mkg 0)] [r (bytes-get b 0)]] r))\n",
    "mod": "(def-shell a [x: int] -> int (post (>= result 0)) "
           "(let [[mod (mkm 0)] [r (mod x 5)]] r))\n",
}

MODB = {
    "let_mod": "(def-shell a [x: int] -> int (post (>= result 0)) "
               "(let [[mod (mkm 0)]] (mod x 5)))\n",
    "match_mod": "(def-shell a [bx: IBox x: int] -> int (post (>= result 0)) "
                 "(match bx ((IFn mod) (mod x 5)) ((INope) 0)))\n",
}


def _verify(tmp_path, src):
    (tmp_path / "p.llmll").write_text(src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return json.loads(r.stdout)


def _not_proved(d):
    assert d.get("all_proved") is not True, d
    assert "a" not in (d.get("body_faithful") or []) or "a" in (d.get("refuted") or []), d


@pytest.mark.parametrize("case", sorted(LETSEQ))
def test_adv8s1_letseq_binder_not_verified(tmp_path, case):
    _not_proved(_verify(tmp_path, MK + LETSEQ[case]))


@pytest.mark.parametrize("case", sorted(MODB))
def test_adv8s1_mod_binder_not_verified(tmp_path, case):
    _not_proved(_verify(tmp_path, MK + MODB[case]))


MAIN = ("(def-shell ini [] -> (int, Command) (pair {call} (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int input: string r: Response] -> (int, Command) "
        "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        "(def-shell fin [s: int] -> bool (post true) true)\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")

PARAM_MOD = ("(def-shell a [mod: (fn [int int] -> int) x: int] -> int (post (>= result 0)) "
             "(mod x 5))\n")


def test_adv8s1_param_mod_replay(tmp_path):
    # the counterexample: the parameter returns -1, the post is violated at run time
    src = ("(import wasi.io (capability stdout))\n" + PARAM_MOD
           + MAIN.replace("{call}", "(a (fn [p: int q: int] -1) 3)"))
    (tmp_path / "m.llmll").write_text(src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "run", "m.llmll"], cwd=tmp_path, input="\n",
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert "Postcondition violated in a" in r.stdout + r.stderr, r.stdout + r.stderr


@pytest.mark.xfail(strict=True, reason="pre-existing F8-PARAM-MOD: a function-typed parameter "
                   "named mod is read as the builtin mod (callee-arm exclusion list)")
def test_adv8s1_param_mod_not_verified(tmp_path):
    _not_proved(_verify(tmp_path, PARAM_MOD))
