"""AoC batch B1, step 4: `--json verify` agrees with the text headline (CALLPRE-HEADLINE-JSON-1).

Since `verify_json_version` 1.4.0 the SAFE verdict carries `call_pre_unchecked`,
the list of `{caller, callee}` edges whose callee `pre` nothing checked (the
list the text headline names after `call-pre unchecked:`), always present on
SAFE and empty when there are none. `all_proved` is false when that list is
non-empty, so it is true exactly when the text headline starts with the check
mark. Before 1.4.0 `all_proved` ignored the list (accepted drift).

Not pinned in version-gate.yml; the unpinned `pytest scripts/tests/` step
collects it and every cell skips there without LLMLL_BIN.
"""
import json
import os
import subprocess
from pathlib import Path

import pytest

LLMLL = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")

REPO = Path(__file__).resolve().parents[2]

NEED = "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
LAMBDA = ("(def-shell pos-le [x: int y: int] -> bool (pre (> x 0)) (post true) (<= x y))\n"
          "(def-shell min2-by [le: (fn [int int] -> bool) a: int b: int] -> int "
          "(post (or (= result a) (= result b))) (if (le a b) a b))\n"
          "(def-shell user [a: int b: int] -> int (post (or (= result a) (= result b))) "
          "(min2-by (fn [x: int y: int] (pos-le x y)) a b))\n")
# Only direct calls in body-faithful functions: their body VCs check the pre.
CLEAN = NEED + "(def-shell k [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (need (+ n 1)))\n"
SELFCALL = NEED + ("(def-shell rec [s: string] -> int (pre (> (string-length s) 0)) "
                   "(if (= (string-length s) 1) 1 (rec \"\")))\n")
MAIN = ("(import wasi.io (capability stdout))\n" + NEED
        + "(def-shell fin [s: int] -> bool (post true) (>= s 1))\n"
          "(def-main :mode cli :init (pair 0 (wasi.io.stdout (int-to-string (need (- 0 5))))) "
          ":step (fn [s: int r: Response] (pair (+ s 1) (wasi.io.stdout \"|\"))) :done? fin)\n")
DOWN = ("(def-shell down [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (decreases n) "
        "(if (= n 0) 0 (down (- n 1))))\n")


def _w(tmp, name, text):
    p = tmp / name
    p.write_text(text)
    return p


def _run(tmp, *args):
    return subprocess.run([LLMLL, *args], cwd=tmp, capture_output=True, text=True)


def _json(tmp, name):
    p = _run(tmp, "--json", "verify", name)
    assert p.returncode == 0, p.stdout + p.stderr
    return json.loads(p.stdout)


def test_b1_json_lambda(tmp_path):
    # The LAMBDA witness: the text headline is a warning, so all_proved is
    # false and the unchecked edge is named. Before 1.4.0: all_proved true.
    _w(tmp_path, "lam.llmll", LAMBDA)
    d = _json(tmp_path, "lam.llmll")
    assert d["verify_json_version"] == "1.4.0", d
    assert d["solver_verdict"] == "safe", d
    assert d["call_pre_unchecked"] == [{"caller": "user", "callee": "pos-le"}], d
    assert d["all_proved"] is False, d


def test_b1_json_schema(tmp_path):
    # A clean file carries the key as an empty list, and both documents
    # validate against docs/llmll-verify.schema.json.
    jsonschema = pytest.importorskip("jsonschema")
    referencing = pytest.importorskip("referencing")
    verify_schema = json.loads((REPO / "docs" / "llmll-verify.schema.json").read_text())
    trust_schema = json.loads((REPO / "docs" / "llmll-trust-report.schema.json").read_text())
    registry = referencing.Registry().with_resource(
        trust_schema["$id"], referencing.Resource.from_contents(trust_schema))
    validator = jsonschema.Draft202012Validator(verify_schema, registry=registry)
    assert "call_pre_unchecked" in verify_schema["properties"], verify_schema["properties"].keys()
    _w(tmp_path, "clean.llmll", CLEAN)
    _w(tmp_path, "lam.llmll", LAMBDA)
    clean = _json(tmp_path, "clean.llmll")
    assert clean["call_pre_unchecked"] == [], clean
    assert clean["all_proved"] is True, clean
    lam = _json(tmp_path, "lam.llmll")
    for doc in (clean, lam):
        errors = [e.message for e in validator.iter_errors(doc)]
        assert errors == [], errors
    # The item shape is closed: a stray key or a missing callee is refused.
    bad = dict(lam, call_pre_unchecked=[{"caller": "user"}])
    assert list(validator.iter_errors(bad)), "a missing callee must not validate"


WITNESSES = [("lam.llmll", LAMBDA), ("clean.llmll", CLEAN), ("a1.llmll", SELFCALL),
             ("a2b.llmll", MAIN), ("sd.llmll", DOWN)]


def test_b1_json_all_proved(tmp_path):
    # Invariant: all_proved is true exactly when the text headline starts
    # with the check mark, and the JSON edges are the text edges, on five
    # witnesses (two check marks, three warnings).
    marks = []
    for name, src in WITNESSES:
        _w(tmp_path, name, src)
        t = _run(tmp_path, "verify", name)
        assert t.returncode == 0, t.stdout + t.stderr
        head = next(l for l in t.stdout.splitlines() if "SAFE (liquid-fixpoint)" in l)
        d = _json(tmp_path, name)
        assert d["all_proved"] is head.startswith("\u2705"), (name, head, d)
        edges = [f'{e["caller"]} -> {e["callee"]}' for e in d["call_pre_unchecked"]]
        if edges:
            assert head.endswith(f"{len(edges)} call-pre unchecked: " + ", ".join(edges)), (name, head, edges)
        else:
            assert "call-pre unchecked" not in head, (name, head)
        marks.append(d["all_proved"])
    assert marks == [False, True, False, False, True], marks
