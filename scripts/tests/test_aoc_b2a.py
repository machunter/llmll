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

Step 3, SCRUT-SEEDED-ALIAS-1: a sum parameter matched twice (directly or
through a let alias) had no value binder, so the two matches' payload binders
were unrelated skolems and a body that relies on their equality was refuted.
A rematched parameter of a datatype declared in this module now gets the
SUM-VALUE-1 value binder; constructor injectivity makes the payloads equal.
`sa_xmod` (an imported sum) was the B2b residue; B2b SCRUT-IMPORTED-TAG-1 makes it SAFE.

Step 4, FQ-CTOR-SYM-COLLIDE-1: constructor, tester and selector names that
`fqCtorSym` prints as one symbol (`Mu-a`/`Mu_a`, `Oc`/`OC`, a constructor
`Ab_0` beside field 0 of `Ab`) stopped the solver. The colliding datatypes
(closed under field sorts) are now dropped from the .fq and every function
that touches them falls back with W-FQ-NAME-COLLIDE; the other functions keep
their verdicts. `cs_sel_payload` and `cs_param` were SAFE before and fall back
on purpose (plan D5, fail-closed).

Expectation kinds:
- SAFE: exit 0, "— SAFE", and none of the fallback / refutation markers.
- REFUTED: exit 1, "— REFUTED", and no SOLVER ERROR.
- FALLBACK (step 4): exit 0, the named functions under "assumed, not
  proved" and "body-fallback:", the others under "body-faithful:", a
  W-FQ-NAME-COLLIDE line naming both source spellings, no SOLVER ERROR.
- FALLBACK_REFUTED (step 4): as FALLBACK, but exit 1 and "— REFUTED".
- STRICT (step 4): `verify --strict-verified-core` exits non-zero.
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
LIB2 = ("(type Bt (| Ap int) (| Mu int) (| Oc))\n"
        "(def-shell mk [k: int] -> Bt (post true) (Mu k))\n")
MK = "(def-shell mk [k: int] -> Result[int, int] (post true) (if (> k 0) (ok k) (err 0)))\n"

SAFE, REFUTED = "SAFE", "REFUTED"
FALLBACK, FALLBACK_REFUTED, STRICT = "FALLBACK", "FALLBACK_REFUTED", "STRICT"

# step 4 prefixes (plan step 4)
U = "(def-shell u [n: int] -> int (post (>= result n)) (+ n 0))\n"
UB = "(def-shell u [n: int] -> int (post (> result n)) (+ n 0))\n"
TD = "(type T (| Mu-a int) (| Mu_a int) (| Cc))\n"
TC = "(type T1 (| Oc) (| Pa int))\n(type T2 (| OC) (| Qb int))\n"
TS = "(type Ab (| Ab_0) (| Ab int))\n"
CS_DASH_F = F + "(let [[y (Mu_a 1)]] (match y ((Mu-a a) (- 0 1)) (_ 0))))\n"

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
    # step 3: SCRUT-SEEDED-ALIAS-1 (before: all REFUTED)
    "sa_alias": (BT + FS + "(match s ((Mu a) (let [[y s]] (match y ((Mu b) (if (= a b) 0 (- 0 1))) (_ (- 0 1))))) (_ 0)))", SAFE),
    "sa_direct": (BT + FS + "(match s ((Mu a) (match s ((Mu b) (if (= a b) 0 (- 0 1))) (_ (- 0 1)))) (_ 0)))", SAFE),
    "sa_alias_outer": (BT + FS + "(let [[y s]] (match y ((Mu a) (match s ((Mu b) (if (= a b) 0 (- 0 1))) (_ (- 0 1)))) (_ 0))))", SAFE),
    "sa_seq": (BT + FS + "(let [[x (match s ((Mu a) a) (_ 0))]] (match s ((Mu b) (if (= x b) 0 (- 0 1))) (_ 0))))", SAFE),
    "sa_call": (BT + H + FS + "(match s ((Mu a) (let [[y s]] (match y ((Mu b) (if (= a b) 0 (h (- 0 1)))) (_ 0)))) (_ 0)))", SAFE),
    "sa_flip": (BT + FS + "(match s ((Mu a) (let [[y s]] (match y ((Mu b) (if (= a b) (- 0 1) 0)) (_ 0)))) (_ 0)))", REFUTED),
    "sa_two_params": (BT + "(def-shell f [s: Bt t: Bt] -> int (post (>= result 0)) (match s ((Mu a) (match t ((Mu b) (if (= a b) 0 (- 0 1))) (_ 0))) (_ 0)))", REFUTED),
    "sa_call_bad": (BT + H + FS + "(match s ((Mu a) (let [[y s]] (match y ((Mu b) (if (= a b) (h (- 0 1)) 0)) (_ 0)))) (_ 0)))", REFUTED),
    "sa_seq_bad": (BT + FS + "(let [[x (match s ((Mu a) a) (_ 0))]] (match s ((Mu b) (if (= x b) (- 0 1) 0)) (_ 0))))", REFUTED),
    "sa_direct_flip": (BT + FS + "(match s ((Mu a) (match s ((Mu b) (if (= a b) (- 0 1) 0)) (_ (- 0 1)))) (_ 0)))", REFUTED),
    "sa_alias_outer_flip": (BT + FS + "(let [[y s]] (match y ((Mu a) (match s ((Mu b) (if (= a b) (- 0 1) 0)) (_ (- 0 1)))) (_ 0))))", REFUTED),
    # B2b SCRUT-IMPORTED-TAG-1 makes it SAFE: the reached imported sum is
    # declared in the importer's .fq, so the rematched parameter gets its
    # value binder (its REFUTED twin is test_aoc_b2b.py's sa_xmod_flip).
    "sa_xmod": ("(import lib2)\n(def-shell f [s: lib2.Bt] -> int (post (>= result 0)) (match s ((Mu a) (match s ((Mu b) (if (= a b) 0 (- 0 1))) (_ 0))) (_ 0)))\n",
                SAFE, {"lib2.llmll": LIB2}),
    # step 4: FQ-CTOR-SYM-COLLIDE-1 (before: SOLVER ERROR, except
    # cs_sel_payload and cs_param, SAFE before and fallback now by D5)
    "cs_dash": (TD + CS_DASH_F, FALLBACK),
    "cs_case": (TC + F + "(let [[y (OC)]] (match y ((OC) 0) (_ (- 0 1)))))", FALLBACK),
    "cs_sel_nullary": (TS + F + "(let [[y (Ab_0)]] (match y ((Ab a) (- 0 1)) (_ 0))))", FALLBACK),
    "cs_sel_payload": (TS + F + "(let [[y (Ab 1)]] (match y ((Ab a) a) (_ 0))))", FALLBACK),
    "cs_param": (TC + "(def-shell g [x: T2] -> T2 (post (= result x)) x)\n" + U, FALLBACK),
    "cs_unrelated": (TD + U, SAFE),
    "cs_unrelated_bad": (TD + UB, REFUTED),
    "cs_mixed": (TD + U + CS_DASH_F, FALLBACK),
    "cs_mixed_bad": (TD + UB + CS_DASH_F, FALLBACK_REFUTED),
    "cs_strict": (TD + CS_DASH_F, STRICT),
    # operator amendment S3: W holds the colliding T, so it is dropped too
    "cs_nested": (TD + "(type W (| Wr T) (| Wn int))\n" + U, SAFE),
}

# step 4: fallback functions, body-faithful functions, spellings the
# W-FQ-NAME-COLLIDE line must name
CS_EXPECT = {
    "cs_dash": (["f"], [], ["'Mu-a'", "'Mu_a'"]),
    "cs_case": (["f"], [], ["'Oc'", "'OC'"]),
    "cs_sel_nullary": (["f"], [], ["'Ab_0'", "field 0 of 'Ab'"]),
    "cs_sel_payload": (["f"], [], ["'Ab_0'", "field 0 of 'Ab'"]),
    "cs_param": (["g"], ["u"], ["'Oc'", "'OC'"]),
    "cs_mixed": (["f"], ["u"], ["'Mu-a'", "'Mu_a'"]),
    "cs_mixed_bad": (["f"], ["u"], ["'Mu-a'", "'Mu_a'"]),
}

PBT = {"da_dead_wild", "da_dead_ctor_arm", "da_live_wild", "da_live_ctor_arm",
       "if_payload", "if_mixed", "if_call", "arm_let_same", "res_if", "res_twice",
       "res_twice_bad", "if_payload_bad", "if_mixed_bad", "if_call_bad",
       "arm_let_shadow", "res_if_bad",
       "sa_alias", "sa_direct", "sa_alias_outer", "sa_seq", "sa_call", "sa_flip",
       "sa_two_params", "sa_call_bad", "sa_seq_bad", "sa_direct_flip",
       "sa_alias_outer_flip"}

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


def _run(tmp_path: Path, name: str, cmd: str, extra: str = "", flags=()):
    program, _, files = _cell(name)
    for fn, src in files.items():
        (tmp_path / fn).write_text(src)
    p = tmp_path / f"{name}.llmll"
    p.write_text(program + "\n" + extra)
    r = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + [cmd, *flags, p.name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", sorted(CELLS))
def test_b2a_verify(tmp_path, name):
    _, expect, _ = _cell(name)
    flags = ("--strict-verified-core",) if expect == STRICT else ()
    code, out = _run(tmp_path, name, "verify", flags=flags)
    assert "SOLVER ERROR" not in out, out
    if expect == STRICT:
        assert code != 0, out
    elif expect in (FALLBACK, FALLBACK_REFUTED):
        fallback, faithful, spellings = CS_EXPECT[name]
        if expect == FALLBACK:
            assert code == 0, out
            assert "— SAFE" in out, out
        else:
            assert code == 1, out
            assert "— REFUTED" in out, out
        collide = [ln for ln in out.splitlines() if "W-FQ-NAME-COLLIDE" in ln]
        assert collide, out
        for fn in fallback:
            assert any(f"'{fn}'" in ln and all(sp in ln for sp in spellings)
                       for ln in collide), (fn, out)
        lines = {ln.strip().split(":", 1)[0]: ln.strip().split(":", 1)[1]
                 for ln in out.splitlines()
                 if ln.strip().startswith(("body-faithful:", "body-fallback:"))}
        got_fb = [x.strip() for x in lines.get("body-fallback", "").split(",") if x.strip()]
        got_ff = [x.strip() for x in lines.get("body-faithful", "").split(",") if x.strip()]
        assert sorted(got_fb) == sorted(fallback), out
        assert sorted(got_ff) == sorted(faithful), out
        if expect == FALLBACK:
            assert "assumed, not proved: " + ", ".join(sorted(fallback)) in out, out
    elif expect == SAFE:
        assert code == 0, out
        assert "— SAFE" in out, out
        for bad in NOT_IN_SAFE:
            assert bad not in out, (bad, out)
        if name.startswith("cs_"):
            assert "body-faithful: u" in out, out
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
