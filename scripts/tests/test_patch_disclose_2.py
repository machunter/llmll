"""PATCH-CALLPRE-COPY-1: `patch` names the unchecked calls inside copies that the fill creates.

A fill of a body can be the first to use a generic function of the file at some
type. The verifier then makes a new copy, such as `k@[int]`. `verify` named an
unchecked call inside that copy, and the list of `patch` was empty.

After a fill of a body, `patch` lists every unchecked call that `verify` names
after the fill and did not name before it. A call inside a copy that the file
already had is older than the fill, and is left out.

Each cell compares the list with `verify --json` before and after the fill. `?h`
is the hole. Each cell works in `tmp_path`.
"""
import json
import random
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_patch_disclose_1 import LIMIT_S, NEED, OLD, PROOF, _cli, _edges, _request, _run, _server, _verify  # noqa: E402
from test_patch_disclose_1 import pytestmark  # noqa: E402,F401  (needs LLMLL_BIN and fixpoint)

K = "(def-shell k :type-params [a] [x: a n: int] -> int (need 1))\n"
K2 = "(def-shell k2 :type-params [a] [x: a n: int] -> int (k x n))\n"
KL = ("(def-shell kl :type-params [a] [x: a n: int] -> int (post (= result n)) "
      "(let [(q (list-map (list-empty) (fn [e: int] (need 1))))] n))\n")
KC = "(def-shell kc :type-params [a] [x: a n: int] -> int (post (= result 7)) (need 7))\n"
U = "(def-shell u [n: int] -> int (k 1 n))\n"
F = "(def-shell f [y: int] -> int ?h)\n"
F_POST = "(def-shell f [y: int] -> int (post (= result y)) ?h)\n"
F_GENERIC = "(def-shell f :type-params [b] [z: b y: int] -> int ?h)\n(def-shell v [n: int] -> int (f true n))\n"
BOX = "(type Box (| B int) (| E))\n(def-shell mk [n: int] -> Box (B n))\n(export mk Box)\n"
F_BOX = "(def-shell f [b: lib.Box y: int] -> int ?h)\n"
INT, BOOL, AT_BOX = "k@[int] -> need", "k@[bool] -> need", "k@[Box] -> need"


def _body(n, rest=""):
    return f"/statements/{n}/body{rest}"


# Each row: source, fill, pointer, `verify` before, `verify` after, the list of `patch`.
CASES = {
    "n1-a-new-copy": (NEED + K + F, "(k 1 y)", _body(2), [], [INT], [INT]),
    "n2-a-second-type": (NEED + K + U + F, "(k true 1)", _body(3), [INT], [INT, BOOL], [BOOL]),
    "n3-the-type-of-an-old-copy": (NEED + K + U + F, "(k 2 y)", _body(3), [INT], [INT], []),
    "n4-a-copy-behind-a-copy": (NEED + K + K2 + F, "(k2 1 y)", _body(3), [], [INT], [INT]),
    "n5-a-proved-function": (NEED + K + F_POST, "(let [(q (k 1 y))] y)", _body(2), [], [INT], [INT]),
    "n6-a-proved-copy-with-a-lambda": (NEED + KL + F_POST, "(kl 1 y)", _body(2), [],
                                       ["kl@[int] -> need"], ["kl@[int] -> need"]),
    "n7-a-checked-call": (NEED + KC + F, "(kc 1 y)", _body(2), [], [], []),
    "n8-no-generic-call": (NEED + K + U + F, "y", _body(3), [INT], [INT], []),
    "n9-a-plain-function": (NEED + OLD + F, "(old y)", _body(2), ["old -> need"], ["old -> need"], []),
    "n10-the-body-had-the-copy": (NEED + K + "(def-shell f [y: int] -> int (let [(q (k 1 y))] ?h))\n", "y",
                                  _body(2, "/body"), [INT], [INT], []),
    "n11-a-patched-generic": (NEED + K + F_GENERIC, "(k z 1)", _body(2), [], [BOOL], [BOOL]),
    "n12-the-hole-fixes-the-type": (NEED + K + "(def-shell f [y: int] -> int (k ?h y))\n", "true",
                                    _body(2, "/args/0"), [INT], [BOOL], [BOOL]),
    "n13-an-old-copy-behind-a-copy": (NEED + K + K2 + "(def-shell u [n: int] -> int (k2 1 n))\n" + F, "(k 1 y)",
                                      _body(4), [INT], [INT], []),
    "n14-an-old-copy-at-an-imported-type": (
        "(import lib)\n" + NEED + K + "(def-shell u [b: lib.Box n: int] -> int (k b n))\n" + F_BOX, "(k b y)",
        _body(4), [AT_BOX], [AT_BOX], []),
    "n15-a-new-copy-at-an-imported-type": ("(import lib)\n" + NEED + K + F_BOX, "(k b y)", _body(3),
                                           [], [AT_BOX], [AT_BOX]),
}


def _before(f):
    """The list of `verify` before the fill, with no sidecar left behind: a new
    sidecar makes the token stale."""
    edges = _verify(f)
    for sidecar in f.parent.glob("*.verified.json"):
        sidecar.unlink()
    return edges


@pytest.mark.parametrize("case", list(CASES))
def test_the_result_names_the_calls_inside_new_copies(tmp_path, case):
    src, fill, pointer, before, after, want = CASES[case]
    f, body = _request(tmp_path, src, fill, pointer, lib=BOX)
    assert _before(f) == before
    # the list never refuses a patch, also under --require-proof
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == want, doc
    assert _verify(f) == after


def test_the_server_names_the_call_inside_a_new_copy(tmp_path):
    src, fill, pointer, _, after, want = CASES["n1-a-new-copy"]
    f, body = _request(tmp_path, src, fill, pointer)
    with _server(tmp_path) as base:
        req = urllib.request.Request(base + "/patch", data=json.dumps({"file": str(f), **body}).encode(),
                                     headers={"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=LIMIT_S) as r:
            doc = json.loads(r.read())
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == want and _verify(f) == after, doc


# ---- a file that `verify` refuses before the fill -------------------------------

def _hole_node(f, body, pointer, node):
    """A copy of the file with another kind of hole at the pointer, checked out."""
    doc = json.loads(f.read_text())
    *path, last = [int(key) if key.isdigit() else key for key in pointer.split("/")[1:]]
    at = doc
    for key in path:
        at = at[key]
    at[last] = node
    g = f.with_name("g.ast.json")
    g.write_text(json.dumps(doc))
    rc, out, err = _run(g.parent, "--json", "checkout", g.name, pointer)
    assert rc == 0, out + err
    return g, {**body, "token": json.loads(out.strip().splitlines()[-1])["token"]}


def _delegate(return_type, **rest):
    return {"kind": "hole-delegate", "agent": "@a", "description": "d",
            "return_type": {"kind": "primitive", "name": return_type}, **rest}


NOSUCH = {"kind": "app", "fn": "nosuch", "args": [{"kind": "var", "name": "y"}]}
F_BRANCH = "(def-shell f [y: int] -> int (let [(q ?h)] (k (if (> y 0) 1 q) y)))\n"
AT_Q = _body(2, "/bindings/0/expr")
# Each row: source, the hole, its pointer. `verify` refuses the file, and the fill `2` repairs it.
REFUSED = {
    # an error for `verify`, and only a warning for `patch`
    "two-types-in-an-if": (NEED + K + F_BRANCH, _delegate("bool"), AT_Q),
    "an-unknown-name-in-the-hole": (NEED + K + "(def-shell f [y: int] -> int (k ?h y))\n",
                                    _delegate("int", on_failure=NOSUCH), _body(2, "/args/0")),
}


@pytest.mark.parametrize("case", list(REFUSED))
def test_no_copy_is_old_when_verify_refused_the_old_file(tmp_path, case):
    src, node, pointer = REFUSED[case]
    f, body = _request(tmp_path, src, "2", pointer)
    f, body = _hole_node(f, body, pointer, node)
    rc, out, _ = _run(tmp_path, "--json", "verify", f.name)
    assert rc == 1 and "call_pre_unchecked" not in out, out
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchSuccess", doc
    assert _edges(doc) == [INT] == _verify(f), doc


def test_an_old_copy_is_not_blamed_when_verify_refuses_the_file_for_another_reason(tmp_path):
    """The unknown name is in another function, before the fill and after it."""
    src = NEED + K + U + "(def-shell w [n: int] -> int (nosuch n))\n" + F
    f, body = _request(tmp_path, src, "(+ (k 2 y) (k true y))", _body(4))
    assert _run(tmp_path, "--json", "verify", f.name)[0] == 1
    doc = _cli(f, body)
    assert doc["result"] == "PatchSuccess" and _edges(doc) == [BOOL], doc
    assert _run(tmp_path, "--json", "verify", f.name)[0] == 1


def test_no_copy_is_old_when_the_hole_has_no_type_and_verify_refuses_the_file_for_another_reason(tmp_path):
    """The copy at `int` is a guess for the unknown type of `q`, not one the file had."""
    src = NEED + K + "(def-shell f [y: int] -> int (let [(q ?h)] (k q y)))\n(def-shell w [n: int] -> int (nosuch n))\n"
    doc = _cli(*_request(tmp_path, src, "2", AT_Q))
    assert doc["result"] == "PatchSuccess" and _edges(doc) == [INT], doc


# ---- the two rules, on generated programs -------------------------------------

PROGRAMS, SEED = 40, 20261230
# The checker refuses one top-level name in two modules, so the import has its own.
GEN_LIB = (NEED.replace("need", "low")
           + "(def-shell lg :type-params [a] [x: a n: int] -> int (low 1))\n(export low lg)\n")
CALLS = ["y", "(need 7)", "(k 1 y)", "(k true y)", "(k2 1 y)", '(k2 "s" 1)', "(kl true 1)", "(kc 1 y)",
         "(old y)", "(lib.lg 1 y)", "(lib.lg true y)", "(k (list-empty) y)", "(+ (k true 1) (kl 1 y))",
         '(let [(q (list-map (list-empty) (fn [e: int] (k "s" e))))] y)']


def _program(rng):
    """A source with one hole in the body of `f`, its fill, and the pointer."""
    fns = [f"(def-shell h{i} [y: int] -> int {rng.choice(CALLS)})\n" for i in range(rng.randint(0, 3))]
    post, beside = rng.choice(["", "(post true) "]), rng.random() < 0.3
    hole = f"(let [(w {rng.choice(CALLS)})] ?h)" if beside else "?h"
    at = rng.randint(0, len(fns))
    fns.insert(at, f"(def-shell f [y: int] -> int {post}{hole})\n")
    base = ["(import lib)\n", NEED, K, K2, KL, KC, OLD]
    return "".join(base + fns), rng.choice(CALLS), _body(len(base) + at, "/body" if beside else "")


def test_the_list_holds_what_the_fill_adds_on_generated_programs(tmp_path):
    rng = random.Random(SEED)
    programs = [_program(rng) for _ in range(PROGRAMS)]

    def run(item):
        i, (src, fill, pointer) = item
        d = tmp_path / str(i)
        d.mkdir()
        f, body = _request(d, src, fill, pointer, lib=GEN_LIB)
        before = set(_before(f))
        doc = _cli(f, body)
        assert doc["result"] == "PatchSuccess", (src, fill, doc)
        return src + "\n; fill: " + fill, before, set(_edges(doc)), set(_verify(f))

    def in_local_copy(edges):
        return {e for e in edges if "@[" in e.split(" -> ")[0] and not e.startswith("lib.")}

    with ThreadPoolExecutor(4) as pool:
        rows = list(pool.map(run, enumerate(programs)))
    for src, before, got, after in rows:
        assert after - before <= got <= after, (src, before, got, after)
        # an older call is listed only for `f` itself and the imports that it reaches
        assert all(e.startswith(("f ->", "lib.")) for e in got & before), (src, before, got)
    # the programs reach a new copy, an old copy, and an empty list beside an unchecked call
    assert any(in_local_copy(got) for _, _, got, _ in rows)
    assert any(in_local_copy(before & after) for _, before, _, after in rows)
    assert any(in_local_copy(got) and in_local_copy(before & after) for _, before, got, after in rows)
    assert any(not got and after for _, _, got, after in rows)
