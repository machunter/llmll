"""NAME-RESOLVE-1 step 6, Amendment 10 (PAYLOAD-FACT-UNREAD): a match that takes a
Result or sum payload whose declared refinement has no reading (`abs` is outside the
fragment: P1; or the callee parameter it names was given an expression: R1).

The fact used to be dropped while the function stayed body-faithful, so a TRUE post
was REFUTED. Every site must fall back instead, naming `payload-sub`.
"""
import os
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

ABS = "Result[(where [s: int] (< (abs s) 4)), string]"
SUM = "(type R (| A (where [s: int] (< (abs s) 4))) (| B int))\n"
CAP = "Result[(where [s: int] (< s cap)), string]"
ARMS = "((Success k) k) ((Error e) -1)"
MK = (f'(def-shell mk [cap: int] -> {CAP} (post true)\n'
      '  (if (> cap 5) (ok (- cap 1)) (err "x")))\n')
POST = "(post (or (< result (+ cap 7)) (= result -1)))"

# name -> (function that must fall back, program); every post is true
UNREAD = {
    "abs-result-param": ("f", f"(def-shell f [y: {ABS}] -> int (post (< result 4)) (match y {ARMS}))\n"),
    "abs-sum-param": ("f", SUM + "(def-shell f [y: R] -> int (post (< result 4)) (match y ((A k) k) (_ 0)))\n"),
    "abs-sum-alias": ("f", SUM + "(def-shell f [y: R] -> int (post (< result 4))\n"
                                 "  (let [(q y)] (match q ((A k) k) ((B e) 0))))\n"),
    "abs-sum-value-alias": ("f", SUM + "(def-shell f [y: R] -> int (post (and (= y y) (< result 4)))\n"
                                       "  (let [(q y)] (match q ((A k) k) ((B e) 0))))\n"),
    "abs-call": ("c", f'(def-shell mk [n: int] -> {ABS} (post true) (if (> n 0) (ok 3) (err "x")))\n'
                      f"(def-shell c [n: int] -> int (post (< result 4)) (match (mk n) {ARMS}))\n"),
    "expr-under-if": ("c", MK + f"(def-shell c [cap: int b: bool] -> int {POST}\n"
                                f"  (if b (match (mk (+ cap 7)) {ARMS}) cap))\n"),
    "expr-let-if": ("c", MK + f"(def-shell c [cap: int b: bool] -> int {POST}\n"
                              f"  (let [(r (if b (mk (+ cap 7)) (mk (+ cap 6))))] (match r {ARMS})))\n"),
    "expr-nested-let": ("c", MK + f"(def-shell c [cap: int] -> int {POST}\n"
                                  f"  (let [(r (let [(m 1) (q (mk (+ cap 7)))] q))] (match r {ARMS})))\n"),
    "expr-alias": ("c", MK + f"(def-shell c [cap: int] -> int {POST}\n"
                             f"  (let [(r (mk (+ cap 7))) (q r)] (match q {ARMS})))\n"),
}


def _verify(tmp, src):
    (tmp / "p.llmll").write_text(src)
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "p.llmll"],
                       cwd=tmp, capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


def _assert_named_fallback(rc, out, fn):
    assert "SOLVER ERROR" not in out and "REFUTED" not in out and rc == 0, out
    faithful = [l for l in out.splitlines() if "body-faithful:" in l]
    assert not any(fn in l.split(":", 1)[1].replace(",", " ").split() for l in faithful), out
    assert f"'{fn}' fell back" in out and "Refused by: payload-sub." in out, out


@pytest.mark.parametrize("form", list(UNREAD))
def test_nr6_payload_unread_fact_falls_back(tmp_path, form):
    fn, src = UNREAD[form]
    rc, out = _verify(tmp_path, src)
    _assert_named_fallback(rc, out, fn)


def test_nr6_payload_unread_fact_imported_callee_falls_back(tmp_path):
    (tmp_path / "lib.llmll").write_text("(module lib\n(export mk)\n" + MK + ")\n")
    p = subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + ["verify", "lib.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=600)
    assert p.returncode == 0, p.stdout + p.stderr
    rc, out = _verify(tmp_path, "(import lib)\n" + f"(def-shell c [cap: int] -> int {POST}\n"
                                f"  (match (lib.mk (+ cap 7)) {ARMS}))\n")
    _assert_named_fallback(rc, out, "c")


@pytest.mark.parametrize("body,post", [
    (f"(match (mk cap) {ARMS})", "(post (or (< result cap) (= result -1)))"),
    (f"(let [(m (+ cap 7))] (match (mk m) {ARMS}))", POST),
    ("(let [(r (mk (+ cap 7)))] 3)", "(post (= result 3))"),
], ids=["variable", "let-bound", "never-matched"])
def test_nr6_payload_readable_or_unused_stays_proved(tmp_path, body, post):
    rc, out = _verify(tmp_path, MK + f"(def-shell c [cap: int] -> int {post} {body})\n")
    assert rc == 0 and "p.llmll \u2014 SAFE (liquid-fixpoint)\n" in out, out
