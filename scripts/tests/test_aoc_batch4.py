"""AoC 2026 report, batch 4: verifier and test-evaluator witnesses.

Rows: POST-SELF-EQ-1 (PS), PBT-XMOD-CTOR-1 (PX), ARM-CALL-FREEVAR-1 (AC).
Each cell copies its witness from
scripts/tests/fixtures/aoc2026/ into tmp_path and runs llmll there, so no
sidecar or build output lands in the fixture tree. The behaviour on main
62cc7400 (0.44.2) is named in each cell's comment.
"""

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
DASH = "—"


def _bin() -> list:
    return shlex.split(os.environ["LLMLL_BIN"])


def _out(p: subprocess.CompletedProcess) -> str:
    return p.stdout + p.stderr


def _run(tmp_path: Path, rel: str, cmd=("verify",)) -> subprocess.CompletedProcess:
    src = FIXTURES / rel
    shutil.copy(src, tmp_path / src.name)
    return subprocess.run(_bin() + list(cmd) + [src.name], cwd=tmp_path,
                          capture_output=True, text=True, timeout=TIMEOUT_S)


def _last_line(p: subprocess.CompletedProcess) -> str:
    return p.stdout.rstrip("\n").splitlines()[-1]


def _faithful(p: subprocess.CompletedProcess) -> set:
    pre = "   body-faithful: "
    line = next(ln for ln in p.stdout.splitlines() if ln.startswith(pre))
    return set(line[len(pre):].split(", "))


# --- POST-SELF-EQ-1 ----------------------------------------------------------
# A goal that compares a term with itself is decided in the emitter; the
# solver simplified it to `true` and stopped the file with "RHS without single
# conjunct".

CRASH = "RHS without"


def test_ps1_reflexive_post_on_a_map_shell_is_safe(tmp_path):
    # 62cc7400: RHS without single conjunct, SOLVER ERROR, exit 1
    p = _run(tmp_path, "verifier/i24_put_int.llmll")
    assert p.returncode == 0, _out(p)
    assert "   body-faithful: put-int" in p.stdout.splitlines(), _out(p)
    assert f"✅ i24_put_int.llmll {DASH} SAFE (liquid-fixpoint)" in p.stdout, _out(p)
    assert CRASH not in _out(p), _out(p)


def test_ps2_reflexive_shapes_verify_and_strict_ones_refute(tmp_path):
    # 62cc7400: SOLVER ERROR, exit 1, no function has a verdict
    p = _run(tmp_path, "verifier/i24_shapes.llmll")
    assert p.returncode == 1, _out(p)
    assert _faithful(p) == {"s-eq", "s-ge", "s-sum", "s-res", "s-and", "s-len",
                            "s-has", "s-bool", "bad-gt", "bad-mix"}, _out(p)
    assert _last_line(p) == (f"❌ i24_shapes.llmll {DASH} REFUTED (liquid-fixpoint): "
                             "bad-gt, bad-mix"), _out(p)
    assert CRASH not in _out(p), _out(p)


def test_ps3_reflexive_callee_pre_is_decided_and_the_open_one_checked(tmp_path):
    # 62cc7400: call-pre obligations: g, ok-call, bad-call, then SOLVER ERROR, exit 1
    p = _run(tmp_path, "verifier/i24_callpre.llmll")
    assert p.returncode == 1, _out(p)
    errs = [ln for ln in p.stdout.splitlines() if ln.startswith("error:")]
    assert len(errs) == 1, _out(p)
    assert errs[0].startswith(
        "error: call-site precondition of 'need' not satisfied in 'bad-call' "
        f"{DASH} caller does not prove callee's precondition (constraint"), _out(p)
    assert _last_line(p) == (f"❌ i24_callpre.llmll {DASH} REFUTED (liquid-fixpoint): "
                             "bad-call"), _out(p)
    assert CRASH not in _out(p), _out(p)


def test_ps4_reflexive_post_keeps_its_definedness_goal(tmp_path):
    # 62cc7400: the same output; the rule must not skip the wd-post goals
    p = _run(tmp_path, "verifier/i24_div_wd.llmll")
    assert p.returncode == 1, _out(p)
    lines = p.stdout.splitlines()
    assert "   body-faithful: nd, pd" in lines, _out(p)
    assert "   ill-defined: nd" in lines, _out(p)
    wd = ("error: the post of '{f}' is not defined where it is evaluated: "
          "(/ k d) needs (>= d 1) (constraint #{n})")
    assert wd.format(f="nd", n=1) in lines, _out(p)
    assert wd.format(f="nd", n=2) in lines, _out(p)
    assert "error: the post of 'pd'" not in p.stdout, _out(p)
    assert _last_line(p) == f"❌ i24_div_wd.llmll {DASH} REFUTED (liquid-fixpoint)", _out(p)


# --- PBT-XMOD-CTOR-1 ---------------------------------------------------------
# llmll test forwards the type declarations of the imported modules, so a
# property can reach an imported constructor.

BUILD_TIMEOUT_S = 900

needs_stack = pytest.mark.skipif(shutil.which("stack") is None,
                                 reason="llmll build needs stack on PATH")


def _i25(tmp_path: Path) -> None:
    for f in (FIXTURES / "pbt" / "i25").glob("*.llmll"):
        shutil.copy(f, tmp_path / f.name)


def _test(tmp_path: Path, name: str) -> subprocess.CompletedProcess:
    _i25(tmp_path)
    return subprocess.run(_bin() + ["test", name], cwd=tmp_path,
                          capture_output=True, text=True, timeout=TIMEOUT_S)


def test_px1_imported_constructors_are_evaluated(tmp_path):
    # 62cc7400: Passed 0, Skipped 4 ("calls Append via score -> mk, which the
    # test evaluator does not model"), exit 0
    p = _test(tmp_path, "harness.llmll")
    assert p.returncode == 0, _out(p)
    lines = p.stdout.splitlines()
    assert "harness.llmll — 4 properties" in lines, _out(p)
    assert "  ✅ Passed:  4" in lines, _out(p)
    assert "  ❌ Failed:  0" in lines, _out(p)
    assert "  ⚠️  Skipped: 0" in lines, _out(p)
    assert "does not model" not in p.stdout, _out(p)


def test_px2_a_wrong_property_over_an_imported_constructor_fails(tmp_path):
    # 62cc7400: Skipped 1, exit 0
    p = _test(tmp_path, "harness_bug.llmll")
    assert p.returncode == 1, _out(p)
    assert "  ❌ Failed:  1" in p.stdout.splitlines(), _out(p)
    assert "counterexample:" in p.stdout, _out(p)


def test_px3_the_local_property_still_passes(tmp_path):
    # unchanged
    p = _test(tmp_path, "core.llmll")
    assert p.returncode == 0, _out(p)
    assert "  ✅ Passed:  1" in p.stdout.splitlines(), _out(p)


@needs_stack
def test_px4_the_built_program_agrees_with_the_evaluator(tmp_path):
    # the two calls the properties assert, run in the built program
    _i25(tmp_path)
    b = subprocess.run(_bin() + ["build", "core_main.llmll", "-o", "out"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=BUILD_TIMEOUT_S)
    assert b.returncode == 0, _out(b)
    out = tmp_path / "out"
    root = subprocess.run(["stack", "path", "--local-install-root"], cwd=out,
                          capture_output=True, text=True, check=True).stdout.strip()
    exes = sorted((Path(root) / "bin").iterdir())
    assert len(exes) == 1, exes
    r = subprocess.run([str(exes[0])], input="x\n", capture_output=True, text=True,
                       timeout=TIMEOUT_S)
    assert r.stdout.splitlines()[0] == "3 0", _out(r)


# --- ARM-CALL-FREEVAR-1 ------------------------------------------------------
# A call inside a match arm on a payload sum: the call-pre and descent
# constraints declare the arm's tag and payload binders, so the body VC is no
# longer withdrawn (W-FQ-FREEVAR ... bt_tag) and the post silently assumed.
# Each refutation below is also a vacuity canary for the added hypotheses.

FREEVAR = "W-FQ-FREEVAR"


def test_ac1_arm_calls_are_proved(tmp_path):
    # 62cc7400: body-fallback: ap1, ap3 (W-FQ-FREEVAR naming bt_tag), "⚠️ … SAFE
    # (liquid-fixpoint), partial: 2 of 4 contracted functions proved", exit 0
    p = _run(tmp_path, "verifier/i21_t2.llmll")
    assert p.returncode == 0, _out(p)
    assert _faithful(p) == {"h", "ap1", "ap2", "ap3"}, _out(p)
    assert FREEVAR not in _out(p), _out(p)
    assert f"✅ i21_t2.llmll {DASH} SAFE (liquid-fixpoint)" in p.stdout.splitlines(), _out(p)


def test_ac2_a_broken_callee_pre_in_an_arm_is_refuted(tmp_path):
    # 62cc7400: bad, good, twoarm fell back (assumed), exit 0
    p = _run(tmp_path, "verifier/i21_callpre.llmll")
    assert p.returncode == 1, _out(p)
    assert FREEVAR not in _out(p), _out(p)
    assert _last_line(p) == (f"❌ i21_callpre.llmll {DASH} REFUTED (liquid-fixpoint): "
                             "bad, twoarm"), _out(p)
    assert "'good'" not in p.stdout, _out(p)


def test_ac3_a_wrong_post_over_an_arm_call_is_refuted(tmp_path):
    # 62cc7400: badpost, okpost fell back (assumed), exit 0
    p = _run(tmp_path, "verifier/i21_post.llmll")
    assert p.returncode == 1, _out(p)
    assert FREEVAR not in _out(p), _out(p)
    assert _last_line(p) == (f"❌ i21_post.llmll {DASH} REFUTED (liquid-fixpoint): "
                             "badpost"), _out(p)


def test_ac4_descent_in_an_arm_is_checked(tmp_path):
    # 62cc7400: walk fell back, W-DECREASES-UNDISCHARGED, exit 0 (both files)
    p = _run(tmp_path, "verifier/i21_descent_bug.llmll")
    assert p.returncode == 1, _out(p)
    assert FREEVAR not in _out(p), _out(p)
    assert any(ln.startswith("error: descent-condition of 'walk' not verified: the measure "
                             "does not decrease at a recursive call")
               for ln in p.stdout.splitlines()), _out(p)
    assert _last_line(p) == f"❌ i21_descent_bug.llmll {DASH} REFUTED (liquid-fixpoint)", _out(p)
    ok = _run(tmp_path, "verifier/i21_descent_ok.llmll")
    assert ok.returncode == 0, _out(ok)
    assert f"✅ i21_descent_ok.llmll {DASH} SAFE (liquid-fixpoint)" in ok.stdout.splitlines(), _out(ok)
    assert "W-DECREASES-UNDISCHARGED" not in _out(ok), _out(ok)


def test_ac5_the_payload_refinement_is_a_hypothesis(tmp_path):
    # 62cc7400: pk, pk-bad fell back (W-FQ-FREEVAR naming _bv_n_0, s_tag), exit 0
    p = _run(tmp_path, "verifier/i21_payload.llmll")
    assert p.returncode == 1, _out(p)
    assert FREEVAR not in _out(p), _out(p)
    assert _last_line(p) == (f"❌ i21_payload.llmll {DASH} REFUTED (liquid-fixpoint): "
                             "pk-bad"), _out(p)
    assert "'pk'" not in p.stdout, _out(p)


def test_ac6_strict_core_passes_once_the_arm_calls_are_proved(tmp_path):
    # 62cc7400: exit 1 (ap1, ap3 fell back)
    p = _run(tmp_path, "verifier/i21_t2.llmll", cmd=("verify", "--strict-verified-core"))
    assert p.returncode == 0, _out(p)
