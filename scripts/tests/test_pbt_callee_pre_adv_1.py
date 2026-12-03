"""PBT-CALLEE-PRE-1 soundness-adversary cells (adopted 2026-12-02). Each K-cell kills
must-fail mutants that the step-2 suite lets survive; each F-cell is a finding
on b048b19a and FAILS there; each cell names the built program's outcome.
"""
import json, os, shlex, shutil, subprocess
from pathlib import Path
import pytest

pytestmark = pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN")
HERE = Path(__file__).resolve().parent / "fixtures" / "pbt_callee_pre_1"

def _run(tmp_path, name):
    shutil.copy(HERE / name, tmp_path / name)
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["--json", "test", name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=300)
    return {r["description"]: r for r in json.loads(p.stdout)["results"]}

@pytest.fixture(scope="module")
def battery(tmp_path_factory):
    return _run(tmp_path_factory.mktemp("k"), "kill_battery.llmll")

BLAMED = [  # (property, callee, caller, mutants killed)
    ("K mod", "mod", "k-mod"),                               # M11
    ("K bytes-get flat", "bytes-get", "k-bget"),             # M15
    ("K bytes-get chain", "bytes-get", "k-bget-chain"),      # M15b
    ("K bytes-set index", "bytes-set", "k-bset"),            # M14
    ("K bytes-slice", "bytes-slice", "k-slice"),             # M19
    ("K bytes-make length", "bytes-make", "k-make-n"),       # M16, M16a
    ("K bytes-make fill", "bytes-make", "k-make-v"),         # M16, M16c
    ("K bytes-tabulate byte", "bytes-tabulate", "k-tab-v"),  # M17
    ("K bytes-tabulate length", "bytes-tabulate", "k-tab-n"),# M18
    ("K string-from-code", "string-from-code", "k-from"),    # M21
    ("K bit-and", "bit-and", "k-and"),                       # M22
    ("K bit-or", "bit-or", "k-or"),                          # M23
    ("K bit-xor", "bit-xor", "k-xor"),                       # M24
    ("K bit-shl", "bit-shl", "k-shl"),                       # M25, M25a
    ("K bit-shr", "bit-shr", "k-shr"),                       # M26
    ("K string-code-at", "string-code-at", "k-code"),        # M20
    ("K unwrap", "unwrap", "k-unwrap"),                      # M12 (InFn twin of PCP-6)
    ("K map-get", "map-get", "k-mapget"),                    # M13 (InFn twin)
    ("K tabulate generator frame", "/", "gdiv"),             # M30
    ("K shrink same blame", "dist", "two"),                  # M35
]

@pytest.mark.parametrize("prop,callee,caller", BLAMED)
def test_builtin_pre_false_inside_a_function_is_blamed(battery, prop, callee, caller):
    r = battery[prop]
    assert r["status"] == "PBTFailed", r
    assert f"precondition of {callee} violated in {caller}" in r["counterexample"], r

def test_captured_property_lambda_keeps_the_property_frame(battery):
    r = battery["K captured property lambda"]          # M29
    assert r["status"] == "PBTSkipped", r
    assert "outside the pre of /" in (r.get("skip_reason") or ""), r

# ---- findings on b048b19a (fail there) -------------------------------------

@pytest.fixture(scope="module")
def findings(tmp_path_factory):
    return _run(tmp_path_factory.mktemp("f"), "findings.llmll")

def test_F1_short_circuit_guard_in_a_function_is_not_blamed(findings):
    # built program: (safe-at (bytes-make 3 0) 3) prints false, exit 0
    for p in ("F1 and guard", "F1 or guard", "F1 implies guard"):
        assert findings[p]["status"] == "PBTPassed", findings[p]

def test_F2_bytes_tabulate_generator_pre_is_decided(findings):
    # built program: (mk 4) stops "Precondition violated in gen", exit 1
    r = findings["F2 tabulate generator pre"]
    assert r["status"] == "PBTFailed", r
    assert "precondition of gen violated" in r["counterexample"], r

def test_F3_guarded_pre_false_is_a_blame_not_a_discard(findings):
    # built program: (g 2) stops "Precondition violated in f", exit 1
    r = findings["F3 guarded pre"]
    assert r["status"] == "PBTFailed", r
    assert "precondition of f violated in g" in r["counterexample"], r

def test_map_get_over_unknown_base_is_not_blamed(battery):
    r = battery["K map-get unknown base"]                # M13b
    assert r["status"] != "PBTFailed", r
