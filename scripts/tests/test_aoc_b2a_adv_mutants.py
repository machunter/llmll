"""AoC B2a adversary (step 5): cells for mutants that survive test_aoc_b2a.py.

- M14 (moveLinks = pathLocal, the ADV-1 `declaredHere` test dropped): a match on
  an IMPORTED sum's call result inside one `if` branch. Today its links stay on
  the binders (W-FQ-FREEVAR, f assumed, exit 0). With the mutant they move into
  the LetFact with the imported constructor, which has no data declaration
  here, and the solver stops (SOLVER ERROR).
- M17 (rematchedSumParams ignores a match-pattern shadow): a pattern variable
  `s` that shadows the parameter `s` makes the inner match count as a second
  match on the parameter, so `s` gains a value binder (the "matched at most
  once => byte-identical .fq" invariant breaks).
- M24 (the same for a let shadow): the twin of M17 through `let`.
- M03 (fqDropData keeps qualifiers over a dropped sort): `cs_param` keeps
  `qualif Q_g_post_*(... result : T2, x : T2)`; liquid-fixpoint accepts the
  undeclared sort, so only the .fq text shows it.
Gated on LLMLL_BIN.
"""

import os
import re
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

BT = "(type Bt (| Ap int) (| Mu int) (| Oc))\n"
LIB = ("(type T1 (| Oc) (| Pa int))\n"
       "(def-shell mk [k: int] -> T1 (post true) (if (> k 0) (Pa k) (Oc)))\n")


def _verify(tmp_path: Path, src: str, extra=None):
    for name, text in (extra or {}).items():
        (tmp_path / name).write_text(text)
        subprocess.run([os.environ["LLMLL_BIN"], "verify", name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=300)
    (tmp_path / "m.llmll").write_text(src)
    fq = tmp_path / "m.fq"
    r = subprocess.run([os.environ["LLMLL_BIN"], "verify", "m.llmll", "-o", str(fq)],
                       cwd=tmp_path, capture_output=True, text=True, timeout=300)
    return r.returncode, r.stdout + r.stderr, (fq.read_text() if fq.exists() else "")


def test_b2a_adv_xmod_if_branch_no_solver_error(tmp_path):
    src = ("(import lib)\n(def-shell f [n: int] -> int (post (>= result 0)) "
           "(if (> n 0) (let [[x (lib.mk n)]] (match x ((Pa a) (if (> a 0) a 0)) (_ 0))) 0))\n")
    code, out, _ = _verify(tmp_path, src, {"lib.llmll": LIB})
    assert "SOLVER ERROR" not in out, out
    assert code == 0, out
    assert "assumed, not proved: f" in out, out


def _param_binds(fq, name):
    return [l for l in fq.splitlines() if re.match(r"bind \d+ " + re.escape(name) + r" :", l)]


def test_b2a_adv_pattern_shadow_no_value_binder(tmp_path):
    src = (BT + "(type Wr (| W Bt) (| Z int))\n"
           "(def-shell f [s: Bt t: Wr] -> int (post (>= result 0)) "
           "(match s ((Mu a) 0) (_ (match t ((W s) (match s ((Mu b) 0) (_ 1))) (_ 0)))))\n")
    _, out, fq = _verify(tmp_path, src)
    assert fq, out
    assert _param_binds(fq, "s") == [], fq


def test_b2a_adv_let_shadow_no_value_binder(tmp_path):
    src = (BT + "(def-shell f [s: Bt] -> int (post (>= result 0)) "
           "(match s ((Mu a) (let [[s (Mu (+ a 1))]] (match s ((Mu b) 0) (_ 1)))) (_ 0)))\n")
    _, out, fq = _verify(tmp_path, src)
    assert fq, out
    assert _param_binds(fq, "s") == [], fq


def test_b2a_adv_dropped_sort_leaves_no_qualifier(tmp_path):
    src = ("(type T1 (| Oc) (| Pa int))\n(type T2 (| OC) (| Qb int))\n"
           "(def-shell g [x: T2] -> T2 (post (= result x)) x)\n"
           "(def-shell u [n: int] -> int (post (>= result n)) (+ n 0))\n")
    _, out, fq = _verify(tmp_path, src)
    assert fq, out
    assert not re.search(r"(?m)^qualif .*: T2\b", fq), fq
    assert not re.search(r"(?m)^(data|bind \d+ \S+ : \{ v : T2)", fq.replace("data T1", "")), fq
