"""NAME-RESOLVE-1 step 4, Amendment 5 (F3): an inline `where` predicate on a
parameter, or on the return type, reads the function's parameters.

The resolver (LLMLL.Resolve, hspec NR-RT-14) keeps `max` in these predicates as
the parameter, not the builtin `max`. This file pins the verifier's reading of
the same programs: each is SAFE and body-faithful, which holds only if `max` is
the parameter. If either side moves, step 5 (which resolves at FixpointEmit's
boundary) would lose the hypothesis.
"""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

PARAM = """(def-shell f [max: int y: (where [v: int] (< v max))] -> int
  (post (< result max))
  y)
"""

RET = """(def-shell g [max: int] -> (where [r: int] (< r max))
  (post true)
  (- max 1))
"""


def _verify(tmp, name, src):
    (tmp / name).write_text(src)
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", name],
                          cwd=tmp, capture_output=True, text=True, timeout=600)


@pytest.mark.parametrize("name,src,fn", [("param.llmll", PARAM, "f"),
                                          ("ret.llmll", RET, "g")])
def test_where_predicate_reads_the_parameter(tmp_path, name, src, fn):
    p = _verify(tmp_path, name, src)
    out = p.stdout + p.stderr
    assert p.returncode == 0, out
    assert "SAFE" in out, out
    assert f"body-faithful: {fn}" in out, out


def test_where_predicate_parameter_is_needed(tmp_path):
    """Control: with the predicate bounding y by a constant instead of the
    parameter, the post `(< result max)` is not provable."""
    src = PARAM.replace("(< v max)", "(< v 1000)")
    p = _verify(tmp_path, "ctl.llmll", src)
    assert p.returncode != 0, p.stdout + p.stderr
