"""EMITTER-STRUCTURE-1: scripts/emit_equiv.py with the real compiler and solver.

A wrapper around LLMLL_BIN stands for a changed compiler: one changes a printed
message, one changes a sort in the solver file after the run.
"""
import os
import shutil
import subprocess
import sys

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "")
pytestmark = pytest.mark.skipif(
    not (LLMLL and os.access(LLMLL, os.X_OK) and shutil.which("fixpoint") and shutil.which("z3")),
    reason="needs LLMLL_BIN, fixpoint and z3")

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOL = os.path.join(ROOT, "scripts", "emit_equiv.py")
FILES = ["compiler/test/fixtures/match-nullary/correct.llmll",
         "compiler/test/fixtures/xmod-scope/ca.llmll",
         "examples/withdraw-demo/withdraw-outcome-bad.llmll",
         "scripts/tests/fixtures/callee_post_unassumed/bad.llmll"]

WRAPPER = '''#!%s -B
import subprocess, sys
args = sys.argv[1:]
r = subprocess.run([%r] + args, stdout=subprocess.PIPE)
out, fq = r.stdout, args[args.index("--fq-out") + 1]
%s
sys.stdout.buffer.write(out)
sys.exit(r.returncode)
'''


def _wrapper(tmp_path, body):
    p = tmp_path / "wrapped"
    p.write_text(WRAPPER % (sys.executable, os.path.abspath(LLMLL), body), encoding="utf-8")
    p.chmod(0o755)
    return str(p)


def _run(b, *flags):
    return subprocess.run([sys.executable, TOOL, "--a", LLMLL, "--b", b, *flags, "--files", *FILES],
                          capture_output=True, text=True, encoding="utf-8", timeout=900)


def test_the_real_compiler_twice_is_equal():
    r = _run(LLMLL, "--allow-same-binary")
    assert r.returncode == 0, r.stdout + r.stderr
    assert r.stdout.endswith("emit_equiv: listed 4, compared 4, different 0, not compared 0\n"), r.stdout


def test_a_changed_message_is_reported(tmp_path):
    r = _run(_wrapper(tmp_path, 'out = out.replace(b"   body-faithful: ", b"   body faithful: ")'))
    assert r.returncode == 1, r.stdout + r.stderr
    assert "[text] stdout differs" in r.stdout and "B:    body faithful: " in r.stdout, r.stdout
    assert "[json]" not in r.stdout and ".fq differs" not in r.stdout, r.stdout


def test_a_changed_sort_is_reported(tmp_path):
    r = _run(_wrapper(tmp_path, 'text = open(fq, encoding="utf-8").read()\n'
                                'open(fq, "w", encoding="utf-8").write(text.replace(": int", ": Str", 1)'
                                '.replace(": {v : int", ": {v : Str", 1))'))
    assert r.returncode == 1, r.stdout + r.stderr
    assert "[text] .fq differs" in r.stdout and "[json] .fq differs" in r.stdout, r.stdout
    assert "stdout differs" not in r.stdout, r.stdout
