"""aoc-sound1 step 7 adversary: killers for surviving mutants of the
REFINED-PARAM-UNCHECKED-1 change (TrustReport.collectDeclaredRequires /
implicitParamPre / renderRequiresPredicate).

- F2 (mutant T1): `fromStmts` resolving aliases with the module's own alias map
  (`buildAliasMap stmts`) instead of `cacheAwareAliasMap stmts cache` loses a
  refinement alias declared in a THIRD module (`types.Pos` used by `lib`), so
  `top -> lib.h` disappears and the entry prints ✅ although `lib.h` assumes
  `n > 0` and is called with 0 through a function value.
- F3 (mutant T5b): the `$err` payload arm must render as `Error`.
- F4 (mutant T7): a nullary constructor pattern in an explicit `match` pre
  renders as `(E)`, as D2 specifies.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

TIMEOUT_S = 600


def _bin():
    return os.environ["LLMLL_BIN"]


def _v(tmp, name, *flags, js=False):
    cmd = [_bin()] + (["--json"] if js else []) + ["verify", *flags, name]
    r = subprocess.run(cmd, cwd=tmp, capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, (json.loads(r.stdout) if js else r.stdout + r.stderr)


TYPES = "(type Pos (where [n: int] (> n 0)))\n"
LIB_Q = "(import types)\n(def-shell h [n: types.Pos] -> int (post (> result 0)) n)\n"
LIB_O = "(import types)\n(open types)\n(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
USE = ("(import {lib})\n"
       "(def-shell app [f: (fn [int] -> int)] -> int (post true) (f 0))\n"
       "(def-shell top [x: int] -> int (post true) (app {lib}.h))\n")


@pytest.mark.parametrize("lib,src", [("libq", LIB_Q), ("libo", LIB_O)])
def test_adv7s1_refined_alias_third_module(tmp_path, lib, src):
    (tmp_path / "types.llmll").write_text(TYPES)
    (tmp_path / f"{lib}.llmll").write_text(src)
    (tmp_path / "use.llmll").write_text(USE.replace("{lib}", lib))
    for f in ("types.llmll", f"{lib}.llmll"):
        rc, out = _v(tmp_path, f)
        assert rc == 0, out
    rc, d = _v(tmp_path, "use.llmll", js=True)
    assert rc == 0, d
    assert {"caller": "top", "callee": f"{lib}.h"} in d["call_pre_unchecked"], d
    assert d["all_proved"] is not True, d
    rc, out = _v(tmp_path, "use.llmll")
    hl = [ln for ln in out.splitlines() if ln.startswith(("✅", "⚠️", "❌"))]
    assert hl and hl[-1].startswith("⚠️") and f"top -> {lib}.h" in hl[-1], out


def _obl(doc, name):
    return {e["name"]: e for e in doc["trust_report"]["entries"]}[name].get("caller_obligations")


def test_adv7s1_refined_err_payload_text(tmp_path):
    (tmp_path / "r.llmll").write_text(
        TYPES
        + "(def-shell h [r: Result[int, Pos]] -> int (post (>= result 0)) (match r ((Success v) 0) ((Error e) e)))\n"
        + "(def-shell c [x: int] -> int (h (err 0)))\n")
    rc, d = _v(tmp_path, "r.llmll", "--trust-report", js=True)
    assert rc == 0, d
    want = [{"fn": "h", "requires": "(match r ((Error n) (> n 0)) (_ true))"}]
    assert _obl(d, "h") == want and _obl(d, "c") == want, d


def test_adv7s1_explicit_match_pre_nullary_text(tmp_path):
    (tmp_path / "e.llmll").write_text(
        "(type Sh (| A int) (| E))\n"
        "(def-shell h [s: Sh] -> int (pre (match s ((E) false) (_ true))) (post true) 0)\n"
        "(def-shell c [x: int] -> int (h (E)))\n")
    rc, d = _v(tmp_path, "e.llmll", "--trust-report", js=True)
    assert rc == 0, d
    want = [{"fn": "h", "requires": "(match s ((E) false) (_ true))"}]
    assert _obl(d, "h") == want and _obl(d, "c") == want, d


def test_adv7s1_refined_alias_of_alias_text(tmp_path):
    # F5 (mutants T9, T10): every refinement on the alias chain is conjoined,
    # for a direct parameter and for a payload arm (plan step 7 must-try).
    (tmp_path / "t.llmll").write_text(
        TYPES
        + "(type Small (where [m: Pos] (< m 10)))\n"
        + "(type T3 (| X Small) (| Y) (| Z Pos))\n"
        + "(def-shell h [k: Small] -> int (post (> result 0)) k)\n"
        + "(def-shell g [t: T3] -> int (post (> result 0)) (match t ((X v) v) ((Y) 1) ((Z w) w)))\n"
        + "(def-shell c [x: int] -> int (+ (h x) (g (Y))))\n")
    rc, d = _v(tmp_path, "t.llmll", "--trust-report", js=True)
    assert rc == 0, d
    assert _obl(d, "h") == [{"fn": "h", "requires": "(and (< k 10) (> k 0))"}], d
    assert _obl(d, "g") == [{"fn": "g", "requires":
        "(match t ((X m) (and (< m 10) (> m 0))) ((Z n) (> n 0)) (_ true))"}], d
