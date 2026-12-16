"""AoC soundness batch S1 (aoc-sound1), step 3 adversary F1: DISC-NAME-CAPTURE-1.

A `list-tail` disclosure row prints each arm payload by its source name
(B5-ADV-RESIDUE-1 item 5, plan D7). A payload whose source name equals
another name printed in the same row (the list argument, or the reserved
`result` that the row uses for the call's Result) must not be printed under
that bare name: it keeps its distinct emitted name instead.

Adopted verbatim from the step 3 attempt 1 quick adversary
(loop-runs/aoc-sound1/step-3/attempt-1/adversary-quick/tests). Kept in its
own file so the CI pin on test_aoc_sound1.py keeps the plan's per-step
counts. Every cell writes its program into `tmp_path` and runs there.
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


def _w(tmp, name, src):
    (tmp / name).write_text(src)
    return name


def _vj(tmp, name, *flags):
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", *flags,
                        name], cwd=tmp, capture_output=True, text=True,
                       timeout=TIMEOUT_S)
    return r.returncode, json.loads(r.stdout)


SH = ("(def-shell sh [xs: list[int]] -> int (post (>= result 0)) "
      "(match (list-tail xs) ((Success xs) (list-length xs)) ((Error e) 0)))\n")
RS = ("(def-shell rs [xs: list[int]] -> int (post (>= result 0)) "
      "(match (list-tail xs) ((Success result) (list-length result)) ((Error e) 0)))\n")


def _tail_row(d):
    for e in d["trust_report"]["entries"]:
        for a in e.get("builtin_axioms", []):
            if a["builtin"] == "list-tail":
                return a
    raise AssertionError(d)


def test_disc_capture_payload_shadows_list_arg(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "sh.llmll", SH), "--trust-report")
    assert rc == 0, d
    a = _tail_row(d)
    texts = [a["predicate"]] + [c["predicate"] for c in a["conjuncts"]]
    for t in texts:
        # the payload's length and the argument's length must be two terms
        assert "(listLen xs) = ((listLen xs) - 1)" not in t, a


def test_disc_capture_payload_named_result(tmp_path):
    rc, d = _vj(tmp_path, _w(tmp_path, "rs.llmll", RS), "--trust-report")
    assert rc == 0, d
    a = _tail_row(d)
    texts = [a["predicate"]] + [c["predicate"] for c in a["conjuncts"]]
    for t in texts:
        # `result` already names the call's Result ((is-ok result)); the
        # payload list must print under another name
        assert "(listLen result)" not in t, a
