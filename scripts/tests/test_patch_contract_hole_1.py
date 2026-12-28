"""PATCH-CONTRACT-HOLE-1: `patch` accepts a file that `verify` refutes.

Step 1 (PATCH-GENERIC-CRASH-1): `patch` gave the verifier a program that still
had its generics, and the verifier stopped with an internal error. It now makes
one copy per type a call gives, as `verify` does, and checks the patched
function and every copy.

Each refused cell checks that the file has the same bytes and that the lock is
kept. Each cell works in `tmp_path`.
"""
import json
import os
import shutil
import subprocess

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
