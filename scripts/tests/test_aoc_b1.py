"""AoC batch B1: strict-gate and call-pre holes (end-to-end cells).

Step 1, STRICT-LETREC-1: a letrec has no body VC, so it is recorded as a body
fallback and `--strict-verified-core` fails it. Its cause is decided over its
body: an unfilled hole first, then an absent post, then body-outside-fragment.
"""
import json
import os
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")

L3 = ("(letrec need [n: int] (pre (>= n 0)) (post (>= result 0)) :decreases n "
      "(if (<= n 0) 0 (+ 1 (need (- n 1)))))\n"
      "(letrec lr [n: int] (pre (>= n 0)) :decreases n "
      "(if (<= n 0) (need (- 0 1)) (lr (- n 1))))\n")


def _w(tmp, name, text):
    p = tmp / name
    p.write_text(text)
    return p


def _run(tmp, *args):
    return subprocess.run([LLMLL, *args], cwd=tmp, capture_output=True, text=True)


def test_b1_letrec_strict_message(tmp_path):
    _w(tmp_path, "l3.llmll", L3)
    p = _run(tmp_path, "--grammar", "legacy", "verify", "--strict-verified-core", "l3.llmll")
    assert p.returncode == 1, p.stdout + p.stderr
    assert ("ERROR: --strict-verified-core: 2 function(s) fell back from body-faithful "
            "verification: need (body-outside-fragment), lr (no-post; call-pre unchecked: need)"
            ) in p.stdout, p.stdout


def test_b1_letrec_fallback_json(tmp_path):
    _w(tmp_path, "l3.llmll", L3)
    p = _run(tmp_path, "--json", "--grammar", "legacy", "verify", "l3.llmll")
    d = json.loads(p.stdout)
    assert d["body_fallback"] == ["need", "lr"], d
    assert d["body_fallback_causes"] == {"need": "body-outside-fragment", "lr": "no-post"}, d
    assert d["body_fallback_constructs"] == {}, d


def test_b1_letrec_hole_cause(tmp_path):
    # A hole body with no post: the hole is decided before the absent post.
    _w(tmp_path, "lh.llmll", "(letrec hh [n: int] (pre (>= n 0)) :decreases n ?todo)\n")
    p = _run(tmp_path, "--json", "--grammar", "legacy", "verify", "lh.llmll")
    d = json.loads(p.stdout)
    assert d["body_fallback"] == ["hh"], d
    assert d["body_fallback_causes"] == {"hh": "unfilled-hole"}, d
    s = _run(tmp_path, "--grammar", "legacy", "verify", "--strict-verified-core", "lh.llmll")
    assert s.returncode == 1, s.stdout + s.stderr
    assert "hh (unfilled-hole)" in s.stdout, s.stdout
