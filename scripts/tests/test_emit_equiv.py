"""EMITTER-STRUCTURE-1: scripts/emit_equiv.py, over stand-in compilers.

Each cell makes a small git repository, two stand-in compilers (Python scripts
that take the arguments `llmll verify` takes) and stand-in `fixpoint` and `z3`
programs, and runs the tool. No llmll binary and no solver are needed; the cells
with the real compiler are in test_emit_equiv_solver.py.
"""
import importlib.util
import os
import subprocess
import sys

import pytest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
TOOL = os.path.join(ROOT, "scripts", "emit_equiv.py")
TIMEOUT = 4  # outer limit of the cells that wait for it

# `-B`: some Python installations write .pyc files to HOME, and the tool sees them.
# `V` is the side's variant. good.llmll is SAFE, bad.llmll is refuted.
STAND_IN = r'''#!%(python)s -B
import json, os, signal, sys, time
V, STATE = %(variant)r, %(state)r
args = sys.argv[1:]
js, obl = "--json" in args, "--obligation-report" in args
f, fq = args[args.index("verify") + 1], args[args.index("--fq-out") + 1]
bad = "BAD" in open(f).read()
side = f + ".verified.json"
first = False
if STATE and not bad:
    first = not os.path.exists(STATE)
    if js and first:
        open(STATE, "w").close()
if V == "hang" and not js and not bad:
    print("partial", flush=True)
    time.sleep(120)
if V == "signal" and bad:
    os.kill(os.getpid(), signal.SIGKILL)
if V == "no-solver" and bad:
    sys.exit(3)
if V == "resource" and js and bad:
    sys.exit(5)
if V == "late" and js and first:
    sys.exit(5)
if "REJECT" in open(f).read():
    print('{"message": "parse error"}' if js else "(error parse)")
    sys.exit(1)
if V == "silent" and bad:
    sys.exit(1)
if V == "exit-0" and bad:
    print("{}")
    sys.exit(0)
if V == "cut-fq" and bad:
    open(fq, "w").close()
    (sys.stderr if js else sys.stdout).write("   .fq not written to %%s: hPutBuf: resource exhausted\n" %% fq)
elif V != "no-fq":
    with open(fq, "w") as fh:
        fh.write("bind 0 x : {v : %%s | true}\n" %% ("int" if V == "sort" and bad else "Str"))
lines = ["   body-faithful%%s f" %% (" -" if V == "message" else ":")]
if V == "late" and first:
    lines.append("only on the first run")
if V == "state":
    lines.append("sidecar %%s home %%s" %% (os.path.exists(side), sorted(os.listdir(os.environ["HOME"]))))
    open(os.path.join(os.environ["HOME"], "left"), "w").close()
    open("junk-" + os.path.basename(f), "w").close()
    open("extra.txt", "a").write("more")
if V == "solve-name":
    lines.append("parse error in %%s/llmll-solve%%d-%%d.fq:1:2" %% (os.environ["TMPDIR"], os.getpid(), time.time_ns()))
if V == "other-name":
    lines.append("parse error in %%s/llmll-other%%d-%%d.fq:1:2" %% (os.environ["TMPDIR"], os.getpid(), time.time_ns()))
if V == "stderr":
    sys.stderr.write("note\n")
if V == "died" and bad:
    sys.stderr.write("llmll: x.verified.json: withBinaryFile: resource exhausted\n")
verdict = "error" if V == "solver-error" or V == "one-error" and bad else "refuted" if bad else "safe"
if not bad:
    with open(side, "w") as fh:
        fh.write('{"f": %%s}' %% ("null" if V == "sidecar" else '"verified"'))
if V == "no-verdict" and bad:
    print(json.dumps({"file": f}) if js else "\n".join(lines))
elif js:
    out = {"solver_verdict": verdict, "lines": lines, "count": 1 if V == "json" else 0}
    if obl:
        out["obligations"] = ["post-1" if V == "obligation" else "post-0"]
    print(json.dumps(out))
else:
    print("\n".join(lines))
    print({"safe": "\u2705 %%s \u2014 SAFE (liquid-fixpoint)",
           "refuted": "\u274c %%s \u2014 REFUTED (liquid-fixpoint): f",
           "error": "\u274c %%s \u2014 SOLVER ERROR (liquid-fixpoint): nothing was proved or refuted"}[verdict] %% f)
sys.exit(7 if V == "exit" and bad else 0 if verdict == "safe" else 1)
'''


def _exe(path, text):
    path.write_text(text, encoding="utf-8")
    path.chmod(0o755)
    return str(path)


class Bench:
    def __init__(self, tmp):
        self.tmp = tmp
        self.repo = tmp / "repo"
        self.repo.mkdir()
        self.path = tmp / "path"
        self.path.mkdir()
        self.scratch = tmp / "scratch"
        self.scratch.mkdir()
        for name in ("fixpoint", "z3"):
            _exe(self.path / name, "#!/bin/sh\nexit 0\n")
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        self.track("good.llmll", "(ok)\n")
        self.track("bad.llmll", "(BAD)\n")
        self.track("extra.txt", "data\n")
        self.made = 0

    def track(self, name, text):
        p = self.repo / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")
        subprocess.run(["git", "-C", str(self.repo), "add", name], check=True)

    def compiler(self, variant="", state=""):
        self.made += 1
        return _exe(self.tmp / ("cc%d" % self.made),
                    STAND_IN % {"python": sys.executable, "variant": variant, "state": state})

    def run(self, a, b, *flags, path=None):
        env = dict(os.environ, TMPDIR=str(self.scratch),
                   PATH=path or os.pathsep.join([str(self.path), os.environ["PATH"]]))
        r = subprocess.run([sys.executable, TOOL, "--root", str(self.repo), "--a", a, "--b", b,
                            "--jobs", "2", *flags],
                           env=env, capture_output=True, text=True, encoding="utf-8", timeout=600)
        assert os.listdir(self.scratch) == [], "the tool left scratch files"
        return r

    def versus(self, variant, *flags):
        return self.run(self.compiler(), self.compiler(variant), *flags)


@pytest.fixture
def bench(tmp_path):
    return Bench(tmp_path)


def _last(r):
    return r.stdout.rstrip("\n").split("\n")[-1]


def _same(r, n=2):
    assert r.returncode == 0, r.stdout + r.stderr
    assert _last(r) == "emit_equiv: listed %d, compared %d, different 0, not compared 0" % (n, n)


def _differs(r, *heads):
    """Exit 1, and exactly these `path [mode] part` differences."""
    assert r.returncode == 1, r.stdout + r.stderr
    got = {l[len("different: "):].split(" differs")[0]
           for l in r.stdout.split("\n") if l.startswith("different: ")}
    assert got == set(heads), r.stdout


def _not_equal(r, path, why):
    assert r.returncode == 1, r.stdout + r.stderr
    assert "not compared: %s: " % path in r.stdout and why in r.stdout, r.stdout
    assert _last(r) == "emit_equiv: listed 2, compared 1, different 0, not compared 1"


def test_same_compiler_gives_no_difference(bench):
    cc = bench.compiler()
    r = bench.run(cc, cc, "--allow-same-binary")
    _same(r)
    assert ("side A: 6 runs (exit 0: 3, exit 1: 3); SAFE 3, refuted 3, solver error 0; .fq files 6"
            in r.stdout), r.stdout


def test_same_binary_is_refused_without_the_flag(bench):
    cc = bench.compiler()
    r = bench.run(cc, cc)
    assert r.returncode == 2 and "same binary" in r.stderr, r.stdout + r.stderr


def test_changed_message_is_reported(bench):
    r = bench.versus("message")
    _differs(r, *("%s.llmll [%s] stdout" % (f, m) for f in ("bad", "good")
                  for m in ("text", "json", "obligations")))
    assert "    A:    body-faithful: f\n    B:    body-faithful - f\n" in r.stdout, r.stdout
    assert _last(r) == "emit_equiv: listed 2, compared 2, different 2, not compared 0"


def test_changed_exit_code_is_reported(bench):
    r = bench.versus("exit")
    _differs(r, *("bad.llmll [%s] exit code" % m for m in ("text", "json", "obligations")))


def test_changed_fq_sort_is_reported(bench):
    r = bench.versus("sort")
    _differs(r, *("bad.llmll [%s] .fq" % m for m in ("text", "json", "obligations")))


def test_absent_fq_is_reported(bench):
    r = bench.versus("no-fq")
    _differs(r, *("%s.llmll [%s] .fq" % (f, m) for f in ("bad", "good")
                  for m in ("text", "json", "obligations")))


def test_changed_json_value_is_reported(bench):
    r = bench.versus("json")
    _differs(r, *("%s.llmll [%s] stdout" % (f, m) for f in ("bad", "good") for m in ("json", "obligations")))


def test_changed_obligation_report_is_reported(bench):
    r = bench.versus("obligation")
    _differs(r, "bad.llmll [obligations] stdout", "good.llmll [obligations] stdout")


def test_changed_sidecar_is_reported(bench):
    r = bench.versus("sidecar")
    _differs(r, *("good.llmll [%s] file: good.llmll.verified.json" % m for m in ("text", "json", "obligations")))


def test_changed_stderr_is_reported(bench):
    r = bench.versus("stderr")
    _differs(r, *("%s.llmll [%s] stderr" % (f, m) for f in ("bad", "good")
                  for m in ("text", "json", "obligations")))


def test_timeout_on_one_side_is_not_equal(bench):
    r = bench.versus("hang", "--timeout", str(TIMEOUT))
    _not_equal(r, "good.llmll", "text: side B passed the outer limit")
    assert "side A passed" not in r.stdout
    assert "note: good.llmll [text]" in r.stdout and "different: " not in r.stdout, r.stdout


def test_timeout_on_both_sides_is_not_equal(bench):
    cc = bench.compiler("hang")
    r = bench.run(cc, cc, "--allow-same-binary", "--timeout", str(TIMEOUT))
    _not_equal(r, "good.llmll", "text: side A passed the outer limit")
    assert "text: side B passed the outer limit" in r.stdout


@pytest.mark.parametrize("variant, why", [
    ("resource", "stopped at a resource limit (exit 5)"),
    ("no-solver", "found no solver (exit 3)"),
    ("signal", "killed by signal 9"),
    ("one-error", "the solver failed on both sides"),
    ("died", "the compiler reported a failure (llmll: x.verified.json: withBinaryFile: resource exhausted) on both"),
    ("silent", "no verdict and no printed reason on both sides"),
    ("no-verdict", "a .fq file but no verdict on both sides"),
    ("cut-fq", "the .fq file could not be written on both sides"),
    ("exit-0", "exit 0 without a verdict on both sides"),
    ("exit", "exit 7 does not fit the verdict refuted on both sides"),
])
def test_a_run_that_did_not_finish_is_not_equal(bench, variant, why):
    """Both sides stop in the same way; that is not evidence of equal output."""
    cc = bench.compiler(variant)
    _not_equal(bench.run(cc, cc, "--allow-same-binary"), "bad.llmll", why)


def test_two_sides_that_fail_for_different_reasons_are_not_compared(bench):
    r = bench.run(bench.compiler("one-error"), bench.compiler("silent"))
    _not_equal(r, "bad.llmll", "text: side A: the solver failed, side B: no verdict and no printed reason")


def test_a_rejected_program_is_compared(bench):
    """No verdict and no .fq file, but a printed reason: a complete run."""
    bench.track("reject.llmll", "REJECT\n")
    cc = bench.compiler()
    _same(bench.run(cc, cc, "--allow-same-binary"), 3)


def test_a_difference_before_the_retry_is_kept(bench):
    """Side B differs in text mode and stops in JSON mode, only the first time."""
    r = bench.run(bench.compiler(), bench.compiler("late", str(bench.tmp / "state")))
    assert "running it alone" in r.stdout, r.stdout
    _differs(r, "good.llmll [text] stdout")
    assert _last(r) == "emit_equiv: listed 2, compared 2, different 1, not compared 0"


def test_empty_corpus_fails(bench):
    subprocess.run(["git", "-C", str(bench.repo), "rm", "-q", "--cached", "good.llmll", "bad.llmll"], check=True)
    r = bench.versus("json")
    assert r.returncode == 1 and "no file was compared" in r.stdout, r.stdout + r.stderr


def test_missing_listed_file_fails(bench):
    bench.track("gone.llmll", "(ok)\n")
    (bench.repo / "gone.llmll").unlink()
    cc = bench.compiler()
    r = bench.run(cc, cc, "--allow-same-binary")
    assert r.returncode == 1, r.stdout + r.stderr
    assert "not compared: gone.llmll: missing from the working tree" in r.stdout
    assert _last(r) == "emit_equiv: listed 3, compared 2, different 0, not compared 1"


def test_no_fq_anywhere_fails(bench):
    cc = bench.compiler("no-fq")
    r = bench.run(cc, cc, "--allow-same-binary")
    assert r.returncode == 1 and "no run wrote a .fq file" in r.stdout, r.stdout + r.stderr
    assert "not compared: bad.llmll: text: a verdict but no .fq file on both sides" in r.stdout, r.stdout


def test_solver_errors_are_not_verdicts(bench):
    """Equal output on both sides, but the solver failed every time."""
    cc = bench.compiler("solver-error")
    r = bench.run(cc, cc, "--allow-same-binary")
    assert r.returncode == 1, r.stdout + r.stderr
    assert _last(r) == "emit_equiv: listed 2, compared 0, different 0, not compared 2"
    assert "SAFE 0, refuted 0, solver error 6" in r.stdout and "gave no SAFE" in r.stdout, r.stdout


def test_no_run_sees_what_another_run_left(bench):
    """The stand-in prints whether a sidecar or a HOME file is there, writes both,
    adds a file and changes a tracked one."""
    before = {p.name: p.read_bytes() for p in bench.repo.iterdir() if p.is_file()}
    cc = bench.compiler("state")
    _same(bench.run(cc, cc, "--allow-same-binary", "--jobs", "1"))
    after = {p.name: p.read_bytes() for p in bench.repo.iterdir() if p.is_file()}
    assert before == after
    # Against a compiler that leaves nothing, the first line printed is the clean
    # state on every run, and each effect is reported.
    r = bench.run(bench.compiler(), cc, "--jobs", "1")
    _differs(r, *("%s.llmll [%s] %s" % (f, m, part) for f in ("bad", "good")
                  for m in ("text", "json", "obligations")
                  for part in ("stdout", "file in HOME: left", "file: extra.txt", "file: junk-%s.llmll" % f)))
    assert "sidecar True" not in r.stdout and "home ['left']" not in r.stdout, r.stdout


def test_only_the_solver_temp_name_is_removed(bench):
    cc = bench.compiler("solve-name")
    _same(bench.run(cc, cc, "--allow-same-binary"))
    cc = bench.compiler("other-name")
    r = bench.run(cc, cc, "--allow-same-binary")
    assert r.returncode == 1 and "different 2" in _last(r), r.stdout + r.stderr
    spec = importlib.util.spec_from_file_location("emit_equiv", TOOL)
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    assert tool.removed(b"/t/llmll-solve12-3.fq:4:5: x7.fq") == b"/t/llmll-solve.fq:4:5: x7.fq"
    for kept in (b"llmll-solve.fq", b"llmll-solve12.fq", b"llmll-f-12-3.fq", b"solve12-3.fq", b"llmll-solve12-3.txt"):
        assert tool.removed(kept) == kept


def test_no_solver_on_path_is_an_error(bench):
    (bench.path / "fixpoint").unlink()
    r = bench.run(bench.compiler(), bench.compiler("json"), path=os.pathsep.join([str(bench.path), "/bin"]))
    assert r.returncode == 2 and "no liquid-fixpoint or fixpoint on PATH" in r.stderr, r.stdout + r.stderr


def test_every_path_in_small_txt_is_tracked(bench):
    with open(os.path.join(ROOT, "scripts", "emit-equiv", "small.txt"), encoding="utf-8") as fh:
        small = fh.read().split("\n")
    assert small.pop() == "" and small == sorted(set(small)) and len(small) > 90
    files = subprocess.run(["git", "-C", ROOT, "ls-files"], capture_output=True, text=True, check=True).stdout
    assert set(small) <= set(files.split("\n"))
    # An entry that is not tracked stops the tool.
    bench.track("scripts/emit-equiv/small.txt", "good.llmll\nnowhere.llmll\n")
    r = bench.versus("json", "--corpus", "small")
    assert r.returncode == 2 and "nowhere.llmll" in r.stderr, r.stdout + r.stderr


def test_a_solver_error_on_one_side_is_a_difference(bench):
    r = bench.versus("one-error")
    _differs(r, *("bad.llmll [%s] stdout" % m for m in ("text", "json", "obligations")))
