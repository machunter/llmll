"""ADV10S1-JSON-OP-UNARY (CRITICAL, pre-existing on v0.49.0; for its roadmap
row, NOT for adoption in aoc-sound1 step 10: both verdict cells FAIL today).

The JSON-AST front end accepts `{"kind":"op","op":N}` for ANY builtin name N
(TypeCheck types an 'EOp' by looking N up in builtinEnv). CodegenHs.emitOp
lowers ten names and otherwise intercalates N between the arguments, so a
one-argument node emits its argument alone: `{"op":"abs","args":[x]}` is the
Haskell `(x)`. FixpointEmit folds the 'EOp' into 'EApp "abs"' and reflects
the builtin. Verifier and run disagree in both directions:
  * post (>= result 0): ✅, and the run on -5 violates it (false ✅);
  * post (= result x): refuted, and every run satisfies it (false refutation).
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


def _verify(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return json.loads(r.stdout)


def _run(tmp_path, f):
    r = subprocess.run([os.environ["LLMLL_BIN"], "run", f], cwd=tmp_path, input="\n",
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.stdout + r.stderr


def test_adv10s1_json_op_abs_false_post_not_verified(tmp_path):
    d = _verify(tmp_path, _prog(tmp_path, "(>= result 0)", False))
    assert d.get("all_proved") is not True, d


def test_adv10s1_json_op_abs_true_post_not_refuted(tmp_path):
    d = _verify(tmp_path, _prog(tmp_path, "(= result x)", False))
    assert d.get("solver_verdict") != "refuted", d


def test_adv10s1_json_op_abs_replay(tmp_path):
    # the facts the two cells rest on (pass today)
    assert "Postcondition violated in a" in _run(tmp_path, _prog(tmp_path, "(>= result 0)", True))
    assert "Postcondition violated" not in _run(tmp_path, _prog(tmp_path, "(= result x)", True))
