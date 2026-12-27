"""SOUNDNESS-2: three wrong successes that v0.52.0 gave.

Step 1 (PATCH-SCOPE-1): a checkout token covers the hole and nothing else. A
patch op on a path above the hole was accepted, so a token for a body could
replace the whole function with one that has a weaker post, rewrite another
function, or remove both, and `patch --require-proof` said PatchSuccess. At a
hole that is an array element, `remove` moved a sibling to the hole's path, and
a second op rewrote it.

Each scope cell runs three ways: `patch`, `patch --require-proof`, and the
`serve` route POST /patch. A refused cell checks that the file has the same
bytes and that the same token still fills the hole, so the lock was kept.

Step 2 (LAMBDA-USER-CALL-1): a lambda or a function name passed to a user
function was accepted unread, so a caller whose lambda divides by zero was
SAFE. An argument that may stop at run time now makes the caller fall back, as
it does for a list builtin.

Step 3 (GENERIC-CALL-UNCHECKED-1): the verifier reads a generic once per type a
call gives it. A generic that only `def-main` calls got no copy, so its pre was
not listed; and one that nothing calls was not named when it has no contract but
does owe a check. The coverage report left it out.

Each cell works on a copy in `tmp_path`, so no lock file or `.verified.json` is
written in the repo.
"""
import contextlib
import json
import os
import shutil
import socket
import subprocess
import time
import urllib.request
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIMIT_S = 60
FIX = Path(__file__).resolve().parent / "fixtures" / "soundness_2"


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout, p.stderr


# ---- step 1: PATCH-SCOPE-1 ---------------------------------------------------

X = {"kind": "var", "name": "x"}
RESULT = {"kind": "var", "name": "result"}


def _int(n):
    return {"kind": "lit-int", "value": n}


def _op(op, path, value=None):
    return {"op": op, "path": path} if op == "remove" else {"op": op, "path": path, "value": value}


def _cli_patch(*flags):
    def send(f, body):
        (f.parent / "q.json").write_text(json.dumps(body), encoding="utf-8")
        rc, out, err = _run(f.parent, "--json", "patch", f.name, "q.json", *flags)
        doc = json.loads(out)
        assert (rc == 0) == (doc["result"] == "PatchSuccess"), out + err
        return doc
    return send


@contextlib.contextmanager
def _server(home):
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    base = f"http://127.0.0.1:{port}"
    p = subprocess.Popen([os.environ["LLMLL_BIN"], "serve", "--port", str(port), "--token", ""],
                         cwd=home, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(200):
            assert p.poll() is None, "the server stopped"
            try:
                urllib.request.urlopen(base + "/health", timeout=2).close()
                break
            except OSError:
                time.sleep(0.05)
        else:
            pytest.fail("the server did not start")
        yield base
    finally:
        p.terminate()
        p.wait(timeout=10)


@pytest.fixture(params=["patch", "patch-require-proof", "serve"])
def send(request, tmp_path):
    """Sends one patch request for a file and gives the JSON result."""
    if request.param == "patch":
        yield _cli_patch()
    elif request.param == "patch-require-proof":
        yield _cli_patch("--require-proof")
    else:
        with _server(tmp_path) as base:
            def post(f, body):
                req = urllib.request.Request(
                    base + "/patch", data=json.dumps({"file": str(f), **body}).encode(),
                    headers={"Content-Type": "application/json"})
                with urllib.request.urlopen(req, timeout=LIMIT_S) as r:
                    return json.loads(r.read())
            yield post


def _open(tmp_path, name, pointer):
    """Emit a fixture to JSON-AST and check out one hole: (file, statements, token)."""
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    rc, out, err = _run(tmp_path, "build", f"{name}.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    f = tmp_path / f"{name}.ast.json"
    shutil.copy(tmp_path / "out" / f.name, f)
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, pointer)
    assert rc == 0, out + err
    return f, json.loads(f.read_text(encoding="utf-8"))["statements"], json.loads(out)["token"]


def _refused(send, f, token, ops, good=None):
    before = f.read_bytes()
    doc = send(f, {"token": token, "patch": ops})
    assert doc["result"] == "PatchAuthError" and "scope violation" in doc["message"], doc
    assert f.read_bytes() == before
    # the lock is kept
    rc, out, err = _run(f.parent, "--json", "checkout", f.name, "--status", token)
    assert rc == 0, out + err
    if good is None:
        return
    # and the same token still fills the hole
    doc = send(f, {"token": token, "patch": [good]})
    assert doc["result"] == "PatchSuccess", doc


BODY = "/statements/1/body"
CLAMP_FILL = {"kind": "if", "cond": {"kind": "op", "op": ">=", "args": [X, _int(0)]},
              "then_branch": X, "else_branch": _int(0)}


def _weak(st):
    """`clamp` with its hole filled by 0 and a post that 0 meets."""
    return dict(st[1], body=_int(0), post={"kind": "op", "op": ">=", "args": [RESULT, _int(0)]})


def _both(st):
    """`clamp` weakened and `fee`, which the token does not name, rewritten."""
    fee = dict(st[0], body=_int(0), post={"kind": "op", "op": "=", "args": [RESULT, _int(0)]})
    return [fee, _weak(st)]


ABOVE = {
    "replace-function": lambda st: [_op("replace", "/statements/1", _weak(st))],
    "replace-statements": lambda st: [_op("replace", "/statements", _both(st))],
    "replace-root": lambda st: [_op("replace", "", {"statements": _both(st)})],
    "add-function": lambda st: [_op("add", "/statements/1", _weak(st))],
    "remove-function": lambda st: [_op("remove", "/statements/1")],
    "test-function": lambda st: [_op("test", "/statements/1", st[1])],
    # an op in scope does not carry one that is not
    "fill-then-replace-function": lambda st: [_op("replace", BODY, _int(0)),
                                              _op("replace", "/statements/1", _weak(st))],
}


@pytest.mark.parametrize("case", list(ABOVE))
def test_an_op_above_the_hole_is_refused(tmp_path, send, case):
    f, st, token = _open(tmp_path, "ps_body", BODY)
    ops = ABOVE[case](st)
    if case == "replace-root":
        ops[0]["value"] = dict(json.loads(f.read_text(encoding="utf-8")), **ops[0]["value"])
    _refused(send, f, token, ops, _op("replace", BODY, CLAMP_FILL))


ARG = "/statements/0/body/args/0"
SIBLING = {
    "remove-remove-add-add": [_op("remove", ARG), _op("remove", ARG),
                              _op("add", ARG, _int(1)), _op("add", ARG, X)],
    "remove": [_op("remove", ARG)],
    "add": [_op("add", ARG, X)],
    "replace-all-arguments": [_op("replace", "/statements/0/body/args", [_int(1), X])],
}


@pytest.mark.parametrize("case", list(SIBLING))
def test_an_op_that_edits_the_array_of_the_hole_is_refused(tmp_path, send, case):
    f, _, token = _open(tmp_path, "ps_h", ARG)
    _refused(send, f, token, SIBLING[case], _op("replace", ARG, X))


@pytest.mark.parametrize("ops", [
    [_op("remove", ARG)],
    [_op("remove", ARG), _op("replace", ARG, {"kind": "lit-bool", "value": False})],
], ids=["remove", "remove-then-replace-the-sibling"])
def test_a_sibling_cannot_be_moved_to_the_path_of_the_hole(tmp_path, send, ops):
    """The file has an `and` with three arguments, which does not typecheck, and
    one `remove` gives it two. So v0.52.0 wrote both patches: the first drops the
    hole, the second also writes over `(> x 0)`. No fill at the hole is right
    here, so this cell reads the lock only."""
    f, _, token = _open(tmp_path, "ps_and", ARG)
    _refused(send, f, token, ops)


@pytest.mark.parametrize("ops", [
    [_op("replace", BODY, CLAMP_FILL)],
    [_op("add", BODY, CLAMP_FILL)],            # an object key has no siblings to move
    [_op("test", BODY, {"kind": "hole-named", "name": "body"}), _op("replace", BODY, CLAMP_FILL)],
    [_op("replace", BODY, dict(CLAMP_FILL, else_branch=X)),
     _op("test", BODY + "/else_branch", X),
     _op("replace", BODY + "/else_branch", _int(0))],
    [_op("replace", BODY, dict(CLAMP_FILL, cond={"kind": "op", "op": ">=", "args": [X, X, _int(0)]})),
     _op("remove", BODY + "/cond/args/0")],    # an array below the hole is the fill's own
], ids=["replace", "add", "test", "below", "remove-below"])
def test_ops_at_or_below_the_hole_are_accepted(tmp_path, send, ops):
    f, st, token = _open(tmp_path, "ps_body", BODY)
    doc = send(f, {"token": token, "patch": ops})
    assert doc["result"] == "PatchSuccess", doc
    assert doc["verification"] == [{"fn": "clamp", "body_faithful": True}], doc
    after = json.loads(f.read_text(encoding="utf-8"))["statements"]
    assert after == [st[0], dict(st[1], body=CLAMP_FILL)]


def test_refine_refuses_a_replace_above_the_hole(tmp_path):
    f, st, token = _open(tmp_path, "ps_body", BODY)
    before = f.read_bytes()
    (tmp_path / "q.json").write_text(json.dumps(
        {"token": token, "patch": [_op("replace", "/statements/1", _weak(st))]}), encoding="utf-8")
    rc, out, _ = _run(tmp_path, "--json", "refine", f.name, "q.json")
    doc = json.loads(out)
    assert rc == 1 and doc["result"] == "PatchAuthError", doc
    assert "must target the checkout hole" in doc["message"]
    assert f.read_bytes() == before


# ---- step 2: LAMBDA-USER-CALL-1 ----------------------------------------------

RES = "Result[int, string]"
APP = "(def-shell app [f: (fn [int] -> int) x: int] -> int (post true) (f x))\n"
APPR = f"(def-shell appr [f: (fn [{RES}] -> int) r: {RES}] -> int (post true) (f r))\n"
INV = "(def-shell inv [y: int] -> int (pre (> y 0)) (post true) (/ 10 y))\n"
BAD = "(fn [y: int] (/ 10 y))"


def _go(body, params="x: int", ret="int"):
    return f"(def-shell go [{params}] -> {ret} (post true) {body})\n"


def _strict(tmp_path, src, name="p.llmll"):
    (tmp_path / name).write_text(src, encoding="utf-8")
    rc, out, err = _run(tmp_path, "verify", "--strict-verified-core", name)
    return rc, out + err


def _go_fell_back(rc, text, cause="body-outside-fragment"):
    assert rc == 1, text
    assert "SAFE" not in text and "REFUTED" not in text and "SOLVER ERROR" not in text, text
    line = next(x for x in text.splitlines() if "fell back from body-faithful verification:" in x)
    assert f"go ({cause})" in line, text


# l_gen is written here, not in a fixture file: hspec G1-S5-1 reads each fixture
# outside fixtures/generics as a program without generics.
RECORD = {
    "l_div": (FIX / "l_div.llmll").read_text(encoding="utf-8"),
    "l_pair": (FIX / "l_pair.llmll").read_text(encoding="utf-8"),
    "l_gen": "(def-shell app :type-params [a] [f: (fn [a] -> int) x: a] -> int (post true) (f x))\n"
             + _go(f"(app {BAD} x)"),
}


@pytest.mark.parametrize("name", list(RECORD))
def test_a_lambda_that_may_stop_makes_the_caller_fall_back(tmp_path, name):
    rc, text = _strict(tmp_path, RECORD[name])
    _go_fell_back(rc, text)
    assert "Refused by: lambda." in text


MAY_STOP = {
    "unwrap-by-name": APPR + _go("(appr unwrap r)", f"r: {RES}"),
    # The parameter's type is not written as a function type at the call.
    "unwrap-at-an-alias": f"(type F (fn [{RES}] -> int))\n"
                          f"(def-shell appr [f: F r: {RES}] -> int (post true) (f r))\n"
                          + _go("(appr unwrap r)", f"r: {RES}"),
    "unwrap-at-a-type-parameter": "(def-shell k :type-params [a] [f: a x: int] -> int (post true) x)\n"
                                  + _go("(k unwrap x)"),
    "unwrap-in-a-list": _go("(list-prepend unwrap fs)", f"fs: list[(fn [{RES}] -> int)]",
                            f"list[(fn [{RES}] -> int)]"),
    "literal-match": APP + _go("(app (fn [y: int] (match y (0 1) (1 2))) x)"),
    "map-get": APP + _go("(app (fn [y: int] (map-get m y)) x)", "m: map[int,int] x: int"),
    "in-a-let": APP + _go(f"(let [[a (app {BAD} x)]] (+ a 1))"),
    "in-a-branch": APP + _go(f"(if (> x 0) (app {BAD} x) 0)"),
    "in-a-condition": APP + _go(f"(if (> (app {BAD} x) 0) 1 0)"),
    "in-an-operand": APP + _go(f"(+ 1 (app {BAD} x))"),
    "in-a-scrutinee": f"(def-shell apo [f: (fn [int] -> int) x: int] -> {RES} (post true) (ok x))\n"
                      + _go(f"(match (apo {BAD} x) ((Success v) v) ((Error e) 0))"),
    "in-a-lambda": APP + _go(f"(app (fn [z: int] (app {BAD} z)) x)"),
    "one-call-of-two": APP + _go(f"(+ (app (fn [y: int] y) x) (app {BAD} x))"),
    "function-parameter-callee": _go(f"(h {BAD} x)", "h: (fn [(fn [int] -> int) int] -> int) x: int"),
    "call-for-its-pre-only": "(def-shell ap [f: (fn [int] -> int) x: int] -> int (pre (> x 0)) (post true) (f x))\n"
                             + _go(f"(let [[a (ap {BAD} 1)]] x)"),
    "recursive-caller": APP + "(def-shell go [n: int] -> int (pre (>= n 0)) (post true) (decreases n) "
                              f"(if (= n 0) 0 (app {BAD} (go (- n 1)))))\n",
}


@pytest.mark.parametrize("case", list(MAY_STOP))
def test_every_way_to_pass_a_function_that_may_stop_falls_back(tmp_path, case):
    _go_fell_back(*_strict(tmp_path, MAY_STOP[case]))


def test_a_hole_in_the_lambda_is_an_unfilled_hole_of_the_caller(tmp_path):
    _go_fell_back(*_strict(tmp_path, APP + _go("(app (fn [y: int] ?h) x)")), cause="unfilled-hole")


LIB = (APP + f"(type F (fn [{RES}] -> int))\n"
       f"(def-shell appr [f: F r: {RES}] -> int (post true) (f r))\n(export app appr)\n")


@pytest.mark.parametrize("head,body,params,safe", [
    ("(import lib)\n", f"(lib.app {BAD} x)", "x: int", False),
    ("(import lib)\n(open lib)\n", f"(app {BAD} x)", "x: int", False),
    ("(import lib)\n(open lib)\n", "(appr unwrap r)", f"r: {RES}", False),
    ("(import lib)\n(open lib)\n", "(app (fn [y: int] (+ 1 y)) x)", "x: int", True),
], ids=["qualified", "opened", "unwrap-at-an-alias", "cannot-stop"])
def test_an_imported_callee_is_read_the_same_way(tmp_path, head, body, params, safe):
    (tmp_path / "lib.llmll").write_text(LIB, encoding="utf-8")
    assert _run(tmp_path, "verify", "lib.llmll")[0] == 0
    rc, text = _strict(tmp_path, head + _go(body, params))
    if safe:
        assert rc == 0 and "SAFE" in text, text
    else:
        _go_fell_back(rc, text)


CANNOT_STOP = {
    "l_ok": (FIX / "l_ok.llmll").read_text(encoding="utf-8"),
    "named-function": APP + "(def-shell inc [y: int] -> int (post (= result (+ y 1))) (+ y 1))\n"
                      + _go("(app inc x)"),
    "total-builtin": "(def-shell aps [f: (fn [string] -> int) s: string] -> int (post true) (f s))\n"
                     + _go("(aps string-length s)", "s: string"),
    "captured-variable": APP + _go("(app (fn [y: int] (+ y x)) x)"),
    "match-with-a-catch-all": APP + _go("(app (fn [y: int] (match y (0 1) (_ 2))) x)"),
    "int-parameter-named-mod": "(def-shell idi [x: int] -> int (post (= result x)) x)\n"
                               + _go("(idi mod)", "mod: int"),
}


@pytest.mark.parametrize("case", list(CANNOT_STOP))
def test_a_function_that_cannot_stop_keeps_the_proof(tmp_path, case):
    rc, text = _strict(tmp_path, CANNOT_STOP[case])
    assert rc == 0 and "SAFE" in text, text
    assert "body-fallback" not in text, text


@pytest.mark.parametrize("arg", ["inv", "(fn [y: int] (inv y))"], ids=["by-name", "in-a-lambda"])
def test_a_callee_with_a_pre_keeps_its_disclosure(tmp_path, arg):
    rc, text = _strict(tmp_path, APP + INV + _go(f"(app {arg} x)"))
    assert rc == 1, text
    assert "call-pre unchecked: go -> inv" in text
    assert "body-fallback" not in text, text


def test_a_sidecar_of_the_old_compiler_is_rechecked(tmp_path):
    """llmll 0.53.0 wrote this sidecar for l_div.llmll: `go` verified, under stamp
    "24". The hashes are the file's real ones, so only the stamp discards it."""
    shutil.copy(FIX / "l_div.llmll", tmp_path)
    side = json.loads((FIX / "l_div.v0.53.0.sidecar.json").read_text(encoding="utf-8"))
    assert side["checker_soundness_version"] == "24"
    assert side["go"]["post"]["display_level"]["level"] == "verified"
    f = tmp_path / "l_div.llmll.verified.json"

    def levels():
        rc, out, err = _run(tmp_path, "--json", "trust-report", "l_div.llmll")
        assert rc == 0, out + err
        return {e["name"]: e["post_level"] for e in json.loads(out)["entries"]}

    f.write_text(json.dumps(side), encoding="utf-8")
    assert levels() == {"app": "asserted", "go": "asserted"}
    assert _run(tmp_path, "verify", "l_div.llmll")[0] == 0
    new = json.loads(f.read_text(encoding="utf-8"))
    assert new["checker_soundness_version"] == "25"
    assert new["go"]["post"]["display_level"]["level"] == "asserted"
    assert {k: v.split(" ")[0] for k, v in levels().items()} == {"app": "verified", "go": "asserted"}


# ---- step 3: GENERIC-CALL-UNCHECKED-1 ----------------------------------------

NEED = "(def-shell need :type-params [a] [x: a n: int] -> int (pre (> n 5)) (post (= result n)) n)\n"
GOOD = "(def-shell good [n: int] -> int (pre (> n 5)) (post (= result n)) (need n n))\n"
OK1 = "(def-shell ok1 [n: int] -> int (post (= result n)) n)\n"
SLOTS = {"init": "(ini 0)", "step": "st", "done?": "dn", "on-done": "bye", "status": "cd"}
CALLS = {
    "init": "(ini %s)",
    "step": '(fn [s: int r: Response] (pair (+ s %s) (wasi.io.stdout "s\\n")))',
    "done?": "(fn [s: int] (>= s %s))",
    "on-done": "(fn [s: int] (wasi.io.stdout (int-to-string %s)))",
    "status": "(fn [s: int] (- %s 1))",
}


def _main(src, **slots):
    """A cli program that says hi, steps to 2, says bye and exits 0."""
    s = {**SLOTS, **{k.replace("_", "-"): v for k, v in slots.items()}}
    return ("(import wasi.io (capability stdout))\n" + src
            + '(def-shell ini [n: int] (pair n (wasi.io.stdout "hi\\n")))\n'
            + '(def-shell st [s: int r: Response] (pair (+ s 1) (wasi.io.stdout "s\\n")))\n'
            + "(def-shell dn [s: int] -> bool (>= s 2))\n"
            + '(def-shell bye [s: int] -> Command (wasi.io.stdout "bye\\n"))\n'
            + "(def-shell cd [s: int] -> int 0)\n"
            + "(def-main :mode cli " + " ".join(f":{k} {v}" for k, v in s.items()) + ")\n")


def _verify(tmp_path, src, *flags):
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    rc, out, err = _run(tmp_path, "verify", "p.llmll", *flags)
    return rc, out + err


def _strict_causes(tmp_path):
    rc, out, err = _run(tmp_path, "--json", "verify", "p.llmll", "--strict-verified-core")
    doc = json.loads(out)
    assert doc["exit_code"] == rc, doc
    return rc, {e["cause"]: e for e in doc.get("strict_errors", [])}


def _head(text):
    (line,) = [l for l in text.splitlines() if "(liquid-fixpoint)" in l]
    return line


def _main_edge(tmp_path, src, callee):
    """`def-main -> callee` in the headline, in JSON and in the strict gate."""
    rc, text = _verify(tmp_path, src)
    assert rc == 0 and _head(text).startswith("\u26a0"), text
    assert f"def-main -> {callee}" in _head(text), text
    assert "(no call gives" not in text, text
    rc, out, _ = _run(tmp_path, "--json", "verify", "p.llmll")
    doc = json.loads(out)
    assert {"caller": "def-main", "callee": callee} in doc["call_pre_unchecked"], doc
    assert doc["all_proved"] is False and doc["generic_unverified"] == [], doc
    rc, causes = _strict_causes(tmp_path)
    assert rc == 1 and f"def-main -> {callee}" in causes["call_pre_unchecked"]["msg"], causes


@pytest.mark.parametrize("slot", list(SLOTS))
def test_a_generic_called_in_a_def_main_slot_is_an_unchecked_edge(tmp_path, slot):
    s = dict(SLOTS)
    s[slot] = CALLS[slot] % "(need true 1)"
    _main_edge(tmp_path, _main(NEED + GOOD, **s), "need@[bool]")


BY_NAME = {
    "done?": "(def-shell g :type-params [a] [x: a] -> bool (pre false) (post (= result true)) true)\n"
             "(def-shell good [n: int] -> bool (pre false) (post (= result true)) (g n))\n",
    "on-done": '(def-shell g :type-params [a] [x: a] -> Command (pre false) (wasi.io.stdout "x"))\n'
               "(def-shell good [n: int] -> Command (pre false) (g n))\n" + OK1,
    "status": "(def-shell g :type-params [a] [x: a] -> int (pre false) (post (= result 0)) 0)\n"
              "(def-shell good [n: int] -> int (pre false) (post (= result 0)) (g n))\n",
}


@pytest.mark.parametrize("slot", list(BY_NAME))
def test_a_generic_named_in_a_def_main_slot_is_an_unchecked_edge(tmp_path, slot):
    """The harness calls it with the state."""
    _main_edge(tmp_path, _main(BY_NAME[slot], **{slot: "g"}), "g@[int]")


def test_a_generic_named_in_a_slot_is_read_at_the_state_type(tmp_path):
    g = "(def-shell g :type-params [a] [x: a] -> int (post (= result %s)) 0)\n"
    src = _main(g, status="g").replace(" s: int", " s: string").replace("[s: int", "[s: string") \
        .replace("(ini 0)", '(ini "a")').replace("[n: int]", "[n: string]").replace("(+ s 1)", "s") \
        .replace("(>= s 2)", "true")
    rc, text = _verify(tmp_path, src % "0")
    assert rc == 0 and "g@[string]" in text and "(no call gives" not in text, text
    rc, text = _verify(tmp_path, src % "1")
    assert rc == 1 and "REFUTED (liquid-fixpoint): g@[string]" in text, text


def test_a_generic_passed_on_inside_a_slot_is_not_read_at_the_state_type(tmp_path):
    """Here `c` runs on strings. A proof at int would hide that nothing read it at string."""
    src = ("(def-shell c :type-params [(a ord)] [x: a] -> int (post (= result 0)) (if (> (compare x x) 0) 1 0))\n" + OK1)
    call = '(fn [s: int] (- (list-length (list-map (list-append (list-empty) "a") c)) 1))'
    rc, text = _verify(tmp_path, _main(src, status=call))
    assert rc == 0 and _head(text).endswith("1 generic not verified (no call gives it a type): c"), text
    assert "c@[" not in text, text
    rc, causes = _strict_causes(tmp_path)
    assert rc == 1 and causes["generic_uninstantiated"]["fns"] == ["c"], causes


BY_NAME_G = ("(def-shell c :type-params [a] [x: a] -> bool (pre false) (post (= result true)) true)\n"
             "(def-shell good [n: int] -> bool (pre false) (post (= result true)) (c n))\n")
STRINGS = '(list-length (list-filter (list-append (list-empty) "a") c))'


@pytest.mark.parametrize("where", ["function", "slot"])
def test_a_use_by_name_at_an_unknown_type_is_reported_beside_a_copy(tmp_path, where):
    """`good` gives `c` a copy at int. The use of `c` on strings has none."""
    src = (_main(BY_NAME_G, status=f"(fn [s: int] (- {STRINGS} 1))") if where == "slot"
           else BY_NAME_G + f"(def-shell go [n: int] -> int (post true) {STRINGS})\n")
    rc, text = _verify(tmp_path, src)
    assert rc == 0 and _head(text).endswith("(no call gives it a type): c"), text
    assert "body-faithful: good, " in text and "c@[int]" in text, text
    rc, causes = _strict_causes(tmp_path)
    assert rc == 1 and causes["generic_uninstantiated"]["fns"] == ["c"], causes
    assert "a use of c in this file has no known type" in causes["generic_uninstantiated"]["msg"], causes
    rc, text = _verify(tmp_path, src, "--spec-coverage")
    assert rc == 0 and "not verified, no call gives it a type: c\n" in text, text


def test_an_on_done_lambda_takes_the_state_type_of_the_step(tmp_path):
    g = '(def-shell g :type-params [a] [x: a] -> Command (pre false) (wasi.io.stdout "x"))\n'
    _main_edge(tmp_path, _main(g + OK1, on_done="(fn [s] (g s))"), "g@[int]")


def test_a_generic_step_over_a_list_of_unknown_type_is_not_read_at_int(tmp_path):
    """The state is a list of an element type that the step leaves open."""
    src = ("(import wasi.io (capability stdout))\n" + OK1
           + "(def-shell g :type-params [a] [s: list[a] r: Response] -> (list[a], Command) (pre false)"
           + ' (pair s (wasi.io.stdout "x")))\n'
           + '(def-main :mode cli :init (pair (list-append (list-empty) "a") (wasi.io.stdout "x")) :step g'
           + " :done? (fn [s] true))\n")
    rc, text = _verify(tmp_path, src)
    assert rc == 0 and "g@[" not in text and _head(text).endswith("(no call gives it a type): g"), text


@pytest.mark.parametrize("line,slots", [
    ("a", ":done? c"),
    ("a", ":done? (fn [s] true) :status ci"),
    ("a", ":done? (fn [s] true) :on-done co"),
    ("b", ":done? c")], ids=["done", "status", "on-done", "line-of-another-type"])
def test_a_state_of_a_generic_step_leaves_no_slot_at_int(tmp_path, line, slots):
    """The line, or the step's result, may fix the element type, so (list-empty) does not leave it open."""
    src = ("(import wasi.io (capability stdout))\n" + OK1
           + "(def-shell k :type-params [(a ord)] [v: a] -> bool (post (= result true)) (= (compare v v) 0))\n"
           + "(def-shell ci :type-params [(a ord)] [x: list[a]] -> int (post true)"
           + " (list-length (list-filter x (fn [v: a] (k v)))))\n"
           + "(def-shell c :type-params [(a ord)] [x: list[a]] -> bool (post true) (= (ci x) 3))\n"
           + "(def-shell co :type-params [(a ord)] [x: list[a]] -> Command"
           + ' (if (= (ci x) 0) (wasi.io.stdout "z") (wasi.io.stdout "y")))\n'
           + f"(def-shell g :type-params [{'a' if line == 'a' else 'a b'}] [s: list[a] l: {line} r: Response]"
           + ' (pair s (wasi.io.stdout "x")))\n'
           + f'(def-main :mode console :init (pair (list-empty) (wasi.io.stdout "x")) :step g {slots})\n')
    rc, text = _verify(tmp_path, src)
    assert rc == 0 and "k@[" not in text and "ci@[" not in text, text
    assert _head(text).startswith("\u26a0"), text


def test_a_generic_step_over_its_own_state_is_reported(tmp_path):
    src = ("(import wasi.io (capability stdout))\n" + OK1
           + "(def-shell g :type-params [a] [s: list[a] r: Response] -> (list[a], Command) (pre false)"
           + ' (pair s (wasi.io.stdout "x")))\n(def-shell gd :type-params [a] [s: list[a]] -> bool (pre false) true)\n'
           + '(def-main :mode cli :init (pair (list-empty) (wasi.io.stdout "x")) :step g :done? gd)\n')
    rc, text = _verify(tmp_path, src)
    assert rc == 0 and "g@[" not in text and "gd@[" not in text, text
    assert _head(text).endswith("(no call gives them a type): g, gd"), text
    rc, causes = _strict_causes(tmp_path)
    assert rc == 1 and causes["generic_uninstantiated"]["fns"] == ["g", "gd"], causes


@pytest.mark.parametrize("head,call", [
    ("(import glib)\n", "(glib.need true 1)"), ("(import glib)\n(open glib)\n", "(need true 1)")],
    ids=["qualified", "opened"])
@pytest.mark.parametrize("slot", ["init", "on-done"])
def test_an_imported_generic_called_from_def_main(tmp_path, head, call, slot):
    (tmp_path / "glib.llmll").write_text(NEED + "(export need)\n", encoding="utf-8")
    _main_edge(tmp_path, _main(head + OK1, **{slot: CALLS[slot] % call}), "glib.need@[bool]")


@pytest.mark.parametrize("slot", list(SLOTS))
def test_a_generic_that_only_def_main_calls_is_verified_as_an_instance(tmp_path, slot):
    idg = "(def-shell idg :type-params [a] [x: a n: int] -> int (post (= result n)) %s)\n"
    call = CALLS[slot] % "(idg true 1)"
    rc, text = _verify(tmp_path, _main(idg % "n", **{slot: call}))
    assert rc == 0 and _head(text).startswith("\u2705"), text
    assert "body-faithful: idg@[bool]" in text and "(no call gives" not in text, text
    rc, causes = _strict_causes(tmp_path)
    assert "generic_uninstantiated" not in causes and "call_pre_unchecked" not in causes, causes
    rc, text = _verify(tmp_path, _main(idg % "(+ n 1)", **{slot: call}))
    assert rc == 1 and "REFUTED (liquid-fixpoint): idg@[bool]" in text, text


def test_an_on_done_with_no_generic_is_read_as_before(tmp_path):
    """`check` does not type :on-done. That did not change for these programs."""
    src = _main(OK1, on_done="(fn [s: int] (wasi.io.stdout s))")
    rc, text = _verify(tmp_path, src)
    assert rc == 0 and _head(text).startswith("\u2705"), text


def test_a_program_with_a_generic_in_def_main_runs(tmp_path):
    slots = {k: CALLS[k] % "(idg true 1)" for k in SLOTS}
    src = _main("(def-shell idg :type-params [a] [x: a n: int] -> int (post (= result n)) n)\n", **slots)
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], "run", "p.llmll"], cwd=tmp_path, capture_output=True,
                       text=True, timeout=600, stdin=subprocess.DEVNULL)
    assert p.returncode == 0 and p.stdout.splitlines() == ["hi", "1"], p.stdout + p.stderr


def _g(body, params="z: a n: int", extra=""):
    return f"(def-shell d :type-params [a] [{params}] -> int {extra}{body})\n"


PRE = "(def-shell need [n: int] -> int (pre (> n 5)) (post (= result n)) n)\n"
RESP = "Result[int, string]"
OWES = {
    "g_pre": PRE + _g("(need n)"),
    "g_dec": _g("(d z n)", extra="(decreases n) "),
    "g_div": _g("(/ 10 n)"),
    "mod": _g("(mod 10 n)"),
    "unwrap": _g("(unwrap r)", f"z: a r: {RESP}"),
    "hole": _g("?h"),
    "hole-below": _g("(if (> n 0) ?h n)"),
    "pre-in-a-lambda": PRE + _g("(list-length (list-map xs (fn [y: int] (need y))))", "z: a xs: list[int]"),
    "div-in-a-lambda": _g("(list-length (list-map xs (fn [y: int] (/ 10 y))))", "z: a xs: list[int]"),
    "pre-by-name": PRE + _g("(list-length (list-map xs need))", "z: a xs: list[int]"),
    "unwrap-by-name": _g("(list-length (list-map xs unwrap))", f"z: a xs: list[{RESP}]"),
    "refined-parameter": "(type Pos (where [x: int] (> x 0)))\n(def-shell f [k: Pos] -> int k)\n" + _g("(f n)"),
}


@pytest.mark.parametrize("case", list(OWES))
def test_an_uncalled_generic_that_owes_a_check_is_named(tmp_path, case):
    rc, text = _verify(tmp_path, OWES[case] + OK1)
    head = _head(text)
    assert rc == 0 and head.startswith("\u26a0"), text
    assert "1 generic not verified (no call gives it a type): d" in head, text
    rc, out, _ = _run(tmp_path, "--json", "verify", "p.llmll")
    doc = json.loads(out)
    assert doc["generic_unverified"] == ["d"] and doc["all_proved"] is False, doc
    rc, causes = _strict_causes(tmp_path)
    assert rc == 1 and causes["generic_uninstantiated"]["fns"] == ["d"], causes
    rc, text = _verify(tmp_path, OWES[case] + OK1, "--strict-verified-core")
    assert rc == 1 and "ERROR: --strict-verified-core: 1 generic(s) not verified (no call gives it a type), " \
        "call each once at a concrete type in this file to verify it: d\n" in text, text


def test_an_imported_function_with_a_pre_is_a_reason_too(tmp_path):
    (tmp_path / "lib.llmll").write_text(PRE + "(export need)\n", encoding="utf-8")
    assert _run(tmp_path, "verify", "lib.llmll")[0] == 0
    for head, call in (("(import lib)\n", "(lib.need n)"), ("(import lib)\n(open lib)\n", "(need n)")):
        rc, text = _verify(tmp_path, head + _g(call) + OK1)
        assert rc == 0 and _head(text).endswith("(no call gives it a type): d"), text


OWES_NOTHING = {
    "g_rec": _g("(d z n)"),
    "c_g3_nocontract": (FIX.parent / "verdict_fixes_1" / "generics" / "c_g3_nocontract.llmll").read_text(encoding="utf-8"),
    "match-on-a-user-sum": "(type C (| Red int) (| Blue int))\n" + _g("(match c ((Red n) n) ((Blue m) m))", "z: a c: C"),
    "calls-a-function-with-no-pre": "(def-shell f [k: int] -> int (post (= result k)) k)\n" + _g("(f n)"),
    "shadowed-pre": PRE + _g("(need n)", "z: a need: (fn [int] -> int) n: int"),
    "parameter-named-mod": _g("(+ mod n)", "z: a mod: int n: int"),
    "local-named-mod": _g("(let [(mod n)] (+ mod 1))"),
}


@pytest.mark.parametrize("case", list(OWES_NOTHING))
def test_an_uncalled_generic_that_owes_nothing_is_not_named(tmp_path, case):
    src = OWES_NOTHING[case] + ("" if case == "c_g3_nocontract" else OK1)
    for flags in ([], ["--strict-verified-core"]):
        rc, text = _verify(tmp_path, src, *flags)
        assert rc == 0 and _head(text).endswith("p.llmll \u2014 SAFE (liquid-fixpoint)"), text
        assert _head(text).startswith("\u2705"), text


def test_an_imported_generic_that_owes_a_check_is_not_named_in_the_importer(tmp_path):
    (tmp_path / "glib.llmll").write_text(OWES["g_div"] + "(export d)\n", encoding="utf-8")
    rc, text = _verify(tmp_path, "(import glib)\n(open glib)\n" + OK1, "--strict-verified-core")
    assert rc == 0 and _head(text).startswith("\u2705"), text


COVER = "(def-shell g :type-params [a] [x: a n: int] -> int (post (= result 7)) n)\n"


def test_an_uncalled_contracted_generic_lowers_the_coverage(tmp_path):
    rc, text = _verify(tmp_path, COVER + OK1, "--spec-coverage")
    assert rc == 0, text
    rc, bare, _ = _run(tmp_path, "spec-coverage", "p.llmll")
    assert rc == 0 and bare == text[text.index("Spec Coverage Report"):], bare
    assert "Functions with contracts:     2 / 2 " in bare and "Verified:                   1\n" in bare, bare
    assert "not verified, no call gives it a type: g\n" in bare, bare
    assert "Effective coverage: 50% (1/2)" in bare, bare
    _, out, _ = _run(tmp_path, "--json", "verify", "p.llmll", "--spec-coverage")
    _, out2, _ = _run(tmp_path, "--json", "spec-coverage", "p.llmll")
    s = json.loads(out)["spec_coverage"]["summary"]
    assert s == json.loads(out2)["summary"]
    assert (s["contracted"], s["verified"], s["total"], s["generic_unverified"]) == (2, 1, 2, 1), s
    assert s["effective_coverage"] == s["spec_coverage"] == 0.5, s


def test_a_called_generic_is_covered_and_adds_no_key(tmp_path):
    rc, text = _verify(tmp_path, COVER.replace("7", "n") + OK1
                       + "(def-shell u [n: int] -> int (post (= result n)) (g true n))\n", "--spec-coverage")
    assert rc == 0 and "Effective coverage: 100% (3/3)" in text and "no call gives" not in text, text
    _, out, _ = _run(tmp_path, "--json", "verify", "p.llmll", "--spec-coverage")
    assert "generic_unverified" not in json.loads(out)["spec_coverage"]["summary"]
