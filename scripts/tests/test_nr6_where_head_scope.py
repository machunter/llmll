"""NAME-RESOLVE-1 release 1, step-6 adversary F1 (WHERE-HEAD-SCOPE).

`check` reads the inline `where` predicate of a PARAMETER without the function's
parameters in scope ('checkBuiltinBinders.params'), so an application head there
is the builtin. The resolver ('Resolve.sigW') puts the parameters in scope, so the
same head under a parameter of that name stays an 'EApp' and the verifier drops it.

A fix may either refuse the program at `check` (kind builtin-redefinition, as it
already does for a return type) or read the head as the builtin. Both pass here.
What may not happen: `check` accepts the program and `verify` answers differently
from the program whose parameter has another name.
"""
import json
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

# parameter B is spelled like the builtin the predicate applies, or `zz`
PAYLOAD = """(def-shell f [B: int r: Result[(where [s: string] (and (= s "ab") (< (string-length s) 4))), string]] -> string
  (post (= result "ab"))
  (match r ((Success k) k) ((Error e) "ab")))
"""
SCALAR_OK = """(def-shell f [B: int y: (where [s: int] (< (abs s) 4))] -> int (post (< result 4)) y)
(def-shell c [z: int] -> int (post (< result 4)) (f 1 3))
"""
SCALAR_BAD = SCALAR_OK.replace("(f 1 3)", "(f 1 99)")
STRING_BAD = """(def-shell f [B: int y: (where [s: string] (< (string-length s) 4))] -> int (post (>= result 0)) 0)
(def-shell c [z: int] -> int (post (>= result 0)) (f 1 "toolong"))
"""
WD_PRE = """(def-shell f [B: int m: map[int,int] y: (where [s: int] (> (max s 1) 0))] -> int
  (pre (= (map-get m y) 3)) (post true) y)
"""


def _run(tmp, *args):
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args),
                          cwd=tmp, capture_output=True, text=True, timeout=600)


def _observe(tmp, src, binder):
    (tmp / "p.llmll").write_text(src.replace("B:", binder + ":"))
    c = _run(tmp, "check", "p.llmll")
    if c.returncode != 0:
        out = c.stdout + c.stderr
        assert "has the name of a builtin" in out, out
        return None
    p = _run(tmp, "--json", "verify", "p.llmll")
    d = json.loads([l for l in p.stdout.splitlines() if l.startswith("{")][-1])
    return p.returncode, d.get("solver_verdict"), d.get("body_faithful"), d.get("body_fallback")


@pytest.mark.parametrize("src,binder,want", [
    (PAYLOAD, "string-length", (0, "safe")),
    (SCALAR_OK, "abs", (0, "safe")),
    (SCALAR_BAD, "abs", (1, "refuted")),
    (STRING_BAD, "string-length", (1, "refuted")),
    (WD_PRE, "max", None),
], ids=["payload", "scalar-ok", "scalar-bad", "string-bad", "wd-pre"])
def test_nr6_where_head_scope_same_as_renamed(tmp_path, src, binder, want):
    twin = _observe(tmp_path, src, "zz")
    assert twin is not None
    if want is not None:
        assert twin[:2] == want, twin
    got = _observe(tmp_path, src, binder)
    assert got is None or got == twin, (got, twin)


def test_nr6_where_head_scope_imported_callee(tmp_path):
    """The same class through an import: the caller's call-pre is not dropped."""
    seen = []
    for b in ("zz", "string-length"):
        d = tmp_path / b
        d.mkdir()
        (d / "lib.llmll").write_text(
            "(module lib (export half)\n(def-shell half [%s: int n: (where [v: string] "
            "(< (string-length v) 4))] -> int (post (= result 1)) 1))\n" % b)
        (d / "p.llmll").write_text(
            "(import lib)\n(open lib)\n(def-shell c [x: int] -> int (post (= result 1)) "
            "(half 1 \"toolong\"))\n")
        if _run(d, "check", "lib.llmll").returncode != 0:
            seen.append(None)
            continue
        p = _run(d, "verify", "p.llmll")
        seen.append((p.returncode, "REFUTED" in p.stdout + p.stderr))
    assert seen[0] == (1, True), seen
    assert seen[1] in (None, seen[0]), seen
