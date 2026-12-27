"""VERDICT-FIXES-1 step 5 (GENERIC-UNINST-HEADLINE-1), adversary tests.

Each test kills a mutant of the step's diff that the step's own tests let live:
the inferred return type (M4), a refinement alias of an imported module (M5), the
call-pre clause beside a generic clause (M11, M14), and the solver-less
`llmll trust-report` (M12b), the second call site of `uninstantiatedGenerics`.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIMIT_S = 60
NAT = "(type Nat0 (where [x: int] (>= x 0)))\n"
OK1 = "(def-shell ok1 [n: int] -> int (post (= result n)) n)\n"
GENERIC = "(def-shell g :type-params [a] [x: a n: int] -> int (post (= result 7)) n)\n"
# `z` has no post, so nothing checks its call against the pre of `need`
UNCHECKED = "(def-shell need [k: int] -> int (pre (> k 0)) k)\n(def-shell z [n: int] -> int (need n))\n"


def _llmll(cwd, *args):
    p = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=cwd, capture_output=True,
                       text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout + p.stderr


def _named(tmp_path, src, names):
    """The file names exactly `names`, in text, in JSON and in the strict gate."""
    (tmp_path / "p.llmll").write_text(src)
    rc, out = _llmll(tmp_path, "verify", "p.llmll")
    assert rc == 0 and "✅" not in out and f"(no call gives it a type): {names[0]}" in out, out
    rc, out = _llmll(tmp_path, "--json", "verify", "p.llmll")
    doc = json.loads(out)
    assert doc["generic_unverified"] == names and doc["all_proved"] is False, doc
    rc, out = _llmll(tmp_path, "--json", "verify", "--strict-verified-core", "p.llmll")
    doc = json.loads(out)
    assert rc == 1 and ("generic_uninstantiated", names) in \
        [(e["cause"], e["fns"]) for e in doc["strict_errors"]], doc


def test_s5_undeclared_refined_return_is_a_contract(tmp_path):
    # no `-> T`: the checker infers Nat0 from the callee (kills M4)
    _named(tmp_path, NAT + "(def-shell mk [n: int] -> Nat0 (pre (>= n 0)) n)\n"
           "(def-shell g :type-params [a] [x: a] (mk 1))\n" + OK1, ["g"])


def test_s5_imported_refinement_alias_is_a_contract(tmp_path):
    # the return type is a refinement of the imported module (kills M5)
    (tmp_path / "lib.llmll").write_text("(module lib (export Nat0)\n" + NAT + ")\n")
    _named(tmp_path, "(import lib)\n(def-shell g :type-params [a] [x: a] -> Nat0 (- 0 5))\n" + OK1, ["g"])


def test_s5_headline_keeps_the_unchecked_call_beside_a_generic(tmp_path):
    for name, extra in (("p", OK1), ("q", "")):  # something proved (M14); nothing contracted (M11)
        (tmp_path / f"{name}.llmll").write_text(GENERIC + UNCHECKED + extra)
        rc, out = _llmll(tmp_path, "verify", f"{name}.llmll")
        (head,) = [l for l in out.splitlines() if "SAFE (liquid-fixpoint)" in l]
        assert rc == 0 and head.endswith(
            "1 generic not verified (no call gives it a type): g; 1 call-pre unchecked: z -> need"), out


def test_s5_solverless_trust_report_lists_the_generic(tmp_path):
    # kills M12b: `llmll trust-report` has its own call of `uninstantiatedGenerics`
    (tmp_path / "p.llmll").write_text(GENERIC + OK1)
    rc, out = _llmll(tmp_path, "trust-report", "p.llmll")
    assert rc == 0 and "  g:\n" in out and "  ok1:\n" in out, out
