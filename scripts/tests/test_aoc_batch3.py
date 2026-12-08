"""AoC 2026 report, batch 3: spec, codegen and verify-headline witnesses.

Rows: SPEC-PRE-1 (SP), UPPER-BINDER-1 (UB), VERIFY-NOVERDICT-HEADLINE-1 (NV),
NOPOST-CALLPRE-HEADLINE-1 (NC), CORE-GATE-LAMBDA-SKIP-1 (CG). Each cell that
reads a witness copies it from scripts/tests/fixtures/aoc2026/ into tmp_path
and runs llmll there, so no sidecar or build output lands in the fixture tree.
The behaviour on main 480a046c (0.44.1) is named in each cell's comment.
"""

import json
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"),
    reason="set LLMLL_BIN to a built llmll",
)

TIMEOUT_S = 300
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "aoc2026"


def _bin() -> list:
    return shlex.split(os.environ["LLMLL_BIN"])


def _out(p: subprocess.CompletedProcess) -> str:
    return p.stdout + p.stderr


# --- SPEC-PRE-1 --------------------------------------------------------------

BYTES_SET_PRE = ("(bytes-set b i v) needs (and (<= 0 i) (< i (bytes-length b))"
                 " (<= 0 v) (<= v 255))")


def test_sp1_spec_prints_the_pre_of_a_partial_builtin():
    # 480a046c: one signature line per builtin, no pre; no "pre" key in --json
    txt = subprocess.run(_bin() + ["spec"], capture_output=True, text=True,
                         timeout=TIMEOUT_S)
    assert txt.returncode == 0, _out(txt)
    lines = txt.stdout.splitlines()
    i = next(k for k, ln in enumerate(lines) if ln.startswith("bytes-set "))
    assert lines[i] == "bytes-set             : bs → int → int → bs", lines[i]
    assert lines[i + 1] == " " * 24 + "pre: " + BYTES_SET_PRE, lines[i + 1]
    js = subprocess.run(_bin() + ["spec", "--json"], capture_output=True,
                        text=True, timeout=TIMEOUT_S)
    assert js.returncode == 0, _out(js)
    doc = json.loads(js.stdout)
    by_name = {e["name"]: e for e in doc["builtins"]}
    assert by_name["bytes-set"]["pre"] == BYTES_SET_PRE
    assert "pre" not in by_name["bytes-length"]


# --- UPPER-BINDER-1 ----------------------------------------------------------

BUILD_TIMEOUT_S = 900

needs_stack = pytest.mark.skipif(shutil.which("stack") is None,
                                 reason="llmll build needs stack on PATH")


def _build(tmp_path: Path, rel: str) -> tuple:
    src = FIXTURES / rel
    shutil.copy(src, tmp_path / src.name)
    p = subprocess.run(_bin() + ["build", src.name, "-o", "out"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=BUILD_TIMEOUT_S)
    lib = tmp_path / "out" / "src" / "Lib.hs"
    return p, (lib.read_text() if lib.exists() else "")


@needs_stack
def test_ub1_uppercase_let_binder_builds(tmp_path):
    # 480a046c: check passes, build fails in GHC: Not in scope: data constructor 'L'
    p, lib = _build(tmp_path, "frontend/g4/g4.llmll")
    assert p.returncode == 0, _out(p)
    assert "!v_L -> (v_L + (1 :: Integer))" in lib, lib
    assert "!L ->" not in lib, lib


@needs_stack
def test_ub2_every_uppercase_value_binder_kind_builds(tmp_path):
    # 480a046c: each kind (parameter, lambda, match, let, function name, check
    # binder) fails in GHC; the type and constructor Box must keep their name
    p, lib = _build(tmp_path, "frontend/g4/g4_kinds.llmll")
    assert p.returncode == 0, _out(p)
    for name in ["v_Twice", "v_N", "v_X", "v_V", "v_L", "v_K"]:
        assert name in lib, (name, lib)
    assert "data Box" in lib, lib
    assert "(Box v_V)" in lib or "Box v_V" in lib, lib


# --- VERIFY-NOVERDICT-HEADLINE-1 ---------------------------------------------

DASH = "—"


def _verify(tmp_path: Path, rel: str, args=(), env=None, vargs=()) -> subprocess.CompletedProcess:
    # args: global options (before the command); vargs: verify options
    src = FIXTURES / rel
    shutil.copy(src, tmp_path / src.name)
    return subprocess.run(_bin() + list(args) + ["verify"] + list(vargs) + [src.name],
                          cwd=tmp_path, capture_output=True, text=True,
                          env=env, timeout=TIMEOUT_S)


def _fake_solver_env(tmp_path: Path, script: str) -> dict:
    # A fake liquid-fixpoint first on PATH (test_verify_json_schema.py precedent).
    bindir = tmp_path / "fake-bin"
    bindir.mkdir()
    fake = bindir / "liquid-fixpoint"
    fake.write_text("#!/bin/sh\n" + script + "\n")
    fake.chmod(0o755)
    return dict(os.environ, PATH=f"{bindir}{os.pathsep}{os.environ['PATH']}")


def _last_line(p: subprocess.CompletedProcess) -> str:
    return p.stdout.rstrip("\n").splitlines()[-1]


def test_nv1_refuted_run_ends_with_a_refuted_headline(tmp_path):
    # 480a046c: the body-verification error and no headline; exit 1
    p = _verify(tmp_path, "verifier/f2.llmll")
    assert p.returncode == 1, _out(p)
    assert "error: body verification of 'bad' failed" in p.stdout, _out(p)
    assert _last_line(p) == f"❌ f2.llmll {DASH} REFUTED (liquid-fixpoint): bad", _out(p)
    assert "SAFE" not in p.stdout, _out(p)


def test_nv2_solver_crash_ends_with_a_solver_error_headline(tmp_path):
    # 480a046c: ERROR: liquid-fixpoint: Oops, ... and no headline; exit 1
    env = _fake_solver_env(tmp_path, 'echo "Oops, unexpected error: stub crash" >&2; exit 2')
    p = _verify(tmp_path, "verifier/f2.llmll", env=env)
    assert p.returncode == 1, _out(p)
    # the solver's stderr text keeps its trailing newline, so skip blank lines
    lines = [ln for ln in p.stdout.splitlines() if ln.strip()]
    assert lines[-2] == "ERROR: liquid-fixpoint: Oops, unexpected error: stub crash", _out(p)
    assert lines[-1] == (f"❌ f2.llmll {DASH} SOLVER ERROR (liquid-fixpoint): "
                         "nothing was proved or refuted"), _out(p)


def test_nv3_count_mismatch_ends_with_a_no_verdict_headline(tmp_path):
    # 480a046c: ERROR: ... checked 1 of 2 emitted constraints; no verdict, no headline
    answer = ('{"nonCutsSolution":[],"solution":[],"status":{"contents":'
              '{"numBrkt":0,"numChck":0,"numCstr":1,"numIter":0,"numVald":1},'
              '"tag":"Safe"}}')
    env = _fake_solver_env(tmp_path, f"echo '{answer}'; exit 0")
    p = _verify(tmp_path, "verifier/f2.llmll", env=env)
    assert p.returncode == 1, _out(p)
    lines = p.stdout.rstrip("\n").splitlines()
    assert lines[-2] == ("ERROR: liquid-fixpoint: liquid-fixpoint checked 1 of 2 "
                         "emitted constraints; no verdict"), _out(p)
    assert lines[-1] == (f"❌ f2.llmll {DASH} NO VERDICT (liquid-fixpoint): "
                         "nothing was proved or refuted"), _out(p)


def test_nv4_resource_stop_ends_with_a_no_verdict_headline(tmp_path):
    # 480a046c: the STOPPED AT RESOURCE LIMIT banner and no headline; exit 5
    env = _fake_solver_env(tmp_path, "sleep 60")
    f = tmp_path / "good.llmll"
    f.write_text("(def good [x: int] -> int\n  (post (= result (+ x 1)))\n  (+ x 1))\n")
    p = subprocess.run(_bin() + ["--time-limit", "1", "verify", f.name],
                       cwd=tmp_path, capture_output=True, text=True, env=env,
                       timeout=TIMEOUT_S)
    assert p.returncode == 5, _out(p)
    assert "STOPPED AT RESOURCE LIMIT -- NOTHING WAS PROVEN" in p.stdout, _out(p)
    assert _last_line(p) == (f"❌ good.llmll {DASH} NO VERDICT (liquid-fixpoint): "
                             "stopped at a resource limit; nothing was proved or refuted"), _out(p)


# --- NOPOST-CALLPRE-HEADLINE-1 -----------------------------------------------

def test_nc1_unchecked_call_pre_is_not_a_check_mark(tmp_path):
    # 480a046c: "✅ g6.llmll — SAFE (liquid-fixpoint)" although nopost-bad
    # calls dist with p + 100, outside dist's pre; exit 0
    p = _verify(tmp_path, "verifier/g6.llmll")
    assert p.returncode == 0, _out(p)
    assert (f"⚠️  g6.llmll {DASH} SAFE (liquid-fixpoint), 1 of 1 contracted "
            "functions proved; 1 call-pre unchecked: nopost-bad -> dist") in p.stdout, _out(p)
    assert ("   (an unchecked call is not checked against the callee's pre: the caller "
            "has no body VC, or the call is in a lambda or passes the function as a "
            "value)") in p.stdout, _out(p)
    assert "✅" not in p.stdout, _out(p)


def test_nc2_strict_core_error_names_the_unchecked_callee(tmp_path):
    # 480a046c: "... fell back from body-faithful verification: nopost-bad (no-post)"
    p = _verify(tmp_path, "verifier/g6.llmll", vargs=["--strict-verified-core"])
    assert p.returncode == 1, _out(p)
    assert ("ERROR: --strict-verified-core: 1 function(s) fell back from body-faithful "
            "verification: nopost-bad (no-post; call-pre unchecked: dist)") in p.stdout, _out(p)


def test_nc3_no_unchecked_call_keeps_the_check_mark(tmp_path):
    # unchanged: a1.llmll has no unchecked call, so the check mark stays.
    # CALLPRE-HEADLINE-JSON-1 (verify_json_version 1.4.0): the JSON all_proved
    # key of g6 now agrees with its warning headline, and the edge is named.
    p = _verify(tmp_path, "verifier/a1.llmll")
    assert p.returncode == 0, _out(p)
    assert f"✅ a1.llmll {DASH} SAFE (liquid-fixpoint)" in p.stdout, _out(p)
    j = _verify(tmp_path, "verifier/g6.llmll", args=["--json"])
    assert j.returncode == 0, _out(j)
    d = json.loads(j.stdout)
    assert d["all_proved"] is False, j.stdout
    assert d["call_pre_unchecked"] == [{"caller": "nopost-bad", "callee": "dist"}], j.stdout


# --- CORE-GATE-LAMBDA-SKIP-1 -------------------------------------------------
# The split is the int parameter, not lambda use: a function with no
# int-sorted parameter and no contract was emitted nowhere, so the strict gate
# (which reads the fallback list) never saw it.

STRICT_FALLBACK = ("ERROR: --strict-verified-core: {n} function(s) fell back from "
                   "body-faithful verification: {fns}")


def test_cg1_strict_core_fails_a_no_post_function_with_no_int_parameter(tmp_path):
    # 480a046c: "⚠️ … nothing proved", exit 0 under --strict-verified-core
    p = _verify(tmp_path, "frontend/g5_str.llmll", vargs=["--strict-verified-core"])
    assert p.returncode == 1, _out(p)
    assert "   body-fallback: slen" in p.stdout.splitlines(), _out(p)
    assert STRICT_FALLBACK.format(n=1, fns="slen (no-post)") in p.stdout, _out(p)


def test_cg2_strict_core_names_the_list_only_shell(tmp_path):
    # 480a046c: "1 function(s) … un0 (no-post)"; lam (list[int] only) was skipped
    p = _verify(tmp_path, "frontend/g5b.llmll", vargs=["--strict-verified-core"])
    assert p.returncode == 1, _out(p)
    assert STRICT_FALLBACK.format(n=2, fns="un0 (no-post), lam (no-post)") in p.stdout, _out(p)


def test_cg3_strict_core_fails_a_wrong_call_it_used_to_pass(tmp_path):
    # 480a046c: bad always calls need with a negative argument, and the gate
    # printed "✅ g5_callpre.llmll — SAFE (liquid-fixpoint)", exit 0
    p = _verify(tmp_path, "frontend/g5_callpre.llmll", vargs=["--strict-verified-core"])
    assert p.returncode == 1, _out(p)
    assert STRICT_FALLBACK.format(
        n=1, fns="bad (no-post; call-pre unchecked: need)") in p.stdout, _out(p)
    assert "SAFE" not in p.stdout, _out(p)
