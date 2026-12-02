"""PBT-CALLEE-PRE-1: `llmll test` decides a callee's pre at each user call.

On v0.43.1 the test evaluator ignored a user function's `pre` and turned a
builtin pre failure anywhere in the call tree into a silent discard, so a
property could pass, and record `tested`, on inputs where the built program
stops with exit 1 (Advent of Code 2026 report, item G1). Now a pre that fails
at a call written in the property body discards the sample (outside the
callee's domain), and one that fails inside the body of a function g fails the
property, blamed on g. Witnesses: scripts/tests/fixtures/aoc2026/verifier/
g1b.llmll, g1d.llmll and the control g1d_ok.llmll.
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

TIMEOUT_S = 120
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "aoc2026" / "verifier"


def _test(tmp_path: Path, name: str, *args: str) -> subprocess.CompletedProcess:
    # A copy in tmp_path, so the run's .verified.json lands there and not in
    # the fixture directory.
    shutil.copy(FIXTURES / name, tmp_path / name)
    return subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + list(args) + ["test", name],
        cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S,
    )


def _results(tmp_path: Path, name: str) -> dict:
    p = _test(tmp_path, name, "--json")
    doc = json.loads(p.stdout)
    return {r["description"]: r for r in doc["results"]}


def test_g1b_total_in_range_fails_blaming_total_for_dist(tmp_path):
    r = _results(tmp_path, "g1b.llmll")["total in range"]
    assert r["status"] == "PBTFailed"
    # passed on v0.43.1: dist's pre was never evaluated
    assert "precondition of dist violated in total: pos = 7" in r["counterexample"]
    assert r["counterexample"].startswith("n = 0 ")


def test_g1b_direct_pre_violation_skips_naming_dist(tmp_path):
    r = _results(tmp_path, "g1b.llmll")["direct pre violation"]
    # passed 100 samples on v0.43.1
    assert r["status"] == "PBTSkipped"
    assert "samples outside the pre of dist" in r["skip_reason"]


def test_g1b_records_no_tested_witness_for_dist(tmp_path):
    _test(tmp_path, "g1b.llmll")
    sidecar = tmp_path / "g1b.llmll.verified.json"
    # v0.43.1 wrote a tested witness for dist's post from "direct pre violation"
    if sidecar.exists():
        doc = json.loads(sidecar.read_text(encoding="utf-8"))
        dist = doc.get("dist", {})
        for clause in dist.values():
            assert not clause.get("pbt_witnesses"), clause


def test_g1d_fails_blaming_sum_codes(tmp_path):
    res = _results(tmp_path, "g1d.llmll")
    assert len(res) == 2
    for desc, r in res.items():
        # both skipped ("did not reduce on any sample") on v0.43.1
        assert r["status"] == "PBTFailed", desc
        assert "precondition of code-at violated in sum-codes" in r["counterexample"], desc


def test_g1d_ok_control_passes_both(tmp_path):
    res = _results(tmp_path, "g1d_ok.llmll")
    assert [r["status"] for r in res.values()] == ["PBTPassed", "PBTPassed"]


def test_exit_1_on_a_blamed_property(tmp_path):
    # g1d exited 0 on v0.43.1 (both properties skipped)
    for name in ("g1b.llmll", "g1d.llmll"):
        p = _test(tmp_path, name)
        assert p.returncode == 1, name + ": " + p.stdout + p.stderr
