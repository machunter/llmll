"""SCRUT-UNLINKED-REFUTE-1: a match on a let-bound sum value links its tag to
the value.

A `let` binder whose RHS is a constructor term (or a variable of a datatype
sort) is declared at its datatype, and the match elimination adds
`(tag = k) <=> is$C_k(v)` for every constructor of the sum. Before, the binder
was declared `int` and its tag was a skolem linked to nothing, so a wildcard
arm that no run reaches was reported REFUTED (and a let alias of a constructor
crashed the solver with a sort error).

Cells:
- SAFE: every run satisfies the post; verify proves it body-faithfully.
- REFUTED: a run violates the post; verify still refutes it.
- fallback: the match is still not translated (payload arm on a let-bound
  value, an `if`-valued let).
- PBT parity: `llmll test`, with the post stated as a check block, passes
  every SAFE cell and fails every REFUTED one.

Gated on LLMLL_BIN.
"""

import os
import shlex
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
BT = "(type Bt (| Ap int) (| Mu int) (| Oc))\n"
MK = "(def-shell mk [k: int] -> Bt (post true) (Mu k))\n"
HEAD = "(def-shell f [n: int] -> int (post (>= result 0)) "

SAFE = {
    "h1_letoc": BT + HEAD + "(let [[y (Oc)]] (match y ((Oc) 0) (_ (- 0 1)))))\n",
    "h1_chain": BT + MK + HEAD + "(let [[y (mk n)]] (let [[z y]] (match y ((Oc) (match z ((Oc) 0) (_ (- 0 1)))) (_ 0)))))\n",
    "w_wildlive": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Oc) (- 0 1)) (_ 0))))\n",
    "w_cal": BT + HEAD + "(let [[y (Oc)]] (let [[z y]] (match z ((Oc) 0) (_ (- 0 1))))))\n",
    "alias3": BT + HEAD + "(let [[y (Oc)]] (let [[z y]] (let [[w z]] (match w ((Oc) 0) (_ (- 0 1)))))))\n",
    "enum_b": "(type E (| A) (| B) (| C))\n" + HEAD + "(let [[y (B)]] (match y ((B) 0) (_ (- 0 1)))))\n",
    # payload arms on a let-bound value (MATCH-SCRUT-BIND, now reached through
    # the datatype-sorted binder)
    "w_mu": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Mu a) 0) (_ (- 0 1)))))\n",
    "w_pay": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Mu a) (- a 1)) (_ 0))))\n",
    "t4": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Ap a) (- 0 1)) ((Mu b) (- b 5)) ((Oc) (- 0 1)))))\n",
    "t6": BT + HEAD + "(let [[y (Oc)]] (match y ((Ap a) (- 0 1)) ((Mu b) (- 0 1)) ((Oc) 0))))\n",
}

REFUTED = {
    "s3": BT + HEAD + "(let [[y (Oc)]] (match y ((Oc) (- 0 1)) (_ 0))))\n",
    "ok_wild_call": BT + MK + HEAD + "(match (mk n) ((Oc) 0) (_ (- 0 1))))\n",
    "ok_arm_call": BT + MK + "(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Oc) (match (mk 1) ((Oc) 0) (_ (- 0 1)))) (_ 0)))\n",
    "ok_alias_nub": BT + "(type Ct Bt)\n(def-shell mk [k: int] -> Ct (post true) (Mu k))\n"
                    + HEAD + "(let [[y (mk n)]] (match y ((Oc) 0) (_ (- 0 1)))))\n",
    "cal_refute": BT + HEAD + "(let [[y (Oc)]] (let [[z y]] (match z ((Oc) (- 0 1)) (_ 0)))))\n",
    # twins of the payload-arm cells: the reached arm violates the post
    "t1": BT + HEAD + "(let [[y (Ap 5)]] (match y ((Mu a) 0) (_ (- 0 1)))))\n",
    "t2": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Mu a) (- 0 1)) (_ 0))))\n",
    "t3": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Mu a) (- a 6)) (_ 0))))\n",
    "t5": BT + HEAD + "(let [[y (Mu 5)]] (match y ((Ap a) (- 0 1)) ((Mu b) (- b 6)) ((Oc) 0))))\n",
}

FALLBACK = {
    "w_if": BT + HEAD + "(let [[y (if (> n 0) (Oc) (Oc))]] (match y ((Oc) 0) (_ (- 0 1)))))\n",
}

PROGRAMS = {**SAFE, **REFUTED, **FALLBACK}


# PBT parity: `llmll test` runs check blocks only, so each parity cell states
# the post as a property of f.
CHECK_N = '(check "f" (for-all [n: int] (>= (f n) 0)))\n'
CHECK_S = '(check "f" (for-all [s: Bt] (>= (f s) 0)))\n'


def _check_for(name):
    return CHECK_S if "[s: Bt]" in PROGRAMS[name] else CHECK_N


def _run(tmp_path: Path, name: str, *args, extra=""):
    p = tmp_path / f"{name}.llmll"
    p.write_text(PROGRAMS[name] + extra)
    r = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + [*args, p.name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", sorted(SAFE))
def test_let_bound_scrutinee_is_proved(tmp_path, name):
    code, out = _run(tmp_path, name, "verify")
    assert code == 0, out
    assert "SAFE" in out and "REFUTED" not in out, out
    assert "W-BODY-FALLBACK" not in out, out
    assert "body-faithful: f" in out.replace("mk, ", ""), out


@pytest.mark.parametrize("name", sorted(REFUTED))
def test_real_violation_is_still_refuted(tmp_path, name):
    code, out = _run(tmp_path, name, "verify")
    assert code == 1 and "REFUTED" in out, out


@pytest.mark.parametrize("name", sorted(FALLBACK))
def test_untranslated_match_still_falls_back(tmp_path, name):
    code, out = _run(tmp_path, name, "verify")
    assert code == 0 and "W-BODY-FALLBACK" in out, out


@pytest.mark.parametrize("name", sorted(SAFE))
def test_pbt_passes_every_safe_cell(tmp_path, name):
    code, out = _run(tmp_path, name, "test", extra=_check_for(name))
    assert code == 0 and "1 properties" in out, out


@pytest.mark.parametrize("name", sorted(REFUTED))
def test_pbt_fails_every_refuted_cell(tmp_path, name):
    code, out = _run(tmp_path, name, "test", extra=_check_for(name))
    assert code != 0 and "1 properties" in out, out
