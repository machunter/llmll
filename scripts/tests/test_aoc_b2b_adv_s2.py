"""AOC-B2b step 2, tests adopted from the step-2 quick adversary (F1).

Review 3 rule B1: adversary-adopted tests live in this unpinned file, outside
the exact-count rule.

F1: a whole-arm catch-all binder that takes a constructor's name was not
refused when the scrutinee type is not a bare sum (int, pair, a refined sum).
checkBinderNames skipped a whole-arm PVar and checkPatternExpanded knew only
the constructor set of a bare TSumType/TResult. On the attempt-1 snapshot the
refined_sum program verified SAFE (even --strict-verified-core) while
`llmll test` showed f (Ap 0) /= Oct: a false verified.

The fix (plan.md 'Operator amendment (adversary step 2)'): a catch-all binder
named after any user constructor in scope is binder-names-constructor, except
a constructor of the scrutinee's own type (seen through refinements and
aliases), which keeps the MATCH-NULLARY-1 advice.
"""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

BTX = "(type Btn (| Ap int) (| Oct))\n"
CASES = {
    # refined-sum scrutinee: false SAFE on 5d177777
    "refined_sum": BTX + "(type Pb (where [b: Btn] true))\n"
                   "(def-shell f [x: Pb] -> Btn (post (= result Oct)) (match x (Oct Oct)))\n",
    # int scrutinee, binder of another type's ctor name: SOLVER ERROR on verify
    "int_scrut": BTX + "(def-shell g [n: int] -> Btn (post (= result Oct)) (match n (Oct (Ap Oct))))\n",
    "int_scrut_fallback": BTX + "(def-shell g [n: int] -> int (post (>= result 0)) "
                          "(match n (Oct (if (>= Oct 0) Oct 0))))\n",
    "pair_scrut": BTX + "(def-shell h [p: (int, int)] -> int (post (>= result 0)) (match p (Oct 0)))\n",
}

# Twins that must still pass check: the same catch-all with a lowercase binder.
TWINS = {
    "refined_sum": BTX + "(type Pb (where [b: Btn] true))\n"
                   "(def-shell f [x: Pb] -> Btn (post (= result Oct)) (match x (oct Oct)))\n",
    "int_scrut": BTX + "(def-shell g [n: int] -> Btn (post (= result Oct)) (match n (oct (Ap oct))))\n",
    "int_scrut_fallback": BTX + "(def-shell g [n: int] -> int (post (>= result 0)) "
                          "(match n (oct (if (>= oct 0) oct 0))))\n",
    "pair_scrut": BTX + "(def-shell h [p: (int, int)] -> int (post (>= result 0)) (match p (oct 0)))\n",
}


def _check(tmp_path, name, text):
    src = tmp_path / (name + ".llmll")
    src.write_text(text)
    r = subprocess.run([os.environ["LLMLL_BIN"], "check", str(src)],
                       capture_output=True, text=True, timeout=120)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("name", sorted(CASES))
def test_adv_b2b_arm_catchall_ctor_name_refused(tmp_path, name):
    rc, out = _check(tmp_path, name, CASES[name])
    assert rc != 0, out
    assert "'Oct'" in out and "constructor" in out, out


@pytest.mark.parametrize("name", sorted(TWINS))
def test_adv_b2b_arm_catchall_lowercase_ok(tmp_path, name):
    rc, out = _check(tmp_path, name + "_ok", TWINS[name])
    assert rc == 0, out


def test_adv_b2b_arm_refined_own_ctor_keeps_match_nullary(tmp_path):
    # A catch-all named after a constructor of the scrutinee's OWN (refined)
    # sum keeps the MATCH-NULLARY-1 advice, not "rename the binder".
    text = (BTX + "(type Pb (where [b: Btn] true))\n"
            "(def-shell f [x: Pb] -> int (match x (Oct 1) (_ 0)))\n")
    rc, out = _check(tmp_path, "refined_own", text)
    assert rc != 0, out
    assert "write ((Oct) ...)" in out, out
    assert "binder-names-constructor" not in out and "rename the binder" not in out, out
