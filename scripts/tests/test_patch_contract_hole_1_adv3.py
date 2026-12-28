"""PATCH-CONTRACT-HOLE-1 step 2, adversary finding 1 (ADV-REFINE-DEAD-SOLVER).

A `refine` that adds a function with a contract depends on the re-check to stop
it when the weak-contract gate could not run (D4). With a solver that is on the
PATH but gives no verdict (z3 missing, a crash, a wrong version), the gate finds
nothing, the re-check has no constraint, and the solver was never asked. v0.54.0
gave `PatchVerifyUnavailable`, exit 3, for a written `pre` or `post`.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

F = "(def-shell f [y: int] -> int %s)\n"
PTR = "/statements/0/body"
ADDED = {
    "post": "(def-shell g [x: int] -> int (post true) ?gb)",
    "pre": "(def-shell g [x: int] -> int (pre true) ?gb)",
    "refined-return": "(def-shell g [x: int] -> (where [w: int] (> w 5)) ?gb)",
    "refined-param": "(def-shell g [x: (where [w: int] true)] -> int ?gb)",
    "generic": "(def-shell g :type-params [a] [x: a] -> int (post true) ?gb)",
}
SCRIPTS = {"exit-1": "#!/bin/sh\nexit 1\n", "garbage": "#!/bin/sh\necho hello\n", "silent": "#!/bin/sh\nexit 0\n"}


def _run(cwd, *args, env=None):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, env=env,
                       capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout, p.stderr


def _statements(tmp_path, stem, src):
    (tmp_path / f"{stem}.llmll").write_text(src, encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", f"{stem}.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    return json.loads((tmp_path / "out" / f"{stem}.ast.json").read_text())


def _setup(tmp_path, added):
    doc = _statements(tmp_path, "p", F % "?b")
    full = _statements(tmp_path, "full", F % "(g y)" + added)["statements"]
    f = tmp_path / "p.ast.json"
    f.write_text(json.dumps(doc), encoding="utf-8")
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, PTR)
    assert rc == 0, out + err
    token = json.loads(out)["token"]
    (tmp_path / "q.json").write_text(json.dumps({"token": token, "patch": [
        {"op": "replace", "path": PTR, "value": full[0]["body"]},
        {"op": "add", "path": "/statements/-", "value": full[1]}]}), encoding="utf-8")
    return f, token


def _dead(tmp_path, kind):
    """A PATH whose `fixpoint` gives no verdict."""
    b = tmp_path / "bin"
    b.mkdir()
    if kind == "no-z3":
        (b / "fixpoint").symlink_to(shutil.which("fixpoint"))
    else:
        (b / "fixpoint").write_text(SCRIPTS[kind], encoding="utf-8")
        (b / "fixpoint").chmod(0o755)
    # Only this directory: on Linux /bin is /usr/bin, which can hold a z3.
    return {**os.environ, "PATH": str(b)}


@pytest.mark.parametrize("kind", ["no-z3", *SCRIPTS])
@pytest.mark.parametrize("contract", list(ADDED))
def test_adv_refine_dead_solver_does_not_write_an_added_contract(tmp_path, contract, kind):
    f, token = _setup(tmp_path, ADDED[contract])
    before = f.read_bytes()
    rc, out, err = _run(tmp_path, "--json", "refine", f.name, "q.json", env=_dead(tmp_path, kind))
    assert (rc, json.loads(out)["result"]) == (3, "PatchVerifyUnavailable"), out + err
    assert f.read_bytes() == before
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, "--status", token)
    assert rc == 0, out + err


def test_adv_refine_dead_solver_a_strong_contract_is_still_accepted(tmp_path):
    """Control: with a solver that answers, a refine with 0 constraints is written."""
    f, _ = _setup(tmp_path, "(def-shell g [x: int] -> int (post (> result x)) ?gb)")
    rc, out, err = _run(tmp_path, "--json", "refine", f.name, "q.json")
    doc = json.loads(out)
    assert (rc, doc["result"]) == (0, "PatchSuccess"), out + err
    assert [(d["fn"], d["fallback_cause"]) for d in doc["verification"]] == [("g", "unfilled-hole")], doc


def test_adv_refine_dead_solver_no_contract_needs_no_verdict(tmp_path):
    f, _ = _setup(tmp_path, "(def-shell g [x: int] -> int ?gb)")
    rc, out, err = _run(tmp_path, "--json", "refine", f.name, "q.json", env=_dead(tmp_path, "no-z3"))
    assert (rc, json.loads(out)["result"]) == (0, "PatchSuccess"), out + err
