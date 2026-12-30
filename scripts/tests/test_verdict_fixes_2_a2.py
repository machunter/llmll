"""VERDICT-FIXES-2 step A2 (XMOD-PBT-STALE-1): an imported `tested` record
outlived its property.

`trust-report lib.llmll` drops a `tested` record when no live property has the
hash of its witness. The same record read through an import passed only the
evidence-key check, so `check`, `trust-report`, `verify` and the proof artifact
of the importer still said `tested` after the property was deleted or edited.

The live set is the imported module's own checks and laws, hashed as
`llmll test` hashes them. Each cell writes its sources in `tmp_path`.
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

LIMIT_S = 60
DEFS = "(def-shell inc [x: int] -> int (post (> result x)) (+ x 1))\n"
CHECK = '(check "solo" (for-all [x: int] (> (inc x) x)))\n'
MAIN = "(import lib)\n(open lib)\n(def-shell use [y: int] -> int (inc y))\n"
MAIN_POST = MAIN.replace("-> int (inc", "-> int (post (>= result y)) (inc")
MAIN_QUAL = "(import lib)\n(def-shell use [y: int] -> int (lib.inc y))\n"


def _run(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd,
                       capture_output=True, text=True, timeout=LIMIT_S)
    assert p.returncode == 0, p.stdout + p.stderr
    return p.stdout


def _json(cwd, *args):
    return json.loads(_run(cwd, "--json", *args))


def _write(cwd, **files):
    for name, src in files.items():
        (cwd / f"{name}.llmll").write_text(src, encoding="utf-8")


def _tested_lib(cwd, main=MAIN, lib=DEFS + CHECK, **others):
    """Write the sources and record `tested` evidence for `lib`."""
    _write(cwd, lib=lib, main=main, **others)
    assert "PBT witness(es) recorded" in _run(cwd, "test", "lib.llmll")


def _level(cwd, file, name, key="post_level"):
    entries = _json(cwd, "trust-report", file)["entries"]
    return next(e for e in entries if e["name"] == name)[key]


@pytest.mark.parametrize("after", ["", CHECK.replace("(> (inc x) x)", "(>= (inc x) x)")], ids=["deleted", "edited"])
def test_f1_an_imported_tested_record_needs_a_live_property(tmp_path, after):
    _tested_lib(tmp_path)
    assert _level(tmp_path, "main.llmll", "lib.inc").startswith("tested")  # control
    _write(tmp_path, lib=DEFS + after)
    assert _level(tmp_path, "lib.llmll", "inc") == "asserted"  # the entry path is right
    assert _level(tmp_path, "main.llmll", "lib.inc") == "asserted"


def test_the_dropped_record_is_in_the_staleness_list_once_under_its_qualified_name(tmp_path):
    _tested_lib(tmp_path)
    assert _json(tmp_path, "trust-report", "main.llmll")["stale_downgrades"] == []
    _write(tmp_path, lib=DEFS)
    [line] = _json(tmp_path, "trust-report", "main.llmll")["stale_downgrades"]
    assert line.startswith('lib.inc.post was previously tested by property "solo"'), line


@pytest.mark.parametrize("main, name", [(MAIN, "inc"), (MAIN_QUAL, "lib.inc")], ids=["open", "qualified"])
def test_check_names_the_level_that_is_left(tmp_path, main, name):
    _tested_lib(tmp_path, main)
    assert f"{name} has an unproven contract (level: tested)" in _run(tmp_path, "check", "main.llmll")
    _write(tmp_path, lib=DEFS)
    assert f"{name} has an unproven contract (level: asserted)" in _run(tmp_path, "check", "main.llmll")


def test_a_trust_declaration_at_tested_does_not_silence_a_dropped_record(tmp_path):
    _tested_lib(tmp_path, MAIN + "(trust inc :level tested)\n")
    assert _json(tmp_path, "check", "main.llmll")["diagnostics"] == []
    _write(tmp_path, lib=DEFS)
    [d] = _json(tmp_path, "check", "main.llmll")["diagnostics"]
    assert d["kind"] == "trust-gap" and "level: asserted" in d["message"], d


def test_a_copy_of_the_property_in_the_importer_keeps_nothing_alive(tmp_path):
    _tested_lib(tmp_path, MAIN + CHECK)
    _write(tmp_path, lib=DEFS)
    assert _level(tmp_path, "main.llmll", "lib.inc") == "asserted"
    assert "level: asserted" in _run(tmp_path, "check", "main.llmll")


DEP = "(def-shell dbl [x: int] -> int (post (>= result x)) (+ x 1))\n"
DEC = "(def-shell dec [x: int] -> int (post (< result x)) (- x 1))\n"
QUALIFIED_BODY = ("(import dep)\n" + DEFS + '(check "solo" :subject inc (for-all [x: int dbl: int]'
                  " (and (> (inc x) x) (>= (dep.dbl dbl) dbl))))\n")


@pytest.mark.parametrize("lib, main", [
    (DEFS + CHECK, MAIN),
    (DEFS + CHECK, MAIN.replace("(open lib)", "(open lib (inc))")),
    (DEFS + CHECK, MAIN_QUAL),
    ("(export inc)\n" + DEFS + CHECK, MAIN),
    (DEFS + CHECK, "(import mid)\n(def-shell use [y: int] -> int (mid.up y))\n"),
    (DEFS + "(def-interface Grows [grow (fn [int] -> int)]"
     " :laws [(for-all [x: int] (> (inc x) x))])\n", MAIN),
    (DEFS + DEC + '(check "both" :subjects [inc dec]'
     " (for-all [x: int] (> (inc x) (dec x))))\n", MAIN),
    (QUALIFIED_BODY, MAIN),
], ids=["open", "selective-open", "import-only", "export-list", "nested-import", "law",
        "subjects", "qualified-name-in-the-property"])
def test_a_live_record_is_still_read_through_an_import(tmp_path, lib, main):
    mid = "(import lib)\n(def-shell up [y: int] -> int (lib.inc y))\n"
    _tested_lib(tmp_path, main, lib, dep=DEP, mid=mid)
    assert _level(tmp_path, "main.llmll", "lib.inc").startswith("tested")
    assert _json(tmp_path, "trust-report", "main.llmll")["stale_downgrades"] == []


def test_a_record_is_dropped_through_a_nested_import(tmp_path):
    main = "(import mid)\n(def-shell use [y: int] -> int (mid.up y))\n"
    _tested_lib(tmp_path, main, mid="(import lib)\n(def-shell up [y: int] -> int (lib.inc y))\n")
    _write(tmp_path, lib=DEFS)
    assert _level(tmp_path, "main.llmll", "lib.inc") == "asserted"


def test_a_verified_record_does_not_need_a_property(tmp_path):
    _tested_lib(tmp_path)
    _run(tmp_path, "verify", "lib.llmll")
    _write(tmp_path, lib=DEFS)
    assert _level(tmp_path, "main.llmll", "lib.inc").startswith("verified")
    assert _json(tmp_path, "check", "main.llmll")["diagnostics"] == []


def test_spec_coverage_of_the_importer_loses_the_tested_callee(tmp_path):
    _tested_lib(tmp_path, MAIN_POST)
    _run(tmp_path, "verify", "main.llmll")
    assert _json(tmp_path, "spec-coverage", "main.llmll")["summary"]["tested"] == 1  # control
    _write(tmp_path, lib=DEFS)
    s = _json(tmp_path, "spec-coverage", "main.llmll")["summary"]
    assert (s["tested"], s["asserted"]) == (0, 1), s


def test_verify_trust_report_of_the_importer(tmp_path):
    _tested_lib(tmp_path, MAIN_POST)
    _write(tmp_path, lib=DEFS)
    report = _json(tmp_path, "verify", "--trust-report", "main.llmll")["trust_report"]
    levels = {e["name"]: e["effective_level"] for e in report["entries"]}
    assert levels == {"use": "asserted", "lib.inc": "asserted"}
    assert len(report["stale_downgrades"]) == 1


def test_the_proof_artifact_of_the_importer(tmp_path):
    _tested_lib(tmp_path, MAIN_POST)
    _write(tmp_path, lib=DEFS)
    _run(tmp_path, "verify", "--proof-artifact", "a.json", "main.llmll")
    fns = json.loads((tmp_path / "a.json").read_text(encoding="utf-8"))["functions"]
    assert {f["name"]: f["evidence_level"] for f in fns} == {"use": "verified", "lib.inc": "asserted"}


def test_an_unproven_build_keeps_the_runtime_check_of_a_dropped_record(tmp_path):
    _tested_lib(tmp_path, MAIN_POST)
    _write(tmp_path, lib=DEFS)
    _run(tmp_path, "build", "--contracts=unproven", "--emit-only", "-o", "out", "main.llmll")
    hs = (tmp_path / "out/src/Lib.hs").read_text(encoding="utf-8")
    assert "Postcondition violated in inc" in hs
