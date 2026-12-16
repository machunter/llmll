"""AoC B2b step 9 adversary run 7, F1 (pre-existing on v0.46.1).

REFINED-PARAM-UNCHECKED: a parameter whose TYPE is a refinement alias
(`[n: Pos]`, or a refined `Result`/sum payload `Result[Pos, int]`) is an
implicit precondition: the callee's body VC assumes it. When the callee is
reached through a function value (passed to a higher-order function), from a
lambda, or from a caller in fallback, no call site checks it. With an explicit
`(pre (> n 0))` the verifier says so ("call-pre unchecked", a partial
headline, `all_proved: false`); with the same precondition written as the
parameter's type it reports a full ✅ SAFE and `all_proved: true`, and the
built program stops with "Postcondition violated in h".

The class: every implicit precondition (refined parameter type, refined
payload) must enter the same `call_pre_unchecked` channel as an explicit pre.
Acceptable after a fix: the headline is not the all-proved one, and the JSON
`all_proved` is false, naming the call in `call_pre_unchecked`.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import json
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
POS = "(type Pos (where [n: int] (> n 0)))\n"
APPH = "(def-shell apph [f: (fn [int] -> int)] -> int (post true) (f 0))\n"
CASES = {
    # the function value case (the run fails: Postcondition violated in h)
    "fn_value": POS + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n" + APPH
                + "(def-shell top [x: int] -> int (post true) (apph h))\n",
    # a call inside a lambda
    "lambda": POS + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n" + APPH
              + "(def-shell top [x: int] -> int (post true) (apph (fn [k: int] (h k))))\n",
    # a refined Result payload reached through a function value
    "payload_fn_value": POS
        + "(def-shell g [p: Result[Pos, int]] -> int (post (> result 0)) "
          "(match p ((Success v) v) ((Error e) 1)))\n"
        + "(def-shell app [f: (fn [Result[int, int]] -> int)] -> int (post true) (f (ok 0)))\n"
        + "(def-shell top [x: int] -> int (post true) (app g))\n",
    # a caller with no contract (no body VC): an explicit pre is reported
    # "call-pre unchecked" here, the refined parameter type is not
    "uncontracted_caller": POS + "(def-shell h [n: Pos] -> int (post (> result 0)) n)\n"
        + "(def-shell c [x: int] -> int (h 0))\n",
    "uncontracted_caller_payload": POS
        + "(def-shell g [p: Result[Pos, int]] -> int (post (> result 0)) "
          "(match p ((Success v) v) ((Error e) 1)))\n"
        + "(def-shell c [x: int] -> int (g (ok 0)))\n",
}
# The explicit-pre twin, which the verifier already reports (control).
CONTROL = ("(def-shell h2 [n: int] -> int (pre (> n 0)) (post (> result 0)) n)\n" + APPH
           + "(def-shell top [x: int] -> int (post true) (apph h2))\n")


def _verify_json(tmp, src):
    (tmp / "m.llmll").write_text(src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", "m.llmll"], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r, json.loads(r.stdout)


def test_refined_param_unchecked_control(tmp_path):
    _, d = _verify_json(tmp_path, CONTROL)
    assert d["all_proved"] is False, d
    assert d["call_pre_unchecked"], d


@pytest.mark.parametrize("case", sorted(CASES))
def test_refined_param_unchecked_not_all_proved(tmp_path, case):
    _, d = _verify_json(tmp_path, CASES[case])
    assert d["all_proved"] is False, d
    assert d["call_pre_unchecked"], d
