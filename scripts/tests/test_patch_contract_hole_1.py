"""PATCH-CONTRACT-HOLE-1: `patch` accepts a file that `verify` refutes.

Step 1 (PATCH-GENERIC-CRASH-1): `patch` gave the verifier a program that still
had its generics, and the verifier stopped with an internal error. It now makes
one copy per type a call gives, as `verify` does, and checks the patched
function and every copy.

Step 2: the re-check was skipped when no function had a written `pre` or `post`,
so a refined return type was not checked. It is now skipped only when the
verifier gives the solver no constraint, and a post that was only assumed is
still reported then. A `refine` that adds a function with a contract always needs
a solver (D4): with none, the test for a weak contract did not run.

Step 3: the re-check read only the patched function, but a hole can stand in a
contract or in a type, and a fill there changes what other functions owe. Such a
fill now checks the whole file; the result still names the patched function only.
`remove` at the hole itself is refused, and so is a `null` there. A body fill also
checks the members of the call cycle that it closes, since each owes a descent.

Each refused cell checks that the file has the same bytes and that the lock is
kept. Each cell works in `tmp_path`.
"""
import contextlib
import json
import os
import shutil
import socket
import subprocess
import time
import urllib.request

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIMIT_S = 60
PROOF = "--require-proof"


def _run(cwd, *args, env=None):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, env=env,
                       capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout, p.stderr


def _var(n):
    return {"kind": "var", "name": n}


def _int(n):
    return {"kind": "lit-int", "value": n}


def _app(fn, *args):
    return {"kind": "app", "fn": fn, "args": list(args)}


def _plus(a, b):
    return {"kind": "op", "op": "+", "args": [a, b]}


def _open(tmp_path, src, pointer):
    """Emit a source to JSON-AST and check out one hole: (file, token)."""
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", "p.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    f = tmp_path / "p.ast.json"
    shutil.copy(tmp_path / "out" / f.name, f)
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, pointer)
    assert rc == 0, out + err
    return f, json.loads(out)["token"]


def _send(f, token, pointer, value, *flags):
    (f.parent / "q.json").write_text(json.dumps(
        {"token": token, "patch": [{"op": "replace", "path": pointer, "value": value}]}), encoding="utf-8")
    rc, out, err = _run(f.parent, "--json", "patch", f.name, "q.json", *flags)
    assert out.strip(), err
    doc = json.loads(out)
    assert (rc == 0) == (doc["result"] == "PatchSuccess"), out + err
    return doc


def _refused(f, token, pointer, value, result, *flags):
    before = f.read_bytes()
    doc = _send(f, token, pointer, value, *flags)
    assert doc["result"] == result, doc
    assert f.read_bytes() == before
    rc, out, err = _run(f.parent, "--json", "checkout", f.name, "--status", token)
    assert rc == 0, out + err
    return doc


def _accepted(f, token, pointer, value, *flags):
    doc = _send(f, token, pointer, value, *flags)
    assert doc["result"] == "PatchSuccess", doc
    return doc["verification"]


def _verify(f):
    rc, out, err = _run(f.parent, "verify", f.name)
    return rc, out + err


# ---- step 1: PATCH-GENERIC-CRASH-1 -------------------------------------------

BODY0, BODY1 = "/statements/0/body", "/statements/1/body"
IDG = "(def-shell idg :type-params [a] [x: a] -> a x)\n"
F = "(def-shell f [y: int] -> int (post (= result y)) ?b)\n"
K = "(def-shell k :type-params [a] [x: a n: int] -> int (post (= result n)) ?b)\n"
CALL_K = "(def-shell u [n: int] -> int (post true) (k 1 n))\n"
UNREAD = {"body_faithful": False, "fallback_cause": "generic_uninstantiated"}


@pytest.mark.parametrize("flags", [[], [PROOF]], ids=["patch", "require-proof"])
def test_a_body_fill_beside_a_generic(tmp_path, flags):
    """W8. An internal error in v0.54.0."""
    f, token = _open(tmp_path, IDG + F, BODY1)
    assert _accepted(f, token, BODY1, _var("y"), *flags) == [{"fn": "f", "body_faithful": True}]
    assert _verify(f)[0] == 0


@pytest.mark.parametrize("flags", [[], [PROOF]], ids=["patch", "require-proof"])
def test_a_fill_of_a_generic_is_checked_at_each_copy(tmp_path, flags):
    f, token = _open(tmp_path, K + CALL_K + "(def-shell v [n: int] -> int (post true) (k true n))\n", BODY0)
    doc = _refused(f, token, BODY0, _plus(_var("n"), _int(1)), "PatchVerifyError", *flags)
    # the copies stand after `u` and `v`; the pointer is the generic's own body
    assert {d["pointer"] for d in doc["diagnostics"]} == {"patch-op/0"}, doc
    done = _accepted(f, token, BODY0, _var("n"), *flags)
    assert sorted(d["fn"] for d in done) == ["k@[bool]", "k@[int]"], done
    assert all(d["body_faithful"] for d in done), done


def test_a_fill_of_a_generic_that_nothing_calls_is_not_proved(tmp_path):
    f, token = _open(tmp_path, K + "(def-shell u [n: int] -> int (post (= result n)) n)\n", BODY0)
    doc = _refused(f, token, BODY0, _var("n"), "PatchNotProved", PROOF)
    assert doc["verification"] == [{"fn": "k", **UNREAD}], doc
    assert "Call it once at a concrete type" in doc["diagnostics"][0]["message"], doc
    assert _accepted(f, token, BODY0, _var("n")) == [{"fn": "k", **UNREAD}]


def test_a_generic_with_no_contract_that_owes_a_check_is_named(tmp_path):
    """A division has a precondition, and nothing read this one."""
    d = "(def-shell d :type-params [a] [x: a n: int] -> int ?b)\n"
    f, token = _open(tmp_path, d, BODY0)
    div = {"kind": "op", "op": "/", "args": [_int(1), _var("n")]}
    doc = _refused(f, token, BODY0, div, "PatchNotProved", PROOF)
    assert doc["verification"] == [{"fn": "d", **UNREAD}], doc
    # and one that owes nothing is not
    assert _accepted(f, token, BODY0, _var("n"), PROOF) == []


CMP = ("(def-shell c :type-params [(a ord)] [x: a y: a] -> int (post (= result 0)) (compare x y))\n"
       "(def-shell g [n: int] -> int (post true) ?b)\n"
       "(def-shell s [z: string] -> int (post true) (c z z))\n")


def test_a_fill_that_makes_a_refuted_copy_is_refused(tmp_path):
    """`c` is read at string only, where it falls back. A call at int gives a
    copy that `verify` refutes."""
    f, token = _open(tmp_path, CMP, BODY1)
    doc = _refused(f, token, BODY1, _app("c", _var("n"), _int(1)), "PatchVerifyError")
    text = json.dumps(doc["diagnostics"])
    assert "c@[int]" in text, doc
    assert {d["pointer"] for d in doc["diagnostics"]} == {BODY0}, doc
    # the copy at string is not proved, but it is not what was patched
    done = _accepted(f, token, BODY1, _app("c", {"kind": "lit-string", "value": "a"},
                                           {"kind": "lit-string", "value": "b"}))
    assert [d["fn"] for d in done] == ["g"], done


@pytest.mark.parametrize("hole", ["body", "argument"])
def test_a_refuted_function_after_a_generic_is_pointed_at(tmp_path, hole):
    """The generic is not in the checked program, so `f` moves up one place."""
    if hole == "body":
        src, ptr, want = F, BODY1, "patch-op/0"
    else:
        src, ptr, want = F.replace("?b", "(+ y ?b)"), BODY1 + "/args/1", BODY1
    f, token = _open(tmp_path, IDG + src + "(def-shell z [y: int] -> int (post (= result y)) y)\n", ptr)
    doc = _refused(f, token, ptr, _plus(_var("y"), _int(1)), "PatchVerifyError")
    assert {d["pointer"] for d in doc["diagnostics"]} == {want}, doc


def test_an_unmet_pre_of_a_generic_names_the_copy_and_the_caller(tmp_path):
    need = "(def-shell need :type-params [a] [x: a n: int] -> int (pre (> n 0)) (post (= result n)) n)\n"
    f, token = _open(tmp_path, need + F, BODY1)
    doc = _refused(f, token, BODY1, _app("need", _var("y"), _var("y")), "PatchVerifyError")
    text = json.dumps(doc)
    assert "need@[int]" in text and "(> n 0)" in text, doc
    assert BODY0 not in text, doc


def test_a_refuted_copy_of_an_imported_generic_points_at_the_patched_body(tmp_path):
    (tmp_path / "lib.llmll").write_text(CMP.splitlines()[0] + "\n(export c)\n", encoding="utf-8")
    src = "(import lib)\n" + IDG + "(def-shell g [n: int] -> int (post true) ?b)\n"
    ptr = "/statements/2/body"
    f, token = _open(tmp_path, src, ptr)
    doc = _refused(f, token, ptr, _app("lib.c", _var("n"), _int(1)), "PatchVerifyError")
    assert "lib.c@[int]" in json.dumps(doc), doc
    assert {d["pointer"] for d in doc["diagnostics"]} == {"patch-op/0"}, doc


def test_a_generic_copy_with_no_declared_return_type(tmp_path):
    """The copy's result is sorted from the return type that the checker infers."""
    b = "(def-shell b :type-params [a] [x: a p: bool] (post (= result p)) ?b)\n"
    f, token = _open(tmp_path, b + "(def-shell u [p: bool] -> bool (post true) (b 1 p))\n", BODY0)
    _refused(f, token, BODY0, _app("not", _var("p")), "PatchVerifyError")
    assert _accepted(f, token, BODY0, _var("p"), PROOF) == [{"fn": "b@[int]", "body_faithful": True}]


# ---- step 2: the skip reads the constraints -----------------------------------

BIG = "(where [w: int] (> w 5))"
REFINED = f"(def-shell f [y: int] -> {BIG} ?b)\n"
FREE = "(def-shell f [y: int] -> int ?b)\n"
FOLD = f"(def-shell f [xs: list[int]] -> {BIG} %s)\n"


@pytest.mark.parametrize("flags", [[], [PROOF]], ids=["patch", "require-proof"])
@pytest.mark.parametrize("src", [REFINED, f"(type Big {BIG})\n(def-shell f [y: int] -> Big ?b)\n"],
                         ids=["where", "alias"])
def test_a_refined_return_type_is_a_contract(tmp_path, src, flags):
    """W6. `PatchSuccess` with an empty `verification` in v0.54.0."""
    ptr = BODY1 if "type Big" in src else BODY0
    f, token = _open(tmp_path, src, ptr)
    doc = _refused(f, token, ptr, _int(1), "PatchVerifyError", *flags)
    assert {d["pointer"] for d in doc["diagnostics"]} == {"patch-op/0"}, doc
    # the same token is still good
    assert _accepted(f, token, ptr, _int(7), *flags) == [{"fn": "f", "body_faithful": True}]
    assert _verify(f)[0] == 0


def _fold(tmp_path):
    (tmp_path / "w.llmll").write_text(
        FOLD % "(list-fold xs 0 (fn [a: int e: int] (+ a e)))", encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", "w.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    return json.loads((tmp_path / "out" / "w.ast.json").read_text())["statements"][0]["body"]


def test_no_constraint_does_not_hide_an_assumed_post(tmp_path):
    """The body falls back, so the solver gets nothing and the post is assumed."""
    f, token = _open(tmp_path, FOLD % "?b", BODY0)
    fold = _fold(tmp_path)
    doc = _refused(f, token, BODY0, fold, "PatchNotProved", PROOF)
    assert [(d["fn"], d["fallback_cause"]) for d in doc["verification"]] == [("f", "body-outside-fragment")], doc
    done = _accepted(f, token, BODY0, fold)
    assert [(d["fn"], d["body_faithful"]) for d in done] == [("f", False)], done


@pytest.mark.parametrize("fill", [_var("y"), {"kind": "hole-named", "name": "c"}], ids=["whole", "hole-left"])
@pytest.mark.parametrize("generic", ["", IDG], ids=["alone", "beside-a-generic"])
def test_a_contract_free_file_reports_nothing(tmp_path, generic, fill):
    ptr = BODY1 if generic else BODY0
    f, token = _open(tmp_path, generic + FREE, ptr)
    assert _accepted(f, token, ptr, fill, PROOF) == []


def test_a_hole_left_under_a_refined_return_is_named(tmp_path):
    f, token = _open(tmp_path, REFINED, BODY0)
    doc = _refused(f, token, BODY0, {"kind": "hole-named", "name": "c"}, "PatchNotProved", PROOF)
    assert doc["verification"] == [{"fn": "f", "body_faithful": False, "fallback_cause": "unfilled-hole"}], doc


@pytest.mark.parametrize("src,result,code", [(REFINED, "PatchVerifyUnavailable", 3), (FREE, "PatchSuccess", 0)],
                         ids=["refined-return", "contract-free"])
def test_with_no_solver_on_the_path(tmp_path, src, result, code):
    f, token = _open(tmp_path, src, BODY0)
    before = f.read_bytes()
    (tmp_path / "q.json").write_text(json.dumps(
        {"token": token, "patch": [{"op": "replace", "path": BODY0, "value": _int(7)}]}), encoding="utf-8")
    rc, out, err = _run(tmp_path, "--json", "patch", f.name, "q.json", env=_no_solver(tmp_path))
    assert (rc, json.loads(out)["result"]) == (code, result), out + err
    assert (f.read_bytes() == before) == (code != 0)


def _no_solver(tmp_path):
    (tmp_path / "empty").mkdir(exist_ok=True)
    return {"PATH": str(tmp_path / "empty"), "HOME": str(tmp_path)}


def _refine(tmp_path, added, f_src=FREE, fill=None):
    """Check out the body of `f`, and write a refine that fills it with a call
    of `g` and adds `g`: (file, token)."""
    (tmp_path / "g.llmll").write_text(added, encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", "g.llmll", "--emit", "-o", "outg")
    assert rc == 0, out + err
    g = json.loads((tmp_path / "outg" / "g.ast.json").read_text())["statements"][0]
    f, token = _open(tmp_path, f_src, BODY0)
    (tmp_path / "q.json").write_text(json.dumps({"token": token, "patch": [
        {"op": "replace", "path": BODY0, "value": fill or _app("g", _var("y"))},
        {"op": "add", "path": "/statements/-", "value": g}]}), encoding="utf-8")
    return f, token


ADDED = {
    "post": "(def-shell g [x: int] -> int (post true) ?gb)",
    "pre": "(def-shell g [x: int] -> int (pre true) ?gb)",
    "refined-return": f"(def-shell g [x: int] -> {BIG} ?gb)",
    "refined-param": "(def-shell g [x: (where [w: int] true)] -> int ?gb)",
    "decreases": "(def-shell g [x: int] -> int (decreases 0) ?gb)",
    "generic": "(def-shell g :type-params [a] [x: a] -> int (post true) ?gb)",
}


@pytest.mark.parametrize("contract", list(ADDED))
def test_a_refine_that_adds_a_contract_needs_a_solver(tmp_path, contract):
    """D4. There is no constraint, but the test for a weak contract did not run."""
    f, token = _refine(tmp_path, ADDED[contract])
    before = f.read_bytes()
    rc, out, err = _run(tmp_path, "--json", "refine", f.name, "q.json", env=_no_solver(tmp_path))
    assert (rc, json.loads(out)["result"]) == (3, "PatchVerifyUnavailable"), out + err
    assert f.read_bytes() == before
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, "--status", token)
    assert rc == 0, out + err
    # with a solver, the same token gives a verdict
    rc, out, err = _run(tmp_path, "--json", "refine", f.name, "q.json")
    doc = json.loads(out)
    if contract == "post":
        assert (rc, doc["result"]) == (1, "PatchApplyError") and "vacuous" in out, out + err
        assert f.read_bytes() == before
    else:
        assert doc["result"] != "PatchVerifyUnavailable", out + err


def test_a_refine_that_adds_no_contract_needs_no_solver(tmp_path):
    f, _ = _refine(tmp_path, "(def-shell g [x: int] -> int ?gb)")
    rc, out, err = _run(tmp_path, "--json", "refine", f.name, "q.json", env=_no_solver(tmp_path))
    doc = json.loads(out)
    assert (rc, doc["result"], doc["verification"]) == (0, "PatchSuccess", []), out + err


@pytest.mark.parametrize("flags", [[], [PROOF]], ids=["patch", "require-proof"])
def test_a_refined_return_of_an_imported_generic_is_checked(tmp_path, flags):
    """No file has a written `pre` or `post`; the copy at int breaks its return type."""
    (tmp_path / "lib.llmll").write_text(
        f"(def-shell g :type-params [a] [x: a n: int] -> {BIG} n)\n(export g)\n", encoding="utf-8")
    f, token = _open(tmp_path, "(import lib)\n" + FREE, BODY1)
    doc = _refused(f, token, BODY1, _app("lib.g", _var("y"), _int(1)), "PatchVerifyError", *flags)
    assert "lib.g@[int]" in json.dumps(doc), doc
    assert _accepted(f, token, BODY1, _var("y"), *flags) == []


def test_a_refine_that_adds_a_letrec_needs_a_solver(tmp_path):
    """The legacy grammar: a `letrec` always has a `decreases`."""
    first, _ = _refine(tmp_path, "(def-shell g [x: int] -> int ?gb)")
    doc, req = json.loads(first.read_text()), json.loads((tmp_path / "q.json").read_text())
    for d in (doc["statements"][0], req["patch"][1]["value"]):
        d.update(kind="letrec", decreases=_int(0))
    f = tmp_path / "r.ast.json"
    f.write_text(json.dumps(doc), encoding="utf-8")
    legacy = ("--json", "--grammar=legacy")
    rc, out, err = _run(tmp_path, *legacy, "checkout", f.name, BODY0)
    assert rc == 0, out + err
    req["token"] = json.loads(out)["token"]
    (tmp_path / "q.json").write_text(json.dumps(req), encoding="utf-8")
    before = f.read_bytes()
    rc, out, err = _run(tmp_path, *legacy, "refine", f.name, "q.json", env=_no_solver(tmp_path))
    assert (rc, json.loads(out)["result"]) == (3, "PatchVerifyUnavailable"), out + err
    assert f.read_bytes() == before
    # with a solver there is nothing to check
    rc, out, err = _run(tmp_path, *legacy, "refine", f.name, "q.json")
    assert (rc, json.loads(out)["result"]) == (0, "PatchSuccess"), out + err


HOLE = {"kind": "hole-named", "name": "c"}


@pytest.mark.parametrize("other", [
    "(def-shell h [n: (where [w: int] (>= w 0))] -> int (decreases n) (if (<= n 0) 0 (h (- n 1))))\n",
    "(def-shell h [n: int] -> int (post (= result n)) n)\n",
], ids=["decreases", "post"])
def test_a_hole_left_with_no_post_is_not_an_assumed_post(tmp_path, other):
    """The same answer when another function gives the solver a constraint."""
    f, token = _open(tmp_path, other + FREE, BODY1)
    assert _accepted(f, token, BODY1, HOLE, PROOF) == []
    assert _verify(f)[0] == 0


def _inferred(f_ret="", v="(f z)"):
    return (f"(type Big {BIG})\n(def-shell h [z: int] -> Big 7)\n"
            f"(def-shell f [y: int]{f_ret} ?b)\n(def-shell v [z: int] {v})\n")


BODY2 = "/statements/2/body"


@pytest.mark.parametrize("flags", [[], [PROOF]], ids=["patch", "require-proof"])
@pytest.mark.parametrize("v", ["(f z)", "(let [[k (f z)]] k)", "(if (> z 0) (f z) (f 1))"],
                         ids=["call", "let", "if"])
def test_a_fill_that_changes_an_inferred_return_type_checks_the_callers(tmp_path, v, flags):
    """`f` declares no return type. The fill makes it `Big`, so `v` is `Big` too
    and owes a check. `verify` refutes `v`, and so does `patch`."""
    f, token = _open(tmp_path, _inferred(v=v), BODY2)
    doc = _refused(f, token, BODY2, _app("h", _int(1)), "PatchVerifyError", *flags)
    assert {d["pointer"] for d in doc["diagnostics"]} == {"/statements/3/body"}, doc
    # the whole file is checked, but only the patched function is reported
    done = _accepted(f, token, BODY2, _int(1), *flags)
    assert done == [{"fn": "f", "body_faithful": False, "fallback_cause": "no-post"}], done
    assert _verify(f)[0] == 0


def test_a_declared_return_type_keeps_the_narrow_check(tmp_path):
    """Control: `bad` is refuted, and a body fill of another function is written."""
    bad = "(def-shell bad [z: int] -> int (post (= result 0)) 1)\n"
    f, token = _open(tmp_path, _inferred(" -> Big") + bad, BODY2)
    assert _accepted(f, token, BODY2, _app("h", _int(1)), PROOF) == [{"fn": "f", "body_faithful": True}]


# ---- step 3: a fill outside a body checks the whole file ----------------------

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


def _cli(command, *flags):
    def send(f, body):
        (f.parent / "q.json").write_text(json.dumps(body), encoding="utf-8")
        rc, out, err = _run(f.parent, "--json", command, f.name, "q.json", *flags)
        assert out.strip(), err
        doc = json.loads(out)
        # 1 is a refusal; 3 is "no verdict", which no cell here expects
        assert rc == (0 if doc["result"] == "PatchSuccess" else 1), out + err
        return doc
    return send


@pytest.fixture(params=["patch", "require-proof", "serve"])
def send(request, tmp_path):
    """Sends one request for a file and gives the JSON result."""
    if request.param == "serve":
        with _server(tmp_path) as base:
            def post(f, body):
                req = urllib.request.Request(
                    base + "/patch", data=json.dumps({"file": str(f), **body}).encode(),
                    headers={"Content-Type": "application/json"})
                with urllib.request.urlopen(req, timeout=LIMIT_S) as r:
                    return json.loads(r.read())
            yield post
    else:
        yield _cli("patch", *([PROOF] if request.param == "require-proof" else []))


def _op(o, *args):
    return {"kind": "op", "op": o, "args": list(args)}


def _gt(name, n):
    return _op(">", _var(name), _int(n))


def _replace(ptr, value):
    return {"op": "replace", "path": ptr, "value": value}


def _no(send, f, token, ops, result):
    """The request is refused: the file has the same bytes and the lock is kept."""
    before = f.read_bytes()
    doc = send(f, {"token": token, "patch": ops})
    assert doc["result"] == result, doc
    assert f.read_bytes() == before
    rc, out, err = _run(f.parent, "--json", "checkout", f.name, "--status", token)
    assert rc == 0, out + err
    return doc


def _yes(send, f, token, ops):
    doc = send(f, {"token": token, "patch": ops})
    assert doc["result"] == "PatchSuccess", doc
    return doc["verification"]


G_PROVED = [{"fn": "g", "body_faithful": True}]
CALL_G = "(def-shell f [y: int] -> int (post (= result 1)) (g 1))\n"
G_PRE = "(def-shell g [x: int] -> int (pre ?p) (post (= result x)) x)\n"
G_POST = "(def-shell g [x: int] -> int (post ?q) x)\n"
PRE0, POST0 = "/statements/0/pre", "/statements/0/post"
ENOUGH = _op("=", _var("result"), _var("x"))

# name: (source, hole, wrong fill, right fill, the callee whose pre is unmet)
WHOLE_FILE = {
    "W1-pre": (G_PRE + CALL_G, PRE0, _gt("x", 5), _gt("x", 0), "g"),
    "W2-in-a-pre": (G_PRE.replace("?p", "(and (> x 0) ?p)") + CALL_G, PRE0 + "/args/1",
                    _gt("x", 5), _gt("x", 0), "g"),
    "W3-post": (G_POST + CALL_G, POST0, _op(">=", _var("result"), _var("x")), ENOUGH, None),
    "W5-parameter-type": (G_PRE.replace("x: int", "x: (where [w: int] ?p)").replace("(pre ?p) ", "") + CALL_G,
                          "/statements/0/params/0/param_type/predicate", _gt("w", 5), _gt("w", 0), "g"),
    "return-type": ("(def-shell g [x: int] -> (where [w: int] ?p) (pre (> x 0)) x)\n"
                    "(def-shell f [y: int] -> (where [w: int] (> w 0)) (g 1))\n",
                    "/statements/0/return_type/predicate", _gt("w", -1), _gt("w", 0), None),
    "one-post-of-two": (G_POST.replace("(post", "(post (>= result x)) (post") + CALL_G,
                        "/statements/0/post_clauses/1/expr", _op(">=", _var("result"), _var("x")), ENOUGH, None),
}


@pytest.mark.parametrize("case", list(WHOLE_FILE))
def test_a_contract_fill_that_breaks_a_caller_is_refused(tmp_path, send, case):
    """`PatchSuccess` in v0.54.0, for a file in which `verify` refutes `f`."""
    src, ptr, wrong, right, callee = WHOLE_FILE[case]
    f, token = _open(tmp_path, src, ptr)
    doc = _no(send, f, token, [_replace(ptr, wrong)], "PatchVerifyError")
    assert {d["pointer"] for d in doc["diagnostics"]} == {BODY1}, doc
    assert (doc.get("reason"), doc.get("callee")) == (callee and "callee-precondition-unmet", callee), doc
    # the same token takes a right fill, and only the patched function is named
    assert _yes(send, f, token, [_replace(ptr, right)]) == G_PROVED
    assert _verify(f)[0] == 0


def test_a_contract_fill_through_refine(tmp_path):
    f, token = _open(tmp_path, G_PRE + CALL_G, PRE0)
    doc = _no(_cli("refine"), f, token, [_replace(PRE0, _gt("x", 5))], "PatchVerifyError")
    assert (doc["reason"], doc["callee"]) == ("callee-precondition-unmet", "g"), doc
    assert _yes(_cli("refine"), f, token, [_replace(PRE0, _gt("x", 0))]) == G_PROVED


@pytest.mark.parametrize("src,ptr,right", [(G_POST, POST0, ENOUGH), (G_PRE, PRE0, _gt("x", 0))], ids=["post", "pre"])
def test_a_hole_cannot_be_removed(tmp_path, send, src, ptr, right):
    """W4. It deleted the whole clause."""
    f, token = _open(tmp_path, src + CALL_G, ptr)
    doc = _no(send, f, token, [{"op": "remove", "path": ptr}], "PatchAuthError")
    assert doc["message"] == f"scope violation: op 'remove' at {ptr} deletes the hole; use 'replace'", doc
    assert _yes(send, f, token, [_replace(ptr, right)]) == G_PROVED


def test_remove_below_the_hole_is_accepted(tmp_path, send):
    f, token = _open(tmp_path, G_POST + CALL_G, POST0)
    three = _op("and", ENOUGH, _gt("x", 99))
    ops = [_replace(POST0, three), {"op": "remove", "path": POST0 + "/args/1"},
           {"op": "add", "path": POST0 + "/args/-", "value": ENOUGH}]
    assert _yes(send, f, token, ops) == G_PROVED


def test_a_contract_fill_does_not_report_an_unfilled_function(tmp_path, send):
    """The whole file is checked, but the unfilled one is not what was patched."""
    f, token = _open(tmp_path, G_PRE + CALL_G + "(def-shell z [y: int] -> int (post (= result y)) ?z)\n", PRE0)
    assert _yes(send, f, token, [_replace(PRE0, _gt("x", 0))]) == G_PROVED


BAD_H = "(def-shell h [z: int] -> int (post (= result 0)) 1)\n"


def test_a_refuted_function_elsewhere_stops_a_contract_fill(tmp_path, send):
    """D1: the fill does not touch `h`, and the message names it."""
    f, token = _open(tmp_path, G_PRE + CALL_G + BAD_H, PRE0)
    doc = _no(send, f, token, [_replace(PRE0, _gt("x", 0))], "PatchVerifyError")
    assert [d["pointer"] for d in doc["diagnostics"]] == [BODY2], doc
    assert "'h'" in doc["diagnostics"][0]["message"], doc


def test_a_refuted_function_elsewhere_does_not_stop_a_body_fill(tmp_path, send):
    f, token = _open(tmp_path, G_POST.replace("?q", "(= result x)").replace(" x)\n", " ?b)\n") + BAD_H, BODY0)
    assert _yes(send, f, token, [_replace(BODY0, _var("x"))]) == G_PROVED


def test_the_body_of_a_type_alias_checks_the_whole_file(tmp_path):
    """Control: an alias keeps its type under `body`, but it is not a function."""
    src = "(type A (where [w: int] ?p))\n" + G_PRE.replace("x: int", "x: A").replace("(pre ?p) ", "") + CALL_G
    ptr = BODY0 + "/predicate"
    f, token = _open(tmp_path, src, ptr)
    _refused(f, token, ptr, _gt("w", 5), "PatchVerifyError")
    assert [d["fn"] for d in _accepted(f, token, ptr, _gt("w", 0), PROOF)] == ["g", "f"]


def test_a_contract_fill_of_a_generic_reports_its_copies(tmp_path):
    g = G_PRE.replace("g [x: int]", "g :type-params [a] [t: a x: int]")
    f, token = _open(tmp_path, g + CALL_G.replace("(g 1)", "(g true 1)"), PRE0)
    doc = _refused(f, token, PRE0, _gt("x", 5), "PatchVerifyError", PROOF)
    assert doc["callee"] == "g@[bool]", doc
    assert _accepted(f, token, PRE0, _gt("x", 0), PROOF) == [{"fn": "g@[bool]", "body_faithful": True}]


def test_a_refuted_copy_of_an_imported_generic_under_a_contract_fill(tmp_path):
    """The copy has no statement in the file: the pointer is the patched
    function's body, also when the whole file is checked."""
    (tmp_path / "lib.llmll").write_text(CMP.splitlines()[0] + "\n(export c)\n", encoding="utf-8")
    f, token = _open(tmp_path, "(import lib)\n(def-shell g [x: int] -> int (pre ?p) (post true) (lib.c x 1))\n",
                     "/statements/1/pre")
    doc = _refused(f, token, "/statements/1/pre", _gt("x", 0), "PatchVerifyError")
    assert {d["pointer"] for d in doc["diagnostics"]} == {BODY1}, doc


def _measured(name, body, post="(post (= result 0)) "):
    return f"(def-shell {name} [n: int] -> int (pre (>= n 0)) {post}(decreases n) {body})\n"


DOWN_G = _app("g", _op("-", _var("n"), _int(1)))
STEP_F = "(if (<= n 0) 0 (f (- n 1)))"

# name: (body of `f`, hole, fill, the post of `f`)
CLOSES = {
    "below-the-body": ("(if (<= n 0) 0 ?b)", BODY0 + "/else_branch", DOWN_G, "(post (= result 0)) "),
    "in-a-let": ("(let [(r (if (<= n 0) 0 ?b))] r)", BODY0 + "/bindings/0/expr/else_branch", DOWN_G, "(post (= result 0)) "),
    "no-post": ("(if (<= n 0) 0 ?b)", BODY0 + "/else_branch", DOWN_G, ""),
}


@pytest.mark.parametrize("case", list(CLOSES))
def test_a_body_fill_that_closes_a_cycle_checks_its_members(tmp_path, send, case):
    """`g` calls `f` with the same `n`. The fill makes `f` call `g`, so `g` is now
    recursive and owes a descent. It was `PatchSuccess`, and `verify` refutes `g`."""
    body, ptr, fill, post = CLOSES[case]
    post_g = post or "(post true) "  # with no post, `g` has no body check and owes no descent
    g = _measured("g", "(f n)", post_g)
    f, token = _open(tmp_path, _measured("f", body, post) + g, ptr)
    doc = _no(send, f, token, [_replace(ptr, fill)], "PatchVerifyError")
    assert {d["pointer"] for d in doc["diagnostics"]} == {"/statements/1/decreases"}, doc
    assert "descent-condition of 'g'" in doc["diagnostics"][0]["message"], doc
    # control: a caller that descends, and a refuted function outside the cycle
    (tmp_path / "ok").mkdir()
    f, token = _open(tmp_path / "ok", _measured("f", body, post) + _measured("g", STEP_F, post_g) + BAD_H, ptr)
    assert [d["fn"] for d in _yes(send, f, token, [_replace(ptr, fill)])] == ["f"]


@pytest.mark.parametrize("op", ["replace", "add"])
@pytest.mark.parametrize("src,ptr", [(G_POST, POST0), (G_PRE, PRE0)], ids=["post", "pre"])
def test_a_null_at_a_hole_is_refused(tmp_path, send, src, ptr, op):
    """The parser reads a null clause as no clause: this is `remove` again."""
    f, token = _open(tmp_path, src, ptr)
    doc = _no(send, f, token, [{"op": op, "path": ptr, "value": None}], "PatchAuthError")
    assert doc["message"] == f"scope violation: a null at {ptr} deletes the hole; give an expression", doc
