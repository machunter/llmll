"""aoc-sound1 step-10 adversary: the EOp fold's binder deletion.

Step 10 translates an operator node (`EOp`) whose name a binder holds
(a let binder in the renaming env, a parameter in the contract env) with that
name removed from both maps, so the node is read as the builtin. The removal
is exact only when no operand mentions the name ('mentionsName' falls back
otherwise).

* ADV10S1-MENTION (MEDIUM, new, test gap): mutant M-B (drop the
  'mentionsName' test, always delete) gives a false ✅: the let binder `and`
  operand is then resolved to the PARAMETER `and` (true by the pre), while
  the run reads the let binder (false). No adopted cell notices.
* ADV10S1-OPMOD-LET (LOW, new, test gap): mutant M-E (delete the name from
  the contract env only, keep the let binder in the renaming env) turns the
  JSON `op mod` beside a let binder `mod` from ✅ to fallback. The adopted
  OP-MOD cell only has a PARAMETER `mod`.

Step 12 (operator amendment 7) refuses the class at check: a function-typed or
applied binder may not take a builtin's name (`builtin-redefinition`). The
let binder `mod` of that cell is function-typed, so it is now refused. The
MENTION binders are bool values that no application names, and stay legal.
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

# name -> (params, pre, let value, body, post); the run violates each post,
# the mutant reads the operand as the parameter and verifies it.
SHADOW = {
    "and": ("[and: bool]", "and", "false", "(and and true)", "(= result true)"),
    "or": ("[or: bool]", "(not or)", "true", "(or or false)", "(= result false)"),
    "not": ("[not: bool]", "(not not)", "true", "(not not)", "(= result true)"),
}

MAIN = ("(def-shell ini [] -> (int, Command) (pair {call} (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int input: string r: Response] -> (int, Command) "
        "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        "(def-shell fin [s: int] -> bool (post true) true)\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")


def _src(name):
    params, pre, val, body, post = SHADOW[name]
    return ("(def-shell a %s -> bool (pre %s) (post %s) (let [[%s %s]] %s))\n"
            % (params, pre, post, name, val, body))


def _verify(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return json.loads(r.stdout)


def _not_verified(d):
    assert d.get("all_proved") is not True, d
    refuted = d.get("solver_verdict") == "refuted" and any(
        x.get("kind") == "lh-unsafe" and "'a'" in (x.get("message") or "")
        for x in d.get("diagnostics") or [])
    assert "a" not in (d.get("body_faithful") or []) or refuted, d


@pytest.mark.parametrize("name", sorted(SHADOW))
def test_adv10s1_eop_operand_binder_not_verified(tmp_path, name):
    (tmp_path / "p.llmll").write_text(_src(name))
    _not_verified(_verify(tmp_path, "p.llmll"))


@pytest.mark.parametrize("name", sorted(SHADOW))
def test_adv10s1_eop_operand_binder_replay(tmp_path, name):
    # the fact the cell above rests on: the run reads the let binder
    params, pre, _, _, _ = SHADOW[name]
    arg = {"and": "true", "or": "false", "not": "false"}[name]
    src = ("(import wasi.io (capability stdout))\n" + _src(name)
           + MAIN.replace("{call}", "(if (a %s) 1 0)" % arg))
    (tmp_path / "m.llmll").write_text(src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "run", "m.llmll"], cwd=tmp_path, input="\n",
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert "Postcondition violated in a" in r.stdout + r.stderr, r.stdout + r.stderr


def test_adv10s1_json_op_mod_beside_let_verified(tmp_path, assert_binder_refused):
    # ADV9S1-JSON-OP-MOD, let-binder twin: a JSON operator node `mod` beside a
    # function-typed let binder `mod`. ✅ before step 12; the binder is refused
    # now, in both front ends (the JSON form is renamed from `zzp`).
    lib = ("(def-shell mkm [u: int] -> (fn [int int] -> int) (fn [x: int y: int] -1))\n"
           "(def-shell a [x: int] -> int (post (>= result 0)) "
           "(let [[zzp (mkm 0)]] (* x 5)))\n")
    for fname, src in (("s.llmll", lib),
                       ("r.llmll", "(import wasi.io (capability stdout))\n" + lib
                        + MAIN.replace("{call}", "(a -7)"))):
        (tmp_path / fname).write_text(src)
        r = subprocess.run([os.environ["LLMLL_BIN"], "build", fname, "--emit"], cwd=tmp_path,
                           capture_output=True, text=True, timeout=TIMEOUT_S)
        assert r.returncode == 0, r.stdout + r.stderr
        stem = fname[:-6]
        t = (tmp_path / "generated" / stem / (stem + ".ast.json")).read_text()
        assert t.count('"op": "*"') == 1, t
        assert '"zzp"' in t
        (tmp_path / (stem + ".json")).write_text(
            t.replace('"op": "*"', '"op": "mod"').replace('"zzp"', '"mod"'))
        (tmp_path / fname).write_text(src.replace("zzp", "mod"))
        assert_binder_refused(tmp_path, stem + ".json", "mod")
        assert_binder_refused(tmp_path, fname, "mod")
