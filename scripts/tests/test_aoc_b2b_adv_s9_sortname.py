"""AoC B2b step 9 adversary run 3, F1 (SORT-NAME-CAPTURE).

A user sum whose printed datatype name equals a sort the emitter already uses
(the opaque list carrier `Lst`; also `Str`, `Flt`, `Jsn`, `Pair2`, `Result`,
and liquid-fixpoint's own `Bool`, `Real`, `BitVec`) is declared in the .fq
under that name. With `(type Lst (| Only))` every list value is the one
constructor, so `(list-length a) = (list-length b)` for all lists and a false
post verifies (default, --strict-verified-core, --trust-report, the sidecar).

- Local sum: pre-existing on v0.46.1 (also SAFE there).
- Imported sum: NEW on this branch. Step 3 (XMOD-CTOR-POST-1) declares reached
  imported sums; v0.46.1 REFUTED the importer.

Every bad cell must not reach a strict-verified-core pass. The fix may refuse
the name at `check`, rename the datatype in the .fq, or route it as a
W-FQ-NAME-COLLIDE collision; all three pass these cells.
"""
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

FIX = Path(__file__).parent / "fixtures" / "aoc_b2b_adv9r3"
TIMEOUT_S = 300

F_BAD = ("(def-shell f [a: list[int] b: list[int]] -> int (post (= result 0)) "
         "(- (list-length a) (list-length b)))\n")
H_BAD = ("(def-shell h [a: list[int] b: list[int]] -> int (pre (= (list-length b) 3)) "
         "(post (= result 3)) (list-length a))\n")
F_OK = ("(def-shell f [a: list[int] b: list[int]] -> int "
        "(post (= result (- (list-length a) (list-length b)))) "
        "(- (list-length a) (list-length b)))\n")


def _bin():
    return [os.environ["LLMLL_BIN"]]


def _verify(tmp, fname, flags=()):
    r = subprocess.run(_bin() + ["verify", *flags, fname], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


LOCAL = {
    "local_lst": "(type Lst (| Only))\n" + F_BAD + "(def-shell g [k: Lst] -> int (post (= result 0)) 0)\n",
    "local_lst_pre": "(type Lst (| Only))\n" + H_BAD + "(def-shell g [k: Lst] -> int (post (= result 0)) 0)\n",
    "local_lst_unused": "(type Lst (| Only))\n" + F_BAD,
    # two nullary constructors: only two list values, so a pigeonhole post verifies
    "local_lst_two": ("(type Lst (| Ona) (| Twa))\n"
                      "(def-shell f [a: list[int] b: list[int] c: list[int]] -> bool (post (= result true)) "
                      "(or (= (list-length a) (list-length b)) (or (= (list-length b) (list-length c)) "
                      "(= (list-length a) (list-length c)))))\n"),
}


@pytest.mark.parametrize("name", sorted(LOCAL))
def test_adv9r3_sortname_local_not_verified(tmp_path, name):
    (tmp_path / f"{name}.llmll").write_text(LOCAL[name])
    rc, out = _verify(tmp_path, f"{name}.llmll", ["--strict-verified-core"])
    assert rc != 0, f"false verified: a sum named Lst captured the list sort\n{out}"


@pytest.mark.parametrize("importer", ["(import lib)\n", "(import lib)\n(open lib)\n"], ids=["import", "import_open"])
def test_adv9r3_sortname_imported_not_verified(tmp_path, importer):
    shutil.copy(FIX / "sortname_lib.llmll", tmp_path / "lib.llmll")
    _verify(tmp_path, "lib.llmll")
    src = importer + F_BAD + "(def-shell g [k: lib.Lst] -> int (post (= result 0)) 0)\n"
    (tmp_path / "imp.llmll").write_text(src)
    rc, out = _verify(tmp_path, "imp.llmll", ["--strict-verified-core"])
    assert rc != 0, f"false verified: an imported sum named Lst captured the list sort\n{out}"


def test_adv9r3_sortname_fixture_not_verified(tmp_path):
    shutil.copy(FIX / "sortname_lst.llmll", tmp_path / "s.llmll")
    rc, out = _verify(tmp_path, "s.llmll", ["--strict-verified-core"])
    assert rc != 0, out


def test_adv9r3_sortname_runtime_disagrees(tmp_path):
    """The run time refutes f: PBT finds a counterexample."""
    src = (FIX / "sortname_lst.llmll").read_text() + \
        '(check "f" (for-all [a: list[int] b: list[int]] (= (f a b) 0)))\n'
    (tmp_path / "t.llmll").write_text(src)
    r = subprocess.run(_bin() + ["test", "t.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert "counterexample" in (r.stdout + r.stderr)


def test_adv9r3_sortname_controls(tmp_path):
    """Controls: a sum named otherwise keeps f refuted; a true post still verifies."""
    (tmp_path / "c1.llmll").write_text("(type Lsx (| Only))\n" + F_BAD)
    rc, out = _verify(tmp_path, "c1.llmll")
    assert rc != 0 and "REFUTED" in out, out
    (tmp_path / "c2.llmll").write_text("(type Lsx (| Only))\n" + F_OK)
    rc, out = _verify(tmp_path, "c2.llmll", ["--strict-verified-core"])
    assert rc == 0, out
