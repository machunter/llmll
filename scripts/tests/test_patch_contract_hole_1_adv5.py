"""PATCH-CONTRACT-HOLE-1, step 3 re-check.

R1: a null is refused at the hole itself, not below it. This kills the mutant of
`validateScope` that drops `opSegs == checkoutSegs` from the null guard. A null below
the hole can be valid: the parser reads a null `param_type` of a lambda as no type.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

BODY = "/statements/0/body"
INT = {"kind": "primitive", "name": "int"}
FILL = {"kind": "let", "body": {"kind": "lit-int", "value": 0}, "bindings": [
    {"name": "r", "expr": {"kind": "lambda", "params": [{"name": "z", "param_type": INT}],
                           "body": {"kind": "var", "name": "z"}}}]}


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout, p.stderr


def test_adv5_r1_a_null_below_the_hole_is_accepted(tmp_path):
    (tmp_path / "p.llmll").write_text("(def-shell g [n: int] -> int (post (= result 0)) ?b)\n", encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", "p.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    shutil.copy(tmp_path / "out" / "p.ast.json", tmp_path / "p.ast.json")
    rc, out, err = _run(tmp_path, "--json", "checkout", "p.ast.json", BODY)
    assert rc == 0, out + err
    (tmp_path / "q.json").write_text(json.dumps({"token": json.loads(out)["token"], "patch": [
        {"op": "replace", "path": BODY, "value": FILL},
        {"op": "replace", "path": BODY + "/bindings/0/expr/params/0/param_type", "value": None}]}), encoding="utf-8")
    rc, out, err = _run(tmp_path, "--json", "patch", "p.ast.json", "q.json")
    assert (rc, json.loads(out)["result"]) == (0, "PatchSuccess"), out + err
