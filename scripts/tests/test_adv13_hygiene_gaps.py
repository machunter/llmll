"""aoc-sound1 step-13 adversary: mutants of the clause-hygiene helper that the
step's own files do not notice (test gaps; the unmutated compiler is right).

- ADV13-ARM-HEAD: 'renameHeads' does not descend into the arms of a `match`
  inside a refinement, so a head written there is captured by a value binder.
- ADV13-IF-HEAD: the same for the condition and the branches of an `if`.
- ADV13-QUAL-POST: 'openCompilerHeads' is not run on the post the qualifiers
  are read from, so a captured join loses the post's qualifiers.
"""
import json
import os
import re
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

# The head `max`/`min` stands inside a match arm of the refinement. The callee
# falls back (its signature), but its callers still prove the refinement.
ARM = """(type Rp (where [r: Result[int, int]] (match r ((Success v) (>= v (max v 0))) ((Error e) (<= e (min e 0))))))
(def-shell f [@: int r: Rp] -> int (post (>= result 0)) (match r ((Success w) w) ((Error e) 0)))
(def-shell good [z: int] -> int (pre (>= z 0)) (post (>= result 0)) (f 0 (ok z)))
(def-shell bad-ok [z: int] -> int (post (>= result 0)) (f 0 (ok z)))
(def-shell bad-var [r: Result[int, int]] -> int (post (>= result 0)) (f 0 r))
"""


def _run(tmp_path, text, *args):
    (tmp_path / "p.llmll").write_text(text)
    return subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp_path, capture_output=True, text=True, timeout=600)


@pytest.mark.parametrize("name", ["zzq", "max", "min", "and"])
def test_adv13_arm_head_callers_are_refuted_whatever_the_binder(tmp_path, name):
    r = _run(tmp_path, ARM.replace("@", name), "--json", "verify", "p.llmll")
    j = json.loads(r.stdout)
    assert r.returncode == 1 and j["solver_verdict"] == "refuted", r.stdout
    errs = [d["message"] for d in j["diagnostics"] if d["severity"] == "error"]
    assert sorted(re.findall(r"of 'f' not satisfied in '([a-z-]+)'", " ".join(errs))) == ["bad-ok", "bad-var"], errs
    assert "good" in j["body_faithful"], j


# The head `max` stands in an `if`.
INNER = {
    "if-then": "(where [x: int] (if (> x 5) (= x (max x 0)) (> x -9)))",
    "if-else": "(where [x: int] (if (< x -9) false (= x (max x 0))))",
    "if-cond": "(where [x: int] (if (= x (max x 0)) true false))",
}
INNER_FNS = """
(def-shell f [@: int x: A] -> int (post (= result 1)) 1)
(def-shell good [z: int] -> int (pre (= z 7)) (post (= result 1)) (f 0 z))
(def-shell bad [z: int] -> int (pre (= z -10)) (post (= result 1)) (f 0 z))
"""


@pytest.mark.parametrize("name", ["zzq", "max"])
@pytest.mark.parametrize("where", sorted(INNER))
def test_adv13_inner_head_caller_is_refuted_whatever_the_binder(tmp_path, where, name):
    r = _run(tmp_path, f"(type A {INNER[where]})" + INNER_FNS.replace("@", name), "--json", "verify", "p.llmll")
    j = json.loads(r.stdout)
    assert r.returncode == 1 and j["solver_verdict"] == "refuted", r.stdout
    errs = [d["message"] for d in j["diagnostics"] if d["severity"] == "error"]
    assert len(errs) == 1 and "of 'f' not satisfied in 'bad'" in errs[0], errs
    assert j["body_fallback"] == [], j


QUAL = """(type Pos (where [p: int] (> p 0)))
(def-shell f [@: bool x: int] -> Pos (pre (> x 3)) (post (= result x)) x)
(def-shell g [@: bool x: Pos] -> int (pre (< x 100)) (post (>= result 1)) x)
"""


@pytest.mark.parametrize("name", ["zzq", "and"])
def test_adv13_qual_post_join_keeps_the_qualifiers(tmp_path, name):
    r = _run(tmp_path, QUAL.replace("@", name), "verify", "p.llmll", "-o", "p.fq")
    assert r.returncode == 0, r.stdout + r.stderr
    fq = (tmp_path / "p.fq").read_text()
    bodies = {(m[1], m[2]) for m in re.finditer(r"^qualif Q_([fg]_(?:pre|post))_\d+\(.*?\) \{ (.*) \}", fq, re.M)}
    assert {("f_post", "(result > 0)"), ("f_post", "(result = x)"),
            ("g_pre", "(x > 0)"), ("g_pre", "(x < 100)")} <= bodies, bodies
