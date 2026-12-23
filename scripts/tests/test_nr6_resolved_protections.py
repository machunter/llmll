"""NAME-RESOLVE-1 release 1, step-6 adversary (attack 4): end-to-end cells for
A2 conversions in FixpointEmit.hs. Each cell names the edit it kills. The ids
are those of the adversary report."""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

BIN = shlex.split(os.environ.get("LLMLL_BIN", "llmll"))


def _verify(tmp, src, lib=None):
    if lib is not None:
        (tmp / "lib.llmll").write_text(lib)
    (tmp / "p.llmll").write_text(src)
    p = subprocess.run(BIN + ["verify", "p.llmll"], cwd=tmp, capture_output=True,
                       text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


LIB = """(type Small (where [n: int] (< (abs n) 5)))
(def-shell mk [n: int] -> Small (if (and (< n 5) (> n -5)) n 0))
(def-shell takes [n: Small] -> int (post (< result 5)) n)
"""


def test_nr6_m5_imported_alias_predicate_is_assumed(tmp_path):
    """resolveCache leaves meAliasMap unresolved."""
    rc, out = _verify(tmp_path, "(import lib)\n(def-shell c [q: int] -> int "
                      "(post (< result 5)) (lib.mk q))\n", LIB)
    assert rc == 0 and "p.llmll \u2014 SAFE (liquid-fixpoint)\n" in out, out


def test_nr6_m5_imported_alias_predicate_is_an_obligation(tmp_path):
    """resolveCache leaves meAliasMap unresolved: the refutation is lost."""
    rc, out = _verify(tmp_path, "(import lib)\n(def-shell c [q: int] -> int "
                      "(post (< result 5)) (lib.takes 9))\n", LIB)
    assert rc == 1 and "precondition of 'lib.takes' not satisfied in 'c'" in out, out


def test_nr6_m7_inferred_return_predicate_is_resolved(tmp_path):
    """retTypes stays unresolved: a def with no return type falls back."""
    rc, out = _verify(tmp_path,
                      "(def-shell k [x: (where [s: int] (< (abs s) 4))] x)\n")
    assert rc == 0 and "body-faithful: k" in out and "body-fallback" not in out, out


def test_nr6_m15_bytes_set_equality_is_refused(tmp_path):
    """arrish loses its bytes-set arm: a whole-structure comparison is proved."""
    rc, out = _verify(tmp_path, "(def-shell a [b: bytes[4]] -> int "
                      "(post (!= (bytes-set b 0 1) (bytes-set b 0 2))) 1)\n")
    assert rc == 0 and "body-fallback: a" in out, out
    assert "guard:whole-structure-eq" in out, out


@pytest.mark.parametrize("sig,post", [
    ("[m: map[int, int]]", "(= (map-put m 1 2) (map-put m 1 2))"),
    ("[m: int]", "(= (map-empty) (map-empty))"),
], ids=["map-put", "map-empty"])
def test_nr6_m17_m18_map_equality_names_the_guard(tmp_path, sig, post):
    """arrish loses its map-put or map-empty arm: the reason changes."""
    rc, out = _verify(tmp_path, f"(def-shell a {sig} -> int (post {post}) 1)\n")
    assert rc == 0 and "guard:whole-structure-eq" in out, out


def test_nr6_m29_generator_pre_over_bool_map_is_refused(tmp_path):
    """gBoolMapUnsafe loses its pre side: an ill-sorted goal reaches the solver."""
    rc, out = _verify(tmp_path, """(def g [m: map[int, bool] i: int] -> int
  (pre (map-get m i)) (post (and (>= result 0) (< result 256))) 7)
(def-shell mk [n: int m: map[int, bool]] -> bytes
  (pre (>= n 0)) (post (= (bytes-length result) n)) (bytes-tabulate n g m))
""")
    assert rc == 0 and "SOLVER ERROR" not in out and "app:bytes-tabulate" in out, out


def test_nr6_m34_is_ok_scrutinee_names_the_guard(tmp_path):
    """clauseMatchUnsafe loses its is-ok arm: the reason changes."""
    rc, out = _verify(tmp_path, "(def-shell d [n: int] -> int "
                      "(post (is-ok (string-to-int \"4\"))) 1)\n")
    assert rc == 0 and "contract-signature-outside-fragment" in out, out


def test_nr6_m42_map_chain_keeps_the_call_pre(tmp_path):
    """mapRetChain drops the callee's pre: a false `verified`."""
    rc, out = _verify(tmp_path, """(def-shell mk [k: int] -> map[int, int]
  (pre (> k 0)) (post (= (map-get result k) 1)) (map-put (map-empty) k 1))
(def-shell c [q: int] -> map[int, int] (post (= (map-get result q) 1))
  (let [(m (mk q))] (map-put m (+ q 1) 5)))
""")
    assert rc == 1 and "precondition of 'mk' not satisfied in 'c'" in out, out


def test_nr6_m14_builtin_value_is_not_a_refused_construct(tmp_path):
    """exprToPredWDR loses its FormVar arm: the reason names a `var`."""
    rc, out = _verify(tmp_path, "(def-shell lm [xs: list[int]] -> list[string] "
                      "(post (= (list-length result) (list-length xs))) "
                      "(list-map xs string-from-code))\n")
    assert rc == 0 and "Refused by: app:list-map." in out, out
