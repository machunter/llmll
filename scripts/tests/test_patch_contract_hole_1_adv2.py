"""PATCH-CONTRACT-HOLE-1 step 1, re-check finding 1 (ADV-GENERIC-SKIP-IMPORT).

The entry file has no written contract. The fill calls an imported generic that
has one, so the contract is only in the specialised program. Kills the mutant
of the skip in `reVerify` that reads the source program alone.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIB = ("(def-shell c :type-params [(a ord)] [x: a y: a] -> int (post (= result 0)) (compare x y))\n"
       "(export c)\n")
SRC = "(import lib)\n(def-shell f [y: int] -> int ?b)\n"
PTR = "/statements/1/body"


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout, p.stderr


@pytest.mark.parametrize("flags", [[], ["--require-proof"]], ids=["patch", "require-proof"])
def test_adv_generic_skip_contract_only_on_an_imported_generic(tmp_path, flags):
    (tmp_path / "lib.llmll").write_text(LIB, encoding="utf-8")
    (tmp_path / "p.llmll").write_text(SRC, encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", "p.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    f = tmp_path / "p.ast.json"
    shutil.copy(tmp_path / "out" / f.name, f)
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, PTR)
    assert rc == 0, out + err
    token = json.loads(out)["token"]
    before = f.read_bytes()

    def send(value):
        (tmp_path / "q.json").write_text(json.dumps(
            {"token": token, "patch": [{"op": "replace", "path": PTR, "value": value}]}), encoding="utf-8")
        rc, out, err = _run(tmp_path, "--json", "patch", f.name, "q.json", *flags)
        assert out.strip(), err
        return rc, json.loads(out)

    y = {"kind": "var", "name": "y"}
    rc, doc = send({"kind": "app", "fn": "lib.c", "args": [y, {"kind": "lit-int", "value": 1}]})
    assert (rc, doc["result"]) == (1, "PatchVerifyError"), doc
    assert "lib.c@[int]" in json.dumps(doc), doc
    assert f.read_bytes() == before
    rc, doc = send(y)
    assert (rc, doc["result"]) == (0, "PatchSuccess"), doc
    rc, out, err = _run(tmp_path, "verify", f.name)
    assert rc == 0, out + err
