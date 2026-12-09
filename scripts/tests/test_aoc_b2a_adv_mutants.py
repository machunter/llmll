"""AoC B2a adversary (step 5): cells for mutants that survive test_aoc_b2a.py.

- M14 (moveLinks = pathLocal, the ADV-1 `declaredHere` test dropped): a match on
  an IMPORTED sum's call result inside one `if` branch. On v0.46.1 its links
  stayed on the binders (W-FQ-FREEVAR, f assumed, exit 0). B2b
  SCRUT-IMPORTED-TAG-1 declares the reached imported sum, so the links move
  into the match's LetFact and f is proved: M14's shape is now the intended
  result. The twin `test_b2b_adv_collided_import_if_branch_falls_back` keeps
  ADV-1's point: a sum a collision drops must not have its links moved (that
  is a SOLVER ERROR); its function is routed whole instead.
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
    assert "— SAFE" in out, out
    assert "W-FQ-FREEVAR" not in out, out
    assert not any("assumed, not proved" in ln and "f" in
                   [x.strip() for x in ln.rsplit(":", 1)[-1].split(",")]
                   for ln in out.splitlines()), out


def test_b2b_adv_collided_import_if_branch_falls_back(tmp_path):
    la = ("(type At (| Ap int) (| Oc))\n"
          "(def-shell mk2 [k: int] -> At (post true) (Ap k))\n")
    le = "(type Et (| OC) (| Pe int))\n"
    src = ("(import la)\n(import le)\n(open la)\n(open le)\n"
           "(def-shell f [n: int] -> int (post (>= result 0)) "
           "(if (> n 0) (let [[x (mk2 n)]] (match x ((Ap a) (if (> a 0) a 0)) (_ 0))) 0))\n"
           "(def-shell g [e: Et] -> int (post true) 0)\n")
    code, out, _ = _verify(tmp_path, src, {"la.llmll": la, "le.llmll": le})
    assert "SOLVER ERROR" not in out, out
    assert code == 0, out
    assert any("assumed, not proved" in ln and "f" in
               [x.strip() for x in ln.rsplit(":", 1)[-1].split(",")]
               for ln in out.splitlines()), out
    assert "W-FQ-NAME-COLLIDE" in out, out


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
