"""AoC 2026 report, batch 4: verifier and test-evaluator witnesses.

Rows: POST-SELF-EQ-1 (PS). Each cell copies its witness from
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
