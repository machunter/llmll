"""aoc-sound1 step-9 adversary: JSON-AST twins of F8-PARAM-MOD.

ADV9S1-JSON-BOOLOP (CRITICAL, pre-existing on v0.49.0, inside step 9's class).
The S-expression parser makes `(not ...)`, `(and ...)` and `(or ...)` an
'EOp', and codegen emits the operator, so a parameter spelled `not` is never
called. The JSON-AST front end has no such rule: `{"kind": "app", "fn": "not"}`
is an 'EApp', codegen emits a call of the parameter (`not_u1 True`), and
'bodyToPredM' still reads the head as the builtin operator (the callee arm's
exclusion list skips `not`/`and`/`or`, and the `not`/`and`/`or` arms carry no
binder test). The program verifies and the run violates its post.

The programs are written in S-expression form with a placeholder parameter
name, emitted with `build --emit`, and renamed in the JSON-AST, because the
S-expression form cannot express the call.

ADV9S1-JSON-OPSYM (LOW, pre-existing): the JSON front end admits a parameter
named `*`, `+`, `-` or `>=`, which the S-expression parser refuses (the step-9
control cells). Such a program verifies ✅ through the builtin reading and
its generated Haskell does not build (`a * x = ...` defines an operator).

Step 12 (operator amendment 7) refuses the class at check: a function-typed or
applied binder may not take a builtin's name (`builtin-redefinition`). Every
program with a function-typed parameter `not`, `and`, `or` or `mod` is now
refused, in both front ends; the operator-symbol cells are unchanged.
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

MAIN = ("(def-shell ini [] -> (int, Command) (pair {call} (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int input: string r: Response] -> (int, Command) "
        "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        "(def-shell fin [s: int] -> bool (post true) true)\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")

IMPORT = "(import wasi.io (capability stdout))\n"

# name -> (param type, body call with placeholder zzp, a lambda making the post false at run time)
BOOLOP = {
    "not": ("(fn [bool] -> bool)", "(zzp true)", "(fn [p: bool] true)"),
    "and": ("(fn [bool bool] -> bool)", "(zzp true false)", "(fn [p: bool q: bool] true)"),
    "or": ("(fn [bool bool] -> bool)", "(zzp false false)", "(fn [p: bool q: bool] true)"),
}

SHAPES = {
    # the builtin reading gives result = false; the parameter can return true
    "body": "(def-shell a [zzp: {ty}] -> bool (post (= result false)) {call})\n",
    # the builtin reading makes the then-arm dead
    "if_guard": "(def-shell a [zzp: {ty}] -> int (post (= result 1)) (if {call} 0 1))\n",
}


def _json_program(tmp_path, name, sexpr):
    """Emit `sexpr` as JSON-AST and rename the placeholder parameter zzp to `name`."""
    (tmp_path / "s.llmll").write_text(sexpr)
    r = subprocess.run([os.environ["LLMLL_BIN"], "build", "s.llmll", "--emit"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode == 0, r.stdout + r.stderr
    t = (tmp_path / "generated" / "s" / "s.ast.json").read_text()
    assert '"zzp"' in t
    (tmp_path / "prog.json").write_text(t.replace('"zzp"', json.dumps(name)))
    return "prog.json"


@pytest.mark.parametrize("shape", sorted(SHAPES))
@pytest.mark.parametrize("name", sorted(BOOLOP))
def test_adv9s1_json_param_boolop_not_verified(tmp_path, name, shape, assert_binder_refused):
    ty, call, _ = BOOLOP[name]
    f = _json_program(tmp_path, name, SHAPES[shape].format(ty=ty, call=call))
    assert_binder_refused(tmp_path, f, name)


@pytest.mark.parametrize("name", sorted(BOOLOP))
def test_adv9s1_json_param_boolop_replay(tmp_path, name, assert_binder_refused):
    ty, call, lam = BOOLOP[name]
    src = (IMPORT + SHAPES["body"].format(ty=ty, call=call)
           + MAIN.replace("{call}", "(if (a %s) 1 0)" % lam))
    assert_binder_refused(tmp_path, _json_program(tmp_path, name, src), name)


@pytest.mark.parametrize("name", sorted(BOOLOP))
def test_adv9s1_sexpr_boolop_control_verified(tmp_path, name, assert_binder_refused):
    # the S-expression call is an operator node, but the parameter is
    # function-typed, which is enough for the refusal
    ty, call, _ = BOOLOP[name]
    src = SHAPES["body"].format(ty=ty, call=call).replace("zzp", name)
    (tmp_path / "m.llmll").write_text(src)
    assert_binder_refused(tmp_path, "m.llmll", name)


@pytest.mark.parametrize("op", ["*", "+", "-", ">="])
def test_adv9s1_json_opsym_param_refused(tmp_path, op):
    # ADV9S1-JSON-OPSYM (LOW): the JSON front end must refuse what the
    # S-expression parser refuses (test_adv8s1_param_opname_refused).
    ty = "(fn [int int] -> bool)" if op == ">=" else "(fn [int int] -> int)"
    ret = "bool" if op == ">=" else "int"
    post = "(= result true)" if op == ">=" else "(= result 0)"
    body = "(zzp 1 0)" if op == ">=" else "(zzp x 0)"
    if op in ("+", "-"):
        post = "(= result x)"
    f = _json_program(tmp_path, op, "(def-shell a [zzp: %s x: int] -> %s (post %s) %s)\n"
                      % (ty, ret, post, body))
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode != 0 and '"all_proved":true' not in r.stdout.replace(" ", ""), \
        r.stdout + r.stderr


def test_adv9s1_json_op_mod_beside_param_verified(tmp_path, assert_binder_refused):
    # ADV9S1-JSON-OP-MOD (aoc-sound1 step 10): a JSON operator node `mod` is
    # the builtin whatever binders are in scope, but the parameter `mod` beside
    # it is function-typed, so the program is refused (✅ before step 12).
    # The program is written with a `*` operator node and renamed.
    src = ("(def-shell a [zzp: (fn [int int] -> int) x: int] -> int "
           "(post (>= result 0)) (* x 5))\n")
    f = _json_program(tmp_path, "mod", src)
    t = (tmp_path / f).read_text()
    assert t.count('"op": "*"') == 1, t
    (tmp_path / f).write_text(t.replace('"op": "*"', '"op": "mod"'))
    assert_binder_refused(tmp_path, f, "mod")
    main_src = (IMPORT + src + MAIN.replace("{call}", "(a (fn [p: int q: int] -5) 7)"))
    f2 = _json_program(tmp_path, "mod", main_src)
    t2 = (tmp_path / f2).read_text()
    assert t2.count('"op": "*"') == 1, t2
    (tmp_path / f2).write_text(t2.replace('"op": "*"', '"op": "mod"'))
    assert_binder_refused(tmp_path, f2, "mod")
