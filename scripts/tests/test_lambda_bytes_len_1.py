"""LAMBDA-BYTES-LEN-1 (docs/design/lambda-bytes-len-plan.md).

Step 1: an unannotated lambda parameter at a builtin or non-generic call takes
the expected parameter type (the element type the list argument fixed). Before
the fix it stayed untyped, met a bytes[32] parameter inside the lambda body,
and `verify` printed a false SAFE: no length obligation is earned for a call
in a lambda body. The false-SAFE programs are now refused at `check` with the
same text as their annotated twin (b15_annot).

Step 2: a value with no declared type (an unannotated def-shell parameter)
never satisfies a bytes[n] or map[k,bool] type, at the argument seam
(`structuralUnify`, the new "no declared type" text) and at the return seam
(`compatibleWith`, the generic mismatch text).

Step 3 (half b): a sized bytes[n] parameter's length is a declared
precondition of its function, read from the emitter's own list
(`paramRefinementPieces`). A call that no body VC checks (a lambda body, a
function value, a fallback caller, `def-main`) is then reported as
`call-pre unchecked`, so the programs that still verified SAFE through such a
call (F1-F5) lose the clean headline and fail `--strict-verified-core`.
checker_soundness_version "23".

Step 4 (operator decision 2026-12-21, replacing plan D3): an unannotated
lambda parameter that its body does not mention is typed as an unconstrained
type variable, so a sized type supplied for it is accepted (e1/e4/e5/q1 are
accepted again). A parameter the body uses stays a value with no declared type
and keeps the step 2 guard at every slot, because the body is never re-checked
against the supplied type (the step 4 adversary's A1 cells at the end). The
return slot stays guarded (e2, q2, s4), an unbound expected type variable
still binds, and a builtin's own argument check still refuses `_` inside the
lambda body (n3_letget). The return seam (`compatibleWith`, through `unify`'s
router) now prints the "annotate the parameter" text (p25_ret,
h3_ret_refalias). The import-path cells of the step 3 adversary (L1) are at
the end.

Fixtures: scripts/tests/fixtures/lambda_bytes_len_1/. Every cell copies its
fixture into `tmp_path` and runs there, so no `.verified.json` is written in
the repo.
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

TIMEOUT_S = 900
FIX = Path(__file__).resolve().parent / "fixtures" / "lambda_bytes_len_1"
MID_TEXT = "type mismatch in 'mid': expected bytes[32], got bytes[16]"


def _bin():
    return os.environ["LLMLL_BIN"]


def _cp(tmp, name):
    shutil.copy(FIX / f"{name}.llmll", tmp / f"{name}.llmll")
    return f"{name}.llmll"


def _cli(tmp, *args, stdin=None):
    r = subprocess.run([_bin(), *args], cwd=tmp, input=stdin,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _headline(out):
    return [ln for ln in out.splitlines() if ln.startswith(("✅", "⚠️", "❌"))]


# Each of these verified SAFE (or partial, p28_fold) on v0.50.0 while a
# bytes[16] reached the bytes[32] parameter of `mid` inside a lambda body.
FALSE_SAFE = ["b4_list", "p17_let", "p18_if", "p19_fst", "p21_filter",
              "p22_head", "p23_pairlam", "p28_fold", "p29_sortby"]


@pytest.mark.parametrize("name", FALSE_SAFE)
def test_false_safe_refused(tmp_path, name):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, name))
    assert rc == 1, out
    assert MID_TEXT in out, out


def test_b9_run_refused_at_check_and_build(tmp_path):
    # v0.50.0 built it, and the run stopped with "Precondition violated in cell".
    f = _cp(tmp_path, "b9_run")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 1 and MID_TEXT in out, out
    rc, out = _cli(tmp_path, "build", f, "-o", "gen")
    assert rc != 0 and MID_TEXT in out, out


def test_b12_ret_refused(tmp_path):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, "b12_ret"))
    assert rc == 1, out
    assert "type mismatch in 'unwrap-or': expected bytes[16], got bytes[32]" in out, out
    assert "type mismatch in 'mk': expected bytes[32], got bytes[16]" in out, out


# Refused before the fix with exactly this text; unchanged.
TODAY = {
    "b15_annot": [MID_TEXT],
    "b13_retctl": ["type mismatch in 'unwrap-or': expected bytes[16], got bytes[32]",
                   "type mismatch in 'mk': expected bytes[32], got bytes[16]"],
    "p16_fnval": ["type mismatch in 'list-map': expected bytes[16], got bytes[32]"],
    "p30_tab": ["the generator of bytes-tabulate must be the name of a top-level def"
                " with a post; a lambda has no name and no post"],
}


@pytest.mark.parametrize("name", sorted(TODAY))
def test_refused_with_todays_text(tmp_path, name):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, name))
    assert rc == 1, out
    for t in TODAY[name]:
        assert t in out, (t, out)


def test_b10_ctl_lambda_edge_disclosed(tmp_path):
    f = _cp(tmp_path, "b10_ctl")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    hl = _headline(out)
    assert hl and hl[-1] == ("⚠️  b10_ctl.llmll — SAFE (liquid-fixpoint), partial: 4 of 5"
                             " contracted functions proved; 1 assumed, not proved: out;"
                             " 1 call-pre unchecked: h -> mid"), out


def test_b10_ctl_runs_without_precondition_failure(tmp_path):
    # The bytes[32] twin of b9_run. b9_run on v0.50.0 stopped here with
    # "Precondition violated in cell"; b10_ctl runs to exit 0. The step's
    # command is not performed once done? holds, so only "start" is printed.
    rc, out = _cli(tmp_path, "run", _cp(tmp_path, "b10_ctl"), stdin="x\n")
    assert rc == 0, out
    assert "Precondition violated" not in out, out
    assert "start" in out, out


def test_p27_ok_accepted_and_safe(tmp_path):
    # v0.50.0 refused it: "function 'bytes-length' expects bytes[n] or bytes as
    # argument 1, got _". The parameter now has its real type, bytes[16].
    f = _cp(tmp_path, "p27_ok")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    hl = _headline(out)
    assert hl and hl[-1].startswith("✅ p27_ok.llmll — SAFE"), out


# --- step 2: the untyped-value seam ------------------------------------------

UNTYPED = "got a value with no declared type (an unannotated parameter)"
SEAM = {
    # v0.50.0: accepted, `bad` assumed (W-FQ-FREEVAR), GHC refused the build.
    "b11_named": ["type mismatch in 'mid': expected bytes[32], " + UNTYPED,
                  "a length the verifier must prove at this position",
                  "annotate the parameter, for example [x: bytes[32]]."],
    # v0.50.0: accepted, `r` assumed. Steps 2-3 printed the generic
    # "got _"; since step 4 the return seam names the remedy.
    "p25_ret": ["type mismatch in 'r': expected bytes[32], " + UNTYPED,
                "annotate the parameter, for example [x: bytes[32]]."],
    "h3_ret_refalias": ["type mismatch in 'r': expected B32, " + UNTYPED,
                        "annotate the parameter, for example [x: B32]."],
    # v0.50.0: accepted, verify SAFE.
    "p26_map": ["type mismatch in 'g': expected map[int,bool], " + UNTYPED,
                "a per-key value range that the verifier asserts from the declaration",
                "annotate the parameter, for example [x: map[int,bool]]."],
}


@pytest.mark.parametrize("name", sorted(SEAM))
def test_untyped_seam(tmp_path, name):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, name))
    assert rc == 1, out
    for t in SEAM[name]:
        assert t in out, (t, out)


def test_p24_namedfst_recorded(tmp_path):
    # (first c) gives a type variable, not the untyped wildcard, so the step-2
    # seam does not fire: still accepted, `bad` still disclosed as assumed.
    f = _cp(tmp_path, "p24_namedfst")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", f)
    hl = _headline(out)
    assert hl and "partial" in hl[-1] and "assumed, not proved: bad" in hl[-1], out


def test_stamp_22(tmp_path):
    f = _cp(tmp_path, "p27_ok")
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    side = json.loads((tmp_path / "p27_ok.llmll.verified.json").read_text())
    assert side.get("checker_soundness_version") == "23", side


# --- step 3: a bytes[n] parameter's length is a declared pre -----------------

# F1-F4: a bytes[16] reached mid's bytes[32] parameter inside a lambda body and
# verified SAFE on the base. c1_unret and r6_wrap_lib also have a body fallback
# (strict already failed on the base for it). Measured on the step build:
# strict reports the fallback AND the unchecked edge, one ERROR line each (the
# plan expected the fallback to stop strict before the edge check).
EDGE_FALLBACK = {"c1_unret": True, "f2_partial_tvar": False,
                 "g8_okresult": False, "r6_wrap_lib": True}


@pytest.mark.parametrize("name", sorted(EDGE_FALLBACK))
def test_lambda_edge_disclosed(tmp_path, name):
    f = _cp(tmp_path, name)
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    hl = _headline(out)
    assert hl and hl[-1].startswith(f"⚠️  {f} — SAFE (liquid-fixpoint), "), out
    assert hl[-1].endswith("; 1 call-pre unchecked: h -> mid"), out
    for p in tmp_path.glob("*.verified.json"):
        p.unlink()
    rc, out = _cli(tmp_path, "verify", "--strict-verified-core", f)
    assert rc == 1, out
    edge = ("ERROR: --strict-verified-core: 1 call(s) are not checked against"
            " the callee's pre: h -> mid")
    assert edge in out, out
    if EDGE_FALLBACK[name]:
        assert "fell back from body-faithful verification" in out, out


def test_direct_call_no_edge(tmp_path):
    f = _cp(tmp_path, "w_direct")
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    hl = _headline(out)
    assert hl and hl[-1] == "✅ w_direct.llmll — SAFE (liquid-fixpoint)", out
    assert "call-pre unchecked" not in out, out
    for p in tmp_path.glob("*.verified.json"):
        p.unlink()
    rc, out = _cli(tmp_path, "verify", "--strict-verified-core", f)
    assert rc == 0, out


def _trust_entries(tmp_path, f):
    r = subprocess.run([_bin(), "--json", "verify", "--trust-report", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    data = json.loads(r.stdout)
    return {e["name"]: e for e in data["trust_report"]["entries"]}, r.stdout + r.stderr


def test_requires_carries_length(tmp_path):
    entries, out = _trust_entries(tmp_path, _cp(tmp_path, "w_direct"))
    assert entries["mid"]["carries_caller_obligations"] is True, out
    assert entries["mid"]["caller_obligations"] == [
        {"fn": "mid", "requires": "(= (bytes-length b) 32)"}], out
    assert entries["k"]["caller_obligations"] == [
        {"fn": "k", "requires": "(= (bytes-length z) 32)"}], out


def test_fallback_caller_edge(tmp_path):
    rc, out = _cli(tmp_path, "verify", _cp(tmp_path, "w_fallback"))
    hl = _headline(out)
    assert hl and hl[-1].endswith("; 1 call-pre unchecked: k -> mid"), out
    assert "   call-pre unchecked: k -> mid" in out.splitlines(), out


def test_unsized_owes_nothing(tmp_path):
    f = _cp(tmp_path, "u_unsized")
    rc, out = _cli(tmp_path, "verify", f)
    assert "call-pre unchecked" not in out, out
    for p in tmp_path.glob("*.verified.json"):
        p.unlink()
    entries, out = _trust_entries(tmp_path, f)
    assert entries["un"]["carries_caller_obligations"] is False, out


def test_e7_letfirst_disclosed(tmp_path):
    f = _cp(tmp_path, "e7_letfirst")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", f)
    hl = _headline(out)
    assert hl and hl[-1] == (
        "⚠️  e7_letfirst.llmll — SAFE (liquid-fixpoint), partial: 3 of 4 contracted"
        " functions proved; 1 assumed, not proved: h; 1 call-pre unchecked: h -> mid"), out


def test_d1_untyped_list_recorded(tmp_path):
    # F5. GHC refuses its build, so it is not built here.
    f = _cp(tmp_path, "d1_untyped_list")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", f)
    hl = _headline(out)
    assert hl and hl[-1] == (
        "⚠️  d1_untyped_list.llmll — SAFE (liquid-fixpoint), 5 of 5 contracted"
        " functions proved; 1 call-pre unchecked: bad -> mid"), out
    for p in tmp_path.glob("*.verified.json"):
        p.unlink()
    rc, out = _cli(tmp_path, "verify", "--strict-verified-core", f)
    assert rc == 1, out
    assert "bad -> mid" in out, out


# --- step 4: contravariant exemption; return-seam text ------------------------

# Refused on the base with the step 2 text at 'list-map' / 'app' (q1_retfn:
# "expected fn[1 args] -> int (built-in), got fn[1 args] -> int (built-in)");
# accepted by v0.50.0.
@pytest.mark.parametrize("name", ["e1_letconst", "e4_mapbool", "e5_userhof_let", "q1_retfn"])
def test_contravariant_accepted(tmp_path, name):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, name))
    assert rc == 0, out


@pytest.mark.parametrize("name", ["e2_letid", "e6_letmid", "q2_retfn_id"])
def test_covariant_still_refused(tmp_path, name):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, name))
    assert rc == 1, out
    if name in ("e2_letid", "e6_letmid"):
        assert "type mismatch in 'mid': expected bytes[32], " + UNTYPED in out, out
    if name == "e6_letmid":
        assert "'list-map'" not in out, out
    if name == "q2_retfn_id":
        assert "expected fn[1 args] -> bytes[32], got fn[1 args] -> _" in out, out


def test_app_return_slot_refused(tmp_path):
    # (fn [x] x) uses its parameter, so the parameter pair and the return pair
    # each print the step 2 text at 'app', as on the base; v0.50.0 accepted it.
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, "s4_app_ret"))
    assert rc == 1, out
    assert out.count("type mismatch in 'app': expected bytes[32], " + UNTYPED) == 2, out


# N3: a builtin or mid call inside a let-bound untyped lambda must never end as
# SAFE. v0.50.0 refused n3_letget at check (bytesArg) and verified n3_letmid
# partial, failing at run time with "Precondition violated in cell".
@pytest.mark.parametrize("name", ["n3_letget", "n3_letmid"])
def test_n3_let_lambda_never_safe(tmp_path, name):
    f = _cp(tmp_path, name)
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 1, out
    assert "'list-map'" not in out, out
    if name == "n3_letget":
        assert "function 'bytes-get' expects bytes[n] or bytes as argument 1, got _" in out, out
    else:
        assert out.count("type mismatch in 'mid': expected bytes[32], " + UNTYPED) == 1, out
    rc, out = _cli(tmp_path, "build", f, "-o", "gen")
    assert rc != 0, out


# --- step 3 adversary (L1): the import path of the length edge ---------------
# ProgramGraph.importUncheckedCallPres reads the cache half of
# collectDeclaredRequires: a lambda edge and a fallback edge into a bytes[n]
# callee inside an imported module. On the base (ade224a3) each headline was
# free of the length edge.

ADV_PRE = ("(def-shell cell [n: int i: int] -> int (pre (and (>= i 0) (< i n))) (post (= result i)) i)\n"
           "(def-shell mid [b: bytes[32]] -> int (post true) (cell (bytes-length b) 31))\n"
           "(def-shell z16 [] -> bytes[16] (post true) (bytes-zero))\n")
ADV_LAMBDA_H = ("(def-shell h [] -> list[int] (post true) (list-map (list-prepend "
                "(pair (z16) (list-empty)) (list-empty)) (fn [p] (mid (first p)))))\n")


def _last_headline(out):
    return _headline(out)[-1]


def test_lbl_adv_xmod_lambda_edge_disclosed(tmp_path):
    (tmp_path / "lib.llmll").write_text(ADV_PRE + ADV_LAMBDA_H)
    (tmp_path / "main.llmll").write_text(
        "(import lib)\n(def-shell top [] -> int (post true) (list-length (lib.h)))\n")
    rc, out = _cli(tmp_path, "verify", "lib.llmll")       # warm, current-stamp sidecar
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", "main.llmll")
    assert rc == 0, out
    h = _last_headline(out)
    assert h.startswith("⚠️ "), h
    assert "lib.h -> lib.mid" in h, h
    rc, out = _cli(tmp_path, "verify", "--strict-verified-core", "main.llmll")
    assert rc == 1, out
    assert "lib.h -> lib.mid" in out, out


def test_lbl_adv_xmod_fallback_edge_disclosed(tmp_path):
    (tmp_path / "lib.llmll").write_text(ADV_PRE + "(def-shell k [z: bytes[32]] -> int (mid z))\n")
    (tmp_path / "main.llmll").write_text(
        "(import lib)\n(def-shell top [z: bytes[32]] -> int (post true) (lib.k z))\n")
    rc, out = _cli(tmp_path, "verify", "lib.llmll")
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", "main.llmll")
    assert rc == 0, out
    assert "lib.k -> lib.mid" in _last_headline(out), out


def test_lbl_adv_entry_lambda_into_imported_callee(tmp_path):
    (tmp_path / "lib.llmll").write_text(ADV_PRE)
    (tmp_path / "main.llmll").write_text(
        "(import lib)\n(def-shell h [] -> list[int] (post true) (list-map (list-prepend "
        "(pair (lib.z16) (list-empty)) (list-empty)) (fn [p] (lib.mid (first p)))))\n")
    rc, out = _cli(tmp_path, "verify", "lib.llmll")
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", "main.llmll")
    assert rc == 0, out
    h = _last_headline(out)
    assert h.startswith("⚠️ ") and "h -> lib.mid" in h, h


def test_lbl_adv_imported_alias_param(tmp_path):
    (tmp_path / "lib.llmll").write_text(
        "(type Key bytes[32])\n(def-shell z16 [] -> bytes[16] (post true) (bytes-zero))\n")
    (tmp_path / "main.llmll").write_text(
        "(import lib)\n"
        "(def-shell cell [n: int i: int] -> int (pre (and (>= i 0) (< i n))) (post (= result i)) i)\n"
        "(def-shell mid [b: lib.Key] -> int (post true) (cell (bytes-length b) 31))\n"
        "(def-shell h [] -> list[int] (post true) (list-map (list-prepend "
        "(pair (lib.z16) (list-empty)) (list-empty)) (fn [p] (mid (first p)))))\n")
    rc, out = _cli(tmp_path, "verify", "main.llmll")
    assert rc == 0, out
    assert "call-pre unchecked: h -> mid" in out, out


# Step 4 soundness adversary (attempt 1), finding A1: a let-bound (or
# HOF-argument, or returned) lambda whose unannotated parameter is used in the
# body must not be accepted where a bytes[n] or map[k,bool] is supplied. The
# body was typed with the parameter as `_` and is never re-checked against the
# supplied type, so a bytes[16] would reach list operations (codegen [Word8],
# wrapping arithmetic) or unsized-bytes operations (GHC refuses the generated
# Haskell after SAFE). Each fixture's annotated twin is refused at check, and
# the base (ade224a3) refuses every fixture at check.
A1_SHAPES = [
    "a1_w8_wrap",           # list-map over a bytes[16] inside a let-bound lambda (Word8 wrap)
    "a1_slice_unsized",     # bytes-slice (unsized bytes) on a bytes[16]
    "a1_userhof_listlen",   # user HOF fn[bytes[16]] -> int (e5 shape)
    "a1_retfn_listlen",     # declared fn[bytes[16]] -> int return (q1 shape)
    "a1_filter_listlen",    # list-filter builtin HOF
    "a1_fold_listlen",      # list-fold builtin HOF, second parameter
    "a1_mapbool_listlen",   # map[int,bool] element
]


@pytest.mark.parametrize("name", A1_SHAPES)
def test_a1_untyped_param_body_rechecked(tmp_path, name):
    rc, out = _cli(tmp_path, "check", _cp(tmp_path, name))
    assert rc == 1, out


def test_a1_w8_wrap_never_runs_wrapped(tmp_path):
    # LLMLL ints are unbounded: (200 + 200) < 200 is false.
    name = _cp(tmp_path, "a1_w8_wrap")
    rc, out = _cli(tmp_path, "verify", name)
    assert "\u2705" not in out, out
    rc, out = _cli(tmp_path, "run", name, stdin="x\n")
    assert "WRAPPED-true" not in out, out
