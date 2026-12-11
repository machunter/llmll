"""AoC batch B4 (IF-TERM): an `if` outside the tail of a body.

Plan: /Volumes/MindExt/llmll-worktrees/loop-runs/aoc-b4/plan.md, section
"Test harness". Design: docs/design/if-term-proposal.md.

- R1, IF-ARG-1 (step 1): an `if` in argument or operand position is lifted to
  a fresh `let` whose right side is the whole `if` in tail form, so the
  existing path split translates it. Its condition is atomized, an arm is
  never hoisted out of its branch (a call in an arm owes its pre only on its
  own path), and the lift never enters a lambda body. A short-circuit operator
  whose later operand holds an `if` is lowered to nested `if`s first.

Every cell copies its program into `tmp_path` and runs there, so no
`.verified.json` is written in the repo. Each SAFE cell has a REFUTED or
not-verified twin, and each bug twin a PBT_FAIL cell (`llmll test` does not
check a post, so the twins state the false property in a `check`).
"""
import json
import os
import pathlib
import re
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
HERE = pathlib.Path(__file__).resolve().parent / "fixtures"
B4 = HERE / "aoc_b4"
AOC = HERE / "aoc2026"

SAFE_FORBID = ["assumed, not proved", "W-BODY-FALLBACK", "exceeded 4096 path limit",
               "SOLVER ERROR", "ERROR:", "W-DECREASES-UNDISCHARGED", "W-FQ-FREEVAR"]


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _copy(tmp_path, src):
    shutil.copy(src, tmp_path / src.name)
    return src.name


def _line_names(out, label):
    names = set()
    for ln in out.splitlines():
        s = ln.strip()
        if s.startswith(label + ":"):
            names.update(x.strip() for x in s.split(":", 1)[1].split(",") if x.strip())
    return names


def _safe(tmp_path, src, faithful=(), term=()):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "— SAFE" in out, out
    for bad in SAFE_FORBID:
        assert bad not in out, (bad, out)
    assert set(faithful) <= _line_names(out, "body-faithful"), out
    if term:
        data = json.loads((tmp_path / (name + ".verified.json")).read_text())
        for fn in term:
            assert data.get(fn, {}).get("post", {}).get("termination_verified") is True, (fn, data)
    return out


def _refuted(tmp_path, src, text=None):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 1, out
    assert "— REFUTED" in out, out
    assert "SOLVER ERROR" not in out, out
    assert "exceeded 4096 path limit" not in out, out
    if text is not None:
        assert text in out, out
    return out


def _nocrash(tmp_path, src):
    name = _copy(tmp_path, src)
    _, out = _run(tmp_path, ["verify", name])
    for bad in ["SOLVER ERROR", "Cannot unify", "W-FQ-FREEVAR", "— REFUTED"]:
        assert bad not in out, (bad, out)
    return out


def _notverified(tmp_path, src, fn):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert "SOLVER ERROR" not in out, out
    if code == 1:
        assert "— REFUTED" in out, out
    else:
        assert fn not in _line_names(out, "body-faithful"), out


def _pbt_fail(tmp_path, src):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["test", name])
    assert code == 1, out
    assert "❌ Failed:  1" in out, out


# ---- step 1: R1 (IF-ARG-1) -------------------------------------------------

def test_r1_f3_safe(tmp_path):
    _safe(tmp_path, AOC / "frontend" / "f3.llmll", faithful=["f", "fl", "r"], term=["r"])


def test_r1_sort_arg_nocrash(tmp_path):
    out = _nocrash(tmp_path, B4 / "sort_arg.llmll")
    for fn in ["sa", "ba", "ma"]:
        for m in re.finditer(r"W-BODY-FALLBACK: '" + fn + r"' .*?Refused by: ([^.]*)\.", out):
            assert m.group(1).strip(), (fn, out)


def test_r1_ifarg_min_safe(tmp_path):
    _safe(tmp_path, B4 / "ifarg_min.llmll", faithful=["g"])


def test_r1_ifarg_min_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "ifarg_min_bug.llmll")


def test_r1_ifarg_min_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ifarg_min_bug.llmll")


def test_r1_e1_call_arm_safe(tmp_path):
    _safe(tmp_path, B4 / "e1_call_arm.llmll", faithful=["g", "f"])


def test_r1_e1_call_arm_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "e1_call_arm_bug.llmll")


def test_r1_e1_call_arm_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e1_call_arm_bug.llmll")


def test_r1_sc_and_if_safe(tmp_path):
    _safe(tmp_path, B4 / "sc_and_if.llmll", faithful=["sc"])


def test_r1_sc_and_if_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "sc_and_if_bug.llmll")


def test_r1_sc_and_if_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "sc_and_if_bug.llmll")


def test_r1_i5_maphas_safe(tmp_path):
    _safe(tmp_path, B4 / "i5_maphas.llmll", faithful=["cnt"])


def test_r1_i5_maphas_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "i5_maphas_bug.llmll")


def test_r1_i5_maphas_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "i5_maphas_bug.llmll")


def test_r1_sum_arg_nocrash(tmp_path):
    _nocrash(tmp_path, B4 / "sum_arg.llmll")


def test_r1_r_post_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "r_post_bug.llmll")


def test_r1_r_post_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "r_post_bug.llmll")


def test_r1_r_desc_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "r_desc_bug.llmll")


def test_r1_ctor_ifarg_safe(tmp_path):
    _safe(tmp_path, B4 / "ctor_ifarg.llmll", faithful=["wrap"])


def test_r1_ctor_ifarg_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "ctor_ifarg_bug.llmll",
             text="the payload of the returned 'B' does not satisfy its declared refinement")


def test_r1_ctor_ifarg_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ctor_ifarg_bug.llmll")


def test_r1_ctor_let_bug_notverified(tmp_path):
    _notverified(tmp_path, B4 / "ctor_let_bug.llmll", "pk")


def test_r1_ctor_let_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ctor_let_bug.llmll")


def test_r1_lam_if_safe(tmp_path):
    _safe(tmp_path, B4 / "lam_if.llmll", faithful=["h", "u"])


def test_r1_lam_if_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "lam_if_bug.llmll")


def test_r1_lam_if_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "lam_if_bug.llmll")
