"""EVAL-STRICT-1: built programs evaluate call-by-value (LLMLL.md §4).

The design record is docs/design/eval-strict-1-proposal.md (Rev 2). Its edge
cases are the fixtures under scripts/tests/fixtures/eval_strict/, and the three
that stand under LLMLL.md NC-001 are scripts/doc-claims/cbv-*.llmll, which
DRIFT-CT-2 runs.

WHAT A PASS HERE MEANS. Each cell builds one program with $LLMLL_BIN and runs
it. Every cell except two was run against the v0.26.17 compiler, before the
patch, and failed: the program returned a value where call-by-value fails, or
exited 1 where it does not terminate. The two exceptions are edge case 2, which
EVAL-ORDER-1 made stricter, and the bare-reference call, which passes on
v0.26.17 as well and says so in its docstring. The EVAL-ORDER-1 cells were run
against v0.54.0. Edge case 2, the five first-failure cells, the six
constructor-match cells, nine of the cells whose arms fail (seven in
eo_failing_arms, two in eo_unreachable_arm) and the ten eo_lazy_ops cells
passed there and are regression guards; the others failed there. The
FFI-CALLBACK-LAZY-1 cells were run against v0.56.0; three of them passed there,
and their docstrings say so.

Failures are made to fail with a message rather than diverge wherever the
proposal allows it, because a message can be graded and a divergence can only
be timed. The divergence cells (edge cases 1 and 2, and those of EVAL-ORDER-1
that call _still_running) are timed.
"""

import glob
import os
import shlex
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
FIXTURES = REPO_ROOT / "scripts" / "tests" / "fixtures" / "eval_strict"

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"),
    reason="set LLMLL_BIN to a built llmll; the spec-roundtrip job runs this in CI",
)

# A build plus a run, and the build dominates.
BUILD_TIMEOUT_S = 600

# The built program alone. Every terminating fixture answers in well under a
# second; the divergence cells must still be running at this point.
RUN_TIMEOUT_S = 10


def _llmll() -> list[str]:
    return shlex.split(os.environ["LLMLL_BIN"])


def _build(name: str, out: Path) -> str:
    src = FIXTURES / f"{name}.llmll"
    p = subprocess.run(
        [*_llmll(), "build", str(src), "-o", str(out)],
        capture_output=True, text=True, timeout=BUILD_TIMEOUT_S, cwd=str(REPO_ROOT),
    )
    assert p.returncode == 0, f"llmll build {name} failed rc={p.returncode}\n{p.stderr[-2000:]}"
    exes = glob.glob(str(out / ".stack-work" / "install" / "*" / "*" / "*" / "bin" / "*"))
    assert len(exes) == 1, f"expected one executable under {out}, found {exes}"
    return exes[0]


def _run(exe: str, stdin: str = "x\n") -> subprocess.CompletedProcess:
    # One stdin line. Every fixture does its work in :init, before any step,
    # except the eo_* fixtures with a form argument, whose step reads the line.
    return subprocess.run([exe], input=stdin, capture_output=True, text=True,
                          timeout=RUN_TIMEOUT_S)


@pytest.fixture(scope="module")
def build(tmp_path_factory):
    cache: dict[str, str] = {}

    def _get(name: str) -> str:
        if name not in cache:
            cache[name] = _build(name, tmp_path_factory.mktemp(name))
        return cache[name]
    return _get


# ---------------------------------------------------------------- fails --

FAILS = [
    # (fixture, message, what lazy code generation did instead)
    ("e4_hole_binding", "hole: todo", "printed 0"),
    ("e11_do_named_unread", "cannot parse 'bad-do'", "printed done"),
    ("inv_list_map", "cannot parse 'bad-map'", "printed 2"),
    ("inv_map_value", "cannot parse 'bad-mapval'", "printed true"),
    ("inv_string", "cannot parse 'bad-str'", "printed false"),
    ("inv_list_fold", "cannot parse 'bad-fold'", "printed 3"),
]


@pytest.mark.parametrize("name,message,lazy", FAILS, ids=[f[0] for f in FAILS])
def test_es_value_is_evaluated_and_fails(build, name, message, lazy):
    """A value call-by-value evaluates fails, although nothing reads it."""
    p = _run(build(name))
    assert p.returncode != 0 and message in p.stderr, (
        f"{name}: expected a failure naming {message!r}; got rc={p.returncode}, "
        f"stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}. Lazy code {lazy}."
    )


def test_es_bare_reference_is_called_through_a_binding(build):
    """Edge case 13, second half. A REGRESSION GUARD: v0.26.17 fails here too.

    It guards the new `k ()` form: `(g)`, where g is bound to a zero-parameter
    definition, must call it. A codegen that emitted `g` alone would not build.
    """
    p = _run(build("e13_bare_call"))
    assert p.returncode != 0 and "cannot parse 'bad-call'" in p.stderr, (
        f"got rc={p.returncode}, stderr={p.stderr[-300:]!r}"
    )


# ------------------------------------------------------------ terminates --

@pytest.fixture(scope="module")
def values_out(build) -> str:
    p = _run(build("values"))
    assert p.returncode == 0, f"values: rc={p.returncode}, stderr={p.stderr[-500:]!r}"
    return p.stdout


@pytest.mark.parametrize("token,why", [
    ("E5=true", "edge case 5: => does not evaluate its right operand when the left is false"),
    ("E9=0", "edge case 9: a closure that fails when applied is not applied"),
    ("E13A=0", "edge case 13: a bare reference to a failing definition evaluates nothing"),
    ("REBIND=2", "a later let binding may reuse an earlier name; v0.26.17 did not build this"),
    ("ZP=32", "a zero-parameter function called directly and through a binding"),
])
def test_es_terminating_cells(values_out, token, why):
    assert token in values_out, f"expected {token} ({why}); got {values_out!r}"


# ------------------------------------------------------------- diverges --

def test_es_e1_unread_binding_is_evaluated(build):
    """Edge case 1, the proposal's section 2 probe. Lazy code exits 1 at once."""
    exe = build("e1_unread_binding")
    try:
        p = _run(exe)
    except subprocess.TimeoutExpired:
        return
    pytest.fail(f"expected no termination; got rc={p.returncode}, stderr={p.stderr[-300:]!r}")


def _still_running(exe: str, why: str, stdin: str = "x\n") -> None:
    try:
        p = _run(exe, stdin)
    except subprocess.TimeoutExpired:
        return
    pytest.fail(f"expected no termination ({why}); got rc={p.returncode}, "
                f"stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}")


def test_es_e2_first_failure_is_observed(build):
    """Edge case 2. The first argument never ends, so the second one's false
    pre is never observed.

    Until EVAL-ORDER-1 this cell accepted either outcome, because the order was
    unspecified. The user decided left to right on 2026-12-27, and that decision
    replaces the note here that no later change may require one outcome.
    NOT DISCRIMINATING: v0.54.0 hangs here too."""
    _still_running(build("e2_order"), "(spin s) is evaluated before (tally (- 0 5))")


# -------------------------------------------------------- EVAL-ORDER-1 --
#
# Evaluation is left to right. GHC may change the order only under
# optimisation, so these cells must use the default `llmll build`: at -O0 the
# code from before the change passes too.

def test_eo_operand_order_is_kept(build):
    """v0.54.0 printed `Precondition violated in needpos`."""
    _still_running(build("eo_order_call"), "(ensure 0) is evaluated before (needpos 0)")


def test_eo_post_is_checked_after_the_body(build):
    """v0.54.0 reported the failed post of a body that never ends."""
    _still_running(build("eo_post_after_body"), "the body is evaluated before its post")


@pytest.mark.parametrize("form", ["plus", "eq", "pair", "call", "let"])
def test_eo_first_of_two_failures_is_reported(build, form):
    """Two operands both fail their pre: the message names the first one.
    NOT DISCRIMINATING: v0.54.0 kept the order in these five forms too."""
    p = _run(build("eo_first_failure"), form + "\n")
    assert p.returncode != 0 and "Precondition violated in left" in p.stderr, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


@pytest.mark.parametrize("form", ["wild", "var"])
def test_eo_match_evaluates_its_scrutinee(build, form):
    """A match with _ or a name as its first arm. v0.54.0 printed 3."""
    p = _run(build("eo_match_first_arm"), form + "\n")
    assert p.returncode != 0 and "Precondition violated in bad" in p.stderr, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


def test_eo_match_scrutinee_is_evaluated_before_the_arm(build):
    """v0.54.0 printed `Precondition violated in worse`."""
    _still_running(build("eo_match_first_arm"), "(spin k) is evaluated before (worse k)", "order\n")


@pytest.mark.parametrize("form", ["pair", "pair-use", "sum", "sum-same", "if-same", "if-diff"])
def test_eo_constructor_match_keeps_the_order(build, form):
    """NOT DISCRIMINATING: v0.54.0 hangs here too. One failing call in the
    scrutinee is not enough to lose the order; the next three tests have two."""
    _still_running(build("eo_match_ctor"), "the scrutinee is evaluated before an arm", form + "\n")


@pytest.mark.parametrize("form", ["if-eq", "if-plus", "if-let", "if-hole", "if-loop", "if-and",
                                  "match-bool", "match-sum", "match-lit", "match-pair"])
def test_eo_adv3_order_is_kept_before_arms_that_all_fail(build, form):
    """Every arm is certain to fail, so GHC knows that the whole if or match
    fails and may evaluate the second operand of the scrutinee first, pseq or
    not, unless a pseq also stands between the scrutinee and the arms."""
    _still_running(build("eo_failing_arms"), "(spin k) is evaluated before (need k)", form + "\n")


def test_eo_adv4_first_failure_is_reported_before_arms_that_all_fail(build):
    """Two operands of the condition fail and both arms are holes. v0.54.0
    names `left`, the first one; the change made it name `low`."""
    p = _run(build("eo_failing_arms"), "two-failures\n")
    assert p.returncode != 0 and "Precondition violated in left" in p.stderr, (
        f"got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


@pytest.mark.parametrize("form", ["other-arm", "catch-all", "dead-ctor", "dead-pair"])
def test_eo_order_is_kept_when_ghc_drops_an_arm(build, form):
    """GHC sees that an arm is unreachable, and every arm that is left fails.
    So a pseq inside one arm is not enough, and the emitted catch-all counts as
    an arm that may fail. v0.54.0 hangs in catch-all and dead-ctor, and prints
    `Precondition violated in need` in the other two."""
    _still_running(build("eo_unreachable_arm"), "(spin k) is evaluated before (need k)", form + "\n")


@pytest.mark.parametrize("form", ["or-and", "and-or", "imp-imp", "if-or"])
def test_eo_lazy_operator_keeps_the_order_of_its_left_operand(build, form):
    """and, or and => choose what to evaluate next, as an if does, so the left
    operand needs a pseq after it. Without that pseq, all four print
    `Precondition violated in need`. NOT DISCRIMINATING: v0.54.0 hangs here too."""
    _still_running(build("eo_lazy_ops"), "(spin k) is evaluated before (need k)", form + "\n")


@pytest.mark.parametrize("form,printed", [
    ("skip-and", "2"), ("skip-or", "1"), ("skip-imp", "1"),
    ("skip-and-call", "2"), ("skip-or-call", "1"), ("skip-imp-call", "1"),
])
def test_eo_lazy_operator_still_skips_its_right_operand(build, form, printed):
    """The left operand decides the result, so the failing right one is not
    evaluated. In the -call forms the left operand may fail, so it gets the
    pseq. NOT DISCRIMINATING: v0.54.0 prints the same."""
    p = _run(build("eo_lazy_ops"), form + "\n")
    assert p.returncode == 0 and p.stdout.strip() == printed, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


@pytest.mark.parametrize("form,first", [
    ("string", "left-s"), ("list", "left-l"), ("bytes", "left-b"),
    ("pre-fail", "long-fail"), ("pre-spin", "long-spin"),
])
def test_eo_length_keeps_the_order(build, form, first):
    """REPEAT-CALL-COST-1: a length gets no pseq when its argument cannot fail.
    In the first three forms the argument fails, and so does the next operand.
    In the pre- forms a false pre holds only a length, and the body fails or
    never ends. NOT DISCRIMINATING: the compiler from before that change (and
    v0.54.0) passes all five."""
    p = _run(build("eo_length"), form + "\n")
    assert p.returncode != 0 and f"Precondition violated in {first}" in p.stderr, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


# -------------------------------------------------- FFI-CALLBACK-LAZY-1 --
#
# A haskell.* library may call an LLMLL function with an argument it has not
# evaluated. The binding evaluates the argument before the call.

@pytest.mark.parametrize("form,lazy", [
    ("foldr", "printed wrong"),
    ("foldl", "printed wrong"),
    ("foldr-with-key", "printed 0"),
    ("foldl-with-key", "printed 7"),
    ("body-order", "reported `Precondition violated in other`"),
])
def test_ffi_callback_argument_is_evaluated(build, form, lazy):
    """The callback ignores its accumulator, whose evaluation fails. In
    body-order the body fails too, and the argument's failure comes first."""
    p = _run(build("ffi_callback"), form + "\n")
    assert p.returncode != 0 and "Precondition violated in need" in p.stderr, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}. "
        f"v0.56.0 {lazy}."
    )


def test_ffi_callback_argument_that_never_ends(build):
    """v0.56.0 printed wrong."""
    _still_running(build("ffi_callback"), "the callback's argument is evaluated", "endless\n")


@pytest.mark.parametrize("form", ["named", "map-accum"])
def test_ffi_callback_other_forms_still_fail(build, form):
    """A named function as the callback, and an accumulator inside a pair.
    NOT DISCRIMINATING: v0.56.0 fails in `need` here too."""
    p = _run(build("ffi_callback"), form + "\n")
    assert p.returncode != 0 and "Precondition violated in need" in p.stderr, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


def test_ffi_callback_that_returns_a_function(build):
    """The wrapper has the callback's own two parameters. With a third one, for
    the argument of the returned function, this prints <q, as v0.56.0 did."""
    p = _run(build("ffi_callback_fn"))
    assert p.returncode != 0 and "Precondition violated in need" in p.stderr, (
        f"got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


@pytest.mark.parametrize("form,lazy", [
    ("curried", "wrong"),
    ("curried-three", "0"),
    ("cur-key", "0"),
    ("stored", "wrong"),
])
def test_ffi_callback_curried_argument_is_evaluated(build, form, lazy):
    """containers calls the function that the callback returned with an
    accumulator it has not evaluated, and the program ignores it. In cur-key
    the callback has two parameters and the returned function one. In stored
    the callback returns a function that is a value of the map."""
    p = _run(build("ffi_callback_curried"), form + "\n")
    assert p.returncode != 0 and "Precondition violated in need" in p.stderr, (
        f"{form}: got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}. "
        f"Unwrapped, it prints {lazy}."
    )


def test_ffi_callback_curried_result(build):
    """No argument fails, so the wrapped returned functions give the fold's
    value. NOT DISCRIMINATING: v0.56.0 prints it too."""
    p = _run(build("ffi_callback_curried"), "curried-ok\n")
    assert p.returncode == 0 and "abz" in p.stdout, (
        f"got rc={p.returncode}, stdout={p.stdout!r}, stderr={p.stderr[-300:]!r}"
    )


# The let-pattern guards of emitLet and esOrdered, from the adversary pass on
# step 1. These cells read the emitted text (`build --emit-only`), so no stack
# build runs. v0.54.0 wrote no pseq, so all three fail there.

def _emitted_lib(tmp_path, name: str) -> str:
    out = tmp_path / "out"
    p = subprocess.run(
        [*_llmll(), "build", str(FIXTURES / name), "-o", str(out), "--emit-only"],
        capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT),
    )
    assert p.returncode == 0, p.stdout + p.stderr
    return (out / "src" / "Lib.hs").read_text(encoding="utf-8")


def test_eo_adv1_json_underscore_binder_is_not_read(tmp_path):
    """A JSON-AST let binding {"name": "_"} is PVar "_", not PWildcard. Without
    the `n /= "_"` guard in esOrdered the text reads `_`, a GHC hole error."""
    lib = _emitted_lib(tmp_path, "eo_json_underscore.ast.json")
    assert "_ `LConc.pseq`" not in lib.replace("llmll_p@_ ", "")
    assert lib.count("of { !llmll_p@_ -> llmll_p `LConc.pseq` ") == 2


@pytest.mark.parametrize("pat", ["((Bx a))", "(((Bx a), _))"])
def test_eo_adv2_refutable_first_binding_is_sequenced(tmp_path, pat):
    """bindMayFail of the binding itself: a refutable pattern, also nested in a
    pair, over a right-hand side that cannot fail."""
    lib = _emitted_lib(tmp_path, "eo_refutable_first.llmll")
    assert "(case v of { !llmll_p@" + pat + " -> llmll_p `LConc.pseq` (g (k)) })" in lib
