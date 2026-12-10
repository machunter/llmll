"""AoC B2b step 9 full adversary (attempt 1, snapshot 2d65f7eb), finding F1
(CRITICAL, false `verified`, pre-existing on v0.46.1): RESULT-CTOR-CAPTURE.

`result` is the implicit binder of every post: the checker types it as the
return value (TypeCheck: `withEnv [("result", resultType)]`), and the run time
checks the post against the returned value. The verifier's constructor
resolution does not know that binder. Its bound sets are the parameters only
(FixpointEmit `dsExpr = desugarCtorValues ctorTags (params)`, and the D8
`markCtorRefs ctorSet paramSet`). The checker accepts a constructor spelled
`result` (constructor names may be lowercase), and QU1 (step 2) refuses only
explicit value binders. So a declared nullary-enum constructor `result` turns
every `result` in a post into that constructor's tag literal:

    (type T (| result) (| other))
    (def-shell f [x: int] -> int (post (= result 0)) 5)    ; SAFE, f verified

The post becomes `0 = 0`. `llmll test` finds x = 0 (f returns 5).
`--strict-verified-core` exits 0, and the trust report says `post: verified`.
Merely importing a module that declares such a constructor does the same to
the importer's posts (with or without `open`).

Class: an implicit binder that the verifier's bound sets omit, captured by a
constructor of the same spelling. Either fix is accepted by these tests:
the checker refuses a constructor (or type) named `result`, or every post
translation binds `result` (desugarCtorValues, markCtorRefs, the cenv and
call-site paths). What is refused is a wrong post reported verified.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

LLMLL_BIN = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL_BIN, reason="LLMLL_BIN not set")

FIX = Path(__file__).parent / "fixtures" / "aoc_b2b_adv9"
TIMEOUT_S = 300

ENUM_FIRST = "(type T (| result) (| other))\n"
ENUM_SECOND = "(type T (| other) (| result))\n"
LIB = ENUM_FIRST + "(def h [n: int] -> T other)\n"

# Every cell's post is false at run time; none may be reported verified.
BAD = {
    # entry: the constructor is tag 0, the post compares result with 0
    "entry_tag0": (ENUM_FIRST + "(def-shell f [x: int] -> int (post (= result 0)) 5)\n", {}),
    # the same constructor at tag 1
    "entry_tag1": (ENUM_SECOND + "(def-shell f [x: int] -> int (post (= result 1)) 5)\n", {}),
    # the def twin
    "entry_def": (ENUM_FIRST + "(def f [x: int] -> int (post (= result 0)) 5)\n", {}),
    # a post that is an inequality, under a pre
    "entry_pre": (ENUM_FIRST + "(def-shell f [x: int] -> int (pre (>= x 0)) (post (>= result 0)) (- 0 x))\n", {}),
    # import twin: the importer declares nothing, the imported module does
    "import_plain": ("(import m)\n(def-shell f [x: int] -> int (post (= result 0)) 5)\n", {"m.llmll": LIB}),
    "import_open": ("(import m)\n(open m)\n(def-shell f [x: int] -> int (post (= result 0)) 5)\n",
                    {"m.llmll": LIB}),
    # call-site twin and payload-sum twin (both fall back today; keep them so)
    "call_site": (ENUM_FIRST + "(def-shell g [n: int] -> int (post (> result 0)) 1)\n"
                  "(def-shell f [x: int] -> int (post (= result 7)) (let [[r (g x)]] 5))\n", {}),
    "payload_sum": ("(type T (| W int) (| result))\n"
                    "(def-shell f [x: int] -> int (post (= result 0)) 5)\n", {}),
}


def _run(cwd, *args):
    return subprocess.run([LLMLL_BIN, *args], cwd=cwd, capture_output=True,
                          text=True, timeout=TIMEOUT_S)


def _assert_f_not_verified(tmp_path, name):
    r = _run(tmp_path, "verify", name)
    out = r.stdout + r.stderr
    assert not (r.returncode == 0 and "— SAFE" in out and "partial" not in out), out
    side = tmp_path / (name + ".verified.json")
    if side.exists():
        d = json.loads(side.read_text())
        lvl = (((d.get("f") or {}).get("post") or {}).get("display_level") or {}).get("level")
        assert lvl != "verified", (lvl, out)
    s = _run(tmp_path, "verify", "--strict-verified-core", name)
    assert s.returncode != 0, s.stdout + s.stderr


@pytest.mark.parametrize("cell", sorted(BAD))
def test_adv9_result_ctor_post_not_verified(tmp_path, cell):
    src, files = BAD[cell]
    for n, t in files.items():
        (tmp_path / n).write_text(t)
        _run(tmp_path, "verify", n)
    (tmp_path / "e.llmll").write_text(src)
    _assert_f_not_verified(tmp_path, "e.llmll")


def test_adv9_result_ctor_json_not_verified(tmp_path):
    # JSON-AST twin of entry_tag0 (llmll build --emit of result_ctor.src.llmll)
    shutil.copy(FIX / "result_ctor.ast.json", tmp_path / "e.ast.json")
    _assert_f_not_verified(tmp_path, "e.ast.json")


def test_adv9_result_ctor_runtime_disagrees(tmp_path):
    # The language's meaning: result is the returned value (5), not the tag.
    (tmp_path / "t.llmll").write_text(
        BAD["entry_tag0"][0] + '(check "f" (for-all [x: int] (= (f x) 0)))\n')
    r = _run(tmp_path, "test", "t.llmll")
    out = r.stdout + r.stderr
    assert r.returncode != 0 and "counterexample" in out, out


def test_adv9_result_ctor_controls(tmp_path):
    # A true post with the same constructor must not be refuted (a check
    # refusal of the name is fine); a renamed constructor leaves the wrong
    # post refuted.
    (tmp_path / "ok.llmll").write_text(ENUM_FIRST + "(def-shell f [x: int] -> int (post (= result 0)) 0)\n")
    r = _run(tmp_path, "verify", "ok.llmll")
    assert "REFUTED" not in r.stdout + r.stderr, r.stdout + r.stderr
    (tmp_path / "ctl.llmll").write_text("(type T (| rezult) (| other))\n"
                                        "(def-shell f [x: int] -> int (post (= result 0)) 5)\n")
    r = _run(tmp_path, "verify", "ctl.llmll")
    assert r.returncode == 1 and "REFUTED" in r.stdout + r.stderr, r.stdout + r.stderr
