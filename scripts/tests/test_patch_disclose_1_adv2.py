"""PATCH-CALLPRE-DISCLOSE-1, branch attack: a body fill that checks the whole file.

A body fill of a function with no declared return type can change the type that
its callers infer, so `patch` checks the whole file ('inferredReturn' in
'reVerify'). The plan gives such a fill the list of `verify`, the old call
included. No test held that arm: with the restricted list there (mutant p5) all
30 cells of the two older files passed.
"""
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_patch_disclose_1 import BODY1, BODY2, NEED, OLD, PROOF, _cli, _edges, _request, _verify  # noqa: E402
from test_patch_disclose_1 import pytestmark  # noqa: E402,F401  (needs LLMLL_BIN and fixpoint)

CASES = {
    "its-own-call-and-the-old-one": (NEED + OLD + "(def-shell f [y: int] ?h)\n", "(need 1)", BODY2,
                                     ["old -> need", "f -> need"]),
    "the-old-call-only": (NEED + OLD + "(def-shell f [y: int] ?h)\n", "y", BODY2, ["old -> need"]),
    "a-generic": (NEED + "(def-shell k :type-params [a] [x: a n: int] ?h)\n" + OLD
                  + "(def-shell u [n: int] -> int (k 1 n))\n", "(need 1)", BODY1,
                  ["old -> need", "k@[int] -> need"]),
}


@pytest.mark.parametrize("case", list(CASES))
def test_adv2_f1_a_body_fill_with_no_declared_return_gives_the_list_of_verify(tmp_path, case):
    src, fill, pointer, want = CASES[case]
    f, body = _request(tmp_path, src, fill, pointer)
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == want == _verify(f), doc
