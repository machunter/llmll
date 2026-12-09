"""AoC batch B2a: sum-tag facts on local sums.

Plan: loop-runs/aoc-b2a/plan.md (Rev 2); design: docs/design/aoc-batching-proposal.md
§2 B2a.

Step 1, SCRUT-DEAD-ARM-PRE-1: a match on a let-bound sum value adds a tester
fact (`_bv_tagfact_N`) that ties the tag binder to the value. It names the
match's branch binders, which every constraint environment declares
(ARM-CALL-FREEVAR-1), but the call-pre and descent scopes left those names out,
so the fact was dropped there and a call in a dead arm was refuted.

Step 2, SCRUT-IF-FREEVAR-1: the arm links of a match on a path-local value
(a let binder or a call result, in one `if` branch or one outer arm) named that
value from binders every environment declares, so the other paths' constraints
held a free variable (W-FQ-FREEVAR) and the VC was withdrawn. The links now
ride the match's own `_bv_tagfact_N` fact.

Expectation kinds:
- SAFE: exit 0, "— SAFE", and none of the fallback / refutation markers.
- REFUTED: exit 1, "— REFUTED", and no SOLVER ERROR.
- PBT: the post as a check block; `llmll test` passes every SAFE cell and
  fails every REFUTED one. Recursive cells (`down`) get no PBT cell.

Every SAFE cell has a REFUTED twin whose arm is reached. Gated on LLMLL_BIN.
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
H = "(def h [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
F = "(def-shell f [n: int] -> int (post (>= result 0)) "
FS = "(def-shell f [s: Bt] -> int (post (>= result 0)) "
D = ("(def-shell down [n: int] -> int (pre (>= n 0)) (post (>= result 0)) "
     "(decreases n) ")
MK = "(def-shell mk [k: int] -> Result[int, int] (post true) (if (> k 0) (ok k) (err 0)))\n"

SAFE, REFUTED = "SAFE", "REFUTED"

# name -> (program, expect) or (program, expect, {filename: source})
CELLS = {
    # step 1: SCRUT-DEAD-ARM-PRE-1
    "da_dead_wild": (BT + H + F + "(let [[y (Oc)]] (match y ((Oc) 0) (_ (h (- 0 1))))))", SAFE),
    "da_dead_ctor_arm": (BT + H + F + "(let [[y (Mu 5)]] (match y ((Oc) (h (- 0 1))) (_ 0))))", SAFE),
    "da_dead_desc": (BT + D + "(let [[y (Oc)]] (match y ((Oc) 0) (_ (down (+ n 1))))))", SAFE),
    "da_live_wild": (BT + H + F + "(let [[y (Mu 5)]] (match y ((Oc) 0) (_ (h (- 0 1))))))", REFUTED),
    "da_live_ctor_arm": (BT + H + F + "(let [[y (Oc)]] (match y ((Oc) (h (- 0 1))) (_ 0))))", REFUTED),
    "da_live_desc": (BT + D + "(let [[y (Mu 1)]] (match y ((Oc) 0) (_ (down (+ n 1))))))", REFUTED),
    # step 2: SCRUT-IF-FREEVAR-1 (before: W-FQ-FREEVAR, f assumed)
    "if_payload": (BT + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) a) (_ (- 0 1)))) 0))", SAFE),
    "if_mixed": (BT + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Oc) (- 0 1)) ((Mu a) a) (_ 0))) 0))", SAFE),
    "if_call": (BT + H + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) (h a)) (_ (- 0 1)))) 0))", SAFE),
    "arm_let_same": (BT + FS + "(match s ((Mu a) (let [[t (Mu a)]] (match t ((Mu b) (if (= a b) 0 (- 0 1))) (_ (- 0 1))))) (_ 0)))", SAFE),
    "res_if": (MK + F + "(if (> n 0) (let [[r (mk n)]] (match r ((Success a) (if (> a 0) a 0)) ((Error e) 0))) 0))", SAFE),
    "res_twice": (MK + F + "(if (> n 0) (let [[r (mk n)]] (match r ((Success a) (match r ((Success b) (if (= a b) 0 (- 0 1))) ((Error e) 0))) ((Error e) 0))) 0))", SAFE),
    "res_twice_bad": (MK + F + "(if (> n 0) (let [[r (mk n)]] (match r ((Success a) (match r ((Success b) (if (= a b) (- 0 1) 0)) ((Error e) 0))) ((Error e) 0))) 0))", REFUTED),
    "if_payload_bad": (BT + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) (- 0 a)) (_ 0))) 0))", REFUTED),
    "if_mixed_bad": (BT + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Oc) 0) ((Mu a) (- 0 a)) (_ 0))) 0))", REFUTED),
    "if_call_bad": (BT + H + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) (h (- 0 a))) (_ 0))) 0))", REFUTED),
    "arm_let_shadow": (BT + FS + "(match s ((Mu a) (let [[s (Mu (+ a 1))]] (match s ((Mu b) (if (= a b) 0 (- 0 1))) (_ 0)))) (_ 0)))", REFUTED),
    "res_if_bad": (MK + F + "(if (> n 0) (let [[r (mk n)]] (match r ((Success a) (- 0 1)) ((Error e) 0))) 0))", REFUTED),
}

PBT = {"da_dead_wild", "da_dead_ctor_arm", "da_live_wild", "da_live_ctor_arm",
       "if_payload", "if_mixed", "if_call", "arm_let_same", "res_if", "res_twice",
       "res_twice_bad", "if_payload_bad", "if_mixed_bad", "if_call_bad",
       "arm_let_shadow", "res_if_bad"}

NOT_IN_SAFE = ("REFUTED", "W-BODY-FALLBACK", "W-FQ-FREEVAR", "W-FQ-NAME-COLLIDE",
               "assumed, not proved", "call-pre unchecked", "SOLVER ERROR")


def _cell(name):
    c = CELLS[name]
    return c[0], c[1], (c[2] if len(c) > 2 else {})


def _check_for(program):
    if "[s: Bt t: Bt]" in program:
        return '(check "f" (for-all [s: Bt t: Bt] (>= (f s t) 0)))\n'
    if "[s: Bt]" in program:
        return '(check "f" (for-all [s: Bt] (>= (f s) 0)))\n'
    return '(check "f" (for-all [n: int] (>= (f n) 0)))\n'


def _run(tmp_path: Path, name: str, cmd: str, extra: str = ""):
    program, _, files = _cell(name)
    for fn, src in files.items():
        (tmp_path / fn).write_text(src)
    p = tmp_path / f"{name}.llmll"
    p.write_text(program + "\n" + extra)
    r = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + [cmd, p.name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", sorted(CELLS))
def test_b2a_verify(tmp_path, name):
    _, expect, _ = _cell(name)
    code, out = _run(tmp_path, name, "verify")
    assert "SOLVER ERROR" not in out, out
    if expect == SAFE:
        assert code == 0, out
        assert "— SAFE" in out, out
        for bad in NOT_IN_SAFE:
            assert bad not in out, (bad, out)
    else:
        assert code == 1, out
        assert "— REFUTED" in out, out


@pytest.mark.parametrize("name", sorted(PBT))
def test_b2a_pbt(tmp_path, name):
    program, expect, _ = _cell(name)
    code, out = _run(tmp_path, name, "test", extra=_check_for(program))
    assert "1 properties" in out, out
    if expect == SAFE:
        assert code == 0, out
    else:
        assert code != 0, out
