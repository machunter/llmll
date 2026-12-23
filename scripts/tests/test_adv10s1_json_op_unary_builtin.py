"""ADV10S1-JSON-OP-UNARY (CRITICAL on v0.49.0; closed by NAME-RESOLVE-1 D4).

The JSON-AST front end used to accept `{"kind":"op","op":N}` for ANY builtin
name N. CodegenHs.emitOp lowers ten names and otherwise intercalated N between
the arguments, so a one-argument node emitted its argument alone, while
FixpointEmit reflected the builtin: verifier and run disagreed in both
directions (a false ✅ on post (>= result 0), a false refutation on
post (= result x)).

NAME-RESOLVE-1 decision D4 closes the row at load: an "op" node takes exactly
the 16 schema operators, so `{"op":"abs"}` is refused as a json-decode-error
with the message naming the "app" form. The three cells keep their names and
now pin the refusal on verify (both posts) and on run.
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

MAIN = ("(import wasi.io (capability stdout))\n"
        "(def-shell ini [] -> (int, Command) (pair (a -5) (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int input: string r: Response] -> (int, Command) "
        "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
        "(def-shell fin [s: int] -> bool (post true) true)\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")


def _prog(tmp_path, post, with_main):
    src = "(def-shell a [x: int] -> int (post %s) (* x 1))\n" % post
    if with_main:
        src = MAIN.split("\n", 1)[0] + "\n" + src + MAIN.split("\n", 1)[1]
    (tmp_path / "s.llmll").write_text(src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "build", "s.llmll", "--emit"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode == 0, r.stdout + r.stderr
    d = json.loads((tmp_path / "generated" / "s" / "s.ast.json").read_text())
    for s in d["statements"]:
        if s.get("name") == "a":
            s["body"] = {"kind": "op", "op": "abs", "args": s["body"]["args"][:1]}
    (tmp_path / "p.json").write_text(json.dumps(d))
    return "p.json"


D4_MSG = "op 'abs' is not a JSON-AST operator"


def _verify(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, json.loads(r.stdout)


def _run(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "run", f], cwd=tmp_path, input="\n",
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.stdout + r.stderr


def test_adv10s1_json_op_abs_false_post_not_verified(tmp_path):
    rc, d = _verify(tmp_path, _prog(tmp_path, "(>= result 0)", False))
    assert rc == 1, d
    assert d.get("kind") == "json-decode-error", d
    assert D4_MSG in d.get("message", ""), d
    assert d.get("all_proved") is not True, d


def test_adv10s1_json_op_abs_true_post_not_refuted(tmp_path):
    rc, d = _verify(tmp_path, _prog(tmp_path, "(= result x)", False))
    assert rc == 1, d
    assert d.get("kind") == "json-decode-error", d
    assert D4_MSG in d.get("message", ""), d
    assert d.get("solver_verdict") != "refuted", d


def test_adv10s1_json_op_abs_replay(tmp_path):
    # the run refuses the program at load too: no build, no postcondition
    for post in ("(>= result 0)", "(= result x)"):
        out = _run(tmp_path, _prog(tmp_path, post, True))
        assert D4_MSG in out, out
        assert "Postcondition violated" not in out, out
