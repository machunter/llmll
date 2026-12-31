"""EMITTER-STRUCTURE-1, soundness adversary ADV-ES1C-S4-2: the clause tags of the map-return chain.

`FixpointEmit` builds the clause tags of a map-returning body at its own sites,
apart from the general path. Two of them had no test: the callee named by a
call's precondition (`MRCall`), and the arm named by a refuted body post. A
swapped arm or a wrong callee name keeps the verdict and misdirects the reader.
"""

from __future__ import annotations

import os
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(shutil.which("fixpoint") is None, reason="needs fixpoint on PATH"),
]

SIG = "[m: map[int,int] a: int] -> map[int,int]"
POST = "(post (map-has result a))"


def _verify(tmp_path: Path, src: str) -> str:
    (tmp_path / "p.llmll").write_text(src)
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    out = p.stdout + p.stderr
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out
    return out


@pytest.mark.parametrize("body,arm,other", [
    ("(if (> a 9) m (map-put m a 1))", "then", "else"),
    ("(if (> a 9) (map-put m a 1) m)", "else", "then"),
])
def test_adv_es1c_s4_2_map_return_refutation_names_the_failing_arm(tmp_path: Path, body: str, arm: str, other: str) -> None:
    out = _verify(tmp_path, f"(def-shell f {SIG} {POST} {body})\n")
    assert f"body verification of 'f' failed ({arm}-branch does not satisfy postcondition)" in out, out
    assert f"({other}-branch" not in out, out


@pytest.mark.parametrize("body", ["(map-put (needm m a) a 2)", "(let [[q (needm m a)]] (map-put q a 2))"])
def test_adv_es1c_s4_2_map_return_call_pre_names_the_callee(tmp_path: Path, body: str) -> None:
    out = _verify(
        tmp_path,
        f"(def-shell needm {SIG} (pre (map-has m a)) {POST} (map-put m a 1))\n"
        f"(def-shell f {SIG} {POST} {body})\n",
    )
    assert "call-site precondition of 'needm' not satisfied in 'f'" in out, out


def test_adv_es1d_s6_string_map_return_component_sorts(tmp_path: Path) -> None:
    """ADV-ES1D-S6-1: `emitMapReturn` takes the sorts of `result$has` and
    `result$val` as a pair. Only a map with string keys or values tells the two
    apart. This fails when `result$val` gets the sort of `result$has`, and when
    the pair is swapped."""
    (tmp_path / "s.llmll").write_text(
        "(def-shell f [m: map[int,string] k: int x: int] -> map[int,string]\n"
        "  (pre (map-has m k))\n"
        "  (post (and (map-has result k) (= (map-get result k) (map-get m k))))\n"
        "  (let [[v (map-get m k)]] (if (> x 0) (map-put m k v) m)))\n")
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "s.llmll", "--fq-out", "s.fq"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    assert p.returncode == 0, p.stdout + p.stderr
    fq = (tmp_path / "s.fq").read_text()
    sorts = re.findall(r"^bind \d+ (result_has|result_val) : \{ v : (.+?) \| true \}", fq, re.M)
    # one pair of binders per leaf
    assert sorts == [("result_has", "(Map_t int int)"), ("result_val", "(Map_t int Str)")] * 2, fq


def test_adv_es1d_s6_string_map_return_call_step_sorts(tmp_path: Path) -> None:
    """ADV-ES1D-S6-2: a call step of a map-return chain binds the components of
    the callee's result, `q$has` and `q$val`, at two sorts. The twin of
    ADV-ES1D-S6-1. This fails when one of them gets the sort of the other."""
    sig = "[m: map[int,string] k: int s: string] -> map[int,string]"
    contract = "(pre (map-has m k)) (post (and (map-has result k) (= (map-get result k) s)))"
    (tmp_path / "c.llmll").write_text(
        f"(def-shell g {sig} {contract} (map-put m k s))\n"
        f"(def-shell f {sig} {contract} (let [[q (g m k s)]] (map-put q k s)))\n")
    p = subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "c.llmll", "--fq-out", "c.fq"],
        cwd=tmp_path, capture_output=True, text=True, timeout=120,
    )
    assert p.returncode == 0, p.stdout + p.stderr
    fq = (tmp_path / "c.fq").read_text()
    sorts = re.findall(r"^bind \d+ (q_has|q_val) : \{ v : (.+?) \| true \}", fq, re.M)
    assert sorts == [("q_has", "(Map_t int int)"), ("q_val", "(Map_t int Str)")], fq
