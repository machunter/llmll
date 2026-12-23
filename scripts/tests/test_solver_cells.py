"""The solver-cells gate: no test file is left out, and a skip is not a pass."""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import solver_cells as sc  # noqa: E402

M = {"cells": {"test_a.py": {"passed": 2, "seconds": 5.0, "skips": {"test_s": "why"}},
               "test_b.py": {"passed": 1, "seconds": 9.0}},
     "harness_only": ["test_h.py"]}


def report(*cases):
    return "<testsuites><testsuite>" + "".join(
        f'<testcase classname="scripts.tests.{c}" name="{n}">{inner}</testcase>'
        for c, n, inner in cases) + "</testsuite></testsuites>"


GOOD = [("test_a", "test_1", ""), ("test_a", "test_2", ""), ("test_a", "test_s", "<skipped/>")]


def test_every_tracked_file_is_accounted_for():
    patterns = sc.workflow_patterns(sc.WORKFLOW.read_text(encoding="utf-8"))
    assert sc.problems(sc.tracked(), sc.load(), patterns) == []


def test_an_unlisted_file_is_reported():
    bad = sc.problems(["test_a.py", "test_b.py", "test_h.py", "test_new.py"], M, set())
    assert len(bad) == 1 and bad[0].startswith("test_new.py: no CI step")


def test_a_file_named_twice_or_deleted_is_reported():
    assert "listed twice" in sc.problems(["test_a.py", "test_b.py", "test_h.py"], M, {"test_a*.py"})[0]
    assert "not a tracked" in sc.problems(["test_a.py", "test_b.py"], M, set())[0]


def test_a_file_named_only_in_a_workflow_comment_does_not_count():
    assert sc.workflow_patterns("  # see scripts/tests/test_x.py\n  run: scripts/tests/test_y.py\n") == {"test_y.py"}


def test_shards_cover_each_file_once():
    m = sc.load()
    got = [f for _, files in sc.shards(m, 3) for f in files]
    assert sorted(got) == sorted(m["cells"])


def test_judge_accepts_the_expected_run():
    assert sc.judge(M, ["test_a.py"], report(*GOOD)) == []


def test_judge_refuses_a_failure_an_unlisted_skip_and_a_lost_cell():
    fail = [("test_a", "test_1", "<failure/>")] + GOOD[1:]
    skip = [("test_a", "test_1", "<skipped/>")] + GOOD[1:]
    for cases, word in ((fail, "failed"), (skip, "skipped"), (GOOD[1:], "expects 2")):
        assert any(word in b for b in sc.judge(M, ["test_a.py"], report(*cases)))


def test_judge_refuses_an_extra_cell():
    assert sc.judge(M, ["test_a.py"], report(*GOOD, ("test_a", "test_3", "")))
