"""AoC soundness batch S1 (aoc-sound1).

Plan: /Volumes/MindExt/llmll-worktrees/loop-runs/aoc-sound1/plan.md (Rev 2 and
operator amendment 1), section "Test harness". Every program is inline here
(plan D11); no fixture is added. Rule: every SAFE or fallback cell has a twin
(a must-fail or not-verified counterpart), and every guard a mutation with
its killer (the plan lists them per step).

- REFINED-PARAM-UNCHECKED-1 (step 2): a refined parameter type
  (`[n: Pos]`, any refinement on the alias chain) and a refined payload type
  (`Result[Pos, int]`, a user sum with a refined payload arm) are the callee's
  implicit precondition: its body VC assumes them. They count as a declared
  pre everywhere an explicit `pre` does (`collectDeclaredRequires`): the
  `call-pre unchecked` channel (function value, lambda, uncontracted or
  fallback caller, `def-main` slots, reached imports; partial headline,
  `--strict-verified-core` fails) and the trust report's
  `caller_obligations` / `carries_caller_obligations`, with the same requires
  text as the explicit twin. `bytes[n]`, pair components and list elements
  are not implicit pres (plan D1). A caller with a body VC already proves the
  refined type at the call site (D3).
- B5-ADV-RESIDUE-1 item 5 (step 3): a `list-head` / `list-nth` /
  `list-tail` disclosure row prints source names. The match guard reads
  `(is-ok result)` and each arm payload its source name (the `_bv_` prefix
  and only the last `_<digits>` counter are stripped: `t_1` stays `t_1`).
  Rendering only; the `.fq` is unchanged (plan D7).
- B5-ADV-RESIDUE-1 item 4 (step 4): the verdict's builtin classification
  is keyed on the binding, not the name. A call through a function-typed
  parameter named like a builtin is classified as the same call through `f`
  (plan D6 a), and a clause that applies such a parameter refuses as
  `(f b)` does, `app:<name>` (D6 b).
- B5-ADV-RESIDUE-1 item 2 (step 5): a clause `match` whose arms are not
  bool (an int, string or value arm, or only variable arms) is refused
  (`Refused by: match`, `contract-post-outside-fragment` / `-pre-`), so the
  owning function falls back instead of the whole file giving SOLVER ERROR
  (plan D4). Bool arms translate as before.
- B5-ADV-RESIDUE-1 item 3 (step 6): a call whose callee clause reads a
  `map[int,bool]` value as a bool (outside get-vs-literal / get-vs-get) is
  refused at the call site, so the caller falls back instead of the whole
  file giving SOLVER ERROR (plan D5): the user-call arm (callee pre), the
  `bytes-tabulate` arm and the map-returning `let` chain (pre or post).

Every cell writes its program into `tmp_path` and runs there, so no
`.verified.json` is written in the repo.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

TIMEOUT_S = 600
POS = "(type Pos (where [n: int] (> n 0)))\n"


def _bin():
    return os.environ["LLMLL_BIN"]


def _w(tmp, name, src):
    (tmp / name).write_text(src)
    return name


def _vj(tmp, name, *flags):
    r = subprocess.run([_bin(), "--json", "verify", *flags, name], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, json.loads(r.stdout)


def _vt(tmp, name, *flags):
    r = subprocess.run([_bin(), "verify", *flags, name], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _entries(doc):
    return {e["name"]: e for e in doc["trust_report"]["entries"]}


def _headline(out):
    return [ln for ln in out.splitlines() if ln.startswith(("✅", "⚠️", "❌"))]


# --- REFINED-PARAM-UNCHECKED-1 programs (plan step 2) -------------------------

FV = (POS
      + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
      + "(def-shell apph [f: (fn [int] -> int)] -> int (post true) (f 0))\n"
      + "(def-shell top [x: int] -> int (post true) (apph h))\n")
FV_PLAIN = ("(def-shell h [n: int] -> int (post (> result -1)) 1)\n"
            + "(def-shell apph [f: (fn [int] -> int)] -> int (post true) (f 0))\n"
            + "(def-shell top [x: int] -> int (post true) (apph h))\n")
FB = (POS
      + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
      + "(def-shell c1 [s: string] -> int (post (>= result 0)) "
        "(+ (h 0) (list-length (string-split s \",\"))))\n")
MAIN = ("(import wasi.io (capability stdout))\n" + POS
        + "(def-shell ini [n: Pos] -> (int, Command) (post (> (first result) 0)) "
          "(pair n (wasi.io.stdout \"x\")))\n"
        + "(def-shell st [s: int input: string r: Response] -> (int, Command) "
          "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        + "(def-shell fin [s: Pos] -> bool (post true) true)\n"
        + "(def-main :mode console :init (ini 0) :step st :done? fin)\n")
# operator amendment 1 (review N3): a :step function whose state parameter is
# refined, and an :init that does not establish it.
MAIN_STEP = ("(import wasi.io (capability stdout))\n" + POS
             + "(def-shell ini [] -> (int, Command) (pair 0 (wasi.io.stdout \"x\")))\n"
             + "(def-shell st [s: Pos input: string r: Response] -> (int, Command) "
               "(post (> (first result) 1)) (pair (+ s 1) (wasi.io.stdout \"|\")))\n"
             + "(def-shell fin [s: int] -> bool (post true) true)\n"
             + "(def-main :mode console :init (ini) :step st :done? fin)\n")
ADT = (POS
       + "(type Box (| B Pos) (| E))\n"
       + "(def-shell g [b: Box] -> int (post (> result 0)) (match b ((B v) v) ((E) 1)))\n"
       + "(def-shell c [x: int] -> int (g (B 0)))\n")
RESP = (POS
        + "(def-shell h [r: Result[Pos, int]] -> int (post (>= result 0)) "
          "(match r ((Success v) v) ((Error e) 0)))\n"
        + "(def-shell c [x: int] -> int (h (ok x)))\n")
PLIB = (POS
        + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
        + "(def-shell wrap [x: int] -> int (h 0))\n")
PUSE = ("(import plib)\n"
        + "(def-shell app [f: (fn [int] -> int)] -> int (post true) (f 0))\n"
        + "(def-shell top [x: int] -> int (post true) (app plib.h))\n"
        + "(def-shell top2 [x: int] -> int (post true) (plib.wrap x))\n")
PAIRC = (POS
         + "(def-shell h [p: (Pos, int)] -> int (post true) (first p))\n"
         + "(def-shell app [f: (fn [(int, int)] -> int)] -> int (post true) (f (pair 0 1)))\n"
         + "(def-shell top [x: int] -> int (post true) (app h))\n")
LISTC = (POS
         + "(def-shell h [xs: list[Pos]] -> int (post true) (list-length xs))\n"
         + "(def-shell app [f: (fn [list[int]] -> int)] -> int (post true) "
           "(f (list-prepend 0 (list-empty))))\n"
         + "(def-shell top [x: int] -> int (post true) (app h))\n")
DIRECT_BAD = (POS
              + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
              + "(def-shell c [x: int] -> int (post true) (h 0))\n")
DIRECT_OK = DIRECT_BAD.replace("(h 0)", "(h 1)")
TR_REF = (POS
          + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
          + "(def-shell c [x: int] -> int (h x))\n")
TR_EXP = ("(def-shell h [n: int] -> int (pre (> n 0)) (post (> result 0)) n)\n"
          + "(def-shell c [x: int] -> int (h x))\n")
MIXED = (POS
         + "(def-shell h [m: int n: Pos] -> int (pre (> m 0)) (post (> result 0)) n)\n"
         + "(def-shell c [x: int] -> int (h x x))\n")
BSZ = ("(def-shell k [b: bytes[4]] -> int (post (>= result 0)) 0)\n"
       + "(def-shell c [b: bytes[4]] -> int (k b))\n")
# The B2b step-9 adversary's x6/r.llmll (report.md "Minimal program"), verbatim.
RUN_R = ("(import wasi.io (capability stdout))\n"
         "(type Pos (where [n: int] (> n 0)))\n"
         "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
         "(def-shell apph [f: (fn [int] -> int)] -> int (post true) (f 0))\n"
         "(def-shell toph [x: int] -> int (post true) (apph h))\n"
         "(def-shell ini [] -> (int, Command) (pair (toph 0) (wasi.io.stdout \"x\")))\n"
         "(def-shell st [s: int input: string r: Response] -> (int, Command) "
         "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
         "(def-shell fin [s: int] -> bool (post true) true)\n"
         "(def-main :mode console :init (ini) :step st :done? fin)\n")


def test_rp_fn_value_text(tmp_path):
    rc, out = _vt(tmp_path, _w(tmp_path, "fv.llmll", FV))
    assert rc == 0, out
    assert "   call-pre unchecked: top -> h" in out.splitlines(), out
    hl = _headline(out)
    assert hl and hl[-1].startswith("⚠️"), out
    assert "1 call-pre unchecked: top -> h" in hl[-1], out


def test_rp_strict_fails(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "fv.llmll", FV), "--strict-verified-core")
    assert rc == 1, d
    errs = [(e.get("cause"), e.get("fns")) for e in d.get("strict_errors", [])]
    assert ("call_pre_unchecked", ["top"]) in errs, d


def test_rp_fallback_caller(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "fb.llmll", FB))
    assert rc == 0, d
    assert d["all_proved"] is False, d
    assert {"caller": "c1", "callee": "h"} in d["call_pre_unchecked"], d


def test_rp_def_main_slots(tmp_path):
    _, d = _vj(tmp_path, _w(tmp_path, "main.llmll", MAIN))
    assert {"caller": "def-main", "callee": "ini"} in d["call_pre_unchecked"], d
    assert {"caller": "def-main", "callee": "fin"} in d["call_pre_unchecked"], d


def test_rp_main_step_refined(tmp_path):
    name = _w(tmp_path, "mstep.llmll", MAIN_STEP)
    rc, d = _vj(tmp_path, name)
    assert rc == 0, d
    assert d["all_proved"] is False, d
    assert {"caller": "def-main", "callee": "st"} in d["call_pre_unchecked"], d
    rc, out = _vt(tmp_path, name)
    hl = _headline(out)
    assert hl and hl[-1].startswith("⚠️"), out
    assert "def-main -> st" in hl[-1], out
    rc, d = _vj(tmp_path, name, "--strict-verified-core")
    assert rc == 1, d
    errs = [(e.get("cause"), e.get("fns")) for e in d.get("strict_errors", [])]
    assert ("call_pre_unchecked", ["def-main"]) in errs, d


def test_rp_adt_payload_uncontracted(tmp_path):
    _, d = _vj(tmp_path, _w(tmp_path, "adt.llmll", ADT))
    assert {"caller": "c", "callee": "g"} in d["call_pre_unchecked"], d
    assert d["all_proved"] is False, d


def test_rp_import_edges(tmp_path):
    _w(tmp_path, "plib.llmll", PLIB)
    rc, out = _vt(tmp_path, "plib.llmll")
    assert "wrap -> h" in out, out
    _, d = _vj(tmp_path, _w(tmp_path, "puse.llmll", PUSE))
    assert {"caller": "top", "callee": "plib.h"} in d["call_pre_unchecked"], d
    assert {"caller": "plib.wrap", "callee": "plib.h"} in d["call_pre_unchecked"], d


def test_rp_unrefined_control(tmp_path):
    name = _w(tmp_path, "fv_plain.llmll", FV_PLAIN)
    rc, d = _vj(tmp_path, name)
    assert rc == 0, d
    assert d["all_proved"] is True, d
    assert d["call_pre_unchecked"] == [], d
    _, out = _vt(tmp_path, name)
    hl = _headline(out)
    assert hl and hl[-1].startswith("✅"), out


def test_rp_pair_component_control(tmp_path):
    for prog, src in (("pairc", PAIRC), ("listc", LISTC)):
        rc, d = _vj(tmp_path, _w(tmp_path, prog + ".llmll", src))
        assert rc == 0, (prog, d)
        assert d["all_proved"] is True, (prog, d)
        assert d["call_pre_unchecked"] == [], (prog, d)


def test_rp_direct_call_refuted(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "direct_bad.llmll", DIRECT_BAD))
    assert rc == 1, d
    assert d.get("solver_verdict") == "refuted", d


def test_rp_direct_call_ok(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "direct_ok.llmll", DIRECT_OK))
    assert rc == 0, d
    assert d["all_proved"] is True, d


def test_rp_run_replay(tmp_path):
    name = _w(tmp_path, "run_r.llmll", RUN_R)
    rc, out = _vt(tmp_path, name)
    hl = _headline(out)
    assert hl and hl[-1].startswith("⚠️"), out
    assert "call-pre unchecked: toph -> h" in hl[-1], out
    r = subprocess.run([_bin(), "run", name], cwd=tmp_path, input="\n",
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert "Postcondition violated in h" in r.stdout + r.stderr, r.stdout + r.stderr


def _obl(entry):
    return (entry.get("carries_caller_obligations"), entry.get("caller_obligations"))


def test_rp_trust_twin_identical(tmp_path):
    rc_r, dr = _vj(tmp_path, _w(tmp_path, "tr_ref.llmll", TR_REF), "--trust-report")
    rc_e, de = _vj(tmp_path, _w(tmp_path, "tr_exp.llmll", TR_EXP), "--trust-report")
    assert rc_r == 0 and rc_e == 0, (dr, de)
    er, ee = _entries(dr), _entries(de)
    want = (True, [{"fn": "h", "requires": "(> n 0)"}])
    for n in ("h", "c"):
        assert _obl(er[n]) == _obl(ee[n]), (n, er[n], ee[n])
        assert _obl(er[n]) == want, (n, er[n])
    assert dr["call_pre_unchecked"] == [{"caller": "c", "callee": "h"}], dr
    assert de["call_pre_unchecked"] == [{"caller": "c", "callee": "h"}], de


def test_rp_trust_mixed_conjoined(tmp_path):
    _, d = _vj(tmp_path, _w(tmp_path, "mixed.llmll", MIXED), "--trust-report")
    es = _entries(d)
    want = [{"fn": "h", "requires": "(and (> m 0) (> n 0))"}]
    assert es["h"]["caller_obligations"] == want, es["h"]
    assert es["c"]["caller_obligations"] == want, es["c"]


def test_rp_trust_payload_text(tmp_path):
    _, d = _vj(tmp_path, _w(tmp_path, "adt.llmll", ADT), "--trust-report")
    assert _entries(d)["g"]["caller_obligations"] == [
        {"fn": "g", "requires": "(match b ((B n) (> n 0)) (_ true))"}], d
    _, d = _vj(tmp_path, _w(tmp_path, "resp.llmll", RESP), "--trust-report")
    assert _entries(d)["h"]["caller_obligations"] == [
        {"fn": "h", "requires": "(match r ((Success n) (> n 0)) (_ true))"}], d


def test_rp_bytes_size_control(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "bsz.llmll", BSZ), "--trust-report")
    assert rc == 0, d
    assert d["all_proved"] is True, d
    assert d["call_pre_unchecked"] == [], d
    es = _entries(d)
    assert es["k"]["carries_caller_obligations"] is False, es["k"]
    assert es["c"]["carries_caller_obligations"] is False, es["c"]


# --- B5-ADV-RESIDUE-1 item 5: disclosure rows print source names (step 3) ----

DISC_ARMS = Path(__file__).parent / "fixtures" / "aoc_b5" / "disc_arms.llmll"
RESULT_ARMS = ("list-head", "list-nth", "list-tail")
T1 = ("(def-shell tl1 [xs: list[int]] -> int (post (>= result 0)) "
      "(match (list-tail xs) ((Success t_1) (list-length t_1)) ((Error e) 0)))\n")


def _arm_lines(out):
    return [ln.strip() for ln in out.splitlines()
            if any(ln.strip().startswith("≈ assumes " + b + " ") for b in RESULT_ARMS)]


def test_disc_source_names_json(tmp_path):
    shutil.copy(DISC_ARMS, tmp_path / DISC_ARMS.name)
    rc, d = _vj(tmp_path, DISC_ARMS.name, "--trust-report")
    assert rc == 0, d
    rows = {}
    for e in d["trust_report"]["entries"]:
        for a in e.get("builtin_axioms", []):
            if a["builtin"] in RESULT_ARMS:
                rows[a["builtin"]] = a
    assert set(rows) == set(RESULT_ARMS), rows
    for b, a in rows.items():
        assert "_bv_" not in a["predicate"], a
        for c in a["conjuncts"]:
            assert "_bv_" not in c["predicate"], a
    assert "(listLen t)" in rows["list-tail"]["predicate"], rows["list-tail"]
    assert "(is-ok result)" in rows["list-tail"]["predicate"], rows["list-tail"]


def test_disc_source_names_text(tmp_path):
    shutil.copy(DISC_ARMS, tmp_path / DISC_ARMS.name)
    rc, out = _vt(tmp_path, DISC_ARMS.name, "--trust-report")
    assert rc == 0, out
    lines = _arm_lines(out)
    assert len(lines) == 3, out
    for ln in lines:
        assert "_bv_" not in ln, ln
    head = [ln for ln in lines if ln.startswith("≈ assumes list-head ")]
    assert head == [
        "≈ assumes list-head ((not (is-ok result)) || (listLen xs) >= 1) && "
        "((is-ok result) || (listLen xs) = 0) [codegen-determined; stamp: "
        "codegen_semantics_version] (ASSUMED, not proved: it rides "
        "codegen_semantics_version)"], lines


def test_disc_source_name_t1(tmp_path):
    rc, out = _vt(tmp_path, _w(tmp_path, "t1.llmll", T1), "--trust-report")
    assert rc == 0, out
    tail = [ln for ln in _arm_lines(out) if ln.startswith("≈ assumes list-tail ")]
    assert len(tail) == 1, out
    assert "(listLen t_1)" in tail[0], tail
    assert "(is-ok result)" in tail[0], tail
    assert "_bv_" not in tail[0], tail


# --- B5-ADV-RESIDUE-1 item 4: classification keyed on the binding (step 4) --
#
# A call through a function-typed parameter named like a builtin is a call
# through a variable, classified as the same call through `f` (plan D6 a);
# a clause that applies such a parameter refuses as `(f b)` does (D6 b).

BN = {
    "string-upper": (
        "(def-shell g [string-upper: (fn [string] -> string) s: string] -> string "
        "(post (= (string-length result) (string-length s))) (string-upper s))\n"),
    "string-lower": (
        "(def-shell g [string-lower: (fn [string] -> string) s: string] -> int "
        "(post (= result (string-length s))) (string-length (string-lower s)))\n"),
    "int-to-string": (
        "(def-shell g [int-to-string: (fn [int] -> string) n: int] -> int "
        "(post (>= result 1)) (string-length (int-to-string n)))\n"),
    "list-reverse": (
        "(def-shell g [list-reverse: (fn [list[int]] -> list[int]) xs: list[int]] -> int "
        "(post (= result (list-length xs))) (list-length (list-reverse xs)))\n"),
}
PARAM_F = BN["list-reverse"].replace("[list-reverse:", "[f:").replace(
    "(list-reverse xs)", "(f xs)")
REAL = {
    "real_lower": ("(def-shell g [s: string] -> int (post (= result (string-length s))) "
                   "(string-length (string-lower s)))\n"),
    "real_bl": ("(def-shell g [b: bytes] -> int (post (= result (bytes-length b))) "
                "(bytes-length b))\n"),
}
# operator amendment 1 (S2): the must-fail twins of the real-builtin cells
REAL_BAD = {
    "real_lower_bad": ("(def-shell g [s: string] -> int "
                       "(post (= result (+ (string-length s) 1))) "
                       "(string-length (string-lower s)))\n"),
    "real_bl_bad": ("(def-shell g [b: bytes] -> int (post (= result (+ (bytes-length b) 1))) "
                    "(bytes-length b))\n"),
}
PARAM_BL = ("(def-shell g [bytes-length: (fn [bytes] -> int) b: bytes] -> int "
            "(post (= result (bytes-length b))) (bytes-length b))\n"
            "(def-shell g2 [bytes-length: (fn [bytes] -> int) b: bytes] -> int "
            "(post (>= result 0)) (bytes-length b))\n")
CBL = ("(def-shell h [bytes-length: (fn [bytes] -> int) b: bytes] -> int "
       "(post (= result (bytes-length b))) (bytes-length b))\n"
       "(def-shell five [b: bytes] -> int 5)\n"
       "(def-shell c [b: bytes] -> int (post (= result (bytes-length b))) (h five b))\n")
LET_LAM = ("(def-shell g [s: string] -> int (post (= result (string-length s))) "
           "(let [[string-lower (fn [x: string] (string-concat x \"!\"))]] "
           "(string-length (string-lower s))))\n")
LET_LAM_TRUE = LET_LAM.replace("(post (= result (string-length s)))",
                               "(post (= result (+ (string-length s) 1)))")
K_B = ("(def-shell g [string-upper: (fn [string] -> string) s: string] -> int "
       "(post (= result (string-length s))) "
       "(let [[u (string-lower s)]] (string-length (string-upper s))))\n")
K_C = ("(def-shell g [list-reverse: (fn [list[int]] -> list[int]) xs: list[int]] -> int "
       "(post (= result (list-length xs))) (list-length (list-reverse (list-reverse xs))))\n")
K_C2 = ("(def-shell g [string-upper: (fn [string] -> string) s: string] -> int "
        "(post (= result (string-length s))) "
        "(+ (string-length (string-upper s)) (- (string-length (string-upper s)) "
        "(string-length (string-upper s)))))\n")
KF = {
    "k_c": (K_C, "list-reverse"),
    "k_c_f": (K_C.replace("list-reverse", "f"), "f"),
    "k_c2": (K_C2, "string-upper"),
    "k_c2_f": (K_C2.replace("string-upper", "f"), "f"),
}


def _refuted_line(out):
    hl = _headline(out)
    assert hl, out
    return hl[-1]


def _assert_refuted(tmp, name, src, fns):
    rc, out = _vt(tmp, _w(tmp, name, src))
    assert rc == 1, out
    assert _refuted_line(out).endswith("REFUTED (liquid-fixpoint): " + fns), out
    assert "abstraction:app:" not in out, out
    assert "SOLVER ERROR" not in out, out
    return out


@pytest.mark.parametrize("pname", sorted(BN))
def test_bn_param_refuted(tmp_path, pname):
    # A parameter named like a builtin is any function (pass
    # `(fn [x] (string-concat x "!"))` / `(fn [l] (list-prepend 0 l))`): the
    # refutation is true. Base: an abstraction fallback naming the builtin.
    _assert_refuted(tmp_path, "p.llmll", BN[pname], "g")


def test_bn_param_normal_name_control(tmp_path):
    _assert_refuted(tmp_path, "pf.llmll", PARAM_F, "g")


@pytest.mark.parametrize("pname", sorted(REAL))
def test_bn_real_builtin_safe(tmp_path, pname):
    rc, out = _vt(tmp_path, _w(tmp_path, pname + ".llmll", REAL[pname]))
    assert rc == 0, out
    assert _refuted_line(out).startswith("✅"), out


@pytest.mark.parametrize("pname", sorted(REAL_BAD))
def test_bn_real_builtin_bad(tmp_path, pname):
    rc, out = _vt(tmp_path, _w(tmp_path, pname + ".llmll", REAL_BAD[pname]))
    hl = _refuted_line(out)
    assert not hl.startswith("✅"), out
    assert rc == 1, out
    assert hl.endswith("REFUTED (liquid-fixpoint): g"), out


def test_bn_clause_param_bl(tmp_path):
    # D6 b: `g`'s post applies the parameter `bytes-length`; it refuses as
    # `(f b)` does. Base: `g` refuted (false: the post holds for any function).
    name = _w(tmp_path, "param_bl.llmll", PARAM_BL)
    rc, out = _vt(tmp_path, name)
    assert rc == 1, out
    assert _refuted_line(out).endswith("REFUTED (liquid-fixpoint): g2"), out
    assert "Refused by: app:bytes-length" in out, out
    _, d = _vj(tmp_path, name, "--trust-report")
    assert "g" in d["body_fallback"], d
    assert _entries(d)["g"]["body_fallback"] == {
        "cause": "contract-post-outside-fragment",
        "constructs": ["app:bytes-length"]}, d


def test_bn_clause_callee_twin(tmp_path):
    # The callee clause at a call site: `h`'s post names its parameter. `c`
    # returns 5 on `(bytes-make 2 0)`, so `c` must not be proved.
    name = _w(tmp_path, "cbl.llmll", CBL)
    rc, out = _vt(tmp_path, name)
    hl = _refuted_line(out)
    assert not hl.startswith("✅"), out
    refuted = hl.split("REFUTED (liquid-fixpoint): ", 1)[1].split(", ") \
        if "REFUTED (liquid-fixpoint): " in hl else []
    assert "h" not in refuted, out
    _, d = _vj(tmp_path, name)
    assert "h" in d["body_fallback"], d
    assert d.get("all_proved") is not True, d
    assert "c" in refuted or "c" in d["body_fallback"], (out, d)


# Cell 10 and its twin are unchanged-from-base controls (operator amendment
# 1, S2): the lambda in the body refuses it first (`Refused by: app:string-lower,
# lambda`), which masks M-BN4, so the twin rule is waived for these two by name.
def test_bn_let_lambda_fallback(tmp_path):
    rc, out = _vt(tmp_path, _w(tmp_path, "let_lam.llmll", LET_LAM))
    assert rc == 0, out
    assert not _refuted_line(out).startswith("✅"), out
    _, d = _vj(tmp_path, "let_lam.llmll")
    assert "g" in d["body_fallback"], d


def test_bn_let_lambda_true_post(tmp_path):
    rc, out = _vt(tmp_path, _w(tmp_path, "let_lam_t.llmll", LET_LAM_TRUE))
    assert "REFUTED" not in out, out
    assert rc == 0, out


def test_bn_no_axiom_row(tmp_path):
    _, d = _vj(tmp_path, _w(tmp_path, "param_bl.llmll", PARAM_BL), "--trust-report")
    for e in d["trust_report"]["entries"]:
        for a in e.get("builtin_axioms") or []:
            assert a.get("builtin") != "bytes-length", (e["name"], a)


def test_bn_real_seed_not_hit(tmp_path):
    # A real `string-lower` result outside the cone is not hit through the
    # parameter's binder. Base: `abstraction:app:string-lower`.
    _assert_refuted(tmp_path, "k_b.llmll", K_B, "g")


@pytest.mark.parametrize("pname", ["k_c", "k_c_f"])
def test_bn_nested_like_f(tmp_path, pname):
    src, callee = KF[pname]
    rc, out = _vt(tmp_path, _w(tmp_path, pname + ".llmll", src))
    assert rc == 0, out
    assert f"abstraction fallback: g (abstraction:app:{callee})" in out, out
    _, d = _vj(tmp_path, pname + ".llmll")
    assert "g" in d["body_fallback"], d


@pytest.mark.parametrize("pname", ["k_c2", "k_c2_f"])
def test_bn_congruent_like_f(tmp_path, pname):
    _assert_refuted(tmp_path, pname + ".llmll", KF[pname][0], "g")


# --- B5-ADV-RESIDUE-1 item 2 programs (plan step 5, D4) -----------------------
# A clause `match` whose arms are not bool (string, int or two variables) used
# to reach the solver as a non-bool term in an `||`, which rejected the whole
# file (SOLVER ERROR, exit 1). Now the clause refuses (`Refused by: match`) and
# only the owning function falls back.

SH = "(type Sh (| A string) (| B int))\n"
CM = {
    "cm_str": (SH + "(def-shell fm [s: Sh b: string] -> string "
               "(post (= result (match s ((A x) (string-concat x b)) (_ b)))) "
               "(match s ((A x) (string-concat x b)) (_ b)))\n"),
    "cm_int": (SH + "(def-shell fm [s: Sh b: string] -> int "
               "(post (= result (match s ((A x) (string-length x)) (_ 0)))) "
               "(match s ((A x) (string-length x)) (_ 0)))\n"),
    "cm_var": (SH + "(def-shell fm [s: Sh b: string] -> string "
               "(post (= result (match s ((A x) x) (_ b)))) "
               "(match s ((A x) x) (_ b)))\n"),
}
CM_PRE = (SH + "(def-shell fm [s: Sh] -> int "
          "(pre (> (match s ((A x) (string-length x)) (_ 1)) 0)) (post (>= result 0)) 0)\n")
CM_PER_FN = CM["cm_str"] + "(def-shell keep [x: int] -> int (post (= result x)) x)\n"
CM_CALLEE = (SH + "(def-shell fm [s: Sh] -> int "
             "(post (= result (match s ((A x) (string-length x)) (_ 0)))) "
             "(match s ((A x) (string-length x)) (_ 0)))\n"
             "(def-shell cl [s: Sh] -> int (post (>= result 0)) (fm s))\n")
CM_CALLEE_PRE = CM_PRE + "\n(def-shell cl [s: Sh] -> int (post (>= result 0)) (fm s))\n"
CM_BOOL = (SH + "(def-shell fm [s: Sh] -> bool "
           "(post (= result (match s ((A x) (> (string-length x) 0)) (_ false)))) "
           "(match s ((A x) (> (string-length x) 0)) (_ false)))\n")
CM_BOOL_BAD = CM_BOOL[:CM_BOOL.rindex("(_ false)")] + "(_ true)))\n"
CM_B4 = ("(type Opt (| Some int) (| None))\n"
         "(def-shell mm [o: Opt y: int g: bool] -> int "
         "(post (>= (if g (match o ((Some v) v) ((None) 0)) y) 0)) 0)\n")


def _cm_fallback(tmp, name, src, fn, cause):
    name = _w(tmp, name, src)
    rc, out = _vt(tmp, name)
    assert rc == 0, out
    assert "SOLVER ERROR" not in out, out
    assert "Refused by: match" in out, out
    rc, d = _vj(tmp, name, "--trust-report")
    assert rc == 0, d
    assert fn in d["body_fallback"], d
    assert _entries(d)[fn]["body_fallback"] == {"cause": cause, "constructs": ["match"]}, d
    return d


@pytest.mark.parametrize("pname", sorted(CM))
def test_cm_fallback(tmp_path, pname):
    # Base: SOLVER ERROR, exit 1.
    _cm_fallback(tmp_path, pname + ".llmll", CM[pname], "fm",
                 "contract-post-outside-fragment")


def test_cm_pre_fallback(tmp_path):
    _cm_fallback(tmp_path, "cm_pre.llmll", CM_PRE, "fm", "contract-pre-outside-fragment")


def test_cm_per_function(tmp_path):
    # The refusal is per function: `keep` in the same file is still proved.
    d = _cm_fallback(tmp_path, "cm_per_fn.llmll", CM_PER_FN, "fm",
                     "contract-post-outside-fragment")
    assert "keep" in d["body_faithful"], d


def test_cm_callee_post(tmp_path):
    # Twin path: the callee's post is read at `cl`'s call site.
    name = _w(tmp_path, "cm_callee.llmll", CM_CALLEE)
    rc, out = _vt(tmp_path, name)
    assert rc == 0, out
    assert "SOLVER ERROR" not in out, out
    _, d = _vj(tmp_path, name)
    assert "fm" in d["body_fallback"], d
    assert d.get("all_proved") is not True, d


def test_cm_callee_pre(tmp_path):
    # Twin path: the callee's pre at a call site. An untranslatable callee pre
    # makes the caller fall back, so the call is unchecked. Base: SOLVER ERROR.
    name = _w(tmp_path, "cm_callee_pre.llmll", CM_CALLEE_PRE)
    rc, out = _vt(tmp_path, name)
    assert rc == 0, out
    assert "SOLVER ERROR" not in out, out
    _, d = _vj(tmp_path, name)
    assert "fm" in d["body_fallback"] and "cl" in d["body_fallback"], d
    assert {"caller": "cl", "callee": "fm"} in d["call_pre_unchecked"], d


def test_cm_bool_safe(tmp_path):
    # Control: bool arms still translate.
    rc, out = _vt(tmp_path, _w(tmp_path, "cm_bool.llmll", CM_BOOL))
    assert rc == 0, out
    assert _refuted_line(out).startswith("✅"), out


def test_cm_bool_refuted(tmp_path):
    # Twin of the control: a wrong bool arm is refuted, so the clause is read.
    rc, out = _vt(tmp_path, _w(tmp_path, "cm_bool_bad.llmll", CM_BOOL_BAD))
    assert rc == 1, out
    assert _refuted_line(out).endswith("REFUTED (liquid-fixpoint): fm"), out


def test_cm_b4_if_int_match(tmp_path):
    # B4-ADV-RESIDUE-1 item 2's witness: an int match under an `if` in a post.
    # Base: SOLVER ERROR, exit 1.
    name = _w(tmp_path, "cm_b4.llmll", CM_B4)
    rc, out = _vt(tmp_path, name)
    assert rc == 0, out
    assert "SOLVER ERROR" not in out, out
    _, d = _vj(tmp_path, name)
    assert "mm" in d["body_fallback"], d


# --- B5-ADV-RESIDUE-1 item 3 (plan step 6, D5) -------------------------------
# A callee clause that reads a map[int,bool] value as a bool (bare, under a
# connective, not a =/ /= against a literal or another get) would reflect to
# an ill-sorted int Map_select at the call site. The call is refused, so the
# caller falls back, at the three map-argument sites: the user-call arm (the
# callee's pre), the bytes-tabulate arm (the generator's pre or post) and the
# map-returning let chain (MRCall, the callee's pre or post). Base: SOLVER
# ERROR, exit 1 (M15). The admitted shapes (get-vs-literal, int maps) keep
# their verdicts, and a bool-map post of a user callee is just not assumed.
MB_B1 = ('(def g [m: map[int, bool] k: int] -> int (pre (and (map-has m k) (map-get m k))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, bool] k: int] -> int (post (>= result 0)) (g (map-put m k false) k))\n')
MB_B3 = ('(def g [m: map[int, bool] k: int] -> int (pre (and (map-has m k) (map-get m k))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, bool] k: int] -> int (post (>= result 0)) (g (map-put m k true) k))\n')
MB_B4 = ('(def g [m: map[int, bool] k: int] -> int (pre (and (map-has m k) (map-get m k))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, bool] k: int] -> int (post (>= result 0)) (g m k))\n')
MB_B5 = ('(def g [m: map[int, bool] k: int] -> int (pre (and (map-has m k) (map-get m k))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, bool] k: int] -> int (post (>= result 0)) (let [[m2 (map-put m k true)]] (g m2 k)))\n')
MB_BT = ('(def g [m: map[int,bool] i: int] -> int (pre (and (>= i 0) (and (map-has m 0) (map-get m 0)))) (post (and (>= result 0) (<= result 1))) 0)\n'
   '(def-shell mb [n: int] -> bytes (pre (>= n 0)) (post (= (bytes-length result) n)) (bytes-tabulate n g (map-put (map-empty) 0 false)))\n')
MB_TAB_POST = ('(def g [m: map[int,bool] i: int] -> int (pre (and (>= i 0) (map-has m 0))) (post (and (and (>= result 0) (<= result 1)) (or (map-get m 0) true))) 0)\n'
   '(def-shell mb [n: int] -> bytes (pre (>= n 0)) (post (= (bytes-length result) n)) (bytes-tabulate n g (map-put (map-empty) 0 false)))\n')
MB_BC = ('(def wb [m: map[int,bool] k: int] -> map[int,bool] (pre (and (map-has m k) (map-get m k))) (post (map-has result k)) (map-put m k true))\n'
   '(def-shell cb [m: map[int,bool] k: int] -> map[int,bool] (post (map-has result k)) (let [[m2 (wb (map-put m k false) k)]] m2))\n')
MB_CHAIN_POST = ('(def wb [m: map[int,bool] k: int] -> map[int,bool] (post (and (map-has result k) (map-get result k))) (map-put m k true))\n'
   '(def-shell cb [m: map[int,bool] k: int] -> map[int,bool] (post (map-has result k)) (let [[m2 (wb (map-put m k false) k)]] m2))\n')
MB_EQLIT_OK = ('(def g [m: map[int, bool] k: int] -> int (pre (and (map-has m k) (= (map-get m k) true))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, bool] k: int] -> int (post (>= result 0)) (g (map-put m k true) k))\n')
MB_EQLIT_BAD = ('(def g [m: map[int, bool] k: int] -> int (pre (and (map-has m k) (= (map-get m k) true))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, bool] k: int] -> int (post (>= result 0)) (g (map-put m k false) k))\n')
MB_INT_OK = ('(def g [m: map[int, int] k: int] -> int (pre (and (map-has m k) (> (map-get m k) 0))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, int] k: int] -> int (post (>= result 0)) (g (map-put m k 1) k))\n')
MB_INT_BAD = ('(def g [m: map[int, int] k: int] -> int (pre (and (map-has m k) (> (map-get m k) 0))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: map[int, int] k: int] -> int (post (>= result 0)) (g (map-put m k 0) k))\n')
MB_POSTBOOL = ('(def-shell g [m: map[int, bool] k: int] -> bool (pre (map-has m k)) (post (= result (map-get m k))) (map-get m k))\n'
   '(def-shell cf [m: map[int, bool] k: int] -> bool (pre (map-has m k)) (post true) (g m k))\n')
MB_ALIAS = ('(type BM map[int, bool])\n'
   '(def g [m: BM k: int] -> int (pre (and (map-has m k) (map-get m k))) (post (>= result 0)) 0)\n'
   '(def-shell cf [m: BM k: int] -> int (post (>= result 0)) (g (map-put m k false) k))\n')

MB_REFUSED = {
    'b1': (MB_B1, 'cf'),
    'b3': (MB_B3, 'cf'),
    'b4': (MB_B4, 'cf'),
    'b5': (MB_B5, 'cf'),
    'bt': (MB_BT, 'mb'),
    'tab_post': (MB_TAB_POST, 'mb'),
    'bc': (MB_BC, 'cb'),
    'chain_post': (MB_CHAIN_POST, 'cb'),
}


def _mb_fallback(tmp, name, src, caller):
    name = _w(tmp, name, src)
    rc, out = _vt(tmp, name)
    assert rc == 0, out
    assert "SOLVER ERROR" not in out, out
    hl = _headline(out)
    assert hl and "SAFE (liquid-fixpoint), partial" in hl[-1], out
    _, d = _vj(tmp, name)
    assert caller in d["body_fallback"], d
    return d


@pytest.mark.parametrize("pname", ["b1", "b3", "b4", "b5", "bt", "tab_post", "bc", "chain_post"])
def test_mb_refused(tmp_path, pname):
    # b1/b3/b4/b5: user-call arm (callee pre); bt/tab_post: bytes-tabulate
    # arm (generator pre / post); bc/chain_post: MRCall (callee pre / post).
    src, caller = MB_REFUSED[pname]
    _mb_fallback(tmp_path, pname + ".llmll", src, caller)


def test_mb_alias_fallback(tmp_path):
    # Operator amendment 1, S3: an alias-typed map[int, bool] parameter is
    # refused before the call-site test (guard:map-clause, app:map-put), so
    # the empty AliasMap in D5 suffices. Unchanged from base (a control).
    _mb_fallback(tmp_path, "mb_alias.llmll", MB_ALIAS, "cf")


def test_mb_eqlit_ok(tmp_path):
    # Admitted shape (get-vs-literal): still read at the call site and proved.
    name = _w(tmp_path, "mb_eqlit_ok.llmll", MB_EQLIT_OK)
    rc, out = _vt(tmp_path, name)
    assert rc == 0, out
    assert _refuted_line(out).startswith("✅"), out
    _, d = _vj(tmp_path, name)
    assert "cf" in d["body_faithful"], d


def test_mb_eqlit_bad(tmp_path):
    # Twin of eqlit_ok: the wrong literal is refuted, so the pre is read.
    rc, out = _vt(tmp_path, _w(tmp_path, "mb_eqlit_bad.llmll", MB_EQLIT_BAD))
    assert rc == 1, out
    assert _refuted_line(out).endswith("REFUTED (liquid-fixpoint): cf"), out


def test_mb_int_ok(tmp_path):
    # Control: an int-valued map read in a callee pre is untouched.
    rc, out = _vt(tmp_path, _w(tmp_path, "mb_int_ok.llmll", MB_INT_OK))
    assert rc == 0, out
    assert _refuted_line(out).startswith("✅"), out


def test_mb_int_bad(tmp_path):
    rc, out = _vt(tmp_path, _w(tmp_path, "mb_int_bad.llmll", MB_INT_BAD))
    assert rc == 1, out
    assert _refuted_line(out).endswith("REFUTED (liquid-fixpoint): cf"), out


def test_mb_postbool(tmp_path):
    # A user callee's unsafe POST is not assumed (its pre is safe), so the
    # caller is not refused: cf stays body-faithful (kills M-MB5).
    name = _w(tmp_path, "mb_postbool.llmll", MB_POSTBOOL)
    rc, out = _vt(tmp_path, name)
    assert rc == 0, out
    assert "SOLVER ERROR" not in out, out
    _, d = _vj(tmp_path, name)
    assert "cf" in d["body_faithful"], d
    assert "g" in d["body_fallback"], d


# --- checker_soundness_version 20 (plan step 7) -------------------------------

def test_s1_stamp(tmp_path):
    # A verified file's sidecar carries the AoC S1 stamp "20", so a v0.49.0
    # sidecar (stamp "19") is revalidated.
    rc, d = _vj(tmp_path, _w(tmp_path, "direct_ok.llmll", DIRECT_OK))
    assert rc == 0, d
    assert d["all_proved"] is True, d
    side = json.loads((tmp_path / "direct_ok.llmll.verified.json").read_text())
    assert side.get("checker_soundness_version") == "20", side
