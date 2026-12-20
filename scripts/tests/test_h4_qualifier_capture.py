"""H4: a qualified imported name is never captured by a local binder.

`BuildScope.stripModuleQualifiers` rewrites `lib.f` to `f` for code generation
and for `llmll test`. It had no scope, so a parameter, `let`, `match`, lambda,
`do` or `for-all` binder named `f` captured the call. The verifier read `lib.f`
as the import, so `verify` said SAFE and the run called the binder: a false
proof on v0.49.0. The rewrite now renames such a binder.

Every cell runs the program. Where a post is claimed, `verify` proves it and
the run prints the value the import gives, not the value the binder gives.
"""
import json
import os
import re
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None or shutil.which("stack") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint and stack")

# The library returns 5, 6, 7 and x; every binder below would give another value.
LIB = """(module lib
  (export f k h-x result Col Red Blue)
  (type Col (| Red int) (| Blue))
  (def-shell f [x: int] -> int (post (= result 5)) 5)
  (def-shell k [] -> int (post (= result 6)) 6)
  (def-shell h-x [x: int] -> int (post (= result 7)) 7)
  (def-shell result [x: int] -> int (post (= result x)) x))
"""

MAIN = """
(def-shell ini [] -> (int, Command) (pair 0 (wasi.io.stdout (string-concat "R=" (int-to-string {call})))))
(def-shell st [s: int input: string r: Response] -> (int, Command) (pair (+ s 1) (wasi.io.stdout "|")))
(def-shell fin [s: int] -> bool (post true) true)
(def-main :mode console :init (ini) :step st :done? fin)
"""
HEAD = "(import wasi.io (capability stdout))\n(import lib)\n"
NEG = "(fn [y: int] -1)"


def _llmll(cwd, *args, stdin=""):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, input=stdin,
                       capture_output=True, text=True, timeout=900)
    return r.returncode, r.stdout + r.stderr


def _proved(cwd, f):
    """The functions `verify` reports proved, or [] when the file is refuted."""
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=cwd,
                       capture_output=True, text=True, timeout=900)
    try:
        d = json.loads(r.stdout)
    except ValueError:
        raise AssertionError(r.stdout + r.stderr)
    assert d.get("solver_verdict") != "refuted" and r.returncode == 0, d
    return d["body_faithful"]


def _lib(cwd, name="lib.llmll", text=LIB):
    (cwd / name).parent.mkdir(exist_ok=True)
    (cwd / name).write_text(text)
    rc, out = _llmll(cwd, "verify", name)
    assert rc == 0, out


def _value(cwd, f):
    rc, out = _llmll(cwd, "run", f, stdin="a\n")
    got = re.search(r"R=(-?\d+)", out)
    assert rc == 0 and got, out
    return int(got[1])


# --- the witness programs, as written in the operator's report -----------------

W_LIB = """(module lib
  (export f)
  (def-shell f [x: int] -> int (post (>= result 0)) 5))
"""
W_M = """(module m
  (import wasi.io (capability stdout))
  (import lib)
  (def-shell g [f: (fn [int] -> int) x: int] -> int (post (>= result 0)) (lib.f x))
  (def-shell ini [] -> (int, Command) (pair (g (fn [y: int] -1) 3) (wasi.io.stdout "x")))
  (def-shell st [s: int input: string r: Response] -> (int, Command) (pair (+ s 1) (wasi.io.stdout "|")))
  (def-shell fin [s: int] -> bool (post true) true)
  (def-main :mode console :init (ini) :step st :done? fin))
"""
W_M2 = """(module m2
  (import lib)
  (export g)
  (def-shell g [f: (fn [int] -> int) x: int] -> int (post (>= result 0)) (lib.f x)))
"""


def test_h4_witness_verify_is_safe(tmp_path):
    _lib(tmp_path, text=W_LIB)
    (tmp_path / "m2.llmll").write_text(W_M2)
    rc, out = _llmll(tmp_path, "verify", "--strict-verified-core", "m2.llmll")
    assert rc == 0 and "SAFE" in out, out


def test_h4_witness_run_satisfies_the_proved_post(tmp_path):
    _lib(tmp_path, text=W_LIB)
    (tmp_path / "m.llmll").write_text(W_M)
    assert "g" in _proved(tmp_path, "m.llmll")
    rc, out = _llmll(tmp_path, "run", "m.llmll", stdin="a\n")
    assert rc == 0 and "Postcondition violated" not in out, out


# --- every binder kind, and every position of the name --------------------------

# name -> (definitions, the call that is printed, the value, is `g` proved)
TWINS = {
    "param": ("(def-shell g [f: (fn [int] -> int) x: int] -> int (post (= result 5)) (lib.f x))",
              f"(g {NEG} 3)", 5, True),
    "param-value": ("(def-shell g [f: int] -> int (post (= result (+ 5 f))) (+ (lib.f f) f))",
                    "(g 10)", 15, True),
    "param-both-called": ("(def-shell g [f: (fn [int] -> int) x: int] -> int (+ (* 10 (lib.f x)) (f x)))",
                          f"(g {NEG} 3)", 49, False),
    "param-no-args": ("(def-shell g [k: (fn [] -> int)] -> int (post (= result 6)) (lib.k))",
                      "(g (fn [] -1))", 6, True),
    "param-hyphen": ("(def-shell g [h-x: (fn [int] -> int)] -> int (post (= result 7)) (lib.h-x 1))",
                     f"(g {NEG})", 7, True),
    "param-hyphen-mangled": ("(def-shell g [h_x: (fn [int] -> int)] -> int (post (= result 7)) (lib.h-x 1))",
                             f"(g {NEG})", 7, True),
    "let-fn": (f"(def-shell g [x: int] -> int (post (= result 5)) (let [[f {NEG}]] (lib.f x)))",
               "(g 3)", 5, False),
    "let-value": ("(def-shell g [x: int] -> int (post (= result (+ x 5))) (let [[f x]] (+ f (lib.f f))))",
                  "(g 3)", 8, True),
    "let-later-binding": (f"(def-shell g [x: int] -> int (post (= result 5)) (let [[f {NEG}] [z (lib.f x)]] z))",
                          "(g 3)", 5, False),
    "let-own-right-side": ("(def-shell g [x: int] -> int (post (= result 6)) (let [[f (lib.f x)] [f (+ f 1)]] f))",
                           "(g 3)", 6, True),
    "let-nested": ("(def-shell g [f: int] -> int (let [[f (+ f 1)]] (let [[f (* f 10)]] (+ f (lib.f 1)))))",
                   "(g 3)", 45, False),
    "match-payload": ("(def-shell g [r: Result[int, int]] -> int\n"
                      "  (match r ((Success f) (+ f (lib.f f))) ((Error e) 0)))",
                      "(g (ok 20))", 25, False),
    "match-payload-fn": ("(type Hold (| Hold (fn [int] -> int)))\n"
                         "(def-shell g [c: Hold] -> int (post (= result 5)) (match c ((Hold f) (lib.f 1))))",
                         f"(g (Hold {NEG}))", 5, False),
    "match-pair": ("(def-shell g [p: (int, int)] -> int (match p ((pair f y) (+ f (lib.f y)))))",
                   "(g (pair 30 1))", 35, False),
    "match-var": ("(def-shell g [x: int] -> int (match x (f (+ f (lib.f f)))))", "(g 40)", 45, False),
    "lambda": ("(def-shell g [x: int] -> int (let [[q (fn [f: int] (+ f (lib.f f)))]] (q x)))",
               "(g 50)", 55, False),
    "lambda-in-map": ("(def-shell g [x: int] -> int\n"
                      "  (list-fold (list-map (list-prepend x (list-empty)) (fn [f: int] (lib.f f))) 0 (fn [a: int b: int] (+ a b))))",
                      "(g 3)", 5, False),
    "lambda-inside-binder": ("(def-shell g [f: (fn [int] -> int) x: int] -> int\n"
                             "  (let [[q (fn [y: int] (lib.f y))]] (q x)))", f"(g {NEG} 3)", 5, False),
    "do": ("(def-shell stp [n: int] -> (int, Command) (pair n (wasi.io.stdout \"\")))\n"
           "(def-shell g [x: int] -> int (first (do [f <- (stp x) :discard] (stp (+ f (lib.f f))))))",
           "(g 60)", 65, False),
    "value-use": ("(def-shell g [f: (fn [int] -> int) xs: list[int]] -> int\n"
                  "  (list-fold (list-map xs lib.f) 0 (fn [a: int b: int] (+ a b))))",
                  f"(g {NEG} (list-prepend 3 (list-empty)))", 5, False),
    "value-use-let": (f"(def-shell g [x: int] -> int (let [[f {NEG}] [q lib.f]] (q x)))", "(g 3)", 5, False),
    "ctor-control": ("(def-shell g [x: int] -> int (match (lib.Red x) ((Red v) (+ v 1)) ((Blue) 0)))", "(g 8)", 9, False),
    "hole": ("(def-shell g [lib-f: (fn [int] -> int)] -> int (?delegate @a \"d\" -> int (on-failure (lib.f 1))))",
             f"(g {NEG})", 5, False),
    "clause-pre": ("(def-shell g [f: (fn [int] -> int) x: int] -> int (pre (= x (lib.f x))) (post (= result 5)) x)",
                   f"(g {NEG} 5)", 5, False),
    "clause-post": ("(def-shell g [f: (fn [int] -> int) x: int] -> int (post (= result (lib.f x))) 5)",
                    f"(g {NEG} 3)", 5, False),
    "clause-result": ("(def-shell g [x: int] -> int (post (= result (lib.result x))) x)", "(g 12)", 12, False),
}


JSON_TWINS = ["param", "let-fn", "lambda", "match-payload", "do", "value-use"]


def _program(cwd, names, json_ast):
    """One program that holds the twins, each `g` under its own name, and prints each value."""
    defs, prints = [], []
    for n in names:
        d, call = TWINS[n][:2]
        defs.append(d.replace("(def-shell g ", f"(def-shell g-{n} "))
        call = call.replace("(g ", f"(g-{n} ")
        prints.append(f'"{n}=" (int-to-string {call}) ";"')
    _lib(cwd)
    (cwd / "p.llmll").write_text(
        HEAD + "\n".join(defs) + MAIN.replace('"R=" (int-to-string {call})', " ".join(prints)))
    if not json_ast:
        return "p.llmll"
    rc, out = _llmll(cwd, "build", "p.llmll", "--emit")
    assert rc == 0, out
    text = (cwd / "generated" / "p" / "p.ast.json").read_text()
    assert '"lib.' in text
    (cwd / "q.json").write_text(text)
    return "q.json"


def _outcome(cwd, names, json_ast):
    """(twin -> (its value, is it proved), the output); the map is None when the run fails."""
    f = _program(cwd, names, json_ast)
    proved = _proved(cwd, f)
    rc, out = _llmll(cwd, "run", f, stdin="a\n")
    vals = dict(re.findall(r"([a-z-]+)=(-?\d+);", out))
    if rc != 0 or set(vals) != set(names):
        return None, out
    return {n: (int(vals[n]), f"g-{n}" in proved) for n in names}, out


@pytest.fixture(scope="module")
def together(tmp_path_factory):
    """Every twin in one program per front end: one GHC build, not one per cell."""
    return {js: _outcome(tmp_path_factory.mktemp("h4"), names, js)[0]
            for js, names in ((False, sorted(TWINS)), (True, JSON_TWINS))}


def _check_twin(tmp_path, together, name, json_ast):
    got = together[json_ast]
    if got is None:  # one wrong twin stops the shared program; say which one it is
        got, out = _outcome(tmp_path, [name], json_ast)
        assert got, out
    value, proved = got[name]
    assert value == TWINS[name][2]
    assert proved or not TWINS[name][3], "the twin is no longer proved"


@pytest.mark.parametrize("name", sorted(TWINS))
def test_h4_run_calls_the_import(tmp_path, together, name):
    _check_twin(tmp_path, together, name, False)


def test_h4_bare_name_still_denotes_the_binder(tmp_path):
    """Control: without the qualifier the binder is called, also beside an open."""
    _lib(tmp_path)
    (tmp_path / "p.llmll").write_text(
        HEAD + "(open lib)\n(def-shell g [f: (fn [int] -> int) x: int] -> int (f x))" + MAIN.format(call=f"(g {NEG} 3)"))
    assert _value(tmp_path, "p.llmll") == -1


def test_h4_false_post_is_refuted(tmp_path):
    """Must-fail twin: the post that holds for the binder's value only."""
    _lib(tmp_path)
    (tmp_path / "p.llmll").write_text(
        HEAD + "(def-shell g [f: (fn [int] -> int) x: int] -> int (post (= result -1)) (lib.f x))")
    rc, out = _llmll(tmp_path, "verify", "p.llmll")
    assert rc == 1 and "SAFE" not in out, out


# A binder with the name of a constructor is refused at check, so no binder can
# capture `lib.Red`. Both spellings of a constructor name, every binder kind.
CTOR = {
    "param": "(def-shell g [@: int] -> int (match (lib.@ @) ((@ v) v) ((Other) 0)))",
    "let": "(def-shell g [x: int] -> int (let [[@ x]] (match (lib.@ @) ((@ v) v) ((Other) 0))))",
    "lambda": "(def-shell g [x: int] -> int (let [[q (fn [@: int] (match (lib.@ @) ((@ v) v) ((Other) 0)))]] (q x)))",
    "match": "(def-shell g [r: Result[int, int]] -> int (match r ((Success @) (match (lib.@ @) ((@ v) v) ((Other) 0))) ((Error e) 0)))",
    "do": ("(def-shell stp [n: int] -> (int, Command) (pair n (wasi.io.stdout \"\")))\n"
           "(def-shell g [x: int] -> int (first (do [@ <- (stp x) :discard] (stp (match (lib.@ @) ((@ v) v) ((Other) 0))))))"),
}


@pytest.mark.parametrize("name", ["Red", "red"])
@pytest.mark.parametrize("kind", sorted(CTOR))
def test_h4_binder_named_like_an_imported_constructor_is_refused(tmp_path, kind, name):
    _lib(tmp_path, text=f"(module lib\n  (export Col {name} Other)\n  (type Col (| {name} int) (| Other)))\n")
    (tmp_path / "p.llmll").write_text(HEAD + CTOR[kind].replace("@", name))
    rc, out = _llmll(tmp_path, "check", "p.llmll")
    assert rc == 1 and f"binder '{name}' has the name of constructor '{name}'" in out, out


# --- where the collision is: a sibling module, an import's import, a deep path ---

MID = "(import lib)\n(export g)\n(def-shell g [f: (fn [int] -> int) x: int] -> int (post (= result 5)) (lib.f x))\n"


def test_h4_collision_inside_an_imported_module(tmp_path):
    _lib(tmp_path)
    _lib(tmp_path, "mid.llmll", MID)
    (tmp_path / "p.llmll").write_text(
        HEAD + "(import mid)\n"
        "(def-shell go [g: (fn [int] -> int) f: int] -> int (post (= result 5)) (mid.g (fn [y: int] -1) f))"
        + MAIN.format(call=f"(go {NEG} 3)"))
    assert "go" in _proved(tmp_path, "p.llmll")
    assert _value(tmp_path, "p.llmll") == 5


def test_h4_module_path_with_a_dot(tmp_path):
    _lib(tmp_path, "sub/lib.llmll", LIB.replace("(module lib", "(module sub.lib"))
    (tmp_path / "p.llmll").write_text(
        HEAD.replace("(import lib)", "(import sub.lib)")
        + "(def-shell g [f: (fn [int] -> int) x: int] -> int (post (= result 5)) (sub.lib.f x))"
        + MAIN.format(call=f"(g {NEG} 3)"))
    assert "g" in _proved(tmp_path, "p.llmll")
    assert _value(tmp_path, "p.llmll") == 5


# --- the JSON-AST front end ------------------------------------------------------

@pytest.mark.parametrize("name", JSON_TWINS)
def test_h4_json_ast(tmp_path, together, name):
    _check_twin(tmp_path, together, name, True)


# --- `llmll test` ---------------------------------------------------------------

PBT = {
    "for-all": ("", "(for-all [f: int] (= (lib.f f) 5))"),
    "let": ("", "(for-all [x: int] (let [[f (fn [y: int] -1)]] (= (lib.f x) 5)))"),
    "lambda": ("", "(for-all [x: int] (let [[q (fn [f: int] (+ f (lib.f f)))]] (= (q x) (+ x 5))))"),
    "param": ("(def-shell g [f: (fn [int] -> int) x: int] -> int (lib.f x))\n",
              "(for-all [x: int] (= (g (fn [y: int] -1) x) 5))"),
    "match": ("", "(for-all [x: int] (= (match (ok x) ((Success f) (- (lib.f f) f)) ((Error e) 0)) (- 5 x)))"),
}


LAW = '(def-interface I [m (fn [int] -> int)] :laws [(for-all [%s] (= (lib.f 1) 5))])\n'


@pytest.mark.parametrize("binder", ["f: int", "lib-f: (fn [int] -> int)"])
def test_h4_interface_law_calls_the_import(tmp_path, binder):
    """`lib.f` in a law was emitted as `lib_f`, the Haskell name of a binder `lib-f`."""
    _lib(tmp_path)
    (tmp_path / "p.llmll").write_text(
        HEAD + LAW % binder + "(def-shell g [x: int] -> int (lib.f x))" + MAIN.format(call="(g 3)"))
    rc, out = _llmll(tmp_path, "--json", "test", "p.llmll")
    d = json.loads(out)
    assert rc == 0 and (d["passed"], d["failed"], d["skipped"]) == (1, 0, 0), d
    rc, out = _llmll(tmp_path, "build", "p.llmll", "-o", "out")
    assert rc == 0, out
    law = re.search(r"^prop_I_law_1 \S+ = (.*)$", (tmp_path / "out" / "src" / "Lib.hs").read_text(), re.M)
    assert law and "(f (" in law[1] and "lib_f" not in law[1], law


@pytest.mark.parametrize("name", sorted(PBT))
def test_h4_llmll_test_evaluates_the_import(tmp_path, name):
    defs, prop = PBT[name]
    _lib(tmp_path)
    (tmp_path / "p.llmll").write_text(f'(import lib)\n{defs}(check "c" {prop})\n')
    rc, out = _llmll(tmp_path, "--json", "test", "p.llmll")
    d = json.loads(out)
    assert rc == 0 and (d["passed"], d["failed"], d["skipped"]) == (1, 0, 0), d


def test_h4_llmll_test_reports_the_source_name(tmp_path):
    """A property that is false for the import fails, and names the binding as written."""
    _lib(tmp_path)
    (tmp_path / "p.llmll").write_text('(import lib)\n(check "c" (for-all [f: int] (= (lib.f f) f)))\n')
    rc, out = _llmll(tmp_path, "test", "p.llmll")
    assert rc != 0 and re.search(r"\bf = -?\d+", out) and "'m" not in out, out
