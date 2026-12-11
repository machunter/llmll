"""AoC batch B2c (v0.47.1): PAYLOAD-RETURN-CHECK-1 and the call-result rule.

Plan: /Volumes/MindExt/llmll-worktrees/loop-runs/aoc-b2c/plan.md (Rev 4),
section "Test harness". Two rows:

- PAYLOAD-RETURN-CHECK-1 (step 1): a function whose declared return type is a
  sum or `Result` with a refined payload arm owes that refinement at each
  return leaf, under the leaf's path condition and the pre. A constructor
  leaf `(C e)` owes `p_C(e)` (clause `return-payload:C`, value variable
  `_bv_payload`). A parameter or call-result leaf whose declared type carries
  the same payload refinement is reflexive. Any other leaf shape sends the
  function to fallback (`Refused by: payload-return`), never to a refutation
  of a correct body.
- The call-result rule (step 2, not in this file yet): a call result whose
  callee declares the same payload refinement is passed on at a call site
  without falling back.

The Day 5 cores are byte copies of the AoC 2026 Day 5 solutions in
`fixtures/aoc2026/day05/`. Every cell copies its program into `tmp_path` and
runs there, so no `.verified.json` is written in the repo.
"""
import os
import pathlib
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures" / "aoc2026" / "day05"

H = """(type Nat (where [x: int] (>= x 0)))
(type Pos (where [x: int] (>= x 1)))
(type Divisor (where [x: int] (>= x 1)))
(type Button (| Append Nat) (| Div Divisor) (| Oct))
(type Box (| B Pos) (| E))
(def-shell kind [btn: Button] -> int (post (and (>= result 0) (<= result 2))) (match btn ((Append a) 0) ((Div a) 1) ((Oct) 2)))
(def-shell divby [x: Nat btn: Button] -> int (post (>= result 0)) (match btn ((Append a) 0) ((Div a) (/ x a)) ((Oct) 0)))
(def-shell g [r: Result[Pos, int]] -> int (post (>= result 1)) (match r ((Success p) p) ((Error e) 1)))
(def-shell mk [a: Nat] -> Button (post (>= a 0)) (if (>= a 1) (Div a) (Append a)))
"""


def msg(c):
    return f"the payload of the returned '{c}' does not satisfy its declared refinement"


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _write(tmp, body, name="p.llmll", header=True):
    (tmp / name).write_text((H if header else "") + body)
    return name


def _fallback_names(out):
    names = []
    for line in out.splitlines():
        s = line.strip()
        if s.startswith("body-fallback:"):
            names += [n.strip() for n in s[len("body-fallback:"):].split(",") if n.strip()]
    return names


# --- step 1: PAYLOAD-RETURN-CHECK-1 ---------------------------------------

RC_REFUTED = {
    "box_int": ("(def-shell mkb [n: int] -> Box (post true) (B n))\n", "mkb", "B"),
    "result_ok": ("(def-shell mk3 [n: int] -> Result[Pos, int] (post true) (ok n))\n", "mk3", "ok"),
    "result_err": ("(def-shell mke [n: int] -> Result[int, Pos] (post true) (if (> n 0) (ok n) (err n)))\n",
                   "mke", "err"),
    "let_ctor": ("(def-shell mkv [n: int] -> Box (post true) (let [[x (B n)]] x))\n", "mkv", "B"),
    "twin_div0": ("(def-shell mk0 [a: Nat] -> Button (post (>= a 0)) (if (>= a 1) (Div a) (Div 0)))\n",
                  "mk0", "Div"),
    "def_box": ("(def mkd [n: int] -> Box (post true) (B n))\n", "mkd", "B"),
    "param_v": ("(def-shell mkz [v: int] -> Box (post true) (if (> v 0) (B 0) E))\n", "mkz", "B"),
}


@pytest.mark.parametrize("cid", sorted(RC_REFUTED))
def test_rc_refuted(tmp_path, cid):
    body, fn, ctor = RC_REFUTED[cid]
    f = _write(tmp_path, body)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    refuted = [l for l in out.splitlines() if "REFUTED" in l]
    assert refuted, out
    assert any(fn in l for l in refuted), out
    assert msg(ctor) in out, out


RC_SAFE = {
    "guarded": "(def-shell mkg [n: int] -> Box (post true) (if (> n 0) (B n) E))\n",
    "pre": "(def-shell mkp [n: int] -> Box (pre (>= n 1)) (post true) (B n))\n",
    "err_guarded": "(def-shell mke [n: int] -> Result[int, Pos] (post true) (if (> n 0) (err n) (ok n)))\n",
    "repro_mk": "",
    "param_fwd": "(def-shell fw [b: Box] -> Box (post true) b)\n",
    "let_ctor_ok": "(def-shell mkv2 [n: Pos] -> Box (post true) (let [[x (B n)]] x))\n",
    "callres_leaf": "(def-shell wrap [a: Nat] -> Button (post true) (mk a))\n",
    "callres_alias_leaf": "(def-shell wrap [a: Nat] -> Button (post true) (let [[b (mk a)] [c b]] c))\n",
    "match_rebuild": "(def-shell rb [b: Box] -> Box (post true) (match b ((B p) (B p)) ((E) (E))))\n",
    "param_v_ok": "(def-shell mkw [v: int] -> Box (post true) (if (> v 0) (B v) E))\n",
}


@pytest.mark.parametrize("cid", sorted(RC_SAFE))
def test_rc_safe(tmp_path, cid):
    f = _write(tmp_path, RC_SAFE[cid])
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc == 0, out
    assert "SAFE" in out, out
    assert "REFUTED" not in out, out
    assert "payload-return" not in out, out


RC_UNPLACED = {
    "param_other_ref": ("(def-shell fw2 [r: Result[Nat, int]] -> Result[Pos, int] (post true) r)\n", "fw2"),
    "callres_nopost": ("(def-shell mkn [a: Nat] -> Button (Div a))\n"
                       "(def-shell wrapn [a: Nat] -> Button (post true) (mkn a))\n", "wrapn"),
    "callres_otherref": ("(def-shell mkn2 [n: Nat] -> Result[Nat, int] (post true) (ok n))\n"
                         "(def-shell wrap2 [n: Nat] -> Result[Pos, int] (post true) (mkn2 n))\n", "wrap2"),
    "pair_payload": ("(type PL (where [p: (int, int)] (> (first p) 0)))\n"
                     "(type Bx (| B PL) (| E))\n"
                     "(def-shell mkp2 [q: (int, int)] -> Bx (post true) (B q))\n", "mkp2"),
}
# `pair_payload` is M12's program as measured, without `H`: `H`'s `Box`
# already declares a constructor `B`, and a second `B` is a check error.
RC_NO_HEADER = {"pair_payload"}


@pytest.mark.parametrize("cid", sorted(RC_UNPLACED))
def test_rc_unplaced_fallback(tmp_path, cid):
    body, fn = RC_UNPLACED[cid]
    f = _write(tmp_path, body, header=cid not in RC_NO_HEADER)
    rc, out = _run(tmp_path, ["verify", f])
    assert "REFUTED" not in out, out
    assert "SOLVER ERROR" not in out, out
    assert "Refused by: payload-return" in out, out
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert f"{fn} (body-outside-fragment)" in out, out


def test_rc_nopost_unchanged(tmp_path):
    f = _write(tmp_path, "(def-shell mkn [a: Nat] -> Button (Div a))\n")
    rc, out = _run(tmp_path, ["verify", f])
    assert "mkn" in _fallback_names(out), out
    assert "REFUTED" not in out, out
    assert "payload-return" not in out, out
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert "mkn (no-post)" in out, out


DAY5_RETURNERS = {
    "a": ["make-button"],
    "b": ["make-button"],
    "c": ["kind-button", "decode"],
}


def _copy_day5(tmp, which):
    name = f"solution-{which}-core.llmll"
    shutil.copy(FIXTURES / name, tmp / name)
    return name


@pytest.mark.parametrize("which", ["a", "b", "c"])
def test_day5_return_check(tmp_path, which):
    f = _copy_day5(tmp_path, which)
    rc, out = _run(tmp_path, ["verify", f])
    assert "REFUTED" not in out, out
    fb = _fallback_names(out)
    for fn in DAY5_RETURNERS[which]:
        assert fn not in fb, out
    assert "payload-return" not in out, out


@pytest.mark.parametrize("which", ["a", "b", "c"])
def test_day5_llmll_test(tmp_path, which):
    f = _copy_day5(tmp_path, which)
    rc, out = _run(tmp_path, ["test", f])
    assert "Failed:  0" in out, out
