"""SCRUT-SEEDED-ALIAS-1 adversary (step 3): a two-hop let alias chain.

Kills the mutant that records an alias's immediate right side instead of its
free root (`Map.insert y (Just x)` for `Map.insert y (root env' x)` in
`rematchedSumParams`): `z -> y -> s` then counts one match on `y` and one on
`s`, so `s` is not rematched, gets no value binder, and the SAFE cell is
REFUTED. The existing sa_* cells use one-hop aliases only and pass the mutant.
Gated on LLMLL_BIN.
"""

import os
import shlex
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

BT = "(type Bt (| Ap int) (| Mu int) (| Oc))\n"
FS = "(def-shell f [s: Bt] -> int (post (>= result 0)) "
CHAIN = {
    "sa_chain": (BT + FS + "(let [[y s] [z y]] (match z ((Mu a) (match y ((Mu b) (if (= a b) 0 (- 0 1))) (_ (- 0 1)))) (_ 0))))", "SAFE"),
    "sa_chain_flip": (BT + FS + "(let [[y s] [z y]] (match z ((Mu a) (match y ((Mu b) (if (= a b) (- 0 1) 0)) (_ (- 0 1)))) (_ 0))))", "REFUTED"),
    "sa_chain_nested": (BT + FS + "(let [[y s]] (match y ((Mu a) (let [[z y]] (match z ((Mu b) (if (= a b) 0 (- 0 1))) (_ (- 0 1))))) (_ 0))))", "SAFE"),
}
CHECK = '(check "f" (for-all [s: Bt] (>= (f s) 0)))\n'


def _run(tmp_path: Path, name: str, cmd: str, extra: str = ""):
    p = tmp_path / f"{name}.llmll"
    p.write_text(CHAIN[name][0] + "\n" + extra)
    r = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + [cmd, p.name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=300)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", sorted(CHAIN))
def test_sa_chain_alias_verify(tmp_path, name):
    code, out = _run(tmp_path, name, "verify")
    assert "SOLVER ERROR" not in out, out
    if CHAIN[name][1] == "SAFE":
        assert code == 0 and "— SAFE" in out, out
        for bad in ("REFUTED", "W-BODY-FALLBACK", "W-FQ-FREEVAR", "assumed, not proved"):
            assert bad not in out, (bad, out)
    else:
        assert code == 1 and "— REFUTED" in out, out


@pytest.mark.parametrize("name", sorted(CHAIN))
def test_sa_chain_alias_pbt(tmp_path, name):
    code, out = _run(tmp_path, name, "test", extra=CHECK)
    assert "1 properties" in out, out
    assert (code == 0) == (CHAIN[name][1] == "SAFE"), out
