"""ADV14-H4-SCOPE-SITES: scope sites of `BuildScope.stripModuleQualifiers` that no
cell of test_h4_qualifier_capture.py reaches.

The twins there are all `def-shell`, with flat patterns, and no binding's own right
side names the imported function bare. A `def` with the scope-blind rewrite, a nested
pattern binder that is not renamed, a `let` or `do` binder whose right side is read
in its own scope, and a fresh name that a JSON-AST quote name already holds all kept
that file green.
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

LIB = """(module lib
  (export f dbl)
  (def f [x: int] -> int (post (= result (+ x 5))) (+ x 5))
  (def dbl [x: int] -> int (post (= result (+ x x))) (+ x x)))
"""
HEAD = "(import wasi.io (capability stdout))\n(import lib)\n(open lib)\n"
MAIN = """
(def-shell ini [] -> (int, Command) (pair 0 (wasi.io.stdout (string-concat "R=" (int-to-string {call})))))
(def-shell st [s: int input: string r: Response] -> (int, Command) (pair (+ s 1) (wasi.io.stdout "|")))
(def-shell fin [s: int] -> bool (post true) true)
(def-main :mode console :init (ini) :step st :done? fin)
"""


def _llmll(cwd, *args, stdin=""):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, input=stdin,
                       capture_output=True, text=True, timeout=900)
    return r.returncode, r.stdout + r.stderr


def _value(cwd, f):
    rc, out = _llmll(cwd, "run", f, stdin="a\n")
    got = re.search(r"R=(-?\d+)", out)
    assert rc == 0 and got, out[-3000:]
    return int(got[1])


def _lib(cwd):
    (cwd / "lib.llmll").write_text(LIB)
    rc, out = _llmll(cwd, "verify", "lib.llmll")
    assert rc == 0, out


SITES = {
    # a strict-core `def`
    "def-param": ("(def g [f: int] -> int (post (= result (+ (+ f 5) f))) (+ (lib.f f) f))", "(g 10)", 25),
    # a binder under two constructors
    "nested-pattern": ("(def-shell g [r: Result[(int, int), int]] -> int\n"
                       "  (match r ((Success (pair f y)) (+ f (lib.f y))) ((Error e) 0)))", "(g (ok (pair 100 1)))", 106),
    # the right side is outside the binder's scope: bare `f` is the opened import
    "let-own-rhs-opened": ("(def-shell g [x: int] -> int (let [[f (f x)]] (+ f (lib.f f))))", "(g 3)", 21),
    "do-own-step-opened": ("(def-shell stp [n: int] -> (int, Command) (pair n (wasi.io.stdout \"\")))\n"
                           "(def-shell g [x: int] -> int (first (do [f <- (stp (f x)) :discard] (stp (+ f (lib.f f))))))",
                           "(g 3)", 21),
}


@pytest.mark.parametrize("name", sorted(SITES))
def test_adv14_h4_scope_site(tmp_path, name):
    d, call, want = SITES[name]
    _lib(tmp_path)
    (tmp_path / "p.llmll").write_text(HEAD + d + MAIN.format(call=call))
    assert _value(tmp_path, "p.llmll") == want


def test_adv14_h4_json_quote_name_is_not_the_fresh_name(tmp_path):
    """The JSON-AST front end admits the binder `f'm`, the first fresh name for `f`."""
    _lib(tmp_path)
    src = (HEAD + "(def-shell g [f: int QQ: int] -> int (let [[f (+ f 1)]] (+ (* 100 QQ) (lib.f f))))"
           + MAIN.format(call="(g 3 7)"))
    (tmp_path / "p.llmll").write_text(src)
    rc, out = _llmll(tmp_path, "build", "p.llmll", "--emit")
    assert rc == 0, out
    text = (tmp_path / "generated" / "p" / "p.ast.json").read_text()
    assert '"QQ"' in text
    (tmp_path / "q.json").write_text(json.dumps(json.loads(text.replace('"QQ"', '"f\'m"'))))
    assert _value(tmp_path, "q.json") == 709
