"""AoC B2b step 9 full adversary (attempt 1, snapshot 2d65f7eb), finding
M-PCT: the JSON-AST refusal of '%' in names (BOUND-HEAD-COLLIDE fix,
ParserJSON 'binderNameAs' and 'dotFreeNameAs') has no test of its own.

The adopted F1 tests (test_aoc_b2b_adv9_bound_head.py) assert only "user is
not verified". The verifier's backup guard (bodyToPredM refuses a
'bound-head%' head) also gives that, so each '%' check can be deleted and the
F1 tests still pass:

  M-a  binderNameAs without the '%' arm -> function, parameter, let and
       pattern binder names with '%' are accepted   (cells fn, param, let, pat)
  M-b  dotFreeNameAs without the '%' arm -> type and constructor names with
       '%' are accepted                              (cells type, ctor)

Each cell renames one name of fixtures/aoc_b2b_adv9/pct_base.ast.json
(`llmll build --emit` of pct_base.src.llmll) to hold '%', and requires the
documented refusal. The unrenamed base must pass `check` (control).

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL_BIN = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL_BIN, reason="LLMLL_BIN not set")

FIX = Path(__file__).parent / "fixtures" / "aoc_b2b_adv9"

# cell -> (name in the base AST, its '%' spelling, role word in the message)
CELLS = {
    "fn":    ("fnq", "fn%q", "function"),
    "param": ("prq", "pr%q", "parameter"),
    "let":   ("lbq", "lb%q", None),
    "pat":   ("mbq", "mb%q", None),
    "type":  ("Tyq", "Ty%q", "type"),
    "ctor":  ("Cq", "C%q", "constructor"),
}


def _check(cwd, name):
    return subprocess.run([LLMLL_BIN, "check", name], cwd=cwd,
                          capture_output=True, text=True, timeout=120)


def test_adv9_pct_base_control_checks(tmp_path):
    shutil.copy(FIX / "pct_base.ast.json", tmp_path / "base.ast.json")
    r = _check(tmp_path, "base.ast.json")
    assert r.returncode == 0, r.stdout + r.stderr


@pytest.mark.parametrize("cell", sorted(CELLS))
def test_adv9_pct_json_name_refused(tmp_path, cell):
    old, new, role = CELLS[cell]
    text = (FIX / "pct_base.ast.json").read_text()
    assert f'"{old}"' in text
    (tmp_path / "x.ast.json").write_text(text.replace(f'"{old}"', f'"{new}"'))
    r = _check(tmp_path, "x.ast.json")
    out = r.stdout + r.stderr
    assert r.returncode != 0, out
    assert "invalid-name" in out and "holds '%'" in out, out
    if role:
        assert f"{role} name '{new}'" in out, out
