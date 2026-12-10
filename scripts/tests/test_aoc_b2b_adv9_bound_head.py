"""AoC B2b adversary (step 9, branch attack), finding F1: BOUND-HEAD-COLLIDE.

UPPER-BINDER-VERIFY-1 (step 1) renames an uppercase application head that a
binder in scope holds to ``bound-head%<name>`` ('boundHeadTag', FixpointEmit
'markCtorRefsIn'), on the claim that "`%` cannot appear in a user name". The
S-expression lexer refuses `%`, but the JSON-AST front end does not
('ParserJSON.binderNameAs' refuses only `$`, `.` and `_bv_`). A JSON-AST
function literally named ``bound-head%G`` is a key of the contract
environment, so a local binder ``G`` applied as ``(G n)`` resolves to that
unrelated global function, and its post is assumed for the local call.

Witness (fixtures/aoc_b2b_adv9/bound_head_collide.ast.json, generated with
``llmll build --emit`` from bound_head_collide.src.llmll with ``boundzheadzG``
renamed to ``bound-head%G``):

    (def-shell idf [f: (fn [int] -> int)] -> (fn [int] -> int) (post true) f)
    (def-shell bound-head%G [k: int] -> int (post (= result 0)) 0)
    (def-shell user [f: (fn [int] -> int) n: int] -> int (post (= result 0))
      (let [[G (idf f)]] (G n)))

v0.46.1: SOLVER ERROR (nothing proved). This branch: `user` body-faithful and
`verified` in the sidecar, although ``user (fn [z] (+ z 1)) 0`` is 1 and every
assumed contract (idf's ``true``) holds. ``llmll test`` finds the
counterexample. The class is "an emitter-made spelling that a front end
accepts as a user name"; the other new spellings of the branch (``_bv_scrut_N``,
``q$tag``) are already refused by both front ends.

Either fix is accepted: the JSON front end refuses `%` in names (check error),
or the verifier never resolves a ``bound-head%`` head through the contract
environment (``user`` falls back). What is refused is ``user`` verified.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL_BIN = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL_BIN, reason="LLMLL_BIN not set")

FIX = Path(__file__).parent / "fixtures" / "aoc_b2b_adv9"
TIMEOUT_S = 300


def _run(cwd, *args):
    return subprocess.run([LLMLL_BIN, *args], cwd=cwd, capture_output=True,
                          text=True, timeout=TIMEOUT_S)


def _faithful(out):
    for line in out.splitlines():
        s = line.strip()
        if s.startswith("body-faithful:"):
            return [n.strip() for n in s.split(":", 1)[1].split(",")]
    return []


def _user_not_verified(tmp_path, name):
    r = _run(tmp_path, "verify", name)
    out = r.stdout + r.stderr
    assert "user" not in _faithful(out), out
    side = tmp_path / (name + ".verified.json")
    if side.exists():
        d = json.loads(side.read_text())
        lvl = (((d.get("user") or {}).get("post") or {}).get("display_level") or {}).get("level")
        assert lvl != "verified", (lvl, out)
    return out


def test_bound_head_collide_json_not_verified(tmp_path):
    shutil.copy(FIX / "bound_head_collide.ast.json", tmp_path / "bh.ast.json")
    _user_not_verified(tmp_path, "bh.ast.json")


def test_bound_head_collide_imported_json_not_verified(tmp_path):
    # The import twin: the colliding name lives in an imported JSON module,
    # opened into an S-expression entry.
    shutil.copy(FIX / "bound_head_collide_lib.ast.json", tmp_path / "gm.ast.json")
    _run(tmp_path, "verify", "gm.ast.json")
    (tmp_path / "ent.llmll").write_text(
        "(import gm)\n(open gm)\n"
        "(def-shell user [f: (fn [int] -> int) n: int] -> int (post (= result 0))\n"
        "  (let [[G (idf f)]] (G n)))\n")
    _user_not_verified(tmp_path, "ent.llmll")


def test_bound_head_collide_lowercase_twin_unchanged(tmp_path):
    # Control: the S-expression spelling of the same program (the global is
    # 'boundzheadzG') never verified 'user'; it must stay that way.
    shutil.copy(FIX / "bound_head_collide.src.llmll", tmp_path / "src.llmll")
    _user_not_verified(tmp_path, "src.llmll")


def test_bound_head_collide_runtime_refutes(tmp_path):
    # The run-time semantics the verifier must agree with: user is not 0.
    shutil.copy(FIX / "bound_head_collide.src.llmll", tmp_path / "src.llmll")
    r = _run(tmp_path, "test", "src.llmll")
    out = r.stdout + r.stderr
    assert r.returncode != 0 and "counterexample" in out, out
