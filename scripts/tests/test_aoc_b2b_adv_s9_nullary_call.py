"""AoC B2b step 9 full adversary (attempt 1, snapshot 2d65f7eb), finding
L4 (LOW, fails closed, pre-existing on v0.46.1): a zero-argument call `(K)`
to an uppercase FUNCTION in a contract prints as the constructor symbol
`ctor_k`, and liquid-fixpoint stops ("The sort func(0 ...) is not numeric").
'markCtorRefs' encodes a constructor reference as `EApp c []`, the same term
as a zero-argument call, so the printers cannot tell them apart; plan D8 says
an uppercase head that is not a constructor goes to its ordinary path.

Expected after a fix: no SOLVER ERROR (the call is a callee, or the contract
falls back with a named cause). xfail(strict) until then.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import subprocess

import pytest

LLMLL_BIN = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL_BIN, reason="LLMLL_BIN not set")

SRC = ("(def-shell K [] -> int (post (= result 5)) 5)\n"
       "(def-shell g [n: int] -> int (post (= result (K))) (K))\n")


@pytest.mark.xfail(strict=True, reason="L4: zero-arity uppercase call printed as a constructor")
def test_adv9_nullary_upper_call_in_contract_no_solver_error(tmp_path):
    (tmp_path / "k.llmll").write_text(SRC)
    r = subprocess.run([LLMLL_BIN, "verify", "k.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=300)
    assert "SOLVER ERROR" not in r.stdout + r.stderr, r.stdout + r.stderr
