"""VERDICT-FIXES-2, adversary pass on step A4 and on the branch.

- ADV3-1 kills mutant T6: 'collectAllContractStatus' reads the records after the
  key check only, and not after both checks.
- ADV3-2 kills mutant M10: a run that lost its sidecar turns every exit code to 1.
- ADV3-4 kills mutant P14: the recheck reads the proving constraint without its
  monomial table.
- ADV3-3: after a failed demotion the message said that the old record was still
  there, also when the failed write had destroyed the file.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None
    or shutil.which("z3") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint and z3")

LIMIT_S = 120
KIND = "sidecar-not-written"
DEFS = ("(def-shell inc [x: int] -> int (post (> result x)) (+ x 1))\n"
        "(def-shell dec [x: int] -> int (post (< result x)) (- x 1))\n")
JOINT = '(check "both" :subjects [inc dec] (for-all [x: int] (> (inc x) (dec x))))\n'
# The solver does not prove this one.
AMGM = ("(def-shell am [x: int y: int z: int] -> int\n"
        "  (pre (and (>= x 0) (and (>= y 0) (>= z 0)))) (post (>= result (* 3 (* x (* y z)))))\n"
        "  (+ (* x (* x x)) (+ (* y (* y y)) (* z (* z z)))))\n")


def _run(cwd, *args, **kw):
    return subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                          capture_output=True, text=True, timeout=LIMIT_S, **kw)


@pytest.mark.parametrize("main", [
    "(import lib)\n(open lib)\n(def-shell use [y: int] -> int (inc y))\n",
    "(import lib)\n(def-shell use [y: int] -> int (lib.inc y))\n",
    "(import mid)\n(def-shell use [y: int] -> int (mid.up y))\n",
], ids=["open", "qualified", "nested"])
def test_adv3_1_a_joint_witness_of_a_deleted_property_is_not_listed(tmp_path, main):
    (tmp_path / "main.llmll").write_text(main, encoding="utf-8")
    (tmp_path / "mid.llmll").write_text(
        "(import lib)\n(def-shell up [y: int] -> int (lib.inc y))\n", encoding="utf-8")
    lib = tmp_path / "lib.llmll"
    lib.write_text(DEFS + JOINT, encoding="utf-8")
    assert _run(tmp_path, "test", "lib.llmll").returncode == 0

    def joint():
        return json.loads(_run(tmp_path, "--json", "trust-report", "main.llmll").stdout)["joint_pbt_witnesses"]

    [live] = joint()  # control
    assert {"lib.inc", "lib.dec"} <= set(live["subjects"])
    lib.write_text(DEFS, encoding="utf-8")
    assert joint() == []


@pytest.mark.skipif(os.geteuid() == 0, reason="root can write a read-only file")
def test_adv3_2_contradicted_evidence_keeps_its_exit_code_after_a_failed_write(tmp_path):
    """The sidecar holds a `verified` record that this run contradicts (exit 4).
    That the file is read-only too does not make the exit 1."""
    src = tmp_path / "g.llmll"
    side = tmp_path / "g.llmll.verified.json"
    src.write_text(DEFS, encoding="utf-8")
    assert _run(tmp_path, "verify", "g.llmll").returncode == 0
    record = json.loads(side.read_text())["inc"]["post"]
    side.unlink()
    src.write_text(AMGM + '(check "p" (for-all [x: int y: int z: int]'
                   " (>= (am (* x x) (* y y) (* z z)) 0)))\n", encoding="utf-8")
    assert _run(tmp_path, "test", "g.llmll").returncode == 0
    doc = json.loads(side.read_text())
    # The live evidence key of `am`, as `llmll test` wrote it.
    record["verified_hash"] = doc["am"]["post"]["pbt_witnesses"][0]["subject_key"]
    doc["am"]["post"] = record
    side.write_text(json.dumps(doc), encoding="utf-8")
    side.chmod(0o444)
    try:
        p = _run(tmp_path, "--json", "verify", "--trust-report", "g.llmll")
    finally:
        side.chmod(0o644)
    out = json.loads(p.stdout)
    assert KIND in [d.get("kind") for d in out["diagnostics"]]
    assert (p.returncode, out["exit_code"]) == (4, 4), p.stdout


def _small_files():
    """No file may grow above 20 KB; the write then fails as on a full disk."""
    import resource
    import signal
    signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
    resource.setrlimit(resource.RLIMIT_FSIZE, (20480, 20480))


def test_adv3_3_a_demotion_that_broke_the_file_does_not_say_the_record_is_still_there(tmp_path):
    src = tmp_path / "g.llmll"
    side = tmp_path / "g.llmll.verified.json"
    src.write_text("".join(f"(def-shell inc{i} [x: int] -> int (post (> result x)) (+ x 1))\n"
                           for i in range(200)), encoding="utf-8")
    assert _run(tmp_path, "verify", "g.llmll").returncode == 0
    assert side.stat().st_size > 20480
    src.write_text("(def-shell inc0 [x: int] -> int (post (> result x)) (- x 1))\n", encoding="utf-8")
    p = _run(tmp_path, "verify", "g.llmll", preexec_fn=_small_files, restore_signals=False)
    assert p.returncode == 1 and KIND in p.stdout, p.stdout + p.stderr
    try:
        level = json.loads(side.read_text())["inc0"]["post"]["display_level"]["level"]
    except ValueError:
        level = None  # the file is cut short; a reader takes no record from it
    said = "the old verified record is still there for inc0" in p.stdout
    assert said == (level == "verified"), (level, p.stdout[-400:])


def test_adv3_4_a_guard_that_is_a_product_stays_in_the_condition_of_the_divisor(tmp_path):
    """Kills mutant P14. The guard `d * e >= 1` is the only condition of the
    divisor `d * e`. If its monomial is not expanded it is dropped, the divisor
    is then positive everywhere, and the failure in the else branch is lost."""
    src = ("(def-shell h [x: int d: int] -> int (post (and (or (>= d 1) (= result (- 0 1)))"
           " (or (< d 1) (= result (/ x d))))) (if (>= d 1) (/ x d) (- 0 1)))\n"
           "(def-shell f [x: int d: int e: int] -> int"
           " (pre (and (>= x 0) (or (< (* d e) 0) (>= (* d e) 1)))) (post (>= result 0))"
           " (if (>= (* d e) 1) (/ x (* d e)) (h x (* d e))))\n")
    (tmp_path / "g.llmll").write_text(src, encoding="utf-8")
    p = _run(tmp_path, "verify", "g.llmll")
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f\n" in p.stdout, p.stdout
