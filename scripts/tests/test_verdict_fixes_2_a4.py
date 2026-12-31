"""VERDICT-FIXES-2 step A4 (SIDECAR-WRITE-FAIL-1): a `.verified.json` file that
could not be written ended `verify` and `test` with a raw exception. With
`--json` they printed nothing, and `test` lost its results.

Now the results print, then one message, `sidecar-not-written`. The exit is 1
when it would have been 0. There are four writers: the SAFE write, the
demotion after a run that is not SAFE, the re-stamp after a Lean proof, and the
write-back of `llmll test`. Each has its cells.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = [
    pytest.mark.skipif(
        not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None
        or shutil.which("z3") is None,
        reason="set LLMLL_BIN to a built llmll; needs fixpoint and z3"),
    pytest.mark.skipif(os.geteuid() == 0, reason="root can write a read-only file"),
]

LIMIT_S = 120
KIND = "sidecar-not-written"
INC = "(def-shell inc [x: int] -> int (post (> result x)) (+ x 1))\n"
WRONG = INC.replace("(+ x 1)", "(- x 1)")
CHECK = '(check "p" (for-all [x: int] (> (inc x) x)))\n'
# The solver does not prove this one, so it goes to the Lean prover.
AMGM = ("(def-shell am [x: int y: int z: int] -> int\n"
        "  (pre (and (>= x 0) (and (>= y 0) (>= z 0)))) (post (>= result (* 3 (* x (* y z)))))\n"
        "  (+ (* x (* x x)) (+ (* y (* y y)) (* z (* z z)))))\n")


def _run(cwd, *args, env=None):
    return subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, env=env,
                          capture_output=True, text=True, timeout=LIMIT_S)


@pytest.fixture
def folder(tmp_path):
    """A folder whose mode, and that of its sidecar, are restored after the cell."""
    d = tmp_path / "src"
    d.mkdir()
    yield d
    d.chmod(0o755)
    for p in d.glob("*.verified.json"):
        p.chmod(0o644)


def _read_only(folder, src):
    (folder / "g.llmll").write_text(src, encoding="utf-8")
    folder.chmod(0o555)


def _the_message(doc):
    """The one `sidecar-not-written` diagnostic of a verify document."""
    [d] = [d for d in doc["diagnostics"] if d.get("kind") == KIND]
    assert d["severity"] == "error" and "g.llmll.verified.json" in d["message"], d
    return d["message"]


def _document(p):
    """The one document on stdout, which agrees with the process status."""
    doc = json.loads(p.stdout)
    assert doc["exit_code"] == p.returncode, p.stdout
    return doc


def test_verify_prints_the_verdict_and_then_the_message(folder):
    _read_only(folder, INC)
    p = _run(folder, "verify", "g.llmll")
    assert p.returncode == 1, p.stdout + p.stderr
    assert 0 <= p.stdout.find("SAFE (liquid-fixpoint)") < p.stdout.find(KIND), p.stdout
    assert p.stdout.count(KIND) == 1 and ".verified.json written to" not in p.stdout
    assert p.stderr == ""


def test_verify_json_is_one_document_with_the_verdict_and_the_diagnostic(folder):
    _read_only(folder, INC)
    p = _run(folder, "--json", "verify", "g.llmll")
    doc = _document(p)
    assert p.returncode == 1 and p.stderr == "", p.stderr
    assert doc["solver_verdict"] == "safe" and doc["all_proved"] is True, doc
    assert doc["success"] is False
    assert "not saved" in _the_message(doc)


@pytest.mark.parametrize("flags", [
    ["--trust-report"], ["--spec-coverage"], ["--strict-verified-core"],
    ["--strict-verified-core", "--trust-report"], ["--strict-verify"],
    ["--proof-artifact", os.devnull], ["--leanstral-mock"],
], ids=" ".join)
def test_no_flag_turns_a_failed_write_into_success_or_silence(folder, flags):
    _read_only(folder, INC)
    p = _run(folder, "verify", "g.llmll", *flags)
    assert p.returncode == 1 and p.stdout.count(KIND) == 1, p.stdout + p.stderr
    p = _run(folder, "--json", "verify", "g.llmll", *flags)
    doc = _document(p)
    assert p.returncode == 1 and doc["solver_verdict"] == "safe", p.stdout
    _the_message(doc)


@pytest.mark.parametrize("js", [False, True], ids=["text", "json"])
def test_the_prover_does_not_run_after_a_failed_write(folder, js):
    """Its proof cache goes to the same folder, where a write would throw."""
    _read_only(folder, AMGM)
    p = _run(folder, *(["--json"] if js else []), "verify", "g.llmll", "--leanstral-mock")
    assert p.returncode == 1 and KIND in p.stdout and p.stderr == "", p.stdout + p.stderr
    assert "for Leanstral" not in p.stdout


@pytest.mark.parametrize("js", [False, True], ids=["text", "json"])
def test_a_refuted_run_says_that_the_old_record_is_still_there(folder, js):
    (folder / "g.llmll").write_text(INC, encoding="utf-8")
    assert _run(folder, "verify", "g.llmll").returncode == 0
    side = folder / "g.llmll.verified.json"
    side.chmod(0o444)
    (folder / "g.llmll").write_text(WRONG, encoding="utf-8")
    p = _run(folder, *(["--json"] if js else []), "verify", "g.llmll")
    assert p.returncode == 1 and p.stderr == "", p.stdout + p.stderr
    if js:
        doc = _document(p)
        assert doc["solver_verdict"] == "refuted"
        assert "lh-unsafe" in [d.get("kind") for d in doc["diagnostics"]]
        msg = _the_message(doc)
    else:
        assert 0 <= p.stdout.find("REFUTED (liquid-fixpoint): inc") < p.stdout.find(KIND), p.stdout
        assert "demoted to asserted" not in p.stdout
        msg = p.stdout
    assert "the old verified record is still there for inc" in msg
    assert json.loads(side.read_text())["inc"]["post"]["display_level"]["level"] == "verified"


@pytest.mark.parametrize("src, code", [(INC + CHECK, 1), (WRONG + INC.replace("inc", "ok") + CHECK
                                       + CHECK.replace("inc", "ok").replace('"p"', '"q"'), 1)],
                         ids=["all-pass", "one-fails"])
def test_test_prints_its_results_and_the_message(folder, src, code):
    _read_only(folder, src)
    p = _run(folder, "test", "g.llmll")
    assert p.returncode == code and p.stderr == "", p.stdout + p.stderr
    assert 0 <= p.stdout.find("Passed:  1") < p.stdout.find(KIND), p.stdout
    assert "witness(es) recorded" not in p.stdout
    p = _run(folder, "--json", "test", "g.llmll")
    doc = json.loads(p.stdout)
    assert p.returncode == code and doc["passed"] == 1, p.stdout
    [msg] = [m for m in doc["writeback_diagnostics"] if m.startswith(KIND)]
    assert "1 PBT witness(es) are not recorded" in msg


@pytest.mark.parametrize("js", [False, True], ids=["text", "json"])
@pytest.mark.parametrize("lock", [True, False], ids=["locked", "control"])
def test_a_lean_proof_that_cannot_be_stamped_is_a_message(folder, tmp_path, js, lock):
    """`curl` and `lake` are stand-ins. `lake` runs between the first write and
    the re-stamp, so it is where the sidecar becomes read-only."""
    (folder / "g.llmll").write_text(AMGM, encoding="utf-8")
    side = folder / "g.llmll.verified.json"
    tools = tmp_path / "bin"
    tools.mkdir()
    reply = {"choices": [{"message": {"content": "```lean\ntheorem t : True := trivial\n```"}}]}
    (tmp_path / "reply.json").write_text(json.dumps(reply))
    for name, line in [("curl", f"cat '{tmp_path}/reply.json'"),
                       ("lake", f"chmod 444 '{side}'" if lock else ":")]:
        (tools / name).write_text(f"#!/bin/sh\n{line}\n")
        (tools / name).chmod(0o755)
    env = dict(os.environ, PATH=f"{tools}{os.pathsep}{os.environ['PATH']}", LLMLL_LEANSTRAL_API_KEY="none")
    p = _run(folder, *(["--json"] if js else []), "verify", "g.llmll", "--leanstral",
             "--leanstral-lean-project", str(tools), env=env)
    level = json.loads(side.read_text())["am"]["post"]["display_level"]["level"]
    assert p.stderr == "", p.stderr
    assert (p.returncode, level) == ((1, "asserted") if lock else (0, "verified-lean")), p.stdout
    if js:
        doc = _document(p)
        assert doc["solver_verdict"] == "safe"
        msg = _the_message(doc) if lock else ""
    else:
        msg = p.stdout
        assert ("re-stamped" in msg) is not lock
    assert ("not in it as verified-lean" in msg) is lock, p.stdout


def test_a_run_that_owes_no_write_gives_no_message(folder):
    _read_only(folder, WRONG)
    p = _run(folder, "--json", "verify", "g.llmll")
    assert p.returncode == 1 and KIND not in p.stdout, p.stdout
    folder.chmod(0o755)
    (folder / "g.llmll").write_text(INC + CHECK, encoding="utf-8")
    for cmd in ("verify", "test"):
        p = _run(folder, cmd, "g.llmll")
        assert p.returncode == 0 and KIND not in p.stdout, p.stdout
    assert (folder / "g.llmll.verified.json").exists()
