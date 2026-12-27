"""SOUNDNESS-2 step 2 (LAMBDA-USER-CALL-1), adversary finding A1: a partial
builtin passed by name inside a DATA term.

`valueName` (FixpointEmit.hs) refuses a name in `clauseGuardedOps`, and five arms
of `bodyToPredM` rely on it. test_soundness_2.py covers two of them (a call
argument at an alias, a list element). These cells cover the other three that a
program can reach: a constructor payload, `ok` / `err`, and a pair component.
v0.53.0 says SAFE for each one. With `VarLike` unguarded at one arm, exactly the
cells of that arm say SAFE again.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

RES = "Result[int, string]"
FU = f"(fn [{RES}] -> int)"
FM = "(fn [int int] -> int)"


def _strict(tmp_path, src):
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "--strict-verified-core", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout + p.stderr


def _go(body, params="x: int", ret="int"):
    return f"(def-shell go [{params}] -> {ret} (post true) {body})\n"


def _falls_back(tmp_path, src):
    rc, text = _strict(tmp_path, src)
    assert rc == 1, text
    assert "SAFE" not in text and "REFUTED" not in text and "SOLVER ERROR" not in text, text
    assert "go (body-outside-fragment)" in text, text


@pytest.mark.parametrize("ty,name", [(FU, "unwrap"), (FM, "mod")], ids=["unwrap", "mod"])
def test_A1_partial_builtin_in_a_constructor_falls_back(tmp_path, ty, name):
    _falls_back(tmp_path, f"(type B (| Box {ty}) (| Emp int))\n" + _go(f"(Box {name})", ret="B"))


@pytest.mark.parametrize("con", ["ok", "err"])
@pytest.mark.parametrize("name", ["unwrap", "mod"])
def test_A1_partial_builtin_in_a_result_falls_back(tmp_path, con, name):
    _falls_back(tmp_path, _go(f"(match ({con} {name}) ((Success f) 1) ((Error e) 0))"))


PAIR = {
    "let": _go("(let [[p (pair unwrap 1)]] x)"),
    "second-component": _go("(let [[p (pair 1 mod)]] x)"),
    "in-a-constructor": f"(type B (| Box ({FU}, int)) (| Emp int))\n"
                        + _go("(Box (pair unwrap 1))", ret="B"),
    "in-a-list": _go("(list-prepend (pair unwrap 1) fs)", f"fs: list[({FU}, int)]",
                     f"list[({FU}, int)]"),
}


@pytest.mark.parametrize("case", list(PAIR))
def test_A1_partial_builtin_in_a_pair_falls_back(tmp_path, case):
    _falls_back(tmp_path, PAIR[case])


# The guard is on the partial builtins only: a total one in the same places keeps the proof.
TOTAL = {
    "constructor": "(type B (| Box (fn [string] -> int)) (| Emp int))\n"
                   + _go("(Box string-length)", ret="B"),
    "result": _go("(match (ok string-length) ((Success f) 1) ((Error e) 0))"),
    "pair": _go("(let [[p (pair string-length 1)]] x)"),
}


@pytest.mark.parametrize("case", list(TOTAL))
def test_A1_total_builtin_in_data_keeps_the_proof(tmp_path, case):
    rc, text = _strict(tmp_path, TOTAL[case])
    assert rc == 0 and "SAFE" in text and "body-fallback" not in text, text
