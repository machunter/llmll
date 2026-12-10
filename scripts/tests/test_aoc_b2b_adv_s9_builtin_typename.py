"""AoC B2b step 9 full adversary (attempt 1, snapshot 2d65f7eb), finding
L1 (LOW, fails closed): a user sum whose name is the name of a builtin
datatype the emitter declares (`Pair2`, `Result`) is not caught by the D4
collision pass, and the solver stops on the duplicate `data` line
("invalid number of parameters to sort constructor"), so nothing in the file
is proved or refuted.

D4 (plan, step 3) puts Pair2 and Result in the one collision pass and adds the
printed datatype name as an image class ('CtorSymTypeName'). The image's
source is `CtorSymSource name name CtorSymTypeName`, which is the same value
for two declarations of the same name, so the Set of sources has one member
and no collision is reported (FixpointIR.fqCtorSymCollisions).

- local twin: SOLVER ERROR on v0.46.1 too (pre-existing);
- imported twin: new on this branch (step 3 declares reached imported sums);
  v0.46.1 gave `h` REFUTED and `g`, `f` verified on the same files.

Expected after a fix: no SOLVER ERROR; the colliding functions are routed
(W-FQ-NAME-COLLIDE) or the checker refuses the name. Closed in step 9 by
SORT-NAME-CAPTURE (reserved sort images in fqCtorSymCollisions); the cells
now pass.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import subprocess

import pytest

LLMLL_BIN = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL_BIN, reason="LLMLL_BIN not set")

PAIR_FNS = ("(def-shell g [s: (int, int)] -> int (pre (>= (first s) 0)) (post (>= result 0)) (first s))\n"
            "(def-shell h [s: (int, int)] -> int (pre (>= (first s) 0)) (post (>= result 1)) (first s))\n")
RES_FNS = ("(def-shell mk [k: int] -> Result[int, int] (post true) (if (> k 0) (ok k) (err 0)))\n"
           "(def-shell h [k: int] -> int (post (>= result 1)) (match (mk k) ((Success v) 0) ((Error e) 1)))\n")


def _decl(name):
    return f"(type {name} (| Pk int) (| Pn))\n"


def _use(name):
    return (f"(def-shell f [p: {name}] -> int (post (>= result 0)) "
            "(match p ((Pk k) (if (>= k 0) k 0)) ((Pn) 0)))\n")


def _sum(name):
    return _decl(name) + _use(name)


CELLS = {
    # name -> (entry source, extra module files)
    "local_pair2": (_sum("Pair2") + PAIR_FNS, {}),
    "local_result": (_sum("Result") + RES_FNS, {}),
    "imported_pair2": ("(import lib)\n(open lib)\n" + PAIR_FNS + _use("Pair2"),
                       {"lib.llmll": _decl("Pair2") + "(def mk2 [n: int] -> Pair2 (Pk n))\n"}),
    "imported_result": ("(import lib)\n(open lib)\n" + RES_FNS + _use("Result"),
                        {"lib.llmll": _decl("Result") + "(def mk2 [n: int] -> Result (Pk n))\n"}),
}


@pytest.mark.parametrize("cell", sorted(CELLS))
def test_adv9_builtin_typename_collision_no_solver_error(tmp_path, cell):
    src, files = CELLS[cell]
    for n, t in files.items():
        (tmp_path / n).write_text(t)
        subprocess.run([LLMLL_BIN, "verify", n], cwd=tmp_path, capture_output=True, text=True, timeout=300)
    (tmp_path / "e.llmll").write_text(src)
    r = subprocess.run([LLMLL_BIN, "verify", "e.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=300)
    out = r.stdout + r.stderr
    assert "SOLVER ERROR" not in out, out
    # h's post is false (first s may be 0; mk may return err): never verified
    assert not ("— SAFE" in out and "partial" not in out), out
