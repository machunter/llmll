"""AoC B2b step 9 adversary (branch attack), finding M1: the verifier's
constructor-marking bound sets (UPPER-BINDER-VERIFY-1, plan D8) are tested
only with user-sum constructor names, and QU1 (step 2) now refuses every such
binder at `check`. The builtin Response constructors (RNone, RText, RCode,
RErr, RList, RBytes) are in the emitter's constructor set (`aliasCtorNames`
over an alias map that merges `builtinAliases`) but QU1 does not refuse them
as binders, so they are the only end-to-end witnesses that a binder named like
a constructor is read as a variable. Each cell below passes on the snapshot
(bdfc1835) and fails under one of these mutants, all of which survive
test_aoc_b2b.py:

  mV  own contract marked without the parameters (dsAll: paramSet -> {})
  mW  body marked without the parameters (markBody: paramSet -> {})
      -> meas_bad becomes a FALSE SAFE (non-decreasing measure accepted)
  mX  measureMap marked without the parameters (ps -> {})
  mZ  payloadRefinement marked without its binder (x0 -> {})

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""

import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

SAFE, REFUTED = "SAFE", "REFUTED"

ID = ("(def-shell id [RCode: int] -> int (pre (> RCode 10)) (post (= result RCode)) RCode)\n")
CNT = ("(def-shell cnt [RCode: int k: int] -> int (pre (and (>= k 0) (<= k RCode))) "
       "(post (>= result 0)) (decreases (- RCode k)) (if (>= k RCode) 0 (cnt RCode (+ k 1))))\n")
BIG = "(type Big (where [RCode: int] (> RCode 10)))\n"
PAY = (BIG + "(type S (| Sa Big) (| Sb))\n"
       "(def-shell f [s: S] -> int (post (>= result 0)) (match s ((Sa k) (- k 5)) ((Sb) 0)))\n")

CELLS = {
    # own pre/post over a parameter named like a builtin constructor (mV, mW)
    "post_ok": ("(def-shell g [RCode: int] -> int (pre (>= RCode 0)) (post (= result RCode)) RCode)\n", SAFE),
    "post_bad": ("(def-shell g [RCode: int] -> int (pre (>= RCode 0)) (post (= result RCode)) (+ RCode 1))\n",
                 REFUTED),
    # callee contract substituted at a call site (mV, mW)
    "call_ok": (ID + "(def-shell c [n: int] -> int (pre (> n 10)) (post (> result 10)) (id n))\n", SAFE),
    "call_bad": (ID + "(def-shell c [n: int] -> int (pre (> n 10)) (post (> result 11)) (id n))\n", REFUTED),
    # the I35 shape with a builtin constructor name: the argument must be substituted
    "callpre_bad": ("(def-shell need [RNone: int] -> int (pre (> RNone 10)) (post (> result 10)) 11)\n"
                    "(def-shell caller [RNone: int] -> int (pre (> RNone 10)) (post (> result 10)) (need 0))\n",
                    REFUTED),
    # measure over the parameter (mV, mX); its non-decreasing twin is a false SAFE under mW
    "meas_ok": (CNT, SAFE),
    "meas_bad": (CNT.replace("(cnt RCode (+ k 1))", "(cnt RCode k)"), REFUTED),
    # refinement binder (where) and payload refinement (mZ)
    "where_ok": (BIG + "(def-shell need [p: Big] -> int (post (> result 10)) 11)\n"
                 "(def-shell caller [q: Big] -> int (post (> result 10)) (need q))\n", SAFE),
    "where_bad": (BIG + "(def-shell need [p: Big] -> int (post (> result 10)) 11)\n"
                  "(def-shell caller [q: Big] -> int (post (> result 10)) (need 0))\n", REFUTED),
    "pay_ok": (PAY, SAFE),
    "pay_bad": (PAY.replace("(- k 5)", "(- k 12)"), REFUTED),
    # let and pattern binders (the walk's own scoping)
    "let_ok": ("(def-shell g [n: int] -> int (post (>= result 0)) "
               "(let [[RNone (+ n 0)]] (if (>= RNone 0) RNone 0)))\n", SAFE),
    "let_bad": ("(def-shell g [n: int] -> int (post (>= result 0)) "
                "(let [[RNone (+ n 0)]] (if (>= RNone 0) RNone n)))\n", REFUTED),
    "match_ok": ("(type Bx2 (| Bx int) (| Oz))\n(def-shell f [b: Bx2] -> int (post (>= result 0)) "
                 "(match b ((Bx RCode) (if (>= RCode 0) RCode 0)) (_ 0)))\n", SAFE),
    "match_bad": ("(type Bx2 (| Bx int) (| Oz))\n(def-shell f [b: Bx2] -> int (post (>= result 0)) "
                  "(match b ((Bx RCode) RCode) (_ 0)))\n", REFUTED),
}


@pytest.mark.parametrize("name", sorted(CELLS))
def test_adv9_builtin_ctor_named_binder_is_variable(tmp_path, name):
    src, expect = CELLS[name]
    f = tmp_path / f"{name}.llmll"
    f.write_text(src)
    chk = subprocess.run([os.environ["LLMLL_BIN"], "check", f.name], cwd=tmp_path,
                         capture_output=True, text=True, timeout=300)
    assert chk.returncode == 0, chk.stdout + chk.stderr   # QU1 does not refuse these names
    r = subprocess.run([os.environ["LLMLL_BIN"], "verify", f.name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    assert "SOLVER ERROR" not in out, out
    if expect == SAFE:
        assert r.returncode == 0 and "— SAFE" in out and "partial" not in out, out
    else:
        assert r.returncode == 1 and "— REFUTED" in out, out
