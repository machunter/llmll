"""aoc-sound1 step-10 adversary (second pass, adv10b).

ADV10B-MENTION-NESTED (MEDIUM, test gap): mutant M5 of the step-10 EOp fold
('mentionsName' reads only direct operands: `_ -> False` in place of
`_ -> any (mentionsName n) (subExprs e)`) survives every adopted cell
(test_adv9s1_json_param_opname.py, test_adv10s1_eop_binder_operand.py,
test_adv10s1_json_op_unary_builtin.py: 27 passed on the mutant) and gives a
false ✅: the let binder `and` nested under `(not (not and))` is resolved to
the PARAMETER `and` (true by the pre) once the fold deletes the name from the
renaming env, while the run reads the let binder (false). The adopted
ADV10S1-MENTION cells only put the binder as a DIRECT operand.

ADV10B-FIRST-PARAM (HIGH, pre-existing on v0.49.0, false refutation): a
function-typed parameter named `first` (or `second`) applied as a head is an
uninterpreted callee for the verifier (refuted: some function value violates
the post), but codegen emits the builtin `fst`/`snd` for that head
('CodegenHs.emitApp "first"', and 'buildRenameMap' does not rename `first`
because it is not a reserved Haskell name), so no run can violate the post.

ADV10B-JSON-FN-OPSYM (LOW, pre-existing): the JSON loader's operator-symbol
refusal exempts function names (`what /= "function"`); a top-level function
named `==` is admitted, a call `{"kind":"app","fn":"=="}` is read as the
builtin equality and verifies ✅, and the program does not build.

Adopted by aoc-sound1 step 11, which fixes all three. Codegen now calls a
binder whatever its spelling, in a body and in a clause. The cells after the
adopted ones replay the other spellings that were emitted as the builtin
(`pair`, `sha1`, `runtime-error`, the local binders, and the operations
'Contracts.guardClause' guards in a clause), with a control for the real
builtins. The per-name sweep is in Spec.hs ("ADV10B-FIRST-PARAM").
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

# name -> (params, pre, let value, body with the binder NESTED in an operand, post, run arg)
NESTED = {
    "and": ("[and: bool]", "and", "false", "(and (not (not and)) true)", "(= result true)", "true"),
    "or": ("[or: bool]", "(not or)", "true", "(or (not (not or)) false)", "(= result false)", "false"),
    "not": ("[not: bool]", "(not not)", "true", "(not (and not true))", "(= result true)", "false"),
}


def _src(name):
    params, pre, val, body, post, _ = NESTED[name]
    return ("(def-shell a %s -> bool (pre %s) (post %s) (let [[%s %s]] %s))\n"
            % (params, pre, post, name, val, body))


def _verify(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return json.loads(r.stdout)


def _run(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "run", f], cwd=tmp_path, input="\n",
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", sorted(NESTED))
def test_adv10b_eop_nested_mention_not_verified(tmp_path, name):
    (tmp_path / "p.llmll").write_text(_src(name))
    d = _verify(tmp_path, "p.llmll")
    assert d.get("all_proved") is not True, d
    refuted = d.get("solver_verdict") == "refuted"
    assert "a" not in (d.get("body_faithful") or []) or refuted, d


@pytest.mark.parametrize("name", sorted(NESTED))
def test_adv10b_eop_nested_mention_replay(tmp_path, name):
    arg = NESTED[name][5]
    (tmp_path / "m.llmll").write_text(IMPORT + _src(name)
                                      + MAIN.replace("{call}", "(if (a %s) 1 0)" % arg))
    _, out = _run(tmp_path, "m.llmll")
    assert "Postcondition violated in a" in out, out


FIRST_SRC = ("(def-shell a [{n}: (fn [(int, int)] -> int)] -> int "
             "(post (= result {v})) ({n} (pair 1 2)))\n")


@pytest.mark.parametrize("name,val", [("first", 1), ("second", 2)])
def test_adv10b_first_param_refutation_replays(tmp_path, name, val):
    # A refutation must replay: if verify refutes 'a', the build must be able
    # to violate the post. Fails on v0.49.0 and on step 10 (codegen emits
    # fst/snd and the run satisfies the post for every function value).
    src = FIRST_SRC.format(n=name, v=val)
    (tmp_path / "p.llmll").write_text(src)
    d = _verify(tmp_path, "p.llmll")
    if d.get("solver_verdict") != "refuted":
        return
    (tmp_path / "m.llmll").write_text(
        IMPORT + src + MAIN.replace("{call}", "(a (fn [q: (int, int)] 9))"))
    _, out = _run(tmp_path, "m.llmll")
    assert "Postcondition violated in a" in out, ("false refutation", d, out)


def test_adv10b_json_function_named_opsym_not_verified(tmp_path):
    # LOW: a JSON function named `==` must be refused (as a binder is) or at
    # least not verify a caller through the builtin reading.
    BOOL = {"kind": "primitive", "name": "bool"}
    prog = {"llmll_version": "0.49.0", "schemaVersion": "0.16.0", "statements": [
        {"kind": "def-shell", "name": "==", "return_type": BOOL,
         "params": [{"name": "b", "param_type": BOOL}, {"name": "c", "param_type": BOOL}],
         "body": {"kind": "lit-bool", "value": True}},
        {"kind": "def-shell", "name": "a", "params": [], "return_type": BOOL,
         "post": {"kind": "op", "op": "=", "args": [{"kind": "var", "name": "result"},
                                                     {"kind": "lit-bool", "value": False}]},
         "body": {"kind": "app", "fn": "==", "args": [{"kind": "lit-bool", "value": True},
                                                      {"kind": "lit-bool", "value": False}]}}]}
    (tmp_path / "p.json").write_text(json.dumps(prog))
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", "p.json"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert '"all_proved":true' not in r.stdout.replace(" ", ""), r.stdout
    # step 11: the loader refuses the name
    assert r.returncode != 0 and "is an operator symbol" in r.stdout + r.stderr, r.stdout + r.stderr


@pytest.mark.parametrize("kind", ["def", "def-shell", "def-invariant"])
@pytest.mark.parametrize("op", ["==", "/=", "^", "**", "\u2265", "\u2264", "\u2260"])
def test_adv10b_json_function_opsym_refused(tmp_path, op, kind):
    # every operator spelling `builtin-redefinition` does not know, in every
    # statement kind that names a function (the default grammar has no letrec)
    INT = {"kind": "primitive", "name": "int"}
    st = {"kind": kind, "name": op, "body": {"kind": "lit-bool", "value": True}}
    if kind == "def-invariant":
        st["param"] = {"name": "x", "param_type": INT}
    else:
        st["params"] = [{"name": "x", "param_type": INT}]
        st["return_type"] = {"kind": "primitive", "name": "bool"}

    def check(name):
        st["name"] = name
        (tmp_path / "p.json").write_text(json.dumps(
            {"llmll_version": "0.49.0", "schemaVersion": "0.16.0", "statements": [st]}))
        r = subprocess.run([os.environ["LLMLL_BIN"], "check", "p.json"], cwd=tmp_path,
                           capture_output=True, text=True, timeout=TIMEOUT_S)
        return r.returncode, r.stdout + r.stderr
    rc, out = check(op)
    assert rc != 0 and "is an operator symbol" in out, out
    # twin: the same statement with an ordinary name is not refused for its name
    assert "is an operator symbol" not in check("okname")[1]


@pytest.mark.parametrize("op", ["==", "/=", "^", "**", "\u2265", "\u2264", "\u2260"])
def test_adv10b_sexpr_function_opsym_refused(tmp_path, op):
    # control: the S-expression parser has always refused these
    (tmp_path / "p.llmll").write_text("(def-shell %s [x: int] -> int x)\n" % op)
    r = subprocess.run([os.environ["LLMLL_BIN"], "check", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode != 0, r.stdout + r.stderr


def _as_json(tmp_path, sexpr, name):
    """`sexpr` as JSON-AST, with the placeholder binder zzp renamed to `name`."""
    (tmp_path / "s.llmll").write_text(sexpr)
    r = subprocess.run([os.environ["LLMLL_BIN"], "build", "s.llmll", "--emit"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode == 0, r.stdout + r.stderr
    t = (tmp_path / "generated" / "s" / "s.ast.json").read_text()
    assert '"zzp"' in t
    (tmp_path / "m.json").write_text(t.replace('"zzp"', json.dumps(name)))
    return "m.json"


# name -> (parameter type, call, a lambda that breaks the post)
SPELLED = {
    "first": ("(fn [(int, int)] -> int)", "(zzp (pair 1 2))", "(fn [q: (int, int)] 9)"),
    "pair": ("(fn [int int] -> int)", "(zzp 1 2)", "(fn [p: int q: int] 9)"),
    "sha1": ("(fn [int] -> int)", "(zzp 1)", "(fn [p: int] 9)"),
    "runtime-error": ("(fn [string] -> int)", "(zzp \"no\")", "(fn [p: string] 9)"),
}
SPELLED_SRC = "(def-shell a [zzp: {ty}] -> int (post (= result 1)) {call})\n"


@pytest.mark.parametrize("front", ["json", "sexpr"])
@pytest.mark.parametrize("name", sorted(SPELLED))
def test_adv10b_spelled_param_is_called(tmp_path, name, front):
    """The verifier refutes (some function value breaks the post) and the run
    agrees: it calls the parameter, so the value 9 breaks the post and the
    value 1 does not. `pair` is a reserved word in the S-expression form."""
    if front == "sexpr" and name == "pair":
        (tmp_path / "p.llmll").write_text("(def-shell a [pair: (fn [int int] -> int)] -> int 1)\n")
        r = subprocess.run([os.environ["LLMLL_BIN"], "check", "p.llmll"], cwd=tmp_path,
                           capture_output=True, text=True, timeout=TIMEOUT_S)
        assert r.returncode != 0 and "reserved word" in r.stdout + r.stderr, r.stdout + r.stderr
        return
    ty, call, lam = SPELLED[name]

    def put(src):
        if front == "json":
            return _as_json(tmp_path, src, name)
        (tmp_path / "m.llmll").write_text(src.replace("zzp", name))
        return "m.llmll"
    src = SPELLED_SRC.format(ty=ty, call=call)
    d = _verify(tmp_path, put(src))
    assert d.get("solver_verdict") == "refuted", d
    _, out = _run(tmp_path, put(IMPORT + src + MAIN.replace("{call}", "(a %s)" % lam)))
    assert "Postcondition violated in a" in out, out
    rc, out = _run(tmp_path, put(IMPORT + src
                                 + MAIN.replace("{call}", "(a %s)" % lam.replace("9)", "1)"))))
    assert rc == 0 and out.strip() == "x", (rc, out)


# The same head held by a local binder: a let, a match payload, a lambda parameter.
LOCAL = {
    "let": "(def-shell a [g: (fn [(int, int)] -> int)] -> int (post (= result {v})) "
           "(let [[{n} g]] ({n} (pair 1 2))))\n",
    "match": "(def-shell a [g: (fn [(int, int)] -> int)] -> int (post (= result {v})) "
             "(match (w g) ((Success {n}) ({n} (pair 1 2))) ((Error e) {v})))\n"
             "(def-shell w [g: (fn [(int, int)] -> int)] -> Result[(fn [(int, int)] -> int), int] (ok g))\n",
    "lambda": "(def-shell a [g: (fn [(int, int)] -> int)] -> int (post (= result {v})) "
              "(ap (fn [{n}: (fn [(int, int)] -> int)] ({n} (pair 1 2))) g))\n"
              "(def-shell ap [h: (fn [(fn [(int, int)] -> int)] -> int) g: (fn [(int, int)] -> int)] -> int (h g))\n",
}


@pytest.mark.parametrize("name,val", [("first", 1), ("second", 2)])
@pytest.mark.parametrize("kind", sorted(LOCAL))
def test_adv10b_spelled_local_is_called(tmp_path, kind, name, val):
    # `val` is the builtin's answer, so only a call of the binder breaks the post
    src = LOCAL[kind].format(n=name, v=val)
    (tmp_path / "p.llmll").write_text(src)
    assert _verify(tmp_path, "p.llmll").get("all_proved") is not True
    (tmp_path / "m.llmll").write_text(
        IMPORT + src + MAIN.replace("{call}", "(a (fn [q: (int, int)] 9))"))
    _, out = _run(tmp_path, "m.llmll")
    assert "Postcondition violated in a" in out, out


# A clause that calls a parameter spelled like a guarded builtin
# ('Contracts.clauseGuardedOps'). Before step 11 the run-time check called the
# builtin's guarded helper, so the first group stopped a run whose clause
# holds and the others did not build.
CLAUSE_OPS = {
    "mod": ("[int int]", "7 5"), "unwrap": ("[int]", "7"),
    "bit-and": ("[int int]", "1 2"), "bit-or": ("[int int]", "1 2"),
    "bit-xor": ("[int int]", "1 1"), "bit-shl": ("[int int]", "1 2"),
    "bit-shr": ("[int int]", "1 2"), "string-code-at": ("[string int]", "\"a\" 0"),
    "string-from-code": ("[int]", "65"),
}


def _clause_fns(where):
    out = []
    for k, (op, (ty, args)) in enumerate(sorted(CLAUSE_OPS.items())):
        out.append("(def-shell c%d [%s: (fn %s -> int)] -> int (%s (= (%s %s) 900)) 1)\n"
                   % (k, op, ty, where, op, args))
    return "".join(out)


def _clause_calls(value):
    call = "0"
    for k, (_, (ty, _a)) in enumerate(sorted(CLAUSE_OPS.items())):
        ps = " ".join("p%d: %s" % (j, t) for j, t in enumerate(ty.strip("[]").split()))
        call = "(+ (c%d (fn [%s] %d)) %s)" % (k, ps, value, call)
    return call


@pytest.mark.parametrize("where", ["pre", "post"])
def test_adv10b_clause_calls_the_parameter(tmp_path, where):
    src = _clause_fns(where)
    (tmp_path / "p.llmll").write_text(src)
    assert _verify(tmp_path, "p.llmll").get("all_proved") is not True
    (tmp_path / "m.llmll").write_text(IMPORT + src + MAIN.replace("{call}", _clause_calls(900)))
    rc, out = _run(tmp_path, "m.llmll")
    assert rc == 0 and out.strip() == "x", (rc, out)
    # must-fail twin: a value that breaks the clause
    (tmp_path / "m.llmll").write_text(IMPORT + src + MAIN.replace("{call}", _clause_calls(3)))
    _, out = _run(tmp_path, "m.llmll")
    word = "Precondition" if where == "pre" else "Postcondition"
    assert word + " violated in c" in out, out


def test_adv10b_real_builtins_unchanged(tmp_path):
    """Control: with no binder of the name, `first` and `second` are still
    fst and snd, also beside a function whose parameter takes the name, and
    they verify. A guarded `mod` in a clause still names its zero divisor."""
    src = ("(def-shell f [p: (int, int)] -> int (post (= result (first p))) (first p))\n"
           "(def-shell s [p: (int, int)] -> int (post (= result (second p))) (second p))\n"
           "(def-shell g [first: int second: int] -> int (post (= result first)) first)\n")
    (tmp_path / "p.llmll").write_text(src)
    d = _verify(tmp_path, "p.llmll")
    assert d.get("all_proved") is True and sorted(d.get("body_faithful") or []) == ["f", "g", "s"], d
    (tmp_path / "m.llmll").write_text(
        IMPORT + src + MAIN.replace("{call}", "(if (= (f (pair 3 4)) 3) (s (pair 3 4)) 0)"))
    rc, out = _run(tmp_path, "m.llmll")
    assert rc == 0 and out.strip() == "x", (rc, out)
    r = subprocess.run([os.environ["LLMLL_BIN"], "build", "--emit-only", "m.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode == 0, r.stdout + r.stderr
    lib = (tmp_path / "generated" / "m" / "src" / "Lib.hs").read_text()
    assert "(fst p)" in lib and "(snd p)" in lib, lib[-3000:]
    (tmp_path / "z.llmll").write_text(
        IMPORT + "(def-shell a [x: int] -> int (post (= (mod 7 x) 0)) x)\n"
        + MAIN.replace("{call}", "(a 0)"))
    _, out = _run(tmp_path, "z.llmll")
    assert "Postcondition of a is undefined: mod" in out, out
