"""PATCH-CONTRACT-HOLE-1, step 3 adversary.

F1: a body fill that closes a recursion cycle. Before the fill, `g` calls `f` and
is not recursive. The fill makes `f` call `g`, so `g` is now in a cycle and owes a
descent (its measure must decrease at the call of `f`). That obligation is part of
the body check of `g`, and a body fill checks the patched function only: `patch`
says `PatchSuccess` and `verify` refutes the file.

F2: `replace` with JSON `null` at a whole `pre` or `post` deletes the clause, which
is what D2 refuses for `remove`.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout, p.stderr


def _open(tmp_path, src, pointer):
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    rc, out, err = _run(tmp_path, "build", "p.llmll", "--emit", "-o", "out")
    assert rc == 0, out + err
    f = tmp_path / "p.ast.json"
    shutil.copy(tmp_path / "out" / f.name, f)
    rc, out, err = _run(tmp_path, "--json", "checkout", f.name, pointer)
    assert rc == 0, out + err
    return f, json.loads(out)["token"]


def _send(f, token, pointer, value, command, *flags, op="replace"):
    (f.parent / "q.json").write_text(json.dumps(
        {"token": token, "patch": [{"op": op, "path": pointer, "value": value}]}), encoding="utf-8")
    rc, out, err = _run(f.parent, "--json", command, f.name, "q.json", *flags)
    assert out.strip(), err
    return rc, json.loads(out)


def _var(n):
    return {"kind": "var", "name": n}


def _int(n):
    return {"kind": "lit-int", "value": n}


def _down(callee):
    """(if (> n 0) (callee (- n 1)) 0)"""
    return {"kind": "if", "cond": {"kind": "op", "op": ">", "args": [_var("n"), _int(0)]},
            "then_branch": {"kind": "app", "fn": callee,
                            "args": [{"kind": "op", "op": "-", "args": [_var("n"), _int(1)]}]},
            "else_branch": _int(0)}


IDG = "(def-shell idg :type-params [a] [x: a] -> a x)\n"


def _fn(name, body, more="", post="(post (= result 0)) "):
    return f"(def-shell {name} {more}n: int] -> int (pre (>= n 0)) {post}(decreases n) {body})\n"


F, G = _fn("f", "?b", "["), _fn("g", "(f n)", "[")
STEP = "(if (<= n 0) 0 (f (- n 1)))"
KG = _fn("k", "?b", ":type-params [a] [x: a ")

# name: (source where the cycle does not descend, the same where it does, hole, callee of the fill)
CYCLES = {
    "two": (F + G, F + _fn("g", STEP, "["), 0, "g"),
    "three": (F + _fn("g", "(h n)", "[") + _fn("h", "(f n)", "["),
              F + _fn("g", "(if (<= n 0) 0 (h (- n 1)))", "[") + _fn("h", STEP, "["), 0, "g"),
    "beside-a-generic": (IDG + F + G, IDG + F + _fn("g", STEP, "["), 1, "g"),
    "through-a-generic": (KG + _fn("m", "(k true n)", "["),
                          KG + _fn("m", "(if (<= n 0) 0 (k true (- n 1)))", "["), 0, "m"),
}


@pytest.mark.parametrize("command", ["patch", "require-proof", "refine"])
@pytest.mark.parametrize("case", list(CYCLES))
def test_adv4_f1_a_body_fill_that_closes_a_cycle_checks_the_descent(tmp_path, case, command):
    bad, good, i, callee = CYCLES[case]
    ptr = f"/statements/{i}/body"
    args = ["patch", "--require-proof"] if command == "require-proof" else [command]
    f, token = _open(tmp_path, bad, ptr)
    before = f.read_bytes()
    rc, doc = _send(f, token, ptr, _down(callee), *args)
    if doc["result"] == "PatchSuccess":
        pytest.fail(f"patch accepted a file, and verify says: {_run(tmp_path, 'verify', f.name)}")
    assert (rc, doc["result"]) == (1, "PatchVerifyError"), doc
    assert "descent-condition" in json.dumps(doc), doc
    assert f.read_bytes() == before
    # control: the same fill, where every call in the cycle descends
    (tmp_path / "ok").mkdir()
    f, token = _open(tmp_path / "ok", good, ptr)
    rc, doc = _send(f, token, ptr, _down(callee), *args)
    assert (rc, doc["result"]) == (0, "PatchSuccess"), doc
    assert _run(f.parent, "verify", f.name)[0] == 0


def test_adv4_f1_a_fill_that_closes_no_cycle_stays_narrow(tmp_path):
    """Control: a refuted function outside the cycle does not stop the fill."""
    h = "(def-shell h [z: int] -> int (post (= result 0)) 1)\n"
    f, token = _open(tmp_path, F + _fn("g", STEP, "[") + h, "/statements/0/body")
    rc, doc = _send(f, token, "/statements/0/body", _down("g"), "patch")
    assert (rc, doc["result"]) == (0, "PatchSuccess"), doc
    assert [d["fn"] for d in doc["verification"]] == ["f"], doc


# A refine has exactly one replace, so there is no refine with an add at the hole.
@pytest.mark.parametrize("command,op", [("patch", "replace"), ("patch", "add"), ("refine", "replace")])
@pytest.mark.parametrize("clause", ["pre", "post"])
def test_adv4_f2_a_null_cannot_delete_a_contract_hole(tmp_path, clause, command, op):
    src = f"(def-shell g [x: int] -> int ({clause} ?q) x)\n"
    ptr = f"/statements/0/{clause}"
    f, token = _open(tmp_path, src, ptr)
    before = f.read_bytes()
    rc, doc = _send(f, token, ptr, None, command, op=op)
    assert rc == 1 and doc["result"] in ("PatchAuthError", "PatchApplyError", "PatchTypeError"), doc
    assert f.read_bytes() == before


# ---- surviving mutants of `reVerify` ------------------------------------------

HOLE = {"kind": "hole-named", "name": "c"}
BIG = "(where [w: int] (> w 5))"


def _not_proved(f, token, ptr, value, name, cause):
    rc, doc = _send(f, token, ptr, value, "patch", "--require-proof")
    assert (rc, doc["result"]) == (1, "PatchNotProved"), doc
    assert [(d["fn"], d["fallback_cause"]) for d in doc["verification"]] == [(name, cause)], doc


def test_adv4_m1_a_contract_fill_of_an_uncalled_generic_is_not_proved(tmp_path):
    """The whole file is checked, so there is a constraint (of `u`). Kills: no
    `unread` in the arm that has a constraint."""
    src = ("(def-shell k :type-params [a] [x: a n: int] -> int (post ?q) n)\n"
           "(def-shell u [n: int] -> int (post (= result n)) n)\n")
    ptr = "/statements/0/post"
    f, token = _open(tmp_path, src, ptr)
    fill = {"kind": "op", "op": "=", "args": [_var("result"), _var("n")]}
    _not_proved(f, token, ptr, fill, "k", "generic_uninstantiated")


def test_adv4_m2_a_hole_left_under_an_inferred_refined_return_is_named(tmp_path):
    """`f` declares no return type, and the checker infers `Big`. Kills:
    `noPostFns` that reads the declared return type only."""
    src = f"(type Big {BIG})\n(def-shell h [z: int] -> Big 7)\n(def-shell f [y: int] ?b)\n"
    ptr = "/statements/2/body"
    f, token = _open(tmp_path, src, ptr)
    fill = {"kind": "if", "cond": {"kind": "op", "op": ">", "args": [_var("y"), _int(0)]},
            "then_branch": {"kind": "app", "fn": "h", "args": [_int(1)]}, "else_branch": HOLE}
    _not_proved(f, token, ptr, fill, "f", "unfilled-hole")


def test_adv4_m3_a_hole_left_under_an_imported_refined_return_is_named(tmp_path):
    """Kills: `aliases` that does not read the imports."""
    (tmp_path / "lib.llmll").write_text(f"(type Big {BIG})\n(export Big)\n", encoding="utf-8")
    ptr = "/statements/1/body"
    f, token = _open(tmp_path, "(import lib)\n(def-shell f [y: int] -> lib.Big ?b)\n", ptr)
    _not_proved(f, token, ptr, HOLE, "f", "unfilled-hole")
