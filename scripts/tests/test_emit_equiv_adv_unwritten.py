"""EMITTER-STRUCTURE-1 step 1, adversary finding F1 (class: both sides failed for an
outside reason, and the tool counts the absence of output as equal output).

The real compiler, on a full disk (or when the solver cannot be started), dies with
an uncaught exception: exit 1, one `llmll: ...` line on stderr, no verdict. When only
the `.fq` file or the sidecar cannot be written it goes on, with a warning. In each
case the sides below DIFFER on a healthy machine, so `different 0, not compared 0`
is wrong. No llmll binary and no solver are needed.
"""
import sys

import pytest

from .test_emit_equiv import Bench, _exe, _last

STAND_IN = r'''#!%(python)s -B
import json, sys
SIDE, FAULT = %(side)r, %(fault)r
args = sys.argv[1:]
js = "--json" in args
f, fq = args[args.index("verify") + 1], args[args.index("--fq-out") + 1]
hit = "victim" in f
bad = "BAD" in open(f).read()
if hit and FAULT == "crash":
    sys.stderr.write("llmll: /t: openTempFile: resource exhausted (No space left on device)\n")
    sys.exit(1)
if hit and FAULT == "exec":
    sys.stderr.write("llmll: /bin/fixpoint: createProcess: execvp: resource exhausted (Resource temporarily unavailable)\n")
    sys.exit(1)
if hit and FAULT == "fq":
    sys.stderr.write("\u26a0\ufe0f  .fq not written to %%s: %%s: withBinaryFile: resource exhausted (No space left on device)\n" %% (fq, fq))
else:
    # with the sidecar fault the sides differ in the sidecar only
    open(fq, "w").write("bind 0 x : {v : %%s | true}\n" %% (SIDE if hit and FAULT != "sidecar" else "int"))
verdict = "refuted" if bad else "safe"
if js and hit and FAULT == "sidecar":
    pass  # the real compiler dies before it prints the JSON object
elif js:
    print(json.dumps({"solver_verdict": verdict}))
else:
    print({"safe": "\u2705 %%s \u2014 SAFE (liquid-fixpoint)",
           "refuted": "\u274c %%s \u2014 REFUTED (liquid-fixpoint): f"}[verdict] %% f)
if hit and FAULT == "sidecar":
    sys.stdout.flush()
    sys.stderr.write("llmll: %%s.verified.json: withBinaryFile: resource exhausted (No space left on device)\n" %% f)
    sys.exit(1)
sys.exit(1 if bad else 0)
'''


def _versus(tmp_path, fault):
    bench = Bench(tmp_path)
    bench.track("victim.llmll", "(ok)\n")
    sides = [_exe(tmp_path / ("side" + s), STAND_IN % {"python": sys.executable, "side": s, "fault": fault})
             for s in ("int", "Str")]
    return bench.run(*sides)


def test_f1_control_the_sides_differ_without_the_fault(tmp_path):
    r = _versus(tmp_path, "")
    assert r.returncode == 1, r.stdout + r.stderr
    assert _last(r) == "emit_equiv: listed 3, compared 3, different 1, not compared 0"


@pytest.mark.parametrize("fault", ["crash", "exec", "fq", "sidecar"])
def test_f1_outside_failure_on_both_sides_is_not_equal(tmp_path, fault):
    """crash: no space for the solver's input file; exec: the solver cannot be
    started; fq: a verdict, but the .fq file was not written; sidecar: a SAFE line, then the
    compiler dies while it writes the sidecar."""
    r = _versus(tmp_path, fault)
    assert r.returncode == 1, r.stdout + r.stderr
    assert "not compared: victim.llmll: " in r.stdout, r.stdout
    assert _last(r) == "emit_equiv: listed 3, compared 2, different 0, not compared 1"
