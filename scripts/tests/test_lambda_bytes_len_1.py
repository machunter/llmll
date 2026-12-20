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
(`compatibleWith`, the generic mismatch text). checker_soundness_version "21".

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


def test_b10_ctl_verify_unchanged(tmp_path):
    f = _cp(tmp_path, "b10_ctl")
    rc, out = _cli(tmp_path, "check", f)
    assert rc == 0, out
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    hl = _headline(out)
    assert hl and hl[-1] == ("⚠️  b10_ctl.llmll — SAFE (liquid-fixpoint), partial: 4 of 5"
                             " contracted functions proved; 1 assumed, not proved: out"), out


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
    # v0.50.0: accepted, `r` assumed. The return seam reports the generic text.
    "p25_ret": ["type mismatch in 'r': expected bytes[32], got _"],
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


def test_stamp_21(tmp_path):
    f = _cp(tmp_path, "p27_ok")
    rc, out = _cli(tmp_path, "verify", f)
    assert rc == 0, out
    side = json.loads((tmp_path / "p27_ok.llmll.verified.json").read_text())
    assert side.get("checker_soundness_version") == "21", side
