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
