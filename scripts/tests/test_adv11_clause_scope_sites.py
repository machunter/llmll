"""aoc-sound1 step-11 adversary: the clause guard's scope at the sites the
step's own cells do not reach (mutants U and P).

U: `instrumentStatement ContractsUnproven` (def-shell) passes the parameters to
   'wrapWithContracts'; with [] the run-time check calls the builtin's guarded
   helper for a parameter `mod`.
P: 'wrapPreIn' / 'wrapPostIn' keep the scope through a predicate-carrying
   `?proof-required`; with Set.empty the same happens.
In both, the clause holds (the function value returns 900) and a guarded
builtin `mod` by zero would stop the run.

Adopted by aoc-sound1 step 12 (operator amendment 7), which refuses the class
at check: a function-typed parameter may not be named `mod`, so every program
here is refused in every `--contracts` mode and no mutant can be reached."""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(not os.environ.get("LLMLL_BIN"),
                                reason="set LLMLL_BIN to a built llmll")

SRC = """(import wasi.io (capability stdout))
(def-shell f [mod: (fn [int int] -> int) x: int] -> int (pre %s) (post %s) 1)
(def-shell ini [] -> (int, Command) (pair (f (fn [a: int b: int] 900) 3) (wasi.io.stdout "x")))
(def-shell st [s: int input: string r: Response] -> (int, Command) (pair (+ s 1) (wasi.io.stdout "|")))
(def-shell fin [s: int] -> bool (post true) true)
(def-main :mode console :init (ini) :step st :done? fin)
"""
P1, P2 = "(= (mod 7 0) 900)", "(= (mod x 0) 900)"
PR = '(?proof-required :reason "nl" %s)'


def _run(tmp_path, pre, post, mode):
    (tmp_path / "m.llmll").write_text(SRC % (pre, post))
    r = subprocess.run([os.environ["LLMLL_BIN"], "build", "m.llmll", "--contracts", mode],
                       cwd=tmp_path, capture_output=True, text=True, timeout=600)
    return r.returncode, r.stdout + r.stderr


def _refused(tmp_path, rc, out):
    assert rc == 1 and "binder 'mod' in 'f' has the name of a builtin" in out, out
    assert not (tmp_path / "generated").exists()


def test_adv11_unproven_mode_clause_calls_the_parameter(tmp_path, assert_binder_refused):
    _refused(tmp_path, *_run(tmp_path, P1, P2, "unproven"))
    assert_binder_refused(tmp_path, "m.llmll", "mod")


@pytest.mark.parametrize("where", ["pre", "post"])
def test_adv11_proof_required_clause_calls_the_parameter(tmp_path, where, assert_binder_refused):
    pre, post = (PR % P1, "true") if where == "pre" else ("true", PR % P2)
    _refused(tmp_path, *_run(tmp_path, pre, post, "full"))
    assert_binder_refused(tmp_path, "m.llmll", "mod")
