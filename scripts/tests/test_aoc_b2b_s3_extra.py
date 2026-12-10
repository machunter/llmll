"""AoC B2b step 3, operator amendment "step 3 block" (plan.md, 2026-12-09).

Unpinned (review 3, rule B1): outside the exact-count rule of test_aoc_b2b.py.

- test_s3x_field_closure: an imported sum reached ONLY through a constructor
  field of a reached sum (`In` under `Out`) is declared with its own sort.
  Without the closure the .fq declares `ctor_o1_0 : int` and has no `data In`
  (mutation m5 of step 3 attempt 1). The verdict does not move, so the cell
  reads the .fq the verifier wrote.
- test_s3x_rule3_callee_signature: an imported sum reached ONLY through the
  signature of imported callees (no constructor or type name in the entry).
  Without reach rule 3 the assumed callee post `(= y (ctor_mu n))` names an
  undeclared datatype and the solver stops (mutation m6).
- test_s3x_carrier_collapse_firewall: an IMPORTED sum recursive through a pair
  carrier (ADT-CARRIER-COLLAPSE-1), constructed in the importer, falls back on
  the designed firewall (`ctor-carrier-collapse`) with no SOLVER ERROR, while
  a function building only the nullary arm stays body-faithful. A firewall that
  reads only the entry's own sums lets the solver stop.

Each SAFE cell has a REFUTED twin. Gated on LLMLL_BIN.
"""

import os
import re
import shlex
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300

NEST = "(type In (| I1 int) (| I2))\n(type Out (| O1 In) (| O2))\n"
LIB3 = ("(type Bt (| Ap int) (| Mu int) (| Oc))\n"
        "(def-shell mk [k: int] -> Bt (pre (>= k 0)) (post (= result (Mu k))) (Mu k))\n"
        "(def-shell code [b: Bt] -> int (post (>= result 0))"
        " (match b ((Mu a) 1) ((Ap a) 2) ((Oc) 0)))\n")
CTREE = ("(type Tree (| Leaf) (| Node (int, Tree)))\n"
         "(def-shell leaf [n: int] -> Tree (post (= result Leaf)) Leaf)\n")


def _bin():
    return shlex.split(os.environ["LLMLL_BIN"])


def _verify(tmp_path: Path, libs: dict, program: str, name: str = "entry", flags=()):
    for fn, src in libs.items():
        (tmp_path / fn).write_text(src)
    for fn in libs:
        subprocess.run(_bin() + ["verify", fn], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    fname = f"{name}.llmll"
    (tmp_path / fname).write_text(program)
    fq = tmp_path / f"{name}.fq"
    r = subprocess.run(_bin() + ["verify", *flags, fname, "-o", str(fq)], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    out = r.stdout + r.stderr
    return r.returncode, out, (fq.read_text() if fq.exists() else "")


def _line_names(out, label):
    names = []
    for ln in out.splitlines():
        s = ln.strip()
        if s.startswith(label + ":"):
            names += [x.strip() for x in s.split(":", 1)[1].split(",") if x.strip()]
    return names


def test_s3x_field_closure(tmp_path):
    prog = "(import nest)\n(open nest)\n(def-shell g [n: int] -> Out (post (= result O2)) O2)\n"
    code, out, fq = _verify(tmp_path, {"nest.llmll": NEST}, prog)
    assert "SOLVER ERROR" not in out, out
    assert code == 0 and "— SAFE" in out, out
    assert re.search(r"^data In 0 = ", fq, re.M), fq
    assert "ctor_o1_0 : In" in fq, fq
    # Twin: the wrong arm is refuted.
    bad = prog.replace("(= result O2)) O2)", "(= result O2)) (O1 I2))")
    code, out, _ = _verify(tmp_path, {"nest.llmll": NEST}, bad, name="entry_bad")
    assert "SOLVER ERROR" not in out, out
    assert code == 1 and "— REFUTED" in out, out


def test_s3x_rule3_callee_signature(tmp_path):
    prog = ("(import lib3)\n"
            "(def-shell f [n: int] -> int (pre (>= n 0)) (post (>= result 0))"
            " (lib3.code (lib3.mk n)))\n")
    assert "Bt" not in prog and "Mu" not in prog
    code, out, fq = _verify(tmp_path, {"lib3.llmll": LIB3}, prog)
    assert "SOLVER ERROR" not in out, out
    assert "W-FQ-FREEVAR" not in out, out
    assert code == 0 and "— SAFE" in out, out
    assert "f" in _line_names(out, "body-faithful"), out
    assert re.search(r"^data Bt 0 = ", fq, re.M), fq
    # Twin: a post the callee's post does not give is refuted.
    bad = prog.replace("(post (>= result 0))", "(post (>= result 2))")
    code, out, _ = _verify(tmp_path, {"lib3.llmll": LIB3}, bad, name="entry_bad")
    assert "SOLVER ERROR" not in out, out
    assert code == 1 and "— REFUTED" in out, out


def test_s3x_carrier_collapse_firewall(tmp_path):
    prog = ("(import ctree)\n(open ctree)\n"
            "(def-shell mk [n: int] -> Tree (pre (>= n 0))"
            " (post (= result (Node (pair n Leaf)))) (Node (pair n Leaf)))\n"
            "(def-shell lf [n: int] -> Tree (post (= result Leaf)) Leaf)\n")
    code, out, fq = _verify(tmp_path, {"ctree.llmll": CTREE}, prog)
    assert "SOLVER ERROR" not in out, out
    assert "Cannot unify" not in out, out
    assert code == 0 and "— SAFE" in out, out
    assert _line_names(out, "body-fallback") == ["mk"], out
    assert _line_names(out, "body-faithful") == ["lf"], out
    assert any("W-BODY-FALLBACK: 'mk'" in ln and "ctor-carrier-collapse" in ln
               for ln in out.splitlines()), out
    assert "assumed, not proved: mk" in out, out
    # The collapsed declaration is still there (the firewall routes, it does
    # not repair the sort: ADT-CARRIER-SORT-1).
    assert "ctor_node_0 : (Pair2 int int)" in fq, fq
    # Strict: the fallback is not verified.
    code, out, _ = _verify(tmp_path, {"ctree.llmll": CTREE}, prog, name="entry_strict",
                           flags=("--strict-verified-core",))
    assert "SOLVER ERROR" not in out, out
    assert code != 0, out
    # Twin: the nullary arm against a wrong post is refuted.
    bad = prog.replace("(post (= result Leaf)) Leaf)", "(post (not (= result Leaf))) Leaf)")
    assert bad != prog
    code, out, _ = _verify(tmp_path, {"ctree.llmll": CTREE}, bad, name="entry_bad")
    assert "SOLVER ERROR" not in out, out
    assert code == 1 and "— REFUTED" in out, out
