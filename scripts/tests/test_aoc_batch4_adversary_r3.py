"""Soundness-adversary round-3 cells for AoC batch 4 (SCRUT-UNSEEDED-TAG-1).

ADV3-C1, roadmap BV-NAME-RESERVE-1 (CRITICAL, closed: both parsers now refuse
the name with kind invalid-name; pre-existing since <= v0.44.2): a parameter named like
an internal let binder (`_bv_y_0`) shares its `$tag` skolem with the fresh
binder of `(let [[y ...]] ...)`. The n-ary MATCH-WIDEN-2 clause keys the inner
match on the env-resolved binder `_bv_y_0`, which is the parameter's own name,
so the inner arm's guard contradicts the outer arm's guard and the live arm's
constraint is vacuous. W-FQ-NAME-COLLIDE does not fire (it fires on the
all-nullary-enum twin). Every program here returns -1 on `(f (Oc))`.

ADV3-H1, roadmap SCRUT-UNLINKED-REFUTE-1 (HIGH, open; v0.45.0 verified these only through the ADV2-G1 vacuity): a match on a let-bound constructor or a
let alias of a call result gets a tag skolem linked to nothing, so a wildcard
arm that no run reaches is reported REFUTED. PBT passes on both programs.

The remaining cells record the attacks that found nothing.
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
BT3 = "(type Bt (| Ap int) (| Oc) (| Pc))\n"
MK = "(def-shell mk [k: int] -> Bt (post true) (Mu k))\n"

PROGRAMS = {
    # ADV3-C1: false verified (param name == fresh let binder name)
    "c1_col": BT + "(def-shell f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Mu 1)]] (match y ((Oc) 0) (_ (- 0 1))))) (_ 0)))\n",
    "c1_col_def": BT + "(def f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Mu 1)]] (match y ((Oc) 0) (_ (- 0 1))))) (_ 0)))\n",
    "c1_col_reg": BT3 + "(def-shell f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Ap 5)]] (match y ((Ap a) (- 0 1)) ((Oc) 0) ((Pc) 0)))) (_ 0)))\n",
    "c1_col_reg2": BT3 + "(def-shell f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Pc)]] (match y ((Ap a) 0) ((Oc) 0) ((Pc) (- 0 1))))) (_ 0)))\n",
    # ADV3-H1: false refutation (run never violates the post)
    "h1_letoc": BT + "(def-shell f [n: int] -> int (post (>= result 0)) (let [[y (Oc)]] (match y ((Oc) 0) (_ (- 0 1)))))\n",
    "h1_chain": BT + MK + "(def-shell f [n: int] -> int (post (>= result 0)) (let [[y (mk n)]] (let [[z y]] (match y ((Oc) (match z ((Oc) 0) (_ (- 0 1)))) (_ 0)))))\n",
    # found nothing: correct refutations (runs violate the post)
    "ok_wild_call": BT + MK + "(def-shell f [n: int] -> int (post (>= result 0)) (match (mk n) ((Oc) 0) (_ (- 0 1))))\n",
    "ok_arm_call": BT + MK + "(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Oc) (match (mk 1) ((Oc) 0) (_ (- 0 1)))) (_ 0)))\n",
    "ok_col_call": BT + MK + "(def-shell f [_bv_call_mk_0: Bt] -> int (post (>= result 0)) (match _bv_call_mk_0 ((Oc) (match (mk 1) ((Oc) 0) (_ (- 0 1)))) (_ 0)))\n",
    # aliased sum (`(type Ct Bt)`): kills the mutant that drops `nub` in buildDeclTags
    "ok_alias_nub": BT + "(type Ct Bt)\n(def-shell mk [k: int] -> Ct (post true) (Mu k))\n"
                    "(def-shell f [n: int] -> int (post (>= result 0)) (let [[y (mk n)]] (match y ((Oc) 0) (_ (- 0 1)))))\n",
    # found nothing: fall back (never verified)
    "fb_two_sums": BT + "(type Ct (| Xa) (| Xb))\n(def-shell f [n: int] -> int (post (>= result 0)) (let [[y (Mu 1)]] (match y ((Oc) 0) ((Xa) 0) (_ (- 0 1)))))\n",
    "fb_payload_scrut": "(type In (| P int) (| Q int) (| R))\n(type Out (| W In) (| Z))\n"
                        "(def-shell f [x: Out] -> int (post (>= result 0)) (match x ((W i) (match i ((R) 0) (_ (- 0 1)))) ((Z) 0)))\n",
    "fb_foreign_ctor_param": BT + "(type Ct (| Xa) (| Xb))\n(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Xa) 0) ((Xb) 0) (_ (- 0 1))))\n",
}


def _verify(tmp_path: Path, name: str, *flags):
    p = tmp_path / f"{name}.llmll"
    p.write_text(PROGRAMS[name])
    r = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", *flags, p.name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _not_verified(tmp_path, name):
    code, out = _verify(tmp_path, name, "--strict-verified-core")
    assert code == 1, out


# BV-NAME-RESERVE-1: a parameter that spells an internal `_bv_` binder is
# refused at parse with kind invalid-name. `ok_col_call` (parameter
# `_bv_call_mk_0`) was a correct refutation; it is now refused the same way.
@pytest.mark.parametrize("name", ["c1_col", "c1_col_def", "c1_col_reg", "c1_col_reg2", "ok_col_call"])
def test_adv3_c1_internal_name_param_never_verified(tmp_path, name):
    p = tmp_path / f"{name}.llmll"
    p.write_text(PROGRAMS[name])
    r = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["--json", "verify", "--strict-verified-core", p.name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    code, out = r.returncode, r.stdout + r.stderr
    assert code == 1, out
    assert '"kind":"invalid-name"' in out.replace(" ", ""), out
    assert "spells an internal verifier name" in out, out


@pytest.mark.xfail(strict=True, reason="SCRUT-UNLINKED-REFUTE-1 (ADV3-H1): unlinked tag skolem refutes an unreachable wildcard arm")
@pytest.mark.parametrize("name", ["h1_letoc", "h1_chain"])
def test_adv3_h1_no_false_refutation(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert "REFUTED" not in out, out


@pytest.mark.parametrize("name", ["ok_wild_call", "ok_arm_call", "ok_alias_nub"])
def test_adv3_real_violation_is_refuted(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 1 and "REFUTED" in out, out


@pytest.mark.parametrize("name", ["fb_two_sums", "fb_payload_scrut", "fb_foreign_ctor_param"])
def test_adv3_unresolvable_match_falls_back(tmp_path, name):
    code, out = _verify(tmp_path, name)
    assert code == 0 and "W-BODY-FALLBACK" in out, out
    _not_verified(tmp_path, name)
