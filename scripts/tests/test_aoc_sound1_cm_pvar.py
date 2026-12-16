"""AoC soundness batch S1 (aoc-sound1), step 5 adversary ADV5-M1.

A contract-clause `match` translates only when every arm is bool (plan D4,
B5-ADV-RESIDUE-1 item 2). The arm check runs at three sites: constructor
arms, the `_` wildcard arm and the `PVar` catch-all arm. The step's own cells
cover the first two; these cover the `PVar` arm. Base and the ADV5-M1 mutant
(`d <- clauseMatchArmSort p0` replaced by `let d = True` in the PVar arm)
both give a whole-file SOLVER ERROR, exit 1.

Adopted verbatim from the step 5 attempt 1 quick adversary
(loop-runs/aoc-sound1/step-5/attempt-1/adversary-quick/tests). Kept in its
own file so the CI pin on test_aoc_sound1.py keeps the plan's per-step
counts; `SH` and `_cm_fallback` are copied from test_aoc_sound1.py. Every
cell writes its program into `tmp_path` and runs there.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

TIMEOUT_S = 600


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


SH = "(type Sh (| A string) (| B int))\n"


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


# Kills ADV5-M1: the clause-match arm check at the PVar (catch-all variable) arm
# replaced by `let d = True`. No step-5 program has a PVar arm, so the step's
# tests pass on that mutant.

CM_PVAR = {
    # ctor arm undecided (int variable), PVar arm an int literal: refuses only
    # through the PVar arm's check.
    "cm_pvar_int": (SH + "(def-shell fm [s: Sh] -> int "
                    "(post (>= (match s ((B n) n) (v 0)) 0)) 0)\n"
                    "(def-shell keep [x: int] -> int (post (= result x)) x)\n"),
    # ctor arm undecided (string variable), PVar arm a string variable.
    "cm_pvar_var": (SH + "(def-shell fm [s: Sh b: string] -> string "
                    "(post (= result (match s ((A x) x) (v b)))) "
                    "(match s ((A x) x) (v b)))\n"),
}


@pytest.mark.parametrize("pname", sorted(CM_PVAR))
def test_adv5_cm_pvar_arm_fallback(tmp_path, pname):
    # Base and ADV5-M1 mutant: SOLVER ERROR, exit 1.
    _cm_fallback(tmp_path, pname + ".llmll", CM_PVAR[pname], "fm",
                 "contract-post-outside-fragment")
