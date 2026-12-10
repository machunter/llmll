"""AoC batch B2b: uppercase binders, imported sums, enum call scrutinees,
literal measure components.

Plan: loop-runs/aoc-b2b/plan.md (Rev 3); design: docs/design/aoc-batching-proposal.md
§2 B2b, §3, §4.

Step 1, UPPER-BINDER-VERIFY-1 (verifier, D8): the .fq printers read every
uppercase name as a constructor. A parameter `L` printed as the global
constant `ctor_l`, a call site's substitution missed it, and the caller's own
pre "proved" the callee's (`up.llmll` was SAFE, a false `verified`); arithmetic
over it (a measure, `(= result L)`, a `let` binder `L`) stopped the solver. A
name is now a constructor only when it is a declared constructor that no
binder in scope shadows.

Step 2, the same row's checker half (QU1, refuse at check): a value binder
(parameter, let or destructuring binder, match binder, lambda parameter,
for-all, do or where binder) whose name is a constructor of a user sum in
scope, import closure included, is the check error binder-names-constructor.

Step 3, XMOD-CTOR-POST-1 (part 1): the importer's .fq had no `data` line for an
imported sum, so a constructor term of one stopped the solver. The imported
sums an entry reaches are now declared exactly as local ones (plan D3/Q4), and
the collision pass runs over the combined declarations with the datatype name
as one more image (D4): a collision drops and routes (W-FQ-NAME-COLLIDE),
never unifies. PARITY: a program with its libraries inlined gets the same
verdict.

Step 4, XMOD-CTOR-POST-1 (part 2, D5): a qualified constructor value `m.C`
(`sums.NoProblem`, `(lib2.Mu n)`) of a sum declared in a cached module `m`
fell back (`var`, `app:lib2.Mu`). In a definition's contract and body it now
resolves to `C` before translation, unless a binder named `C` is in scope.
Patterns are not rewritten (QUAL-CTOR-PAT-1).

Step 5, SCRUT-IMPORTED-TAG-1: a match on a value of an imported sum kept the
range-only tag: no is$ tester facts and no path-local links (ADV-1 read only
the entry's own sums). A dead arm was checked as live (`it_tag` REFUTED), and a
match on an imported call result stopped the solver. The sums the .fq declares
(local or reached imported, D2) now get the tester facts, the moved links and
the SEEDED-ALIAS value binder. A sum a collision drops stays routed whole.

Step 6, CALLEE-POST-CTOR-EQ-1 (D1): a callee post's equality between a
payload-sum parameter and a bare nullary constructor, `(= bt Oct)`, is assumed
at the call site in tag form: decided when the argument is a constructor
literal, `(= b$tag k)` when it is a caller parameter the body matches. Any
other argument, and every equality with a payload constructor term
`(= bt (Append 3))`, stays unassumed. The callee pre is not rewritten.

Step 7, SCRUT-CALL-ENUM-1 (D9): a match written on an enum-returning call,
`(match (classify b) ...)`, tested a tag variable that nothing linked to the
call value, so the callee post never reached the arms (`digit?` REFUTED), and
a call result of an enum had no upper bound (the descent of `run1`/`run3`
failed). Such a match is now lowered to the let-bound form, and an enum call
result carries its tag range 0..n-1 whether or not the callee post is assumed.

Step 8, DECREASES-LIT-COMPONENT-1 (D10): a literal measure component sent the
closed goal `0 >= 0` (or a closed descent such as `0 < 1`) to the solver, which
stopped ("RHS without single conjunct"). Closed comparisons are now decided:
a true one emits nothing, a false one keeps its constraint with rhs `false`.
A literal or variable component that does not decrease still fails descent.

Expectation kinds (plan "Test harness"):
- SAFE: exit 0, "— SAFE", none of NOT_IN_SAFE.
- REFUTED: exit 1, "— REFUTED", no SOLVER ERROR.
- NOTVER: `--strict-verified-core`; exit 1, no SOLVER ERROR, never "— SAFE",
  and "— REFUTED" or "not verified".
- NOCRASH: no SOLVER ERROR and no "Cannot unify"; any exit and verdict.
- FALLBACK / FALLBACK_REFUTED / STRICT: as test_aoc_b2a.py, from CX_EXPECT.
- CHECK_ERROR: `llmll check`; exit non-zero, CHECK_TEXT[name] in the output.
- UNASSUMED: exit 0, the callee-post fallback line for `user` and "assumed,
  not proved"; no SOLVER ERROR, no W-FQ-FREEVAR.
- TERM (inside the SAFE item): the sidecar has termination_verified for each
  function in TERM_FNS[name].
- FAITHFUL (inside the SAFE item): each function in FAITHFUL[name] is on the
  body-faithful line and on no body-fallback or callee-post fallback line.
- PBT: a check block run by `llmll test`; SAFE passes, REFUTED fails.

Every SAFE cell has a REFUTED or not-verified twin. Gated on LLMLL_BIN.
"""

import json
import os
import shlex
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
FIXTURES = Path(__file__).parent / "fixtures" / "aoc_b2b"

SAFE, REFUTED, NOTVER, NOCRASH = "SAFE", "REFUTED", "NOTVER", "NOCRASH"
FALLBACK, FALLBACK_REFUTED, STRICT = "FALLBACK", "FALLBACK_REFUTED", "STRICT"
CHECK_ERROR, UNASSUMED = "CHECK_ERROR", "UNASSUMED"

# Common prefixes (plan "Test harness", verbatim).
F = "(def-shell f [n: int] -> int (post (>= result 0)) "
H = "(def h [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
U = "(def-shell u [n: int] -> int (post (>= result n)) (+ n 0))\n"
UB = "(def-shell u [n: int] -> int (post (> result n)) (+ n 0))\n"


def _fixture(name):
    return (FIXTURES / name).read_text()


def _edit(src, old, new):
    assert old in src, (old, src)
    return src.replace(old, new)


P5 = _fixture("day06_b_p5.llmll")
P6 = _fixture("p6.llmll")
UP_OK = ("(def-shell need [L: int] -> int (pre (> L 10)) (post (> result 10)) 11)\n"
         "(def-shell caller [L: int] -> int (pre (> L 10)) (post (> result 10)) (need L))\n")
UB_PRE = "(def-shell g [L: int] -> int (pre (= L 3)) (post (= result 3)) L)\n"
UB_POST = "(def-shell g [L: int] -> int (pre (>= L 0)) (post (= result L)) L)\n"
UB_CALLPRE = ("(def-shell h [L: int] -> int (pre (> L 0)) (post (>= result 0)) L)\n"
              "(def-shell c [L: int] -> int (pre (> L 0)) (post (>= result 0)) (h L))\n")
UB_CALLPOST = ("(def-shell id [L: int] -> int (pre (> L 10)) (post (= result L)) L)\n"
               "(def-shell caller [n: int] -> int (pre (> n 10)) (post (> result 10)) (id n))\n")
UB_LET_G = "(def-shell g [n: int] -> int (post (>= result 0)) (let [[L (+ n 0)]] (if (>= L 0) L 0)))\n"
UB_LET_H = "(def-shell h [n: int] -> int (pre (>= n 1)) (post (>= result 1)) (let [[L n]] L))\n"
UB_REFINE = ("(type Big (where [X: int] (> X 10)))\n"
             "(def-shell need [p: Big] -> int (post (> result 10)) 11)\n"
             "(def-shell caller [q: Big] -> int (post (> result 10)) (need q))\n")
UB_CTOR = "(type Bt (| Ap int) (| Oc))\n(def-shell g [n: int] -> Bt (post (= result Oc)) Oc)\n"
UB_FN = ("(def-shell Twice [n: int] -> int (post (= result (+ n n))) (+ n n))\n"
         "(def-shell u [n: int] -> int (post (= result (+ n n))) (Twice n))\n")
UB_XLIB = "(def-shell f [Oc: int] -> int (pre (> Oc 0)) (post (> result 0)) Oc)\n"
UB_XLB = "(type Bq (| Zz int) (| Oc))\n"
BTX = "(type Btn (| Ap int) (| Oct))\n"
BX2 = "(type Bx2 (| Bx int) (| Oct))\n"
ULIB = "(type Bt (| Ap int) (| Oc))\n"
UB_XCLASH = "(import ula)\n(import ulb)\n(def-shell g [n: int] -> int (post (> result 0)) (ula.f 1))\n"

# Step 3 module prefixes (plan "Test harness", verbatim). A module file is
# named after its prefix in lowercase.
SUMS = "(type Problem (| NoProblem) (| BadMagic) (| BadSample int))\n"
LIB2 = "(type Bt (| Ap int) (| Mu int) (| Oc))\n(def-shell mk [k: int] -> Bt (post true) (Mu k))\n"
NEST = "(type In (| I1 int) (| I2))\n(type Out (| O1 In) (| O2))\n"
COL = "(type Color (| Red) (| Green))\n"
LA = "(type At (| Ap int) (| Oc))\n"
LB = "(type Bq (| Zz int) (| Oc))\n"
LB2 = "(type At (| Zz int) (| Qq))\n"
LE = "(type Et (| OC) (| Pe int))\n"
LC = "(type Ct (| Mu_a int) (| Kk))\n"
LD = "(type Dt (| Mu-a int) (| Jj))\n"
LH = "(type Pt (| Ha int) (| Hb))\n"
LF = "(type B-t (| Fa int) (| Fb))\n"
LG = "(type B_t (| Ga int) (| Gb))\n"

# Step 6 (CALLEE-POST-CTOR-EQ-1) prefixes, verbatim from the plan.
BTN = ("(type Button (| Append int) (| Oct))\n(def-shell button-arg [bt: Button] -> int "
       "(post (=> (= bt Oct) (= result 0))) (match bt ((Append n) n) ((Oct) 0)))\n")
BTNF = BTN.replace("(= bt Oct)", "(= Oct bt)")
BTNP = ("(type Button (| Append int) (| Oct))\n(def-shell button-arg [bt: Button] -> int "
        "(pre (= bt Oct)) (post (= result 0)) (match bt ((Append n) n) ((Oct) 0)))\n")
TRI = ("(type Tri (| Ta int) (| Tb) (| Tc))\n(def-shell tri-arg [t: Tri] -> int "
       "(post (=> (= t Tc) (= result 0))) (match t ((Ta n) n) ((Tb) 1) ((Tc) 0)))\n")
BTQ = ("(type Button (| Append int) (| Oct))\n(def-shell button-arg [bt: Button] -> int "
       "(post (=> (= bt (Append 3)) (= result 0))) "
       "(match bt ((Append n) (if (= n 3) 0 n)) ((Oct) 0)))\n")
UN = "(def-shell user [n: int] -> int (post (= result 0)) "
UBT = "(def-shell user [b: Button] -> int (post (= result 0)) "


def OPEN(m):
    return f"(import {m})\n(open {m})\n"


MODS = {"sums": SUMS, "lib2": LIB2, "nest": NEST, "col": COL, "la": LA, "lb": LB,
        "lb2": LB2, "le": LE, "lc": LC, "ld": LD, "lh": LH, "lf": LF, "lg": LG,
        "btnlib": BTN}


def _files(*mods):
    return {f"{m}.llmll": MODS[m] for m in mods}


X_NULLARY = OPEN("sums") + "(def classify [x: int] -> Problem (post (= result NoProblem)) NoProblem)"
X_PAYLOAD = OPEN("sums") + "(def classify [x: int] -> Problem (post (= result (BadSample x))) (BadSample x))"
X_NESTED = OPEN("nest") + "(def-shell g [n: int] -> Out (post (= result (O1 (I1 n)))) (O1 (I1 n)))"
X_ENUM = OPEN("col") + "(def-shell g [n: int] -> Color (post (= result Red)) Red)"
X_QUAL_NULLARY = ("(import sums)\n(def-shell classify [x: int] -> sums.Problem "
                  "(post (= result sums.NoProblem)) sums.NoProblem)")
X_QUAL_PAYLOAD = "(import lib2)\n(def-shell f [n: int] -> lib2.Bt (post (= result (lib2.Mu n))) (lib2.Mu n))"
X_OPEN_QUAL = OPEN("lib2") + "(def-shell f [n: int] -> Bt (post (= result (lib2.Mu n))) (Mu n))"
CX_CASE = OPEN("la") + OPEN("le") + "(def-shell g [e: Et] -> At (post (= result Oc)) Oc)\n"
CX_DASH = OPEN("lc") + OPEN("ld") + "(def-shell g [d: Dt] -> Ct (post (= result Kk)) Kk)\n"
CX_LOCAL_SEL = (OPEN("lh") + "(type Qt (| Ha_0) (| Qb int))\n"
                "(def-shell g [n: int] -> Pt (post (= result Hb)) Hb)\n")
CX_LOCAL_CASE = (OPEN("la") + "(type Lt (| OC) (| Lq int))\n"
                 "(def-shell g [n: int] -> At (post (= result Oc)) Oc)\n")
CX_TYPE_DASH = OPEN("lf") + OPEN("lg") + "(def-shell g [a: B-t] -> B_t (post (= result Gb)) Gb)\n"
CX_CASE_ONE = OPEN("la") + OPEN("le") + "(def-shell g [n: int] -> At (post (= result Oc)) Oc)"

# Step 5 programs (plan step 5 witnesses, verbatim).
IT_TAG = OPEN("lib2") + F + "(let [[y (Mu 2)]] (match y ((Oc) (- 0 1)) (_ 0))))"
IT_CALL_LET = "(import lib2)\n" + F + "(let [[y (lib2.mk n)]] (match y ((Oc) 0) ((Mu a) 1) ((Ap a) 2))))"
IT_CALL_DIRECT = "(import lib2)\n" + F + "(match (lib2.mk n) ((Mu a) (if (> a 0) a 0)) (_ 1)))"
IT_OPEN_CALL = OPEN("lib2") + F + "(let [[y (mk n)]] (match y ((Oc) 0) ((Mu a) 1) ((Ap a) 2))))"
IT_QUAL_LET = "(import lib2)\n" + F + "(let [[y (lib2.Mu 2)]] (match y ((Oc) (- 0 1)) (_ 0))))"

# name -> (program, expect) or (program, expect, {filename: source}).
# A program "@fixture:<file>" is copied from fixtures/aoc_b2b; a .ast.json
# fixture is verified as is.
CELLS = {
    # step 1: UPPER-BINDER-VERIFY-1 (brackets in the plan give v0.46.1)
    "ub_up": ("@fixture:up.llmll", REFUTED),                 # [SAFE: false verified]
    "ub_low": ("@fixture:low.llmll", REFUTED),
    "ub_up_ok": (UP_OK, SAFE),
    "ub_up_json": ("@fixture:up.ast.json", REFUTED),         # [SAFE: false verified]
    "ub_up_ok_json": ("@fixture:upok.ast.json", SAFE),
    "ub_p5": ("@fixture:day06_b_p5.llmll", SAFE),            # [SOLVER ERROR]
    "ub_p5_bad": (_edit(P5, "(cnt L (+ k 1))", "(cnt L k)"), NOTVER),
    "ub_p5_wf_bad": (_edit(P5, "(pre (and (>= k 0) (<= k L)))", "(pre (>= k 0))"), NOTVER),
    "ub_p6": ("@fixture:p6.llmll", SAFE),
    "ub_p6_bad": (_edit(P6, "(post (>= result 0))", "(post (>= result 1))"), REFUTED),
    "ub_pre": (UB_PRE, SAFE),                                # [SOLVER ERROR]
    "ub_pre_bad": (_edit(UB_PRE, "(post (= result 3))", "(post (= result 4))"), REFUTED),
    "ub_post": (UB_POST, SAFE),                              # [SOLVER ERROR]
    "ub_post_bad": (_edit(UB_POST, "(post (= result L)) L)", "(post (= result L)) (+ L 1))"), REFUTED),
    "ub_callpre": (UB_CALLPRE, SAFE),
    "ub_callpre_bad": (_edit(UB_CALLPRE, "(h L))", "(h (- 0 5)))"), REFUTED),  # [SOLVER ERROR]
    "ub_callpost": (UB_CALLPOST, SAFE),                      # [SOLVER ERROR]
    "ub_callpost_bad": (_edit(UB_CALLPOST, "(post (> result 10)) (id n)", "(post (> result 11)) (id n)"), REFUTED),
    "ub_let": (UB_LET_G + UB_LET_H, SAFE),                   # [SOLVER ERROR]
    "ub_let_bad": (UB_LET_G + _edit(UB_LET_H, "(post (>= result 1))", "(post (>= result 2))"), REFUTED),
    "ub_refine": (UB_REFINE, SAFE),
    "ub_refine_bad": (_edit(UB_REFINE, "(need q)", "(need 0)"), REFUTED),
    "ub_ctor_keep": (UB_CTOR, SAFE),
    "ub_ctor_keep_bad": (_edit(UB_CTOR, "(post (= result Oc)) Oc)", "(post (= result Oc)) (Ap n))"), REFUTED),
    "ub_fn_upper": (UB_FN, SAFE),
    "ub_fn_upper_bad": (_edit(UB_FN, "(def-shell u [n: int] -> int (post (= result (+ n n)))",
                              "(def-shell u [n: int] -> int (post (= result (+ n (+ n 1))))"), REFUTED),
    "ub_xmod_lib": (UB_XLIB, SAFE),                          # [SOLVER ERROR]
    "ub_xmod_lib_bad": (_edit(UB_XLIB, "(post (> result 0))", "(post (> result 1))"), REFUTED),
    "ub_xmod_clash": (UB_XCLASH, SAFE, {"ula.llmll": UB_XLIB, "ulb.llmll": UB_XLB}),  # [REFUTED: false]
    "ub_xmod_clash_bad": (_edit(UB_XCLASH, "(ula.f 1)", "(ula.f 0)"), REFUTED,
                          {"ula.llmll": UB_XLIB, "ulb.llmll": UB_XLB}),
    # step 2: UPPER-BINDER-VERIFY-1, the checker refusal (QU1); run with `check`
    "ub_shadow_param_payload": (BTX + "(def-shell f [Oct: int] -> int (post (>= result 0)) (if (>= Oct 0) Oct 0))",
                                CHECK_ERROR),
    "ub_shadow_param_enum": ("(type Col (| Red) (| Green))\n"
                             "(def-shell f [Red: int] -> int (post (>= result 0)) (if (>= Red 0) Red 0))",
                             CHECK_ERROR),
    "ub_shadow_param_sum": (BTX + "(def-shell f [Oct: Btn] -> Btn (post (= result Oct)) Oct)", CHECK_ERROR),
    "ub_shadow_let": (BTX + "(def-shell f [n: int] -> int (post (>= result 0)) (let [[Oct 5]] Oct))",
                      CHECK_ERROR),
    "ub_shadow_let_fv": (BTX + "(def-shell f [n: int] -> Btn (post (= result Oct)) (let [[Oct (Ap n)]] Oct))",
                         CHECK_ERROR),                      # [SAFE: false verified]
    "ub_shadow_match": (BX2 + "(def-shell f [b: Bx2] -> int (post (>= result 0)) "
                        "(match b ((Bx Oct) (if (>= Oct 0) Oct 0)) (_ 0)))", CHECK_ERROR),
    "ub_shadow_forall": (BX2 + "(def-shell f [n: int] -> int (post (>= result 0)) 0)\n"
                         '(check "c" (for-all [Oct: int] (>= (f Oct) 0)))', CHECK_ERROR),
    "ub_shadow_import": ("(import ulib)\n(def-shell f [Oc: int] -> int (post (>= result 0)) (if (>= Oc 0) Oc 0))",
                         CHECK_ERROR, {"ulib.llmll": ULIB}),
    "ub_shadow_json": ("@fixture:shadow_let_fv.ast.json", CHECK_ERROR),
    "ub_shadow_lambda": (BTX + "(def-shell f [n: int] -> int (post (>= result 0)) "
                         "(let [[g (fn [Oct: int] (if (>= Oct 0) Oct 0))]] (g n)))", CHECK_ERROR),
    "ub_shadow_destr": (BTX + "(def-shell f [n: int] -> int (post (>= result 0)) "
                        "(let [((pair Oct b) (pair n n))] (if (>= Oct 0) Oct 0)))", CHECK_ERROR),
    "ub_shadow_do": ("(import wasi.io (capability stdout :deterministic false))\n" + BTX
                     + "(def-shell f [s: int] -> (int, Command) "
                     '(do [Oct <- (pair s (wasi.io.stdout "a")) :discard] (pair Oct (wasi.io.stdout "b"))))',
                     CHECK_ERROR),
    "ub_shadow_where": (BTX + "(type Big (where [Oct: int] (> Oct 10)))\n"
                        "(def-shell f [p: Big] -> int (post (> result 10)) p)", CHECK_ERROR),
    # step 3: XMOD-CTOR-POST-1, imported sums declared in the importer's .fq
    "x_nullary": (X_NULLARY, SAFE, _files("sums")),                       # [SOLVER ERROR]
    "x_nullary_bad": (_edit(X_NULLARY, "NoProblem)) NoProblem)", "NoProblem)) BadMagic)"), REFUTED,
                      _files("sums")),
    "x_payload": (X_PAYLOAD, SAFE, _files("sums")),                       # [SOLVER ERROR]
    "x_payload_bad": (_edit(X_PAYLOAD, "(BadSample x))) (BadSample x))", "(BadSample x))) (BadSample (+ x 1)))"),
                      REFUTED, _files("sums")),
    "x_nested": (X_NESTED, SAFE, _files("nest")),
    "x_nested_bad": (_edit(X_NESTED, "(O1 (I1 n)))) (O1 (I1 n)))", "(O1 (I1 n)))) (O1 (I1 (+ n 1))))"),
                     REFUTED, _files("nest")),
    "x_enum": (X_ENUM, SAFE, _files("col")),                              # [SAFE]
    "x_enum_bad": (_edit(X_ENUM, "Red)) Red)", "Red)) Green)"), REFUTED, _files("col")),
    "x_p6": ("(import lib2)\n" + F + "(let [[y (lib2.mk n)]] (match y ((Oc) 0) ((Mu a) 1) ((Ap a) 2))))",
             NOCRASH, _files("lib2")),                                    # [SOLVER ERROR]
    "x_p7": ("(import lib2)\n" + F + "(match (lib2.mk n) ((Mu a) (if (> a 0) a 0)) (_ 1)))",
             NOCRASH, _files("lib2")),                                    # [SOLVER ERROR]
    "x_open_call": (OPEN("lib2") + F + "(let [[y (mk n)]] (match y ((Oc) 0) ((Mu a) 1) ((Ap a) 2))))",
                    NOCRASH, _files("lib2")),                             # [SOLVER ERROR]
    "cx_dup_ctor": ("(import la)\n(import lb)\n" + U, CHECK_ERROR, _files("la", "lb")),
    "cx_dup_type": ("(import la)\n(import lb2)\n" + U, CHECK_ERROR, _files("la", "lb2")),
    "cx_case": (CX_CASE + U, FALLBACK, _files("la", "le")),                # [SOLVER ERROR]
    "cx_case_wrong": (_edit(CX_CASE, "Oc)) Oc)", "Oc)) (Ap 1))") + U, FALLBACK, _files("la", "le")),
    "cx_dash": (CX_DASH + U, FALLBACK, _files("lc", "ld")),
    "cx_dash_wrong": (_edit(CX_DASH, "Kk)) Kk)", "Kk)) (Mu_a 1))") + U, FALLBACK, _files("lc", "ld")),
    "cx_local_sel": (CX_LOCAL_SEL + U, FALLBACK, _files("lh")),
    "cx_local_sel_wrong": (_edit(CX_LOCAL_SEL, "Hb)) Hb)", "Hb)) (Ha n))") + U, FALLBACK, _files("lh")),
    "cx_local_case": (CX_LOCAL_CASE + U, FALLBACK, _files("la")),
    "cx_local_case_wrong": (_edit(CX_LOCAL_CASE, "Oc)) Oc)", "Oc)) (Ap n))") + U, FALLBACK, _files("la")),
    "cx_type_dash": (CX_TYPE_DASH + U, FALLBACK, _files("lf", "lg")),     # [SOLVER ERROR]
    "cx_type_dash_wrong": (_edit(CX_TYPE_DASH, "Gb)) Gb)", "Gb)) (Ga 1))") + U, FALLBACK, _files("lf", "lg")),
    "cx_case_one": (CX_CASE_ONE, SAFE, _files("la", "le")),
    "cx_case_one_bad": (_edit(CX_CASE_ONE, "Oc)) Oc)", "Oc)) (Ap n))"), REFUTED, _files("la", "le")),
    "cx_unrelated": (OPEN("la") + OPEN("le") + U, SAFE, _files("la", "le")),
    "cx_unrelated_bad": (OPEN("la") + OPEN("le") + UB, REFUTED, _files("la", "le")),
    "cx_mixed_bad": (CX_CASE + UB, FALLBACK_REFUTED, _files("la", "le")),
    "cx_strict": (CX_CASE + U, STRICT, _files("la", "le")),
    # step 4: XMOD-CTOR-POST-1 (part 2, D5), qualified constructor values
    "x_qual_nullary": (X_QUAL_NULLARY, SAFE, _files("sums")),             # [fallback var]
    "x_qual_nullary_bad": (_edit(X_QUAL_NULLARY, "sums.NoProblem)) sums.NoProblem)",
                                 "sums.NoProblem)) sums.BadMagic)"), REFUTED, _files("sums")),
    "x_qual_payload": (X_QUAL_PAYLOAD, SAFE, _files("lib2")),             # [fallback app:lib2.Mu]
    "x_qual_payload_bad": (_edit(X_QUAL_PAYLOAD, "(lib2.Mu n))) (lib2.Mu n))", "(lib2.Mu n))) (lib2.Mu (+ n 1)))"),
                           REFUTED, _files("lib2")),
    "x_open_qual": (X_OPEN_QUAL, SAFE, _files("lib2")),                   # [fallback]
    "x_open_qual_bad": (_edit(X_OPEN_QUAL, "(lib2.Mu n))) (Mu n))", "(lib2.Mu n))) (Ap n))"), REFUTED,
                        _files("lib2")),
    # step 5: SCRUT-IMPORTED-TAG-1 (brackets in the plan give v0.46.1)
    "it_tag": (IT_TAG, SAFE, _files("lib2")),                             # [REFUTED]
    "it_tag_bad": (OPEN("lib2") + F + "(let [[y (Mu 2)]] (match y ((Mu a) (- 0 1)) (_ 0))))", REFUTED,
                   _files("lib2")),                                       # [fallback let]
    "it_call_let": (IT_CALL_LET, SAFE, _files("lib2")),                   # [SOLVER ERROR] (p6)
    "it_call_let_bad": (_edit(IT_CALL_LET, "((Mu a) 1)", "((Mu a) (- 0 1))"), REFUTED, _files("lib2")),
    "it_call_direct": (IT_CALL_DIRECT, SAFE, _files("lib2")),             # [SOLVER ERROR] (p7)
    "it_call_direct_bad": (_edit(IT_CALL_DIRECT, "((Mu a) (if (> a 0) a 0))", "((Mu a) a)"), REFUTED,
                           _files("lib2")),
    "it_open_call": (IT_OPEN_CALL, SAFE, _files("lib2")),                 # [SOLVER ERROR]
    "it_open_call_bad": (_edit(IT_OPEN_CALL, "((Mu a) 1)", "((Mu a) (- 0 1))"), REFUTED, _files("lib2")),
    "it_if": (OPEN("lib2") + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) a) (_ (- 0 1)))) 0))", SAFE,
              _files("lib2")),
    "it_if_bad": (OPEN("lib2") + F + "(if (> n 0) (let [[y (Mu n)]] (match y ((Mu a) (- 0 a)) (_ 0))) 0))",
                  REFUTED, _files("lib2")),
    "it_dead_pre": (OPEN("lib2") + H + F + "(let [[y (Oc)]] (match y ((Oc) 0) (_ (h (- 0 1))))))", SAFE,
                    _files("lib2")),
    "it_live_pre": (OPEN("lib2") + H + F + "(let [[y (Mu 5)]] (match y ((Oc) 0) (_ (h (- 0 1))))))", REFUTED,
                    _files("lib2")),
    "it_qual_let": (IT_QUAL_LET, SAFE, _files("lib2")),
    "it_qual_let_bad": ("(import lib2)\n" + F + "(let [[y lib2.Oc]] (match y ((Oc) (- 0 1)) (_ 0))))", REFUTED,
                        _files("lib2")),
    "sa_xmod_flip": ("(import lib2)\n(def-shell f [s: lib2.Bt] -> int (post (>= result 0)) "
                     "(match s ((Mu a) (match s ((Mu b) (if (= a b) (- 0 1) 0)) (_ 0))) (_ 0)))", REFUTED,
                     _files("lib2")),
}

# Step 6, CALLEE-POST-CTOR-EQ-1 (D1, narrowed by review B1): 25 cells.
CE_TRI_USER = "(def-shell user [t: Tri] -> int (post (= result 0)) "
CELLS.update({
    "ce_lit": (BTN + UN + "(button-arg Oct))", SAFE),
    "ce_lit_bad": (BTN + UN + "(button-arg (Append 1)))", REFUTED),
    "ce_seeded": (BTN + UBT + "(match b ((Oct) (button-arg b)) (_ 0)))", SAFE),
    "ce_seeded_bad": (BTN + UBT + "(match b ((Append k) (button-arg b)) (_ 0)))", REFUTED),
    "ce_unseeded": (BTN + UBT + "(button-arg b))", UNASSUMED),
    "ce_let": (BTN + UN + "(let [[y (Oct)]] (button-arg y)))", UNASSUMED),
    "ce_let_matched": (BTN + UN + "(let [[y (Oct)]] (match y ((Oct) (button-arg y)) (_ 0))))", UNASSUMED),
    "ce_shadow": (BTN + UBT + "(match b ((Oct) (let [[b (Append 1)]] (button-arg b))) (_ 0)))", UNASSUMED),
    "ce_three": (TRI + CE_TRI_USER + "(match t ((Tc) (tri-arg t)) (_ 0)))", SAFE),
    "ce_three_bad": (TRI + CE_TRI_USER + "(match t ((Tb) (tri-arg t)) (_ 0)))", REFUTED),
    "ce_three_lit_bad": (TRI + UN + "(tri-arg Tb))", REFUTED),
    "ce_flip": (BTNF + UN + "(button-arg Oct))", SAFE),
    "ce_flip_bad": (BTNF + UN + "(button-arg (Append 1)))", REFUTED),
    "ce_imported": (OPEN("btnlib") + UN + "(button-arg Oct))", SAFE, _files("btnlib")),
    "ce_imported_bad": (OPEN("btnlib") + UN + "(button-arg (Append 1)))", REFUTED, _files("btnlib")),
    "ce_imported_qual": ("(import btnlib)\n" + UN + "(btnlib.button-arg btnlib.Oct))", SAFE,
                         _files("btnlib")),
    "ce_imported_qual_bad": ("(import btnlib)\n" + UN + "(btnlib.button-arg (btnlib.Append 1)))", REFUTED,
                             _files("btnlib")),
    "ce_imported_seeded": (OPEN("btnlib") + UBT + "(match b ((Oct) (button-arg b)) (_ 0)))", SAFE,
                           _files("btnlib")),
    "ce_imported_seeded_bad": (OPEN("btnlib") + UBT + "(match b ((Append k) (button-arg b)) (_ 0)))",
                               REFUTED, _files("btnlib")),
    "ce_imported_unseeded": (OPEN("btnlib") + UBT + "(button-arg b))", UNASSUMED, _files("btnlib")),
    "ce_pre_lit_bad": (BTNP + UN + "(button-arg (Append 1)))", REFUTED),
    "ce_pre_seeded_bad": (BTNP + UBT + "(match b ((Append k) (button-arg b)) (_ 0)))", REFUTED),
    "ce_param_named_ctor": (BTN + "(def-shell user [Oct: Button] -> int (post (= result 0)) (button-arg Oct))",
                            CHECK_ERROR),
    "ce_payload_eq": (BTQ + UN + "(button-arg (Append 1)))", UNASSUMED),
    "ce_payload_eq_seeded": (BTQ + UBT + "(match b ((Append k) (button-arg b)) (_ 0)))", UNASSUMED),
})

# Step 7, SCRUT-CALL-ENUM-1 (D9): 11 cells.
I36 = _fixture("i36.llmll")
I42 = _fixture("i42.llmll")
CLS = "(type Cls (| DigitByte) (| Other))\n"
CLASSIFY = I36[I36.index("(def classify "):I36.index("(def classify2 ")]
DIGIT = I36[I36.index("(def-shell digit? "):I36.index("(def-shell digit2? ")]
MF = ("(type Mode (| Sub) (| Scan) (| Inst))\n"
      "(def mode-free [x: int] -> Mode (post true) (if (= x 0) Sub (if (= x 1) Scan Inst)))\n")
COL2 = ("(type Color (| Red) (| Green))\n"
        "(def pick [n: int] -> Color (post (=> (> n 0) (= result Red))) (if (> n 0) Red Green))")
SE_XMOD = ("(import col2)\n(def-shell f [n: int] -> int (post (=> (> n 0) (= result 1))) "
           "(match (col2.pick n) ((Red) 1) ((Green) 0)))")
CELLS.update({
    "se_i36": ("@fixture:i36.llmll", SAFE),                                   # [REFUTED digit?, digit2?]
    "se_i36_swap_bad": (CLS + CLASSIFY + "(def-shell d [b: int] -> bool (post (=> (and (>= b 48) (<= b 57)) result)) "
                        "(match (classify b) ((DigitByte) false) ((Other) true)))", REFUTED),
    "se_i36_weak_bad": (CLS + "(def classify [b: int] -> Cls (post (=> (and (>= b 48) (<= b 56)) (= result DigitByte))) "
                        "(if (and (>= b 48) (<= b 57)) DigitByte Other))\n" + DIGIT, REFUTED),
    "se_i42": ("@fixture:i42.llmll", SAFE),                                   # [REFUTED: descent run1, run3]
    "se_i42_inst_bad": (_edit(I42, "((Inst) (run1 1 n))", "((Inst) (run1 2 n))"), NOTVER),
    "se_i42_let_inst_bad": (_edit(I42, "((Inst) (run3 1 n))", "((Inst) (run3 2 n))"), NOTVER),
    "se_dom_bad": (MF + "(def-shell t [x: int] -> int (post (< result 2)) "
                   "(match (mode-free x) ((Sub) 0) ((Scan) 1) ((Inst) 2)))", REFUTED),
    "se_xmod_enum": (SE_XMOD, SAFE, {"col2.llmll": COL2}),                   # [REFUTED]
    "se_xmod_enum_bad": (_edit(SE_XMOD, "((Red) 1) ((Green) 0)", "((Red) 0) ((Green) 1)"), REFUTED,
                         {"col2.llmll": COL2}),
    "se_rep_d6": ("@fixture:day06_solution_b_core.llmll", SAFE),
    "se_rep_d7": ("@fixture:day07_solution_b_core.llmll", SAFE),
})

# Step 8, DECREASES-LIT-COMPONENT-1 (D10): 10 cells, no PBT (recursive cells).
I47 = _fixture("i47min.llmll")
PDEC0 = _fixture("pdec0.llmll")
DLZ = ("(def-shell z [x: int] -> int (pre (>= x 0)) (post (>= result 0)) (decreases 0 x) "
       "(if (= x 0) 0 (z (- x 1))))")
CELLS.update({
    "dl_min": ("@fixture:i47min.llmll", SAFE),                                # [SOLVER ERROR]
    "dl_min_bad": (_edit(I47, "(f (- x 1))", "(f x)"), NOTVER),             # [SOLVER ERROR]
    "dl_lit": ("@fixture:pdec0.llmll", SAFE),                                 # [SOLVER ERROR]
    "dl_lit_pdec1": ("@fixture:pdec1.llmll", SAFE),                           # [SAFE] regression pin
    "dl_lit_bad": (_edit(PDEC0, "(ping (- x 1))", "(ping x)"), NOTVER),
    "dl_lit_first_bad": (_edit(_edit(PDEC0, "(decreases x 1)", "(decreases 1 x)"),
                               "(decreases x 0)", "(decreases 0 x)"), NOTVER),
    "dl_lit_first_self": (DLZ, SAFE),
    "dl_lit_first_self_bad": (_edit(DLZ, "(z (- x 1))", "(z x)"), NOTVER),
    "dl_zero_self_bad": (_edit(DLZ, "(decreases 0 x)", "(decreases 0)"), NOTVER),  # [SOLVER ERROR]
    "dl_neg_lit_bad": ("(def-shell f [x: int] -> int (pre (>= x 0)) (post (>= result 0)) "
                       "(decreases x (- 0 1)) (if (< x 1) 0 (f (- x 1))))", NOTVER),
})

# Cells run with --strict-verified-core besides the STRICT and NOTVER kinds
# (review S4). The kind's assertions do not change under the flag.
STRICT_CELLS = {"ub_up", "se_i36", "se_i42", "se_rep_d6", "se_rep_d7"}

# Extra text a cell's output must hold.
OUT_TEXT = {
    "ub_up": "call-site precondition of 'need' not satisfied in 'caller'",
    "dl_neg_lit_bad": "may be negative",
}

# TERM: functions whose sidecar entry must have termination_verified.
TERM_FNS = {"ub_p5": ["cnt"], "se_i42": ["run1", "run2", "run3"],
            "dl_min": ["f"], "dl_lit": ["ping", "pong"], "dl_lit_pdec1": ["ping", "pong"],
            "dl_lit_first_self": ["z"]}

# FAITHFUL: functions that must be body-faithful (filled by later steps).
FAITHFUL = {"ce_lit": ["user"],
            "se_i36": ["classify", "classify2", "digit?", "digit2?", "digit3?", "digit4?"]}

# FALLBACK kinds: (fallback_fns, faithful_fns, collide_names).
CX_EXPECT = {
    "cx_case": (["g"], ["u"], ["'Oc'", "'OC'"]),
    "cx_case_wrong": (["g"], ["u"], ["'Oc'", "'OC'"]),
    "cx_dash": (["g"], ["u"], ["'Mu_a'", "'Mu-a'"]),
    "cx_dash_wrong": (["g"], ["u"], ["'Mu_a'", "'Mu-a'"]),
    "cx_local_sel": (["g"], ["u"], ["'Ha_0'", "field 0 of 'Ha'"]),
    "cx_local_sel_wrong": (["g"], ["u"], ["'Ha_0'", "field 0 of 'Ha'"]),
    "cx_local_case": (["g"], ["u"], ["'Oc'", "'OC'"]),
    "cx_local_case_wrong": (["g"], ["u"], ["'Oc'", "'OC'"]),
    "cx_type_dash": (["g"], ["u"], ["type 'B-t'", "type 'B_t'"]),
    "cx_type_dash_wrong": (["g"], ["u"], ["type 'B-t'", "type 'B_t'"]),
    "cx_mixed_bad": (["g"], ["u"], ["'Oc'", "'OC'"]),
}
# UNASSUMED kinds: the callee named in the post-unassumed mark.
CX_EXPECT.update({n: "button-arg" for n, c in CELLS.items()
                  if n.startswith("ce_") and c[1] == UNASSUMED})

# CHECK_ERROR: a substring of the expected check error.
CHECK_TEXT = {n: "binder 'Oct' has the name of constructor 'Oct'"
              for n in CELLS if n.startswith("ub_shadow_")}
CHECK_TEXT["ub_shadow_param_enum"] = "binder 'Red' has the name of constructor 'Red'"
CHECK_TEXT["ub_shadow_import"] = "binder 'Oc' has the name of constructor 'Oc'"
CHECK_TEXT["cx_dup_ctor"] = "duplicate top-level definition 'Oc'"
CHECK_TEXT["cx_dup_type"] = "duplicate top-level definition 'At'"
CHECK_TEXT["ce_param_named_ctor"] = "binder 'Oct' has the name of constructor 'Oct'"

# PARITY: the program with its libraries inlined gets the same verdict.
PARITY = {"x_nullary", "x_nullary_bad", "x_payload", "x_payload_bad",
          "x_nested", "x_nested_bad", "x_enum", "x_enum_bad",
          "x_qual_nullary", "x_qual_nullary_bad", "x_qual_payload", "x_qual_payload_bad",
          "x_open_qual", "x_open_qual_bad"}

# PBT: name -> check block, run by `llmll test`.
PBT = {
    "ub_up": '(check "c" (for-all [n: int] (> (caller (+ 11 (* n n))) 10)))\n',
    "ub_up_ok": '(check "c" (for-all [n: int] (> (caller (+ 11 (* n n))) 10)))\n',
    "ub_let": '(check "g" (for-all [n: int] (>= (g n) 0)))\n',
    "ub_let_bad": '(check "h" (for-all [n: int] (=> (>= n 1) (>= (h n) 2))))\n',
}
# Step 5: every it_* cell (sa_xmod_flip is not a PBT cell).
PBT.update({n: '(check "f" (for-all [n: int] (>= (f n) 0)))\n'
            for n in CELLS if n.startswith("it_")})
# Step 6: 13 PBT cells.
PBT.update({n: '(check "u" (for-all [n: int] (= (user n) 0)))\n'
            for n in ("ce_lit", "ce_lit_bad", "ce_three_lit_bad", "ce_flip", "ce_flip_bad",
                      "ce_imported", "ce_imported_bad", "ce_imported_qual", "ce_imported_qual_bad")})
PBT.update({n: '(check "u" (for-all [b: Button] (= (user b) 0)))\n'
            for n in ("ce_seeded", "ce_seeded_bad")})
PBT.update({n: '(check "u" (for-all [t: Tri] (= (user t) 0)))\n'
            for n in ("ce_three", "ce_three_bad")})
# Step 7: 4 PBT cells. The digit checks draw b in 48..57 directly: the plan's
# `(=> (and (>= b 48) (<= b 57)) ...)` form is vacuous for the generator, whose
# ints almost never land in that range (the swap twin passed it, measured).
PBT["se_i36"] = '(check "d" (for-all [k: int] (digit? (+ 48 (mod k 10)))))\n'
PBT["se_i36_swap_bad"] = '(check "d" (for-all [k: int] (d (+ 48 (mod k 10)))))\n'
PBT.update({n: '(check "f" (for-all [n: int] (=> (> n 0) (= (f n) 1))))\n'
            for n in ("se_xmod_enum", "se_xmod_enum_bad")})

NOT_IN_SAFE = ("REFUTED", "W-BODY-FALLBACK", "W-FQ-FREEVAR", "W-FQ-NAME-COLLIDE",
               "assumed, not proved", "call-pre unchecked", "SOLVER ERROR",
               "callee-post-unassumed")


def _cell(name):
    c = CELLS[name]
    return c[0], c[1], (c[2] if len(c) > 2 else {})


def _bin():
    return shlex.split(os.environ["LLMLL_BIN"])


def _write(tmp_path: Path, name: str, extra: str = "") -> str:
    program, _, files = _cell(name)
    for fn, src in files.items():
        (tmp_path / fn).write_text(src)
    if program.startswith("@fixture:"):
        fx = program[len("@fixture:"):]
        src = _fixture(fx)
        if fx.endswith(".ast.json"):
            assert not extra, name
            fname = f"{name}.ast.json"
            (tmp_path / fname).write_text(src)
            return fname
        program = src
    fname = f"{name}.llmll"
    (tmp_path / fname).write_text(program + "\n" + extra)
    return fname


def _run(tmp_path: Path, name: str, cmd: str, extra: str = "", flags=()):
    fname = _write(tmp_path, name, extra)
    _, _, files = _cell(name)
    # Sibling modules are verified first, as test_aoc_b2a_adv_mutants does.
    if cmd == "verify":
        for fn in files:
            subprocess.run(_bin() + ["verify", fn], cwd=tmp_path,
                           capture_output=True, text=True, timeout=TIMEOUT_S)
    r = subprocess.run(_bin() + [cmd, *flags, fname], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return fname, r.returncode, r.stdout + r.stderr


def _line_names(out, label):
    names = []
    for ln in out.splitlines():
        s = ln.strip()
        if s.startswith(label + ":"):
            names += [x.strip() for x in s.split(":", 1)[1].split(",") if x.strip()]
    return names


def _check_faithful(name, out):
    for fn in FAITHFUL.get(name, []):
        assert fn in _line_names(out, "body-faithful"), (fn, out)
        assert fn not in _line_names(out, "body-fallback"), (fn, out)
        assert not any(ln.strip().startswith("callee-post fallback:")
                       and fn in [x.split(" ")[0].strip() for x in ln.split(":", 1)[1].split(",")]
                       for ln in out.splitlines()), (fn, out)


def _check_term(tmp_path, fname, name):
    fns = TERM_FNS.get(name, [])
    if not fns:
        return
    side = tmp_path / (fname + ".verified.json")
    assert side.exists(), side
    data = json.loads(side.read_text())
    for fn in fns:
        assert data.get(fn, {}).get("post", {}).get("termination_verified") is True, (fn, data)


@pytest.mark.parametrize("name", sorted(CELLS))
def test_b2b_verify(tmp_path, name):
    _, expect, _ = _cell(name)
    if expect == CHECK_ERROR:
        _, code, out = _run(tmp_path, name, "check")
        assert "SOLVER ERROR" not in out, out
        assert code != 0, out
        assert CHECK_TEXT[name] in out, out
        return
    strict = expect in (STRICT, NOTVER) or name in STRICT_CELLS
    flags = ("--strict-verified-core",) if strict else ()
    fname, code, out = _run(tmp_path, name, "verify", flags=flags)
    assert "SOLVER ERROR" not in out, out
    if name in OUT_TEXT:
        assert OUT_TEXT[name] in out, out
    if expect == STRICT:
        assert code != 0, out
    elif expect == NOTVER:
        assert code == 1, out
        assert "— SAFE" not in out, out
        assert "— REFUTED" in out or "not verified" in out, out
    elif expect == NOCRASH:
        assert "Cannot unify" not in out, out
    elif expect == UNASSUMED:
        assert code == 0, out
        assert "W-FQ-FREEVAR" not in out, out
        callee = CX_EXPECT[name]
        assert f"callee-post fallback: user (post-unassumed:app:{callee})" in out, out
        assert "assumed, not proved" in out, out
    elif expect in (FALLBACK, FALLBACK_REFUTED):
        fallback, faithful, spellings = CX_EXPECT[name]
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
        assert sorted(_line_names(out, "body-fallback")) == sorted(fallback), out
        assert sorted(_line_names(out, "body-faithful")) == sorted(faithful), out
    elif expect == SAFE:
        assert code == 0, out
        assert "— SAFE" in out, out
        for bad in NOT_IN_SAFE:
            assert bad not in out, (bad, out)
        _check_faithful(name, out)
        _check_term(tmp_path, fname, name)
    else:
        assert expect == REFUTED, expect
        assert code == 1, out
        assert "— REFUTED" in out, out


@pytest.mark.parametrize("name", sorted(PBT))
def test_b2b_pbt(tmp_path, name):
    _, expect, _ = _cell(name)
    _, code, out = _run(tmp_path, name, "test", extra=PBT[name])
    if expect == SAFE:
        assert code == 0, out
    else:
        assert code != 0, out


def _inline(name):
    """The cell's program with its libraries inlined: the import/open lines
    dropped, the library `type` lines (and `def-shell` lines) prepended, and the
    `<module>.` prefixes stripped."""
    program, _, files = _cell(name)
    lib = "".join(src for src in files.values())
    body = "".join(ln + "\n" for ln in program.splitlines()
                   if not ln.startswith("(import ") and not ln.startswith("(open "))
    out = lib + body
    for fn in files:
        out = out.replace(fn[:-len(".llmll")] + ".", "")
    return out


@pytest.mark.parametrize("name", sorted(PARITY))
def test_b2b_parity(tmp_path, name):
    _, expect, _ = _cell(name)
    fname = f"{name}_inline.llmll"
    (tmp_path / fname).write_text(_inline(name))
    r = subprocess.run(_bin() + ["verify", fname], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    out = r.stdout + r.stderr
    assert "SOLVER ERROR" not in out, out
    if expect == SAFE:
        assert r.returncode == 0 and "— SAFE" in out, out
    else:
        assert expect == REFUTED, expect
        assert r.returncode == 1 and "— REFUTED" in out, out
