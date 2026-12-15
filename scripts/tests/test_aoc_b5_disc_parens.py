"""ADV-8-PARENS: a Result-arm builtin row (list-tail, list-head, list-nth)
carries two guarded `lemma` parts, each a disjunction. The merged
`predicate` (JSON and the text line) must keep each part's own parentheses,
so the disclosed text reads as the conjunction of the two arm lemmas, not as
`a || b && c || d`, which under the usual precedence is a different formula.
Copy into scripts/tests/ beside test_aoc_b5.py (fixture to
scripts/tests/fixtures/aoc_b5/disc_arms.llmll)."""
import json, os, shutil, subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="needs LLMLL_BIN and the solver")

FIX = Path(__file__).parent / "fixtures" / "aoc_b5" / "disc_arms.llmll"
ARMS = ("list-head", "list-nth", "list-tail")


def _top_level_ops(s):
    """The connectives `&&` / `||` that sit outside every parenthesis."""
    ops, depth, i = set(), 0, 0
    while i < len(s):
        ch = s[i]
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
        elif depth == 0 and s.startswith(" && ", i):
            ops.add("&&")
        elif depth == 0 and s.startswith(" || ", i):
            ops.add("||")
        i += 1
    return ops


def _verify(tmp_path, args):
    shutil.copy(FIX, tmp_path / FIX.name)
    return subprocess.run([os.environ["LLMLL_BIN"], *args, FIX.name], cwd=tmp_path,
                          capture_output=True, text=True, timeout=600)


def test_adv8_parens_arm_rows_json(tmp_path):
    r = _verify(tmp_path, ["--json", "verify", "--trust-report"])
    assert r.returncode == 0, r.stdout + r.stderr
    tr = json.loads(r.stdout)["trust_report"]
    seen = set()
    for e in tr["entries"]:
        for a in e.get("builtin_axioms", []):
            if a["builtin"] not in ARMS:
                continue
            seen.add(a["builtin"])
            assert len(a["conjuncts"]) == 2, a
            # A merged predicate of two disjunctive parts must not mix
            # connectives at its top level.
            assert _top_level_ops(a["predicate"]) <= {"&&"}, a["predicate"]
    assert seen == set(ARMS), seen


def test_adv8_parens_arm_rows_text(tmp_path):
    r = _verify(tmp_path, ["verify", "--trust-report"])
    assert r.returncode == 0, r.stdout + r.stderr
    lines = [ln.strip() for ln in r.stdout.splitlines()
             if any(ln.strip().startswith("≈ assumes " + b + " ") for b in ARMS)]
    assert len(lines) == 3, r.stdout
    for ln in lines:
        body = ln.split(" ", 3)[3].split(" [codegen-determined", 1)[0]
        assert _top_level_ops(body) <= {"&&"}, ln
