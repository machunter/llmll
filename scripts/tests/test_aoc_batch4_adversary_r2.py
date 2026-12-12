"""Soundness-adversary round-2 cells for AoC batch 4, with the fix for ADV2-G1.

ADV2-G1 (SCRUT-UNSEEDED-TAG-1): the MATCH-WIDEN-2 n-ary clause of bodyToPredM
took a match on a scrutinee with no ScrutTags entry (a let-bound value, a call
result or its ANF temp, an L1 alias of a parameter). Each arm's tag defaulted
to 0 and the constructor count to the number of constructor arms, so with a
wildcard the tag binder asserted `r$tag = 0` and the wildcard arm's guard was
false: every constraint on that arm was vacuous and the function was reported
verified. Two nested `let [[y ...]]` also shared one raw `y$tag`. The fix keys
the scrutinee on its env-resolved binder and takes the tags and the count from
the type declaration; a match it cannot resolve falls back. At run time each G1
witness violates its contract ("Postcondition violated in f", "Precondition
violated in h2", or no return), so each must be refuted or fall back, and fail
the strict gate.

ADV2-M1/M2: PAYLOAD-REFINE-GUARD-1 probes. `f2_result_rev` (Result arm order
reversed) and `f2_linked_leaf` (a SUM-VALUE-1-linked scrutinee with an empty
payload type) kill mutants that drop the payload guard on the Result Success
arm and in the linked path of buildOpaqueSumBranchN.

The stamp cell: a sidecar stamped with checker_soundness_version "12" is not
trusted (its positive records are reported as asserted).

The witnesses are in fixtures/aoc2026/verifier/adv4/r2/. Each cell copies its
program to tmp_path. Gated on LLMLL_BIN.
"""

import json
import os
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
R2 = Path(__file__).resolve().parent / "fixtures" / "aoc2026" / "verifier" / "adv4" / "r2"


def _bin():
    return shlex.split(os.environ["LLMLL_BIN"])


def _run(cwd: Path, *args):
    p = subprocess.run(_bin() + list(args), cwd=cwd,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return p, p.stdout + p.stderr


def _verify_fixture(tmp_path: Path, rel: str, *flags):
    """Copy r2/<rel>'s directory (siblings included) and verify it."""
    src = R2 / rel
    cwd = tmp_path / "w"
    shutil.copytree(src.parent, cwd)
    return _run(cwd, "verify", *flags, src.name)


# --- ADV2-G1: unseeded scrutinee (SCRUT-UNSEEDED-TAG-1) -----------------------

G1_WITNESSES = [
    "g1_letwild.llmll",     # let-bound constructor value; f 0 returns -1
    "g1_def.llmll",         # the same in a def (core)
    "g1_letnest.llmll",     # nested lets of one source name (two tag skolems)
    "g1_call.llmll",        # let-bound call result
    "g1_directcall.llmll",  # direct call scrutinee (ANF temp)
    "g1_alias.llmll",       # L1 alias of a parameter: f (Ap 1) returns -1
    "g1_callpre.llmll",     # call-pre of h2 with -1 under the wildcard arm
    "g1_descent.llmll",     # descent: f 0 never returns
    "xm/main.llmll",        # cross-module: lib.mk result matched on lib.Oc
]


@pytest.mark.parametrize("rel", G1_WITNESSES)
def test_g1_unseeded_match_not_verified(tmp_path, rel):
    p, out = _verify_fixture(tmp_path, rel, "--strict-verified-core")
    assert p.returncode == 1, out
    assert "SAFE (liquid-fixpoint)" not in out, out
    refuted = "REFUTED (liquid-fixpoint)" in out
    descent = "descent-condition of 'f' not verified" in out
    fell_back = re.search(r"assumed, not proved: [^;\n]*\bf\b", out) or "W-BODY-FALLBACK" in out
    assert refuted or descent or fell_back, out
    # A refuted or fallen-back descent is never recorded as terminating.
    for sc in (tmp_path / "w").glob("*.verified.json"):
        assert not re.search(r'"termination_verified"\s*:\s*true', sc.read_text()), out


def test_g1_control_param_refuted(tmp_path):
    """The same match on a seeded PARAMETER was always refuted."""
    p, out = _verify_fixture(tmp_path, "g1_param_ok.llmll", "--strict-verified-core")
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out


# --- ADV2-M1/M2: payload refinement guarded on every path ---------------------

F2_PROBES = [
    "f2_result_rev.llmll",   # Result[Bad, int], h2 in the Error arm: kills S5-bin1
    "f2_alias.llmll",        # let alias -> MATCH-SCRUT-BIND
    "f2_wild.llmll",         # wildcard arm
    "f2_nested.llmll",       # nested sums
    "f2_both.llmll",         # both arms
    "f2_descent.llmll",      # descent
]


@pytest.mark.parametrize("rel", F2_PROBES)
def test_f2_probe_refuted(tmp_path, rel):
    p, out = _verify_fixture(tmp_path, rel, "--strict-verified-core")
    assert p.returncode == 1 and "REFUTED" in out and "SAFE (liquid-fixpoint)" not in out, out


def test_f2_linked_leaf_plain_refuted(tmp_path):
    """SUM-VALUE-1-linked scrutinee: kills S5-nlink.

    The Good arm returns an int from a function declared -> S, so since
    PAYLOAD-RETURN-CHECK-1 that return leaf is unplaced and f falls back
    (payload-return). Plain verify still runs the solver, so the payload-guard
    mutant is still caught by the call-pre refutation of h2; under
    --strict-verified-core the fallback check fails first.
    """
    p, out = _verify_fixture(tmp_path, "f2_linked_leaf.llmll")
    assert p.returncode == 1 and "REFUTED" in out and "SAFE (liquid-fixpoint)" not in out, out
    q, out2 = _verify_fixture(tmp_path / "strict", "f2_linked_leaf.llmll",
                              "--strict-verified-core")
    assert q.returncode != 0, out2
    assert "REFUTED" in out2 or "Refused by: payload-return" in out2, out2


# --- Stamp: a "12" sidecar's positive record is not trusted -------------------

def test_stamp12_sidecar_downgraded(tmp_path):
    (tmp_path / "t.llmll").write_text("(def-shell s-eq [k: int] -> int (post (= k k)) k)\n")
    p, out = _run(tmp_path, "verify", "t.llmll")
    assert p.returncode == 0, out
    sc = tmp_path / "t.llmll.verified.json"
    d = json.loads(sc.read_text())
    assert d["checker_soundness_version"] == "18"
    d["checker_soundness_version"] = "12"
    sc.write_text(json.dumps(d))
    r, o = _run(tmp_path, "trust-report", "t.llmll")
    assert re.search(r"post: asserted", o) and "post: verified" not in o, o
