"""AoC B2c step 2 adversary (attempt 1): tests proposed by the soundness adversary.

Adopted into scripts/tests/ (unpinned, plan D9) in step 2 attempt 2.

- CALLRES-MATCH-PAYLOAD-1 (HIGH, new): a function whose declared return is a
  refined-payload sum rebuilds a constructor from a payload binder taken out of
  a `match` on a CALL RESULT. The callee is verified, so the binder does carry
  the refinement, but the return-payload constraint does not know it and the
  correct body is REFUTED ("the payload of the returned ... does not satisfy
  its declared refinement"). v0.47.0 says SAFE. The class: a return leaf whose
  payload term is a match-payload binder of a call result. Any fix (assume the
  callee's payload refinement under D3 R1-R3, or classify the leaf as unplaced
  -> fallback) passes these cells; only a refutation fails them.
- UNPLACED-ARMS (MEDIUM, mutation survivors): two arms of classifyReturnLeaf
  that send a leaf to fallback are not pinned by any cell:
    * ctorLeaf `lookup ... Nothing -> Nothing` (a leaf term that is not a
      constructor of the return type, e.g. `(first p)`), mutant Mb;
    * ctorLeaf `| otherwise -> Nothing` (a refinement exprToPred cannot
      translate), mutant Mc.
  Turning either into `Just []` makes the function body-faithful and verified
  with no return check, and with step 2 its call results become reflexive.
"""
import os
import pathlib
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300

H = """(type Nat (where [x: int] (>= x 0)))
(type Pos (where [x: int] (>= x 1)))
(type Divisor (where [x: int] (>= x 1)))
(type Button (| Append Nat) (| Div Divisor) (| Oct))
(type Box (| B Pos) (| E))
(def-shell kind [btn: Button] -> int (post (and (>= result 0) (<= result 2))) (match btn ((Append a) 0) ((Div a) 1) ((Oct) 2)))
(def-shell divby [x: Nat btn: Button] -> int (post (>= result 0)) (match btn ((Append a) 0) ((Div a) (/ x a)) ((Oct) 0)))
"""


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _write(tmp, body, header=True):
    (tmp / "p.llmll").write_text((H if header else "") + body)
    return "p.llmll"


# --- CALLRES-MATCH-PAYLOAD-1 ------------------------------------------------

CALLRES_MATCH = {
    # rebuild the same constructor from a call result's payload binder
    "same_ctor": ("(def-shell mk [a: Nat] -> Button (post true) (if (>= a 1) (Div a) (Append a)))\n"
                  "(def-shell re [a: Nat] -> Button (post true) "
                  "(match (mk a) ((Div d) (Div d)) ((Append q) (Append q)) ((Oct) Oct)))\n", "re"),
    # Result payload, Success binder re-wrapped with ok
    "result_ok": ("(def-shell mko [a: Pos] -> Result[Pos, int] (post true) (ok a))\n"
                  "(def-shell re3 [a: Pos] -> Result[Pos, int] (post true) "
                  "(match (mko a) ((Success p) (ok p)) ((Error e) (err e))))\n", "re3"),
    # payload moved into a different sum type with the same refinement
    "cross_type": ("(def-shell mkb [a: Pos] -> Box (post true) (B a))\n"
                   "(def-shell re4 [a: Pos] -> Button (post true) "
                   "(match (mkb a) ((B p) (Div p)) ((E) Oct)))\n", "re4"),
}


@pytest.mark.parametrize("cid", sorted(CALLRES_MATCH))
def test_callres_match_payload_not_refuted(tmp_path, cid):
    body, fn = CALLRES_MATCH[cid]
    f = _write(tmp_path, body)
    rc, out = _run(tmp_path, ["verify", f])
    assert "REFUTED" not in out, out
    assert "does not satisfy its declared refinement" not in out, out
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert f"refuted: {fn}" not in out, out


def test_callres_match_payload_runtime_holds(tmp_path):
    """The body CALLRES_MATCH[same_ctor] keeps its payload refinement when run."""
    body, _ = CALLRES_MATCH["same_ctor"]
    body += ('(check "re payload" :subject re (for-all [a: int] (if (>= a 0) '
             '(match (re a) ((Div d) (>= d 1)) ((Append q) (>= q 0)) ((Oct) true)) true)))\n')
    f = _write(tmp_path, body)
    rc, out = _run(tmp_path, ["test", f])
    assert "Failed:  0" in out, out


# --- UNPLACED-ARMS -----------------------------------------------------------

UNPLACED = {
    # a leaf term that is not a constructor of the return type (mutant Mb)
    "non_ctor_leaf": ("(def-shell sh [p: (Button, int)] -> Button (post true) (first p))\n", "sh", True),
    # a payload refinement exprToPred cannot translate (mutant Mc)
    "untranslatable_ref": ("(type NE (where [s: string] (string-contains s \"a\")))\n"
                           "(type SB (| S NE) (| N))\n"
                           "(def-shell mks [s: string] -> SB (post true) (S s))\n", "mks", False),
}


@pytest.mark.parametrize("cid", sorted(UNPLACED))
def test_unplaced_arm_falls_back(tmp_path, cid):
    body, fn, header = UNPLACED[cid]
    f = _write(tmp_path, body, header=header)
    rc, out = _run(tmp_path, ["verify", f])
    assert "REFUTED" not in out, out
    assert "Refused by: payload-return" in out, out
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert f"{fn} (body-outside-fragment)" in out, out


def test_unplaced_non_ctor_leaf_caller_not_verified(tmp_path):
    """Step 2 interaction: the non-constructor leaf's call result must not be
    trusted. On mutant Mb `sh` is verified and `user` is passed on."""
    f = _write(tmp_path,
               "(def-shell sh [p: (Button, int)] -> Button (post true) (first p))\n"
               "(def-shell user [x: Nat] -> int (post (>= result 0)) "
               "(divby x (sh (pair (Div 0) 1))))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert "sh (body-outside-fragment)" in out, out


# --- CALLRES-MATCH-PAYLOAD-1 fix (route (a), step 2 attempt 2) --------------
#
# The fix: a match on a call result (direct, or a let alias of one) whose
# callee passes D3 R1-R3 gives each payload binder of a refined arm that arm's
# declared payload refinement, ONLY inside the arm (a tag-guarded fact on the
# match's own path, after the call). The cells below are the operator's
# must-fail twins: the post twin P1 (AoC I49) is SAFE; a callee that fails
# R1-R3 gives no fact; a refuted callee makes the caller not verified; a fact
# seeded outside its arm, or into every constraint env, is caught.

def test_callres_match_post_twin_safe(tmp_path):
    """P1 (AoC I49): the post twin of F1 is SAFE."""
    f = _write(tmp_path,
               "(def-shell mk [a: Nat] -> Button (post true) (if (>= a 1) (Div a) (Append a)))\n"
               "(def-shell re [a: Nat] -> int (post (>= result 1)) "
               "(match (mk a) ((Div d) d) ((Append q) 1) ((Oct) 1)))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc == 0, out
    assert "SAFE" in out and "REFUTED" not in out, out


def test_callres_match_let_alias_safe(tmp_path):
    """The fact follows a let binding of the call and a let alias of it."""
    f = _write(tmp_path,
               "(def-shell mk [a: Nat] -> Button (post true) (if (>= a 1) (Div a) (Append a)))\n"
               "(def-shell re [a: Nat] -> int (post (>= result 1)) "
               "(let [[b (mk a)] [c b]] (match c ((Div d) d) ((Append q) 1) ((Oct) 1))))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc == 0, out
    assert "SAFE" in out and "REFUTED" not in out, out


def test_callres_match_result_post_twin_safe(tmp_path):
    """The Result form of P1 (COMP-3 clause)."""
    f = _write(tmp_path,
               "(def-shell mko [a: Pos] -> Result[Pos, int] (post true) (ok a))\n"
               "(def-shell u [a: Pos] -> int (post (>= result 1)) "
               "(match (mko a) ((Success p) p) ((Error e) 1)))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc == 0, out
    assert "SAFE" in out and "REFUTED" not in out, out


def test_callres_match_nopost_callee_no_fact(tmp_path):
    """R3: a callee with no post gives no fact (as on v0.47.0): `re` is never
    verified on mkn's unchecked return. Its check fails without the fact, and
    PAYLOAD-FACT-DROP-1 (VERDICT-FIXES-1, U2) reports that failure as not
    proved, with the callee named; before, `re` was refuted."""
    f = _write(tmp_path,
               "(def-shell mkn [a: Nat] -> Button (if (>= a 1) (Div a) (Append a)))\n"
               "(def-shell re [a: Nat] -> int (post (>= result 1)) "
               "(match (mkn a) ((Div d) d) ((Append q) 1) ((Oct) 1)))\n")
    rc, out = _run(tmp_path, ["verify", f])
    assert rc == 0 and "abstraction fallback: re (payload-fact:mkn)" in out, out
    assert "assumed, not proved: re" in out and "\u2705" not in out, out
    assert "REFUTED" not in out, out
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0 and "\u2705" not in out, out


def test_callres_match_nopost_imported_no_fact(tmp_path):
    """R3 across modules: strict does not flag an imported no-post callee
    (plan M7), so only the missing fact keeps `re` from a false verified."""
    (tmp_path / "plib.llmll").write_text(
        "(type Nat (where [x: int] (>= x 0)))\n"
        "(type Divisor (where [x: int] (>= x 1)))\n"
        "(type Button (| Append Nat) (| Div Divisor) (| Oct))\n"
        "(def-shell mkn [a: Nat] -> Button (if (>= a 1) (Div a) (Append a)))\n")
    rc, out = _run(tmp_path, ["verify", "plib.llmll"])
    assert rc == 0, out
    (tmp_path / "puse.llmll").write_text(
        "(import plib)\n"
        "(def-shell re [a: int] -> int (pre (>= a 0)) (post (>= result 1)) "
        "(match (plib.mkn a) ((Div d) d) ((Append q) 1) ((Oct) 1)))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "puse.llmll"])
    assert rc != 0, out
    assert "✅" not in out, out


def test_callres_match_fallback_imported_disclosed(tmp_path):
    """A callee with a post whose body falls back: the caller rests on an
    unproved import, which strict names."""
    (tmp_path / "plibf.llmll").write_text(
        "(type Nat (where [x: int] (>= x 0)))\n"
        "(type Divisor (where [x: int] (>= x 1)))\n"
        "(type Button (| Append Nat) (| Div Divisor) (| Oct))\n"
        "(def-shell kind [btn: Button] -> int (post (and (>= result 0) (<= result 2))) "
        "(match btn ((Append a) 0) ((Div a) 1) ((Oct) 2)))\n"
        "(def-shell mkf [a: Nat] -> Button (post true) (let [[z (kind (Div 5))]] (Div a)))\n")
    rc, out = _run(tmp_path, ["verify", "plibf.llmll"])
    assert "mkf" in out and "body-fallback" in out, out
    (tmp_path / "pusef.llmll").write_text(
        "(import plibf)\n"
        "(def-shell re [a: int] -> int (pre (>= a 0)) (post (>= result 1)) "
        "(match (plibf.mkf a) ((Div d) d) ((Append q) 1) ((Oct) 1)))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "pusef.llmll"])
    assert rc != 0, out
    assert "depend on unproved imported contracts" in out and "plibf.mkf" in out, out


def test_callres_match_refuted_callee_not_verified(tmp_path):
    """A callee whose wrong return is refuted: the caller is not verified."""
    f = _write(tmp_path,
               "(def-shell mk0 [a: Nat] -> Button (post true) (if (>= a 1) (Div a) (Div 0)))\n"
               "(def-shell re [a: Nat] -> int (post (>= result 1)) "
               "(match (mk0 a) ((Div d) d) ((Append q) 1) ((Oct) 1)))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert "refuted: mk0" in out, out
    rc, out = _run(tmp_path, ["verify", "--trust-report", f])
    lines = out.splitlines()
    start = lines.index("  re:")
    block = []
    for ln in lines[start + 1:]:
        if "──" in ln or (ln.startswith("  ") and not ln.startswith("   ") and ln.rstrip().endswith(":")):
            break
        block.append(ln)
    text = "\n".join(block)
    assert "depends-on-refuted" in text, out
    assert "post: verified" not in text, out


OUTSIDE_ARM = {
    # an uninhabited refined arm: its fact seeded outside the arm (unguarded)
    # is `false` on every path, so `u` would verify vacuously; `(mkk 0)` gives
    # `(K 0)` and `u` returns 0.
    "sum": ("(type Never (where [x: int] (and (> x 5) (< x 3))))\n"
            "(type NB2 (| N Never) (| K int))\n"
            "(def-shell mkk [a: int] -> NB2 (post true) (K a))\n"
            "(def-shell u [a: int] -> int (post (>= result 1)) "
            "(match (mkk a) ((N z) 1) ((K k) k)))\n"),
    "result": ("(type Never (where [x: int] (and (> x 5) (< x 3))))\n"
               "(def-shell mkr [a: int] -> Result[Never, int] (post true) (err a))\n"
               "(def-shell u [a: int] -> int (post (>= result 1)) "
               "(match (mkr a) ((Success z) 1) ((Error k) k)))\n"),
}


@pytest.mark.parametrize("cid", sorted(OUTSIDE_ARM))
def test_callres_match_fact_only_inside_arm(tmp_path, cid):
    f = _write(tmp_path, OUTSIDE_ARM[cid], header=False)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert "refuted: u" in out, out


ALL_ARMS_EMPTY = {
    # every arm uninhabited and the callee's pre false: a fact placed in
    # every constraint env (on the payload binders) would make the call's own
    # pre obligation vacuous. The fact must ride the match's path, after it.
    "sum": ("(type Never (where [x: int] (and (> x 5) (< x 3))))\n"
            "(type NB (| N Never) (| M Never))\n"
            "(def-shell mkn [a: int] -> NB (pre false) (post true) (N 0))\n"
            "(def-shell u [a: int] -> int (post (>= result 1)) "
            "(match (mkn a) ((N z) 1) ((M k) 1)))\n", "mkn"),
    "result": ("(type Never (where [x: int] (and (> x 5) (< x 3))))\n"
               "(def-shell mkr [a: int] -> Result[Never, Never] (pre false) (post true) (ok 0))\n"
               "(def-shell u [a: int] -> int (post (>= result 1)) "
               "(match (mkr a) ((Success z) 1) ((Error k) 1)))\n", "mkr"),
}


@pytest.mark.parametrize("cid", sorted(ALL_ARMS_EMPTY))
def test_callres_match_fact_not_in_every_env(tmp_path, cid):
    body, callee = ALL_ARMS_EMPTY[cid]
    f = _write(tmp_path, body, header=False)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", f])
    assert rc != 0, out
    assert f"call-site precondition of '{callee}' not satisfied in 'u'" in out, out
