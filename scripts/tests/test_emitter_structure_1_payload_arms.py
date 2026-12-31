"""EMITTER-STRUCTURE-1 step 8: `emitPayloadSubtyping` looks at every refined
payload that a call passes, and it reads a callee's refinement in the caller's
scope.

The function is the only thing that stops a caller from counting as proved when it
passes a payload that nothing shows to satisfy the callee's declared refinement.
The callee assumes that refinement when it matches on the value. So a payload that
the walk does not reach gives `f` a full SAFE for a call that breaks `g`."""
import json
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(shutil.which("fixpoint") is None, reason="needs fixpoint on PATH"),
]

LT4 = "(where [s: int] (< s 4))"
NAT = "(where [t: int] (>= t 0))"


def _sides(tmp_path: Path, src: str) -> tuple[list[str], list[str]]:
    """The functions of `src` that `verify` proves, and those it does not."""
    (tmp_path / "p.llmll").write_text(src)
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["--json", "verify", "p.llmll", "--fq-out", "p.fq"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    assert p.returncode == 0, p.stdout + p.stderr
    out = json.loads([l for l in p.stdout.splitlines() if l.startswith("{")][-1])
    assert out["solver_verdict"] == "safe", out
    return sorted(out["body_faithful"]), sorted(out["body_fallback"])


# `f` passes a payload that can be 4 or more; `g` returns it under a post `< 4`.
SECOND = {
    "error-arm": f"""
(def-shell g [r: Result[string, {LT4}]] -> int (post (< result 4)) (match r ((Success k) 0) ((Error e) e)))
(def-shell f [q: Result[string, int]] -> int (post (< result 4)) (g q))
""",
    # the first arm is refined too, and the argument carries it
    "both-arms": f"""
(def-shell g [r: Result[{NAT}, {LT4}]] -> int (post (< result 4)) (match r ((Success k) 0) ((Error e) e)))
(def-shell f [q: Result[{NAT}, int]] -> int (post (< result 4)) (g q))
""",
    "second-constructor": f"""
(type R (| A int) (| B {LT4}))
(def-shell g [r: R] -> int (post (< result 4)) (match r ((A k) 0) ((B e) e)))
(def-shell f [n: int] -> int (post (< result 4)) (g (B n)))
""",
    # the same payload as a call result: the type of the callee's return is read
    "call-result": f"""
(def-shell mk [n: int] -> Result[{NAT}, int] (pre (>= n 0)) (post true) (if (> n 9) (err n) (ok n)))
(def-shell g [r: Result[{NAT}, {LT4}]] -> int (post (< result 4)) (match r ((Success k) 0) ((Error e) e)))
(def-shell f [n: int] -> int (pre (>= n 0)) (post (< result 4)) (g (mk n)))
""",
    "second-argument": f"""
(def-shell g [n: int r: Result[string, {LT4}]] -> int (post (< result 4)) (match r ((Success k) 0) ((Error e) e)))
(def-shell f [q: Result[string, int]] -> int (post (< result 4)) (g 0 q))
""",
}


@pytest.mark.parametrize("name", sorted(SECOND))
def test_adv_es1d_s8_second_arm_payload_not_proved(tmp_path: Path, name: str) -> None:
    """ADV-ES1D-S8-1: fails when only the first payload arm of the callee's
    parameter is read, in `emitPayloadSubtyping` or in `payloadArmsCarried`."""
    faithful, fallback = _sides(tmp_path, SECOND[name])
    assert "g" in faithful
    assert fallback == ["f"], (faithful, fallback)


# `small` in g's type is the top-level function. In f's type it is f's parameter.
def _shadow(param: str) -> str:
    return f"""
(def small [x: int] -> bool (post (= result (< x 4))) (< x 4))
(def-shell g [r: Result[(where [s: int] (small s)), string]] -> int (post (>= result 0)) 0)
(def-shell f [{param}: (fn [int] -> bool) q: Result[(where [s: int] (small s)), string]] -> int
  (post (>= result 0)) (g q))
"""


def test_adv_es1d_s8_payload_refinement_head_is_not_the_callers_parameter(tmp_path: Path) -> None:
    """ADV-ES1D-S8-2: fails when `calleeRefAt` gets no caller names, so that two
    different functions of one name count as one refinement."""
    assert _sides(tmp_path, _shadow("small"))[1] == ["f"]


def test_adv_es1d_s8_returned_payload_head_is_not_the_callers_parameter(tmp_path: Path) -> None:
    """ADV-ES1D-S8-2, the return leaf: fails when `payloadSourceReflexive` reads
    the refinement of `mk` with no caller names. `mk` itself falls back: the
    solver has no reading of `small` in a returned payload."""
    src = """
(def small [x: int] -> bool (post (= result (< x 4))) (< x 4))
(def-shell mk [n: int] -> Result[(where [s: int] (small s)), string] (post true) (ok 1))
(def-shell f [PARAM: (fn [int] -> bool) n: int] -> Result[(where [s: int] (small s)), string]
  (post true) (mk n))
"""
    assert _sides(tmp_path, src.replace("PARAM", "small"))[1] == ["f", "mk"]
    assert _sides(tmp_path, src.replace("PARAM", "other"))[1] == ["mk"]


def test_adv_es1d_s8_payload_refinement_same_head_still_proved(tmp_path: Path) -> None:
    """The twin with another parameter name: the refinements are the same."""
    assert _sides(tmp_path, _shadow("other"))[1] == []
