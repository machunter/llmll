"""PATCH-CONTRACT-HOLE-1 step 1, adversary finding 1 (ADV-GENERIC-SKIP).

A generic that nothing calls has no copy, so specialisation removes it. When it
carried the file's only written `pre`/`post`, the re-check was skipped, and
`patch` wrote a file that `verify` refutes. v0.54.0 stopped with an internal
error on these files and wrote nothing.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

POST = "(def-shell k :type-params [a] [x: a n: int] -> int (post (= result n)) n)\n"
PRE = "(def-shell k :type-params [a] [x: a n: int] -> int (pre (> n 0)) n)\n"
BIG = "(where [w: int] (> w 5))"
LIB = f"(def-shell g :type-params [a] [x: a n: int] -> {BIG} n)\n(export g)\n"

# name: (statements after the generic, wrong fill, right fill)
CASES = {
    "refined-return": (f"(def-shell f [y: int] -> {BIG} ?b)\n", "1", "7"),
    "alias-return": (f"(type Big {BIG})\n(def-shell f [y: int] -> Big ?b)\n", "y", "7"),
    "refined-param-callee": (
        f"(def-shell g [x: {BIG}] -> int x)\n(def-shell f [y: int] -> {BIG} ?b)\n",
        "(let [[q (g 1)]] 7)", "(let [[q (g 8)]] 7)"),
    "imported-copy": ("(import lib)\n(def-shell f [y: int] -> int ?b)\n", "(lib.g y 1)", "y"),
}


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout, p.stderr


def _emit(tmp_path, stem, src):
    (tmp_path / f"{stem}.llmll").write_text(src, encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", f"{stem}.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    return tmp_path / "out" / f"{stem}.ast.json"


@pytest.mark.parametrize("flags", [[], ["--require-proof"]], ids=["patch", "require-proof"])
@pytest.mark.parametrize("generic", [POST, PRE], ids=["post", "pre"])
@pytest.mark.parametrize("case", CASES)
def test_adv_generic_skip_uncalled_generic_keeps_the_recheck(tmp_path, case, generic, flags):
    rest, wrong, right = CASES[case]
    (tmp_path / "lib.llmll").write_text(LIB, encoding="utf-8")
    src = rest.replace("(import lib)\n", "(import lib)\n" + generic) if "(import" in rest else generic + rest
    f = tmp_path / "p.ast.json"
    shutil.copy(_emit(tmp_path, "p", src), f)
    n = len(json.loads(f.read_text())["statements"]) - 1
    ptr = f"/statements/{n}/body"
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, ptr)
    assert rc == 0, out + err
    token = json.loads(out)["token"]

    def send(expr):
        val = json.loads(_emit(tmp_path, "fill", src.replace("?b", expr)).read_text())["statements"][n]["body"]
        (tmp_path / "q.json").write_text(json.dumps(
            {"token": token, "patch": [{"op": "replace", "path": ptr, "value": val}]}), encoding="utf-8")
        rc, out, err = _run(tmp_path, "--json", "patch", f.name, "q.json", *flags)
        assert out.strip(), err
        return rc, json.loads(out)

    before = f.read_bytes()
    rc, doc = send(wrong)
    assert (rc, doc["result"]) == (1, "PatchVerifyError"), doc
    assert f.read_bytes() == before
    # the lock is kept, and a right fill is still accepted
    rc, doc = send(right)
    assert (rc, doc["result"]) == (0, "PatchSuccess"), doc
    rc, out, err = _run(tmp_path, "verify", f.name)
    assert rc == 0, out + err
