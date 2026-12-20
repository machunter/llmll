"""aoc-sound1 step-11 adversary (branch attack).

ADV11-RESPFACT-SECOND (CRITICAL, new): step 11 makes codegen call a binder
named `second`, but the RESP-FACT-1 delivery rule ('RespFact.deliveredParams',
isProjectedTag and projDefs) still reads `(second s)` by spelling. A let binder
or a parameter `second` then delivers any tag, the fact `RCode n >= 100` is
assumed for a response another command produced, and `ran-step` is verified and
violated by the run. Before step 11 codegen emitted `snd`, so the run agreed.
Twins of the same missing scope test, wrong on v0.49.0 too: a binder named
`seq-commands` ('resolveExpr'), like the pair-returning def ('sitesExpr',
scPairDefs) and like a one-line projection def (projDefs).

ADV11-MAP-PARAM (CRITICAL, pre-existing): a function-typed parameter named
`map-put` or `map-empty` is read as the builtin by the map-return path
('mapPairTermsBWith', reached through 'mapRetChainC').

ADV11-CLAUSE-FOLD-AND (MEDIUM, pre-existing): several `pre` / `post` clauses
are folded by the parsers into an application of `and`. A parameter `and`
captures it, so the run-time check calls the parameter.

ADV11-CONCAT-SUGAR (LOW, pre-existing): `(string-concat a b c)` is desugared to
the builtin before any scope is known, so a parameter `string-concat` of three
arguments is never called.

Adopted by aoc-sound1 step 12 (operator amendment 7), which refuses the class
at check: a function-typed or applied binder may not take a builtin's name
(`builtin-redefinition`). Each cell whose program has such a binder asserts the
refusal. A binder that shadows a user definition (`tag-of`, `go`) is legal, and
the RESP-FACT-1 rules now read it as a binder. The cells after the adopted ones
sweep the rule over every binder kind, with value binders as its control.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")


def _llmll(tmp_path, *args, stdin=""):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp_path, input=stdin,
                       capture_output=True, text=True, timeout=600)
    return r.returncode, r.stdout + r.stderr


def _proved(tmp_path, f, fn):
    """`fn` is reported proved by `verify` (body-faithful, not refuted)."""
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=600)
    try:
        d = json.loads(r.stdout)
    except ValueError:
        return False, r.stdout + r.stderr
    return (fn in (d.get("body_faithful") or []) and d.get("solver_verdict") != "refuted"
            and r.returncode == 0), d


RF_HEAD = """(import wasi.io (capability stdout))
(import wasi.http (capability http))
(import wasi.fs (capability read))
(export)
(type Ctl (| Boot) (| Ran) (| Halt))
(def-shell go [r: int p: Ctl c: Command] -> ((int, Ctl), Command)
  (pair (pair r p) c))
(def-shell tag-of [q: (int, Ctl)] -> Ctl (second q))
(def-shell ran-step [p: Ctl x: Response] -> int
  (pre (= p Ran))
  (post (>= result 100))
  (match x ((RCode n) n) (_ 100)))
(def-shell ini [] -> ((int, Ctl), Command) (go 0 Boot (wasi.fs.size "tiny.txt")))
(def-shell fin [s: (int, Ctl)] -> bool (match (second s) ((Halt) true) (_ false)))
"""
RF_MAIN = "\n(def-main :mode console :init (ini) :step step :done? fin)\n"
RF_STEP = """(def-shell step [s: (int, Ctl) input: string x: Response] -> ((int, Ctl), Command)
 %s)
"""
RF_MATCH = """(match ({proj} s)
    ((Boot) (go (first s) Ran {cmd}))
    ((Ran)  (go (ran-step Ran x) Halt (wasi.io.stdout "done")))
    ((Halt) (go (first s) Halt (wasi.io.stdout ""))))"""
HTTP = '(wasi.http.response 200 "")'
SIZE = '(wasi.fs.size "tiny.txt")'

# kind -> (definitions with the placeholder binder @, the captured spelling)
RF = {
    "second-let": (RF_STEP % ("(let [[@ (fn [q: (int, Ctl)] Ran)]] "
                              + RF_MATCH.format(proj="@", cmd=HTTP) + ")"), "second"),
    "second-param": ("(def-shell helper [@: (fn [(int, Ctl)] -> Ctl) s: (int, Ctl) x: Response] -> int\n"
                     "  (match (@ s) ((Ran) (ran-step Ran x)) (_ 100)))\n"
                     + RF_STEP % ("(match (second s)\n"
                                  "    ((Boot) (go (helper (fn [q: (int, Ctl)] Ran) s x) Ran " + HTTP + "))\n"
                                  "    ((Ran)  (go (ran-step Ran x) Halt (wasi.io.stdout \"done\")))\n"
                                  "    ((Halt) (go (first s) Halt (wasi.io.stdout \"\"))))"), "second"),
    "projdef-let": (RF_STEP % ("(let [[@ (fn [q: (int, Ctl)] Ran)]] "
                               + RF_MATCH.format(proj="@", cmd=HTTP) + ")"), "tag-of"),
    "seq-commands-let": (RF_STEP % ("(let [[@ (fn [a: Command b: Command] a)]] "
                                    + RF_MATCH.format(proj="second", cmd="(@ %s %s)" % (SIZE, HTTP))
                                    + ")"), "seq-commands"),
    "pairdef-let": (RF_STEP % ("(let [[@ (fn [r: int p: Ctl c: Command] (pair (pair r Ran) %s))]] " % SIZE
                               + RF_MATCH.format(proj="second", cmd=HTTP).replace("(go ", "(@ ") + ")"), "go"),
}


# the captured spellings that are builtins: refused at check
RF_BUILTIN = ("second", "seq-commands")


@pytest.mark.parametrize("kind", sorted(RF))
def test_adv11_respfact_binder_is_not_the_spelled_name(tmp_path, kind, assert_binder_refused):
    """The fact must not be assumed through a binder: the program is refused,
    exactly as with a binder of a neutral name."""
    src, name = RF[kind]
    for b in ("zzq", name):
        (tmp_path / "p.llmll").write_text(RF_HEAD + src.replace("@", b) + RF_MAIN)
        ok, d = _proved(tmp_path, "p.llmll", "ran-step")
        assert not ok, (b, d)
        assert "resp-fact" in [x.get("kind") for x in d["diagnostics"]], (b, d)
        if b in RF_BUILTIN:
            assert_binder_refused(tmp_path, "p.llmll", b)


@pytest.mark.parametrize("kind", sorted(RF))
def test_adv11_respfact_run_agrees_with_verdict(tmp_path, kind, assert_binder_refused):
    """Differential: a proved `ran-step` is never violated by the run. None of
    these programs is proved any more, and none builds."""
    src, name = RF[kind]
    (tmp_path / "tiny.txt").write_text("abc")
    (tmp_path / "p.llmll").write_text(RF_HEAD + src.replace("@", name) + RF_MAIN)
    ok, d = _proved(tmp_path, "p.llmll", "ran-step")
    assert not ok, d
    if name in RF_BUILTIN:
        assert_binder_refused(tmp_path, "p.llmll", name)
    rc, out = _llmll(tmp_path, "run", "p.llmll", stdin="\n\n\n")
    assert rc == 1 and "RESP-FACT-1" in out, out
    assert "Postcondition violated in ran-step" not in out, out


def test_adv11_respfact_control_still_verifies(tmp_path):
    (tmp_path / "p.llmll").write_text(
        RF_HEAD + RF_STEP % RF_MATCH.format(proj="second", cmd="(seq-commands %s %s)" % (SIZE, HTTP)) + RF_MAIN)
    ok, d = _proved(tmp_path, "p.llmll", "ran-step")
    assert ok, d


M = "map[int, int]"
PUT = "[map-put: (fn [%s int int] -> %s) m: %s k: int]" % (M, M, M)
EMP = "[map-empty: (fn [] -> %s) m: %s k: int]" % (M, M)
MAPS = {
    "put": (PUT, "(map-has result 1)", "(map-put m 1 2)"),
    "put-value": (PUT, "(and (map-has result 1) (= (map-get result 1) 2))", "(map-put m 1 2)"),
    "put-if": (PUT, "(map-has result 1)", "(if (> k 0) (map-put m 1 2) (map-put m 1 3))"),
    "put-let": (PUT, "(map-has result 1)", "(let [[q (map-put m 1 2)]] q)"),
    "put-after-call": (PUT, "(map-has result 1)", "(let [[q (idm m)]] (map-put q 1 2))"),
    "empty": (EMP, "(not (map-has result 1))", "(map-empty)"),
    "empty-if": (EMP, "(not (map-has result 1))", "(if (> k 0) (map-empty) (map-empty))"),
}


@pytest.mark.parametrize("kind", sorted(MAPS))
def test_adv11_map_param_not_verified(tmp_path, kind, assert_binder_refused):
    ps, post, body = MAPS[kind]
    (tmp_path / "p.llmll").write_text(
        "(def-shell idm [m: %s] -> %s (post (map-has result 7)) (map-put m 7 1))\n" % (M, M)
        + "(def-shell f %s -> %s (post %s) %s)\n" % (ps, M, post, body))
    ok, d = _proved(tmp_path, "p.llmll", "f")
    assert not ok, d
    assert_binder_refused(tmp_path, "p.llmll", ps[1:].split(":")[0])


CONSOLE = """(import wasi.io (capability stdout))
%s
(def-shell ini [] -> (int, Command) (pair %s (wasi.io.stdout "x")))
(def-shell st [s: int input: string r: Response] -> (int, Command) (pair (+ s 1) (wasi.io.stdout "|")))
(def-shell fin [s: int] -> bool (post true) true)
(def-main :mode console :init (ini) :step st :done? fin)
"""


@pytest.mark.parametrize("where", ["pre", "post"])
def test_adv11_clause_fold_ignores_param_and(tmp_path, where, assert_binder_refused):
    """Two clauses are a conjunction whatever the parameters are named. A
    function-typed `and` is refused; a bool one is legal, the fold is the
    operator node and not an application of it, and the clauses are checked."""
    (tmp_path / "p.llmll").write_text(CONSOLE % (
        "(def-shell f [and: (fn [bool bool] -> bool) x: int] -> int (%s (>= x 0)) (%s (<= x 5)) x)"
        % (where, where), "(f (fn [a: bool b: bool] true) 9)"))
    assert_binder_refused(tmp_path, "p.llmll", "and")
    src = CONSOLE % ("(def-shell f [and: bool x: int] -> int (%s (>= x 0)) (%s (<= x 5)) x)"
                     % (where, where), "(f true 9)")
    (tmp_path / "p.llmll").write_text(src)
    _, out = _llmll(tmp_path, "run", "p.llmll", stdin="\n")
    assert "condition violated in f" in out, out
    # the JSON-AST form of the same two clauses
    rc, out = _llmll(tmp_path, "build", "p.llmll", "--emit")
    assert rc == 0, out
    t = (tmp_path / "generated" / "p" / "p.ast.json").read_text()
    assert '"%s_clauses"' % where in t, t
    (tmp_path / "q.json").write_text(t)
    _, out = _llmll(tmp_path, "run", "q.json", stdin="\n")
    assert "condition violated in f" in out, out


@pytest.mark.parametrize("front", ["sexpr", "json"])
def test_adv11_clause_fold_verdicts(tmp_path, front):
    """Two clauses beside a bool parameter `and`: proved when true, refuted when
    one is false."""
    for body, good in (("x", True), ("(+ x 1)", False)):
        (tmp_path / "p.llmll").write_text(
            "(def-shell f [and: bool x: int] -> int (pre (>= x 0)) (pre (<= x 5)) "
            "(post (>= result x)) (post (<= result 5)) %s)\n" % body)
        f = "p.llmll"
        if front == "json":
            rc, out = _llmll(tmp_path, "build", f, "--emit")
            assert rc == 0, out
            shutil.copy(tmp_path / "generated" / "p" / "p.ast.json", tmp_path / "q.json")
            f = "q.json"
        ok, d = _proved(tmp_path, f, "f")
        assert ok is good, d
        assert d["solver_verdict"] == ("safe" if good else "refuted"), d


def test_adv11_string_concat_sugar_calls_the_parameter(tmp_path, assert_binder_refused):
    (tmp_path / "p.llmll").write_text(CONSOLE % (
        "(def-shell f [string-concat: (fn [string string string] -> string)] -> string "
        "(post (= result \"abc\")) (string-concat \"a\" \"b\" \"c\"))",
        "(string-length (f (fn [a: string b: string c: string] \"zzz\")))"))
    assert_binder_refused(tmp_path, "p.llmll", "string-concat")
    # the applied half: the sugar hides the head, which still counts as applied
    (tmp_path / "p.llmll").write_text(
        "(def-shell f [string-concat: int] -> string (string-concat \"a\" \"b\" \"c\"))\n")
    assert_binder_refused(tmp_path, "p.llmll", "string-concat")


# ---- aoc-sound1 step 12, amendment 8: a requesting function used as a value ----

# The response of Boot's predecessor (fs.size, 3) reaches `ran-step` through a
# value, so the fact `RCode n >= 100` does not hold for it. `h` is the binder
# the call goes through; the direct call of the same program is "direct".
RF_FN = "(fn [Ctl Response] -> int)"


def _alias_step(call, wrap="%s", name="step"):
    body = ("(match (second s)\n"
            "    ((Boot) (go %s Ran %s))\n"
            "    ((Ran)  (go (ran-step Ran x) Halt (wasi.io.stdout \"done\")))\n"
            "    ((Halt) (go (first s) Halt (wasi.io.stdout \"\"))))" % (call, HTTP))
    return (RF_STEP % (wrap % body)).replace("(def-shell step ", "(def-shell %s " % name)


RF_VALUE = {
    "let-alias": _alias_step("(h Ran x)", "(let [[h ran-step]] %s)"),
    "argument": ("(def-shell ap [h: %s x: Response] -> int (h Ran x))\n" % RF_FN
                 + _alias_step("(ap ran-step x)")),
    "pair": _alias_step("(h Ran x)", "(let [[q (pair ran-step 1)] [h (first q)]] %s)"),
    "pair-pattern": _alias_step("(h Ran x)", "(let [[(pair h z) (pair ran-step 1)]] %s)"),
    "constructor": ("(type Bx (| K %s) (| N))\n" % RF_FN
                    + _alias_step("(match (K ran-step) ((K h) (h Ran x)) ((N) 100))")),
    "list": _alias_step("(match (list-head (list-prepend ran-step (list-empty)))"
                        " ((Success h) (h Ran x)) (_ 100))"),
    "returned": ("(def-shell mk [n: int] -> %s ran-step)\n" % RF_FN
                 + _alias_step("(h Ran x)", "(let [[h (mk 1)]] %s)")),
    "if-branch": _alias_step("(h Ran x)", "(let [[h (if true ran-step ran-step)]] %s)"),
    # the value is a def that calls the requesting one
    "wrapper": ("(def-shell w [p: Ctl x: Response] -> int\n"
                "  (match p ((Ran) (ran-step Ran x)) (_ 100)))\n"
                + _alias_step("(h Ran x)", "(let [[h w]] %s)")),
    "direct": _alias_step("(ran-step Ran x)"),
}


def _refused_resp_fact(tmp_path, fname):
    for cmd in ("check", "verify", "build"):
        rc, out = _llmll(tmp_path, cmd, fname)
        assert rc == 1 and "RESP-FACT-1" in out and "not delivered" in out, (cmd, out)
    ok, d = _proved(tmp_path, fname, "ran-step")
    assert not ok and "resp-fact" in [x.get("kind") for x in d["diagnostics"]], d


@pytest.mark.parametrize("kind", sorted(RF_VALUE))
def test_adv11_respfact_value_use_is_refused(tmp_path, kind):
    (tmp_path / "tiny.txt").write_text("abc")
    (tmp_path / "p.llmll").write_text(RF_HEAD + RF_VALUE[kind] + RF_MAIN)
    _refused_resp_fact(tmp_path, "p.llmll")
    # the run agrees: nothing is built, so no proved post is violated
    rc, out = _llmll(tmp_path, "run", "p.llmll", stdin="\n\n\n")
    assert rc == 1 and "Postcondition violated" not in out, out


def test_adv11_respfact_value_use_in_main_step_is_refused(tmp_path):
    """The :step slot: a requesting alias beside an inline step."""
    step = ("(let [[h ran-step]] (fn [s: (int, Ctl) i: string x: Response]"
            " (go (h Ran x) Halt (wasi.io.stdout \"done\"))))")
    (tmp_path / "p.llmll").write_text(
        RF_HEAD + _alias_step("(first s)", name="stp") + RF_MAIN.replace(":step step", ":step " + step))
    _refused_resp_fact(tmp_path, "p.llmll")


def test_adv11_respfact_value_use_controls(tmp_path):
    """Still accepted: the direct call, a value use of a def that reaches no
    requesting def, and a value binder with the requesting def's name. The run
    violates nothing."""
    src = (RF_HEAD
           + "(def-shell seen [p: Ctl x: Response] -> int (match x ((RCode n) n) (_ 0)))\n"
           + "(def-shell ap [h: %s x: Response] -> int (h Ran x))\n" % RF_FN
           + "(def-shell idd [ran-step: int] -> int (+ ran-step 0))\n"
           + '(check "c" (for-all [ran-step: int] (= ran-step ran-step)))\n'
           + _alias_step("(+ (ap seen x) (idd 1))", "(let [[h seen]] %s)") + RF_MAIN)
    (tmp_path / "tiny.txt").write_text("abc")
    (tmp_path / "p.llmll").write_text(src)
    ok, d = _proved(tmp_path, "p.llmll", "ran-step")
    assert ok, d
    rc, out = _llmll(tmp_path, "run", "p.llmll", stdin="\n\n\n")
    assert rc == 0 and "violated" not in out, out


def test_adv11_respfact_witness_stays_safe(tmp_path):
    fx = Path(__file__).resolve().parents[2] / "compiler/test/fixtures/resp-fact/witness.llmll"
    shutil.copy(fx, tmp_path / "witness.llmll")
    ok, d = _proved(tmp_path, "witness.llmll", "ran-step")
    assert ok and d["solver_verdict"] != "refuted", d
    rc, out = _llmll(tmp_path, "verify", "witness.llmll")
    assert rc == 0 and "SAFE (liquid-fixpoint)" in out, out


# ---- aoc-sound1 step 12: the rule itself --------------------------------------

# One program per binder kind. The binder zzp has type G; USE is an int and
# PRED a bool. G = function and neither applies zzp: the function-typed half.
# G = int and both apply it: the applied half. G = int and neither does: legal.
KIND = {
    "param": "(def-shell a [zzp: G] -> int USE)\n",
    "let": "(def-shell a [g: G] -> int (let [[zzp g]] USE))\n",
    "let-pair": "(def-shell a [g: G] -> int (let [[(pair q zzp) (pair 1 g)]] USE))\n",
    "match": "(type W (| K G) (| N))\n"
             "(def-shell a [w: W] -> int (match w ((K zzp) USE) ((N) 0)))\n",
    "catch-all": "(def-shell a [g: G] -> int (match g (zzp USE)))\n",
    "lambda": "(def-shell ap [h: (fn [G] -> int) g: G] -> int (h g))\n"
              "(def-shell a [g: G] -> int (ap (fn [zzp: G] USE) g))\n",
    "do": "(def-shell mk [g: G n: int] -> (G, Command) (pair g (wasi.io.stdout \"\")))\n"
          "(def-shell a [g: G] -> (G, Command) (do [zzp <- (mk g 1) :discard] [y <- (mk g USE)]))\n",
    "where": "(type T (where [zzp: G] PRED))\n",
    "for-all": "(check \"c\" (for-all [zzp: G] PRED))\n",
}
NAMES = ["map-put", "map-empty", "second", "first", "string-concat", "seq-commands",
         "mod", "and", "abs", "runtime-error"]
FN_G, INT_G = "(fn [int] -> int)", "int"


def _kind_src(kind, g, use, pred):
    return ("(import wasi.io (capability stdout))\n(type G %s)\n" % g
            + KIND[kind].replace("USE", use).replace("PRED", pred))


def _as_json(tmp_path, kind, g, use, pred):
    """The program as JSON-AST, binder still zzp. It is emitted with G a
    function type, which type-checks, and G is patched afterwards."""
    (tmp_path / "s.llmll").write_text(_kind_src(kind, FN_G, use, pred))
    rc, out = _llmll(tmp_path, "build", "s.llmll", "--emit")
    assert rc == 0, out
    d = json.loads((tmp_path / "generated" / "s" / "s.ast.json").read_text())
    if g == INT_G:
        [st] = [s for s in d["statements"] if s.get("name") == "G"]
        assert st["body"]["kind"] == "fn-type", st
        st["body"] = {"kind": "primitive", "name": "int"}
    t = json.dumps(d)
    assert '"zzp"' in t, t
    return t


def _check(tmp_path, fname, text):
    (tmp_path / fname).write_text(text)
    rc, out = _llmll(tmp_path, "--json", "check", fname)
    d = json.loads(out)
    return rc, [x["message"] for x in d["diagnostics"] if x.get("kind") == "builtin-redefinition"], out


def _text(tmp_path, kind, front, g, use, pred):
    return (_kind_src(kind, g, use, pred) if front == "sexpr"
            else _as_json(tmp_path, kind, g, use, pred))


@pytest.mark.parametrize("front", ["sexpr", "json"])
@pytest.mark.parametrize("half", ["fn-typed", "applied"])
@pytest.mark.parametrize("kind", sorted(KIND))
def test_adv11_rule_refuses(tmp_path, kind, half, front):
    g, use, pred = ((FN_G, "1", "true") if half == "fn-typed"
                    else (INT_G, "(zzp 1)", "(= (zzp 1) 1)"))
    t = _text(tmp_path, kind, front, g, use, pred)
    fname = "p.llmll" if front == "sexpr" else "p.json"
    # a neutral name is never refused by this rule
    assert _check(tmp_path, fname, t)[1] == []
    for n in NAMES:
        if half == "applied" and front == "sexpr" and n == "and":
            continue    # `(and 1)` is an operator node, not an application
        rc, msgs, out = _check(tmp_path, fname, t.replace("zzp", n))
        assert rc == 1 and len(msgs) == 1 and "binder '%s'" % n in msgs[0], (n, out)


@pytest.mark.parametrize("front", ["sexpr", "json"])
@pytest.mark.parametrize("kind", sorted(KIND))
def test_adv11_rule_keeps_value_binders(tmp_path, kind, front):
    """The control: an int binder with a builtin's name that nothing applies."""
    t = _text(tmp_path, kind, front, INT_G, "1", "true")
    fname = "p.llmll" if front == "sexpr" else "p.json"
    for n in NAMES + ["ok", "err", "max", "range"]:
        rc, msgs, out = _check(tmp_path, fname, t.replace("zzp", n))
        assert rc == 0 and msgs == [], (n, out)


def test_adv11_value_binders_verify_and_run(tmp_path):
    """Legal value binders beside calls of the same builtins elsewhere."""
    src = ("(def-shell f [first: int max: int range: int] -> int (pre (>= max first)) "
           "(post (>= result first)) (let [[ok (+ max 0)]] ok))\n"
           "(def-shell g [p: (int, int)] -> int (post (= result (first p))) (first p))\n")
    (tmp_path / "p.llmll").write_text(src)
    for fn in ("f", "g"):
        ok, d = _proved(tmp_path, "p.llmll", fn)
        assert ok and d["all_proved"] is True, d
    (tmp_path / "m.llmll").write_text(CONSOLE % (src, "(f 1 (g (pair 4 5)) 3)"))
    rc, out = _llmll(tmp_path, "run", "m.llmll", stdin="\n")
    assert rc == 0 and "violated" not in out, out


def test_adv11_rule_reaches_an_imported_module(tmp_path):
    (tmp_path / "lib.llmll").write_text(
        "(module lib (export f)\n (def-shell f [abs: (fn [int] -> int) x: int] -> int (abs x)))\n")
    (tmp_path / "p.llmll").write_text("(import lib)\n(def-shell a [x: int] -> int x)\n")
    for cmd in ("check", "verify", "build"):
        rc, out = _llmll(tmp_path, cmd, "p.llmll")
        assert rc == 1 and "binder 'abs' in 'f' has the name of a builtin" in out, (cmd, out)


REPO = Path(__file__).resolve().parents[2]


@pytest.mark.parametrize("path", ["examples/banking_ledger/banking.llmll",
                                  "examples/heartbleed/secure-channel/sc-channel.llmll"])
def test_adv11_examples_with_value_binders_still_verify(tmp_path, path):
    shutil.copytree((REPO / path).parent, tmp_path / "e")
    rc, out = _llmll(tmp_path / "e", "verify", Path(path).name)
    assert rc == 0 and "✅ %s — SAFE (liquid-fixpoint)" % Path(path).name in out, out
