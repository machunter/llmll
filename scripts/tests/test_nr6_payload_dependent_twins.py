"""NAME-RESOLVE-1 step 6, Amendment 8 F2 (PAYLOAD-REFL-DEPENDENT): the twin sites.

A payload refinement that names a parameter of the function it is written in
means nothing in a caller until the call's arguments replace the parameters.
The adversary's cells (test_nr6_payload_reflexive_dependent.py) cover an
ARGUMENT. These cover the other readers of a callee's refinement: the fact a
match on a call result assumes, and a returned call result. The `ok` cells
are programs whose refinements agree once instantiated; they stay proved."""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")


def _r(name):
    return f"Result[(where [s: int] (< s {name})), string]"


MK = f"""(def-shell mk [cap: int] -> {_r("cap")}
  (post true) (if (> cap 5) (ok (- cap 1)) (err "x")))
"""
F = f"""(def-shell f [cap: int r: {_r("cap")}] -> int
  (post (or (< result cap) (= result -1)))
  (match r ((Success k) k) ((Error e) -1)))
"""
BOUND = "(post (or (< result cap) (= result -1)))"
ARMS = "((Success k) k) ((Error e) -1)"

# Each was `verified` before the fix; the run-time value breaks the claim.
BAD = {
    # (c 0) returns 99, a value not below 0
    "match-call": MK + f"(def-shell c [cap: int] -> int {BOUND} (match (mk 100) {ARMS}))\n",
    "match-let": MK + f"(def-shell c [cap: int] -> int {BOUND} (let [(r (mk 100))] (match r {ARMS})))\n",
    "match-adt": """(type R (| A (where [s: int] (< s cap))) (| B int))
(def-shell mk [cap: int] -> R (post true) (A (- cap 1)))
(def-shell c [cap: int] -> int (post (< result cap)) (match (mk 100) ((A k) k) ((B e) (- cap 1))))
""",
    # (c 0) returns (ok 99) at a type that says the payload is below 0
    "return-call": MK + f"(def-shell c [cap: int] -> {_r('cap')} (post true) (mk 100))\n",
    # the parameter is named like the solver's value variable
    "param-named-v": """(def-shell f [v: int r: Result[(where [s: int] (< v s)), string]] -> int
  (post (or (> result v) (= result -1))) (match r ((Success k) k) ((Error e) -1)))
(def-shell c [v: int z: Result[(where [s: int] (< s v)), string]] -> int
  (post (or (> result v) (= result -1))) (f v z))
""",
}

OK = {
    "match-call": MK + f"(def-shell c [cap: int] -> int {BOUND} (match (mk cap) {ARMS}))\n",
    "return-call": MK + f"(def-shell c [cap: int] -> {_r('cap')} (post true) (mk cap))\n",
    "call-argument": MK + F + f"(def-shell c [cap: int] -> int {BOUND} (f cap (mk cap)))\n",
    # the caller's name for the bound is the refinement's own binder
    "renamed": F + """(def-shell c [s: int z: Result[(where [q: int] (< q s)), string]] -> int
  (post (or (< result s) (= result -1))) (f s z))
""",
    "literal": F + """(def-shell c [z: Result[(where [q: int] (< q 7)), string]] -> int
  (post (or (< result 7) (= result -1))) (f 7 z))
""",
}


def _verify(tmp, src):
    (tmp / "p.llmll").write_text(src)
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
                       cwd=tmp, capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


@pytest.mark.parametrize("form", list(BAD))
def test_nr6_payload_dependent_twin_not_verified(tmp_path, form):
    rc, out = _verify(tmp_path, BAD[form])
    assert "SOLVER ERROR" not in out and "p.llmll" in out, out
    # `c` is refuted (exit 1) or named as assumed; never proved
    assert (rc == 1 and "REFUTED (liquid-fixpoint): c" in out) or "body-fallback: c" in out, out


@pytest.mark.parametrize("form", list(OK))
def test_nr6_payload_dependent_twin_still_verified(tmp_path, form):
    rc, out = _verify(tmp_path, OK[form])
    assert rc == 0 and "p.llmll \u2014 SAFE (liquid-fixpoint)\n" in out, out
