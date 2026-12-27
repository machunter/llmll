"""VERDICT-FIXES-1, soundness adversary over the whole branch (step 5, attempt 2).

Each test kills a mutant of the branch diff that every other suite lets live.
They pin the readers of the payload mark (PAYLOAD-FACT-DROP-1) that no cell
reached. Needs LLMLL_BIN, liquid-fixpoint and z3.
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

S4 = "(type S4 (where [s: int] (< s 4)))\n"


def _llmll(cwd, *args):
    p = subprocess.run([*shlex.split(os.environ["LLMLL_BIN"]), *args], cwd=cwd,
                       capture_output=True, text=True, timeout=120)
    return p.returncode, p.stdout + p.stderr


def _verify(cwd, src):
    (cwd / "p.llmll").write_text(src)
    return _llmll(cwd, "verify", "p.llmll")


def test_br_m6_a_refute_only_call_pre_that_needs_the_payload_fact_does_not_refute(tmp_path):
    """The constant divisor -2 makes the call-pre a refute-only copy of its prefix
    `a >= 1`. `mk` returns 3, declared `>= 1`, and has no post: the prefix fails
    only without that fact. (AbstractionVerdict, `silent`: the payload disjunct.)"""
    src = ("(type P1 (where [s: int] (>= s 1)))\n"
           "(def-shell mk [n: int] -> Result[P1, string] (ok 3))\n"
           "(def-shell ff [a: int x: int y: int] -> int"
           " (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)\n"
           "(def-shell u1 [n: int] -> int (post (> result 0))"
           " (match (mk n) ((Success c) (ff c 7 (- 0 2))) ((Error e) 1)))\n")
    rc, out = _verify(tmp_path, src)
    assert rc == 0 and "REFUTED" not in out and "assumed, not proved: u1" in out, out


def test_br_m6_control_a_refute_only_call_pre_that_is_false_still_refutes(tmp_path):
    """The twin passes 0, whatever the payload is."""
    src = ("(type P1 (where [s: int] (>= s 1)))\n"
           "(def-shell mk [n: int] -> Result[P1, string] (ok 3))\n"
           "(def-shell ff [a: int x: int y: int] -> int"
           " (pre (and (>= a 1) (or (< y 1) (> (/ x y) 0)))) (post (> result 0)) 1)\n"
           "(def-shell u1 [n: int] -> int (post (> result 0))"
           " (match (mk n) ((Success c) (ff 0 7 (- 0 2))) ((Error e) 1)))\n")
    rc, out = _verify(tmp_path, src)
    assert rc == 1 and "REFUTED (liquid-fixpoint): u1" in out, out


def test_br_m8_an_if_whose_else_value_holds_the_refinement_is_marked(tmp_path):
    """`w` is `x` or `y`; only the type of `y` has the refinement, and the arm uses
    `k` only when `w` is `y`. (FixpointEmit.declOf, the `FQIte` choice.)"""
    for cond, arm in (("(if b x y)", "(if b 0 k)"), ("(if b y x)", "(if b k 0)")):
        src = S4 + ("(def-shell c [r: Result[Result[int, string], string]"
                    " q: Result[Result[S4, string], string] b: bool] -> int (post (< result 4))"
                    " (match r ((Success x) (match q ((Success y) (let [[w %s]]"
                    " (match w ((Success k) %s) ((Error e) 0)))) ((Error e) 0))) ((Error e) 0)))\n"
                    % (cond, arm))
        rc, out = _verify(tmp_path, src)
        assert rc == 0 and "abstraction fallback: c (payload-fact:q)" in out, out


def test_br_m10_patch_names_the_payload_fact_in_its_refusal(tmp_path):
    """`patch --require-proof` has its own text for the payload construct; the generic
    one reads "two calls to 'payload-fact:mk'". (PatchApply.notProvedMessage.)"""
    (tmp_path / "t.llmll").write_text(
        S4 + "(def-shell mk [n: int] -> Result[S4, string] (ok 3))\n"
        "(def-shell c [n: int] -> int (post (< result 4))"
        " (match (mk n) ((Success k) k) ((Error e) 0)))\n")
    rc, out = _llmll(tmp_path, "build", "t.llmll", "--emit", "-o", "em")
    assert rc == 0, out
    ast = json.loads((tmp_path / "em" / "t.ast.json").read_text())
    i = next(i for i, s in enumerate(ast["statements"]) if s.get("name") == "c")
    ptr, fill = f"/statements/{i}/body", ast["statements"][i]["body"]
    ast["statements"][i]["body"] = {"kind": "hole-named", "name": "impl"}
    (tmp_path / "t.ast.json").write_text(json.dumps(ast))
    rc, out = _llmll(tmp_path, "--json", "checkout", "t.ast.json", ptr)
    assert rc == 0, out
    (tmp_path / "q.json").write_text(json.dumps(
        {"token": json.loads(out)["token"], "patch": [{"op": "replace", "path": ptr, "value": fill}]}))
    rc, out = _llmll(tmp_path, "patch", "--require-proof", "t.ast.json", "q.json")
    assert rc == 1 and "PatchNotProved" in out, out
    assert "may break a refinement that the type of 'mk' declares inside a payload" in out, out
    assert "two calls to" not in out, out
