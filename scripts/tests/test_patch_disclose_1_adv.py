"""PATCH-CALLPRE-DISCLOSE-1, quick attack F1: the calls inside a copy of an
IMPORTED generic that the patched function reaches.

The re-verify makes the copy (`lib.gw@[int]`) a function of the entry program, so
neither the walk into the imports nor the filter by caller kept its calls.
`patch` said `call_pre_unchecked: []` and `verify` named the call.
"""
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_patch_disclose_1 import BODY1, BODY2, F, F_POST, LIB, NEED, PROOF, _cli, _edges, _request, _verify  # noqa: E402
from test_patch_disclose_1 import pytestmark  # noqa: E402,F401  (needs LLMLL_BIN and fixpoint)

GW = "(def-shell gw :type-params [a] [x: a n: int] -> int {body})\n"
PLAIN = NEED + GW.format(body="(need 1)") + "(export need gw)\n"
IN_LAMBDA = NEED + ("(def-shell gw :type-params [a] [x: a n: int] -> int (post (= result n)) "
                    "(let [(q (list-map (list-empty) (fn [e: int] (need 1))))] n))\n(export need gw)\n")
CHAIN = NEED + ("(def-shell g2 :type-params [a] [x: a n: int] -> int (need 1))\n"
                + GW.format(body="(g2 x n)") + "(export need gw)\n")
CHECKED = NEED + ("(def-shell gw :type-params [a] [x: a n: int] -> int (post (= result 7)) (need 7))\n"
                  "(export need gw)\n")
IMP = "(import lib)\n"
MID = "(def-shell m [y: int] -> int (lib.gw 1 y))\n"

# source, fill, pointer, library, the list of `patch`, and what `verify` names besides
CASES = {
    "direct": (IMP + F, "(lib.gw 1 y)", BODY1, PLAIN, ["lib.gw@[int] -> lib.need"], []),
    "a-proved-caller": (IMP + F_POST, "(let [(q (lib.gw 1 y))] y)", BODY1, PLAIN, ["lib.gw@[int] -> lib.need"], []),
    "a-proved-copy": (IMP + F_POST, "(let [(q (lib.gw 1 y))] y)", BODY1, IN_LAMBDA, ["lib.gw@[int] -> lib.need"], []),
    "a-copy-behind-a-copy": (IMP + F, "(lib.gw 1 y)", BODY1, CHAIN, ["lib.g2@[int] -> lib.need"], []),
    "an-opened-name": (IMP + "(open lib)\n" + F, "(gw 1 y)", BODY2, PLAIN, ["lib.gw@[int] -> lib.need"], []),
    "through-a-local-function": (IMP + MID + F, "(m y)", BODY2, PLAIN, ["lib.gw@[int] -> lib.need"], []),
    "in-a-lambda": (IMP + F, "(let [(q (list-map (list-empty) (fn [e: int] (lib.gw 1 e))))] y)", BODY1, PLAIN,
                    ["lib.gw@[int] -> lib.need"], []),
    # controls, right before the fix too
    "control-not-generic": (IMP + F, "(lib.wrapi 1)", BODY1, LIB, ["lib.wrapi -> lib.need"], []),
    "control-a-checked-call": (IMP + F_POST, "(let [(q (lib.gw 1 y))] y)", BODY1, CHECKED, [], []),
    "control-not-reached": (IMP + MID + F, "y", BODY2, PLAIN, [], ["lib.gw@[int] -> lib.need"]),
}


@pytest.mark.parametrize("case", list(CASES))
def test_f1_the_calls_inside_a_reached_copy_of_an_imported_generic(tmp_path, case):
    src, fill, pointer, lib, want, elsewhere = CASES[case]
    f, body = _request(tmp_path, src, fill, pointer, lib=lib)
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == want, doc
    assert sorted(_verify(f)) == sorted(want + elsewhere)
