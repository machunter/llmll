"""AoC B1 step 3 adversary: pin the call_pre_unchecked strict message's count
and the JSON `fns` list on a program with several edges, two from one caller.

Kills mutant B1S3-M-COUNT (count distinct callers instead of edges, `fns`
not de-duplicated / not in first-occurrence order). Every existing cell has
exactly one unchecked edge, so a count or de-dupe mutant survived.
Append to scripts/tests/test_aoc_b1.py (or keep as its own file; raise the CI
pin by one either way).
"""
import json
import os
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")

MULTI = (
    "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
    "(def-shell pos-le [x: int y: int] -> bool (pre (> x 0)) (post true) (<= x y))\n"
    "(def-shell min2-by [le: (fn [int int] -> bool) a: int b: int] -> int "
    "(post (or (= result a) (= result b))) (if (le a b) a b))\n"
    "(def-shell user [a: int b: int] -> int (post (or (= result a) (= result b))) "
    "(min2-by (fn [x: int y: int] (and (pos-le x y) (>= (need x) 0))) a b))\n"
    "(def-shell user2 [a: int b: int] -> int (post (or (= result a) (= result b))) "
    "(min2-by (fn [x: int y: int] (pos-le y x)) a b))\n")

MSG = ("3 call(s) are not checked against the callee's pre: "
       "user -> pos-le, user -> need, user2 -> pos-le")


def _run(tmp, *args):
    return subprocess.run([LLMLL, *args], cwd=tmp, capture_output=True, text=True)


def test_b1s3_adv_call_pre_unchecked_count_and_fns(tmp_path):
    (tmp_path / "multi.llmll").write_text(MULTI)
    p = _run(tmp_path, "verify", "--strict-verified-core", "multi.llmll")
    assert p.returncode == 1, p.stdout + p.stderr
    lines = [l for l in p.stdout.splitlines()
             if l.startswith("ERROR: --strict-verified-core: ")]
    assert lines == ["ERROR: --strict-verified-core: " + MSG], p.stdout
    j = _run(tmp_path, "--json", "verify", "--strict-verified-core", "multi.llmll")
    assert j.returncode == 1, j.stdout + j.stderr
    d = json.loads(j.stdout)
    assert d["strict_errors"] == [{
        "cause": "call_pre_unchecked", "fns": ["user", "user2"], "msg": MSG}], d
