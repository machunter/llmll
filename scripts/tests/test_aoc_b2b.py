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
}

# Cells run with --strict-verified-core besides the STRICT and NOTVER kinds
# (review S4). The kind's assertions do not change under the flag.
STRICT_CELLS = {"ub_up", "se_i36", "se_i42", "se_rep_d6", "se_rep_d7"}

# Extra text a cell's output must hold.
OUT_TEXT = {
    "ub_up": "call-site precondition of 'need' not satisfied in 'caller'",
}

# TERM: functions whose sidecar entry must have termination_verified.
TERM_FNS = {"ub_p5": ["cnt"]}

# FAITHFUL: functions that must be body-faithful (filled by later steps).
FAITHFUL = {}

# FALLBACK kinds: (fallback_fns, faithful_fns, collide_names) (later steps).
CX_EXPECT = {}

# CHECK_ERROR: a substring of the expected check error.
CHECK_TEXT = {n: "binder 'Oct' has the name of constructor 'Oct'"
              for n in CELLS if n.startswith("ub_shadow_")}
CHECK_TEXT["ub_shadow_param_enum"] = "binder 'Red' has the name of constructor 'Red'"
CHECK_TEXT["ub_shadow_import"] = "binder 'Oc' has the name of constructor 'Oc'"

# PBT: name -> check block, run by `llmll test`.
PBT = {
    "ub_up": '(check "c" (for-all [n: int] (> (caller (+ 11 (* n n))) 10)))\n',
    "ub_up_ok": '(check "c" (for-all [n: int] (> (caller (+ 11 (* n n))) 10)))\n',
    "ub_let": '(check "g" (for-all [n: int] (>= (g n) 0)))\n',
    "ub_let_bad": '(check "h" (for-all [n: int] (=> (>= n 1) (>= (h n) 2))))\n',
}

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
