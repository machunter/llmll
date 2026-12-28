"""EMITTER-STRUCTURE-1 step 1, re-check finding R1: the compiler prints
`.fq not written to` on stdout in text mode and on stderr with --json. Each cell
kills the mutant of `incomplete` that reads only the other stream."""
import importlib.util
import sys

import pytest

from .test_emit_equiv import TOOL, Bench, _exe, _last


@pytest.mark.parametrize("mode, stream", [("text", "out"), ("json", "err")])
def test_r1_a_cut_fq_file_is_seen_in_each_mode(mode, stream):
    spec = importlib.util.spec_from_file_location("emit_equiv", TOOL)
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    note = "   \u26a0\ufe0f  .fq not written to x.fq: hPutBuf: resource exhausted\n".encode("utf-8")
    out, err = (note, b"") if stream == "out" else (b"", note)
    # the file exists, cut short, and the verdict and exit code are normal
    assert tool.incomplete(mode, 0, out, err, "SAFE", True) == "the .fq file could not be written"
    assert tool.incomplete(mode, 0, b"", b"", "SAFE", True) is None


def test_r1_a_json_run_that_printed_no_reason_is_incomplete():
    """Kills: `printed_a_result` true for any JSON run."""
    spec = importlib.util.spec_from_file_location("emit_equiv", TOOL)
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    for out in (b"", b"\n", b'{"message": "cut'):
        assert tool.incomplete("json", 1, out, b"", None, False) == "no verdict and no printed reason"
    assert tool.incomplete("json", 1, b'{"message": "parse error"}\n', b"", None, False) is None


# Fails in text mode, only the first time, with a text that names the side.
FLAKY = r'''#!%s -B
import json, os, sys
SIDE, STATE = %r, %r
args = sys.argv[1:]
js = "--json" in args
f, fq = args[args.index("verify") + 1], args[args.index("--fq-out") + 1]
bad = "BAD" in open(f).read()
if bad and not js and not os.path.exists(STATE):
    open(STATE, "w").close()
    sys.stderr.write("llmll: %%s: resource exhausted\n" %% SIDE)
    sys.exit(1)
open(fq, "w").write("bind 0 x : {v : int | true}\n")
if js:
    print(json.dumps({"solver_verdict": "refuted" if bad else "safe"}))
else:
    print(("\u274c %%s \u2014 REFUTED (liquid-fixpoint): f" if bad else "\u2705 %%s \u2014 SAFE (liquid-fixpoint)") %% f)
sys.exit(1 if bad else 0)
'''


def test_r2_two_failed_runs_that_differ_are_not_a_kept_difference(tmp_path):
    """Both sides die once, with different texts; the retry, alone, is equal. Kills: the
    `different` list filled from a pair of incomplete runs."""
    bench = Bench(tmp_path)
    sides = [_exe(tmp_path / ("side" + s), FLAKY % (sys.executable, s, str(tmp_path / ("state" + s)))) for s in "AB"]
    r = bench.run(*sides)
    assert "bad.llmll did not finish" in r.stdout, r.stdout + r.stderr
    assert r.returncode == 0, r.stdout + r.stderr
    assert _last(r) == "emit_equiv: listed 2, compared 2, different 0, not compared 0"
