"""Soundness-adversary cells for AoC batch 4 (POST-SELF-EQ-1, PBT-XMOD-CTOR-1,
ARM-CALL-FREEVAR-1), with the fixes for the two findings.

ADV-F1 (SCRUT-SHADOW-TAG-1): a `match` on a variable that a `let` shadows
reused the OUTER binding's tag symbol `<v>$tag` (the MATCH-WIDEN-2 and Result
clauses of bodyToPredM keyed on the raw source name, not the env-resolved one).
Inside an outer arm on the same name, the inner live arm's path guard was
`v$tag = k1 && v$tag = k2`, which is false, so every constraint on that arm was
vacuous and the function was reported verified. The fix sends a rebound name to
the MATCH-SCRUT-BIND clause, which resolves it; the function is then refuted or
falls back, and is never verified.

ADV-F2 (PAYLOAD-REFINE-GUARD-1): collectBranchBinders declares every arm's
payload binder, with its declared refinement, in every constraint env of the
function. Unguarded, an empty payload type on one constructor made every env
false. The fix guards the refinement by the arm's tag, `tag /= k or p`.

The witnesses are in fixtures/aoc2026/verifier/adv4/. Each cell copies its
program to tmp_path. Gated on LLMLL_BIN; the run cell also needs `stack`.
"""

import os
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
needs_stack = pytest.mark.skipif(shutil.which("stack") is None, reason="needs stack")
ADV4 = Path(__file__).resolve().parent / "fixtures" / "aoc2026" / "verifier" / "adv4"

BT = "(type Bt (| Ap int) (| Mu int) (| Oc))\n"
H2 = "(def-shell h2 [x: int] -> int (pre (>= x 0)) (post (>= result 0)) x)\n"


def _bin():
    return shlex.split(os.environ["LLMLL_BIN"])


def _verify(tmp_path: Path, text: str, *flags, name="t.llmll"):
    (tmp_path / name).write_text(text)
    p = subprocess.run(_bin() + ["verify", *flags, name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return p, p.stdout + p.stderr


def _verify_fixture(tmp_path: Path, rel: str, *flags):
    """Copy adv4/<rel> (and, for a module under xm/, its siblings) and verify it."""
    src = ADV4 / rel
    shutil.copytree(src.parent, tmp_path / "w")
    cwd = tmp_path / "w"
    p = subprocess.run(_bin() + ["verify", *flags, src.name], cwd=cwd,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return p, p.stdout + p.stderr


def _not_verified(p, out, fn):
    """`fn` is refuted, or it fell back and its post is assumed; never verified."""
    refuted = re.search(r"REFUTED \(liquid-fixpoint\)[^\n]*\b" + re.escape(fn) + r"\b", out)
    fell_back = re.search(r"assumed, not proved: [^;\n]*\b" + re.escape(fn) + r"\b", out)
    descent = f"descent-condition of '{fn}' not verified" in out
    return bool((p.returncode == 1 and (refuted or descent)) or fell_back)


# --- ADV-F1: shadowed scrutinee (SCRUT-SHADOW-TAG-1) --------------------------
# At run time the inner arm taken is the live one: f (Ap 1) calls (h2 -1) or
# returns -1. Every witness must be refuted or fall back, and fail the strict gate.

F1_WITNESSES = [
    ("f1_callpre.llmll", "f"),      # call-pre under the shadowed match
    ("f1_alias.llmll", "f"),        # let-alias of another param: f (Ap 1) (Mu -4)
    ("f1_wildcard.llmll", "f"),     # wildcard inner arm
    ("f1_result.llmll", "f"),       # Result twin, r$tag reused
    ("f1_descent.llmll", "walk"),   # descent: walk (Ap 1) 3 never returns
    ("f1_post.llmll", "f"),         # body-post twin (def-shell), older than the batch
    ("f1_post_def.llmll", "f"),     # body-post twin on a plain def
    ("f1_callpre.ast.json", "f"),   # the call-pre witness as JSON-AST
    ("xm/m3.llmll", "sh"),          # cross-module: the shadowing let binds a call result
]


@pytest.mark.parametrize("rel,fn", F1_WITNESSES)
def test_adv_f1_shadowed_scrutinee_is_not_verified(tmp_path, rel, fn):
    p, out = _verify_fixture(tmp_path, rel)
    assert _not_verified(p, out, fn), out
    assert "— SAFE (liquid-fixpoint)\n" not in out, out


@pytest.mark.parametrize("rel,fn", F1_WITNESSES)
def test_adv_f1_shadowed_scrutinee_fails_strict(tmp_path, rel, fn):
    p, out = _verify_fixture(tmp_path, rel, "--strict-verified-core")
    assert p.returncode == 1, out


def test_adv_f1_let_alias_scrutinee_is_refuted(tmp_path):
    # The alias resolves to t, so the call in the Mu arm is checked and refuted.
    p, out = _verify_fixture(tmp_path, "f1_alias.llmll")
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out
    assert "call-site precondition of 'h2' not satisfied in 'f'" in out, out


def test_adv_f1_shadowed_result_scrutinee_is_refuted(tmp_path):
    p, out = _verify_fixture(tmp_path, "f1_result.llmll")
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out


def test_adv_f1_let_shadowed_let_name_is_refuted(tmp_path):
    # y is not a parameter: a let binds it, and a second let shadows it inside
    # the outer arm (all-nullary three-constructor type). f 0 calls (h2 -1).
    p, out = _verify_fixture(tmp_path, "f1_letlet.llmll")
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out
    s, sout = _verify_fixture(tmp_path / "strict", "f1_letlet.llmll", "--strict-verified-core")
    assert s.returncode == 1, sout


# --- ADV-F2: an empty payload refinement on ANOTHER constructor ----------------
# (PAYLOAD-REFINE-GUARD-1). Good's payload is a plain int, so (Good -1) is a
# legal value that no obligation anywhere rejects.

@pytest.mark.parametrize("rel", [
    "f2_callpre.llmll",   # f (Good -1) calls (h2 -1); Never's payload is (and (> v 5) (< v 3))
    "f2_selfcmp.llmll",   # the same with Never's payload (> v v)
    "f2_post.llmll",      # body-post twin: f (Good -1) returns -1
    "f2_result.llmll",    # Result twin: an empty err type, f (ok -1) returns -1
])
def test_adv_f2_empty_payload_refinement_is_refuted(tmp_path, rel):
    p, out = _verify_fixture(tmp_path, rel)
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out
    s, sout = _verify_fixture(tmp_path / "strict", rel, "--strict-verified-core")
    assert s.returncode == 1, sout


def test_adv_f2_refinement_still_holds_on_its_own_arm(tmp_path):
    # pk uses the Nat refinement on its own arm (h2 n); pk-bad calls h2 on Neg.
    text = ("(type Nat (where [v: int] (>= v 0)))\n(type Sg (| Pos Nat) (| Neg int))\n" + H2 +
            "(def-shell pk [s: Sg] -> int (post (>= result 0)) (match s ((Pos n) (h2 n)) ((Neg m) 0)))\n"
            "(def-shell pk-bad [s: Sg] -> int (post (>= result 0)) (match s ((Pos n) 0) ((Neg m) (h2 m))))\n")
    p, out = _verify(tmp_path, text)
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): pk-bad" in out, out
    assert "body-faithful: h2, pk, pk-bad" in out, out


@needs_stack
def test_adv_f1_witness_really_violates_at_run_time(tmp_path):
    """Guards the witness: the built program stops on h2's pre."""
    main = ("(import wasi.io (capability stdout :deterministic false))\n"
            "(def-main :mode console\n"
            "  :init (pair 0 (wasi.io.stdout (int-to-string (f (Ap 1)))))\n"
            "  :step (fn [s: int line: string _r: Response] (pair s (wasi.io.stdout \"\"))))\n")
    (tmp_path / "r.llmll").write_text((ADV4 / "f1_callpre.llmll").read_text() + main)
    b = subprocess.run(_bin() + ["build", "r.llmll", "-o", "out"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=900)
    assert b.returncode == 0, b.stdout + b.stderr
    exes = [p for p in (tmp_path / "out" / ".stack-work" / "dist").rglob("*")
            if p.is_file() and os.access(p, os.X_OK) and p.parent.name == p.name]
    assert exes
    r = subprocess.run([str(exes[0])], input="x\n", capture_output=True, text=True, timeout=60)
    assert r.returncode != 0 and "Precondition violated in h2" in r.stdout + r.stderr


# --- ARM-CALL-FREEVAR-1 attacks that found nothing (keep as guards) ----------

@pytest.mark.parametrize("body", [
    # payload binder named like a parameter: the param's pre is not the payload's
    "(def-shell f [s: Bt a: int] -> int (pre (>= a 0)) (post (>= result 0)) "
    "(match s ((Ap a) (h2 a)) ((Mu b) (h2 a)) ((Oc) 0)))",
    # same payload name in nested matches on different scrutinees
    "(def-shell f [s: Bt t: Bt] -> int (post (>= result 0)) (match s ((Ap a) "
    "(match t ((Ap b) (if (>= a 0) (h2 a) 0)) ((Mu b) (h2 b)) ((Oc) 0))) ((Mu a) 0) ((Oc) 0)))",
    # let-alias of the scrutinee under a different name
    "(def-shell f [s: Bt] -> int (post (>= result 0)) (let [[t s]] (match s ((Ap a) "
    "(match t ((Ap b) 0) ((Mu c) (h2 c)) ((Oc) 0))) ((Mu a) (h2 a)) ((Oc) 0))))",
    # payload shadowed by a let inside the arm
    "(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Ap a) "
    "(let [[a (- 0 1)]] (h2 a))) ((Mu a) 0) ((Oc) 0)))",
    # call in an if guard and in a let inside an arm; wildcard arm
    "(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Ap a) "
    "(if (>= (h2 a) 0) 1 0)) ((Mu a) 0) ((Oc) 0)))",
    "(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Ap a) "
    "(if (>= a 0) (h2 a) 0)) (_ (h2 (- 0 1)))))",
    # nullary arm listed first
    "(def-shell f [s: Bt] -> int (post (>= result 0)) (match s ((Oc) (h2 (- 0 1))) "
    "((Ap a) 0) ((Mu a) 0)))",
])
def test_adv_arm_wrong_programs_are_refuted(tmp_path, body):
    p, out = _verify(tmp_path, BT + H2 + body + "\n")
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out


def test_adv_refinement_follows_constructor_not_arm_order(tmp_path):
    # Nm (Nat) is declared first; the Ng arm is listed first and must not get Nat.
    text = ("(type Nat (where [v: int] (>= v 0)))\n(type Nb (| Nm Nat) (| Ng int))\n" + H2 +
            "(def-shell f [s: Nb] -> int (post (>= result 0)) "
            "(match s ((Ng a) (h2 a)) ((Nm a) 0)))\n")
    p, out = _verify(tmp_path, text)
    assert p.returncode == 1 and "REFUTED (liquid-fixpoint): f" in out, out


def test_adv_tag_name_collision_withdraws(tmp_path):
    text = BT + H2 + ("(def-shell f [s: Bt s_tag: int] -> int (pre (= s_tag 7)) "
                      "(post (>= result 0)) (match s ((Ap a) (h2 a)) ((Mu a) 0) ((Oc) 0)))\n")
    p, out = _verify(tmp_path, text)
    assert "W-FQ-NAME-COLLIDE" in out and "assumed, not proved: f" in out, out


# --- POST-SELF-EQ-1 attacks that found nothing ------------------------------

@pytest.mark.parametrize("post,need", [
    ("(= (mod k d) (mod k d))", "(mod k d) needs (>= d 1)"),
])
def test_adv_reflexive_post_keeps_definedness(tmp_path, post, need):
    p, out = _verify(tmp_path, f"(def-shell f [k: int d: int] -> int (post {post}) k)\n")
    assert p.returncode == 1 and "ill-defined: f" in out and need in out, out


def test_adv_reflexive_map_get_keeps_presence(tmp_path):
    p, out = _verify(tmp_path, "(def-shell f [m: map[int,int] k: int] -> int "
                               "(post (= (map-get m k) (map-get m k))) 0)\n")
    assert p.returncode == 1 and "(map-get m k) needs (map-has m k)" in out, out


def test_adv_reflexive_bytes_get_keeps_bounds(tmp_path):
    p, out = _verify(tmp_path, "(def-shell f [b: bytes i: int] -> int "
                               "(post (= (bytes-get b i) (bytes-get b i))) 0)\n")
    assert p.returncode == 1 and "ill-defined: f" in out, out


def test_adv_reflexive_callee_pre_keeps_its_wd_pre(tmp_path):
    text = ("(def-shell need [k: int d: int] -> int (pre (= (/ k d) (/ k d))) (post (>= result 0)) 0)\n"
            "(def-shell call [k: int d: int] -> int (post (>= result 0)) (need k d))\n")
    p, out = _verify(tmp_path, text)
    assert p.returncode == 1 and "the pre of 'need' is not defined" in out, out


def test_adv_strict_self_compare_refinement_refutes_callers(tmp_path):
    text = ("(type Bad (where [v: int] (> v v)))\n"
            "(def-shell f [x: Bad] -> int (post (< result 0)) 5)\n"
            "(def-shell g [y: int] -> int (post (>= result 0)) (f y))\n")
    p, out = _verify(tmp_path, text)
    assert p.returncode == 1 and "call-site precondition of 'f' not satisfied in 'g'" in out, out
