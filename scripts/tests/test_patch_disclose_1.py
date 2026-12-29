"""PATCH-CALLPRE-DISCLOSE-1: `patch` does not say that nothing checked a call.

`patch`, `refine` and POST /patch gave `PatchSuccess` for a file with a call
whose precondition nothing checked. `verify` names that call. The result now has
the key `call_pre_unchecked`, with the name and shape that `verify --json` uses.

A fill outside a body checks the whole file, and the list is the list of
`verify`. A fill of a body checks the patched function, its copies when it is
generic, and its call cycle, and the list holds the calls of those only, and the
calls inside the imported functions that they reach. An unchecked call elsewhere
is not blamed on the fill.

Each cell compares the list with `verify --json` on the written file. `?h` is
the hole. Each cell works in `tmp_path`.
"""
import contextlib
import json
import os
import random
import shutil
import socket
import subprocess
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIMIT_S = 60
PROOF = "--require-proof"


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout, p.stderr


def _emit(d, name, src):
    (d / f"{name}.llmll").write_text(src, encoding="utf-8")
    rc, out, err = _run(d, "build", f"{name}.llmll", "--emit", "-o", f"out_{name}")
    assert rc == 0, out + err
    return d / f"out_{name}" / f"{name}.ast.json"


def _request(d, src, fill, pointer, added="", lib=None):
    """Write the file, check out its hole, and give the patch request. The value
    is read from the same source with the fill in place, so it is written as
    LLMLL and not as JSON."""
    if lib is not None:
        (d / "lib.llmll").write_text(lib, encoding="utf-8")
    f = d / "p.ast.json"
    shutil.copy(_emit(d, "p", src), f)
    statements = json.loads(_emit(d, "filled", src.replace("?h", fill) + added).read_text())["statements"]
    value = {"statements": statements}
    for key in pointer.split("/")[1:]:
        value = value[int(key) if isinstance(value, list) else key]
    rc, out, err = _run(d, "--json", "checkout", f.name, pointer)
    assert rc == 0, out + err
    ops = [{"op": "replace", "path": pointer, "value": value}]
    if added:
        ops.append({"op": "add", "path": "/statements/-", "value": statements[-1]})
    return f, {"token": json.loads(out)["token"], "patch": ops}


def _cli(f, body, *flags, cmd="patch"):
    (f.parent / "q.json").write_text(json.dumps(body), encoding="utf-8")
    rc, out, err = _run(f.parent, "--json", cmd, f.name, "q.json", *flags)
    doc = json.loads(out)
    assert (rc == 0) == (doc["result"] == "PatchSuccess"), out + err
    return doc


def _edges(doc):
    assert all(set(e) == {"caller", "callee"} for e in doc["call_pre_unchecked"]), doc
    return [f"{e['caller']} -> {e['callee']}" for e in doc["call_pre_unchecked"]]


def _verify(f):
    rc, out, err = _run(f.parent, "--json", "verify", f.name)
    assert rc == 0, out + err
    return _edges(json.loads(out))


NEED = "(def-shell need [x: int] -> int (pre (> x 5)) (post (= result x)) x)\n"
G = "(def-shell g [x: int] -> int (pre ?h) (post (= result x)) x)\n"
OLD = "(def-shell old [y: int] -> int (need 1))\n"
F = "(def-shell f [y: int] -> int ?h)\n"
F_POST = "(def-shell f [y: int] -> int (post (= result y)) ?h)\n"
LIB = NEED + "(def-shell wrapi [x: int] -> int (need 1))\n(export need wrapi)\n"
LAMBDA = "(let [(q (list-map xs (fn [e: int] (need 1))))] 0)"
KG = "(def-shell k :type-params [a] [x: a n: int] -> int {body})\n(def-shell u [n: int] -> int (k 1 n))\n"
PRE0, BODY0, BODY1, BODY2 = "/statements/0/pre", "/statements/0/body", "/statements/1/body", "/statements/2/body"

# Each row: source, fill, pointer, the list of `patch`, and what `verify` names
# besides when the two differ.
CASES = {
    # w1: the fill gives `g` a precondition, and `f`, with no post, breaks it
    "a-contract-fill": (G + "(def-shell f [y: int] -> int (g 1))\n", "(> x 5)", PRE0, ["f -> g"], []),
    "a-body-with-no-post": (NEED + F, "(need 1)", BODY1, ["f -> need"], []),  # w2
    # l1: `f` has a post, and `verification` says that its body was proved
    "a-call-in-a-lambda": (NEED + "(def-shell f [xs: list[int]] -> int (post (>= result 0)) ?h)\n",
                           LAMBDA, BODY1, ["f -> need"], []),
    # w6: `f` has a post, but falls back on a collision of two names
    "a-caller-that-falls-back": (G + "(def-shell f [a-b: int a_b: int] -> int (post (>= result 0)) (g 1))\n",
                                 "(> x 5)", PRE0, ["f -> g"], []),
    "an-imported-function": ("(import lib)\n" + F, "(lib.need 1)", BODY1, ["f -> lib.need"], []),  # x1
    "inside-an-imported-function": ("(import lib)\n" + F_POST, "(let [(k (lib.wrapi 1))] y)", BODY1,
                                    ["lib.wrapi -> lib.need"], []),  # x2
    # w4 and x3: the unchecked call is older, and the fill did not cause it
    "an-old-call": (NEED + OLD + F_POST, "y", BODY2, [], ["old -> need"]),
    "an-old-import": ("(import lib)\n(def-shell h [y: int] -> int (lib.wrapi y))\n" + F_POST, "y", BODY2,
                      [], ["lib.wrapi -> lib.need"]),
    # w4 with a fill outside a body: the whole file is checked
    "an-old-call-and-a-contract-fill": (NEED + OLD + "(def-shell f [y: int] -> int (post ?h) y)\n",
                                        "(= result y)", "/statements/2/post", ["old -> need"], []),
    # `ok1` is correct, and the check of the fill does not read its body
    "a-checked-call-elsewhere": (NEED + "(def-shell ok1 [y: int] -> int (post (= result 7)) (need 7))\n" + F_POST,
                                 "y", BODY2, [], []),
    "def-main": (G + '(def-shell fin [s: int] -> bool (post true) (>= s 1))\n'
                 '(def-main :mode cli :init (pair 0 (wasi.io.stdout (int-to-string (g 1)))) '
                 ':step (fn [s: int r: Response] (pair (+ s 1) (wasi.io.stdout "|"))) :done? fin)\n'
                 "(import wasi.io (capability stdout))\n",
                 "(> x 5)", PRE0, ["def-main -> g"], []),
    "a-generic": (KG.format(body="?h") + NEED, "(need 1)", BODY0, ["k@[int] -> need"], []),
    "an-old-generic": (KG.format(body="(need 1)") + F_POST + NEED, "y", BODY2, [], ["k@[int] -> need"]),
    "itself-in-a-lambda": ("(def-shell f [y: int] -> int (pre (> y 5)) (post true) ?h)\n",
                           "(let [(q (list-map (list-empty) (fn [e: int] (f 1))))] 0)", BODY0, ["f -> f"], []),
    # the fill closes a cycle with `h`, so `h` is checked and its calls are listed
    "a-call-cycle": (NEED + "(def-shell h [n: int] -> int (pre (>= n 0)) (post true) (decreases n) "
                     "(if (= n 0) (let [(q (list-map (list-empty) (fn [e: int] (need 1))))] 0) (f (- n 1))))\n"
                     "(def-shell f [n: int] -> int (pre (>= n 0)) (post true) (decreases n) ?h)\n",
                     "(if (= n 0) 0 (h (- n 1)))", BODY2, ["h -> need"], []),
}


@pytest.mark.parametrize("case", list(CASES))
def test_the_result_names_the_unchecked_calls(tmp_path, case):
    src, fill, pointer, want, elsewhere = CASES[case]
    f, body = _request(tmp_path, src, fill, pointer, lib=LIB)
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == want, doc
    assert sorted(_verify(f)) == sorted(want + elsewhere)
    if case == "a-call-in-a-lambda":
        assert doc["verification"] == [{"fn": "f", "body_faithful": True}], doc


def test_a_function_withdrawn_after_the_solver_counts_as_unchecked(tmp_path):
    """The two results of `gl` may differ for the solver, so `hl` falls back after
    a SAFE answer, and nothing vouches for its call of `need`."""
    src = (NEED + "(def-shell gl [xs: list[int]] -> int (post (>= result 0)) (list-length xs))\n"
           "(def-shell hl [xs: list[int]] -> int (post (= result 0)) ?h)\n")
    f, body = _request(tmp_path, src, "(let [(k (need 7))] (- (gl xs) (gl xs)))", BODY2)
    refused = _cli(f, body, PROOF)
    assert refused["result"] == "PatchNotProved" and "call_pre_unchecked" not in refused, refused
    doc = _cli(f, body)
    assert doc["verification"][0]["fallback_cause"] == "abstraction-unsafe", doc
    assert _edges(doc) == ["hl -> need"] == _verify(f), doc


def test_a_refine_names_the_unchecked_call(tmp_path):
    """w7."""
    f, body = _request(tmp_path, NEED + F, "(need (k y))", BODY1,
                       added="(def-shell k [z: int] -> int (post (> result z)) ?kb)\n")
    doc = _cli(f, body, cmd="refine")
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == ["f -> need"] == _verify(f), doc


def test_a_call_that_the_verifier_checks_is_still_refused(tmp_path):
    """w1 with a post on `f`: the caller has a proof, and the proof fails."""
    f, body = _request(tmp_path, G + "(def-shell f [y: int] -> int (post (= result 1)) (g 1))\n", "(> x 5)", PRE0)
    before = f.read_bytes()
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchVerifyError" and "call_pre_unchecked" not in doc, doc
    assert f.read_bytes() == before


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


def test_the_server_gives_the_same_key(tmp_path):
    src, fill, pointer, want, _ = CASES["a-contract-fill"]
    f, body = _request(tmp_path, src, fill, pointer)
    with _server(tmp_path) as base:
        req = urllib.request.Request(base + "/patch", data=json.dumps({"file": str(f), **body}).encode(),
                                     headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=LIMIT_S) as r:
            doc = json.loads(r.read())
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == want == _verify(f), doc


# ---- the two rules, on generated programs -------------------------------------

PROGRAMS, SEED = 40, 20261229
# The checker refuses one top-level name in two modules, so the import has its own.
GEN_LIB = LIB.replace("need", "low")
CALLS = ["y", "(need 7)", "(need y)", "(lib.low 1)", "(lib.wrapi y)", "(old y)",
         "(let [(q (list-map (list-empty) (fn [e: int] (need 1))))] y)",
         "(let [(q (list-map (list-empty) need))] y)", "(+ (need 9) (lib.wrapi 1))"]


def _checked(body):
    """`body` where a post makes the verifier check each direct call."""
    return body.replace("(need y)", "(need 8)").replace("(lib.low 1)", "(lib.low 8)")


def _program(rng):
    """A source with one hole, its fill, the pointer, and if it is in a body."""
    whole = rng.random() < 0.4
    fns = []
    for i in range(rng.randint(1, 4)):
        body, post = rng.choice(CALLS), rng.random() < 0.5
        fns.append(f"(def-shell h{i} [y: int] -> int " + (f"(post true) {_checked(body)})" if post else f"{body})"))
    body, post = rng.choice(CALLS), rng.random() < 0.5
    body = _checked(body) if post else body
    clause = "(post ?h) " if whole else "(post true) " if post else ""
    at = rng.randint(0, len(fns))
    fns.insert(at, f"(def-shell f [y: int] -> int {clause}{_checked(body) if whole else '?h'})")
    src = "(import lib)\n" + NEED + OLD + "\n".join(fns) + "\n"
    return src, "true" if whole else body, f"/statements/{at + 3}/{'post' if whole else 'body'}", whole


def test_the_list_agrees_with_verify_on_generated_programs(tmp_path):
    rng = random.Random(SEED)
    programs = [_program(rng) for _ in range(PROGRAMS)]

    def run(item):
        i, (src, fill, pointer, whole) = item
        d = tmp_path / str(i)
        d.mkdir()
        f, body = _request(d, src, fill, pointer, lib=GEN_LIB)
        doc = _cli(f, body)
        assert doc["result"] == "PatchSuccess", (src, fill, doc)
        return src + "\n; fill: " + fill, whole, _edges(doc), _verify(f)

    with ThreadPoolExecutor(4) as pool:
        rows = list(pool.map(run, enumerate(programs)))
    for src, whole, got, full in rows:
        if whole:
            assert got == full, src
        else:
            assert set(got) <= set(full), src
            assert [e for e in got if e.startswith("f ->")] == [e for e in full if e.startswith("f ->")], src
            assert not [e for e in got if not e.startswith(("f ->", "lib."))], src
    # the programs reach both rules, with something to list and something to leave out
    assert any(whole and got for _, whole, got, _ in rows)
    assert any(not whole and "f -> need" in got for _, whole, got, _ in rows)
    assert any(not whole and "lib.wrapi -> lib.low" in got for _, whole, got, _ in rows)
    assert any(not whole and not got and full for _, whole, got, full in rows)
