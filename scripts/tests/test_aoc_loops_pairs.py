"""AoC 2026 report, loops-and-pairs batch: verify verdicts on the witnesses.

Rows: MAP-PUT-NEG-1 (MPN), DESCENT-SCC-1 (DSC), PAIR-LET-SORT-1 (PLS),
PAIR-NEST-PROJ-1 (PNP). Each cell copies a witness from
scripts/tests/fixtures/aoc2026/ into tmp_path and runs `llmll verify` there,
so the .verified.json sidecar never lands in the fixture tree. The value each
witness gave on main 50cf2f9c (v0.44.0 plus PBT-CALLEE-PRE-1) is named in the
cell's comment.
"""

import json
import os
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"),
    reason="set LLMLL_BIN to a built llmll",
)

TIMEOUT_S = 300
FIXTURES = Path(__file__).resolve().parent / "fixtures" / "aoc2026"


def _verify(tmp_path: Path, rel: str, *args: str) -> subprocess.CompletedProcess:
    src = FIXTURES / rel
    shutil.copy(src, tmp_path / src.name)
    return subprocess.run(
        shlex.split(os.environ["LLMLL_BIN"]) + list(args) + ["verify", src.name],
        cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S,
    )


def _out(p: subprocess.CompletedProcess) -> str:
    return p.stdout + p.stderr


def _assert_clean_safe(p: subprocess.CompletedProcess, name: str) -> None:
    out = _out(p)
    assert p.returncode == 0, out
    assert f"✅ {name} — SAFE (liquid-fixpoint)" in out, out
    assert "W-BODY-FALLBACK" not in out, out
    assert "liquid-fixpoint: {" not in out, out  # no solver crash dump


def _assert_refuted(p: subprocess.CompletedProcess, fn: str) -> None:
    out = _out(p)
    assert p.returncode == 1, out
    assert f"body verification of '{fn}' failed" in out, out
    assert "liquid-fixpoint: {" not in out, out


# --- MAP-PUT-NEG-1 -----------------------------------------------------------

def test_mpn1_map_put_negative_value_is_safe(tmp_path):
    # 50cf2f9c: solver crash "Operands have different types ... Map_store m_val k - 1", exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_map_put_neg.llmll"), "i3_map_put_neg.llmll")


def test_mpn2_map_put_positive_control_is_safe(tmp_path):
    # 50cf2f9c: SAFE (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_map_put_pos.llmll"), "i3_map_put_pos.llmll")


def test_mpn3_negative_value_is_read_back_exactly(tmp_path):
    # 50cf2f9c: both crashed. The stored value is -1, not dropped or misread:
    # the post naming -1 proves, the post naming -2 is refuted.
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_map_put_neg_get.llmll"), "i3_map_put_neg_get.llmll")
    p = _verify(tmp_path, "verifier/i3_map_put_neg_bug.llmll")
    _assert_refuted(p, "put-neg")


def test_mpn4_negative_literal_shapes(tmp_path):
    # 50cf2f9c: (- x -1), (* x -1) and (if c -1 0) were SAFE; (pair -1 x)
    # crashed the solver ("pair2 - (1 x)").
    _assert_clean_safe(_verify(tmp_path, "verifier/i3_neg_args.llmll"), "i3_neg_args.llmll")


# --- DESCENT-SCC-1 -----------------------------------------------------------

def _descent_errors(p: subprocess.CompletedProcess) -> list[str]:
    return sorted({line.split("'")[1] for line in _out(p).splitlines()
                   if line.startswith("error: descent-condition of '")})


def test_dsc1_measured_call_outside_the_cycle_owes_no_descent(tmp_path):
    # 50cf2f9c: "error: descent-condition of 'outer' not verified", exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/i1_descent.llmll"), "i1_descent.llmll")


def test_dsc2_unmeasured_wrapper_control_is_safe(tmp_path):
    # 50cf2f9c: SAFE (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/i1_descent_wrap.llmll"), "i1_descent_wrap.llmll")


def test_dsc3_non_decreasing_inner_is_blamed_alone(tmp_path):
    # 50cf2f9c: errors for 'inner' and 'outer'; only inner's self-call is wrong
    p = _verify(tmp_path, "verifier/i1_descent_bad_inner.llmll")
    assert p.returncode == 1, _out(p)
    assert _descent_errors(p) == ["inner"], _out(p)


def test_dsc4_mutual_non_decreasing_edge_still_fails(tmp_path):
    # 50cf2f9c: error for 'b' (unchanged)
    p = _verify(tmp_path, "verifier/i1_descent_mutual_bad.llmll")
    assert p.returncode == 1, _out(p)
    assert _descent_errors(p) == ["b"], _out(p)


def test_dsc5_mutual_decreasing_pair_is_safe(tmp_path):
    # 50cf2f9c: SAFE (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/i1_descent_mutual_ok.llmll"), "i1_descent_mutual_ok.llmll")


def test_dsc6_self_call_keeps_its_obligation(tmp_path):
    # 50cf2f9c: two errors for 'outer' (the inner call and the self-call)
    p = _verify(tmp_path, "verifier/i1_descent_outer_bad.llmll")
    assert p.returncode == 1, _out(p)
    assert _descent_errors(p) == ["outer"], _out(p)


def test_dsc7_mutual_cycle_calling_outside_blames_only_the_cycle_edge(tmp_path):
    # 50cf2f9c: errors for 'a' (its call to inner) and 'b' (a n); only b's is real
    p = _verify(tmp_path, "verifier/i1_descent_mutual_outside.llmll")
    assert p.returncode == 1, _out(p)
    assert _descent_errors(p) == ["b"], _out(p)


def test_dsc8_cycle_closed_through_a_function_value_owes_descent(tmp_path):
    # g passes f to apply-fn, f calls g with an unchanged n; f(1) never returns.
    # 50cf2f9c: descent error for 'f', exit 1. Before step 2b this branch said
    # clean SAFE and total: the value edge g -> f was not in the call graph.
    p = _verify(tmp_path, "verifier/i1_descent_hof_loop.llmll")
    assert p.returncode == 1, _out(p)
    assert _descent_errors(p) == ["f"], _out(p)
    p = _verify(tmp_path, "verifier/i1_descent_hof_loop.llmll", "--strict-verified-core")
    assert p.returncode != 0, _out(p)


def test_dsc9_cycle_closed_only_through_values_is_termination_assumed(tmp_path):
    # Both cross edges go through apply-fn. 50cf2f9c: clean SAFE, total (false).
    p = _verify(tmp_path, "verifier/i1_descent_hof_loop_both.llmll")
    out = _out(p)
    assert p.returncode == 0, out
    assert "2 proved only if they terminate: f, g" in out, out


def test_dsc10_passing_an_unrelated_function_keeps_total(tmp_path):
    # f passes k (not in f's cycle) to apply-fn: no cycle closes. 50cf2f9c: SAFE.
    # NOPOST-CALLPRE-HEADLINE-1: f passes the pre-carrying k as a value, so the
    # call-pre is unchecked and the headline is the warning, not the check mark.
    p = _verify(tmp_path, "verifier/i1_descent_hof_ok.llmll")
    out = _out(p)
    assert p.returncode == 0, out
    assert ("⚠️  i1_descent_hof_ok.llmll — SAFE (liquid-fixpoint), 3 of 3 contracted "
            "functions proved; 1 call-pre unchecked: f -> k") in out, out
    assert "W-BODY-FALLBACK" not in out, out
    assert "liquid-fixpoint: {" not in out, out  # no solver crash dump


# --- PAIR-LET-SORT-1 ---------------------------------------------------------

def _levels(tmp_path: Path, rel: str) -> tuple[int, dict]:
    p = _verify(tmp_path, rel, "--json")
    return p.returncode, json.loads(p.stdout)


def test_pls1_let_bound_pair_projection_is_safe(tmp_path):
    # 50cf2f9c: solver crash "The sort (Pair2 int int) is not numeric", exit 1
    _assert_clean_safe(_verify(tmp_path, "verifier/a1.llmll"), "a1.llmll")
    rc, doc = _levels(tmp_path, "verifier/a1.llmll")
    assert rc == 0 and set(doc["body_faithful"]) >= {"c1", "ok1"}, doc


def test_pls2_let_bound_pair_projection_in_a_shell_is_safe(tmp_path):
    # 50cf2f9c: the same crash
    _assert_clean_safe(_verify(tmp_path, "verifier/a1_shell.llmll"), "a1_shell.llmll")


def test_pls3_three_level_header_is_safe_and_its_bug_refuted(tmp_path):
    # 50cf2f9c: both crashed ("_bv_r_0" sorted int)
    _assert_clean_safe(_verify(tmp_path, "verifier/a1_three_level.llmll"), "a1_three_level.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/a1_three_level_bug.llmll"), "w")


def test_pls4_let_binder_holds_the_pair_not_any_pair(tmp_path):
    # 50cf2f9c: crashed. A post naming the other component is refuted.
    _assert_refuted(_verify(tmp_path, "verifier/a1_bug.llmll"), "c1")


def test_pls5_bool_and_string_components(tmp_path):
    # 50cf2f9c: fb crashed (bool component let-bound), fs fell back
    # (Refused by: app:second); the negated post is refuted.
    _assert_clean_safe(_verify(tmp_path, "verifier/a1_mixed_components.llmll"), "a1_mixed_components.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/a1_mixed_components_bug.llmll"), "fb")


# --- PAIR-NEST-PROJ-1 --------------------------------------------------------

def test_pnp1_nested_projection_value_is_safe(tmp_path):
    # 50cf2f9c: W-BODY-FALLBACK, Refused by: app:first; partial
    _assert_clean_safe(_verify(tmp_path, "frontend/a2_value.llmll"), "a2_value.llmll")


def test_pnp2_nested_projection_bug_is_refuted(tmp_path):
    # 50cf2f9c: fell back (assumed), SAFE partial, exit 0
    _assert_refuted(_verify(tmp_path, "frontend/a2_nest_bug.llmll"), "g")


def test_pnp3_bool_valued_nested_projection_is_safe(tmp_path):
    # 50cf2f9c: Refused by: app:>
    _assert_clean_safe(_verify(tmp_path, "frontend/a2_bool.llmll"), "a2_bool.llmll")


def test_pnp4_nested_projection_as_argument(tmp_path):
    # 50cf2f9c: a2_arg_plus Refused by: app:+; a2_arg_builtin Refused by:
    # app:abs; a2_arg_shell Refused by: app:inc.
    for name in ("a2_arg_plus", "a2_arg_builtin", "a2_arg_shell"):
        _assert_clean_safe(_verify(tmp_path, f"frontend/{name}.llmll"), f"{name}.llmll")


def _refuted_fns(p: subprocess.CompletedProcess) -> list[str]:
    return sorted(line.split("'")[1] for line in _out(p).splitlines()
                  if line.startswith("error: body verification of '"))


def test_pnp6_false_posts_behind_projections_are_now_refuted(tmp_path):
    # The a2_e1/a2_e1b probes post (>= result 0) over unconstrained int
    # components, which is false. 50cf2f9c: a2_e1 crashed the solver (h2) with
    # h1 and h3 falling back (assumed); a2_e1b's k3 fell back (Refused by:
    # app:sm), exit 0. Now each is refuted, and a2_e1b's k1 (a true post) stays
    # proved.
    p = _verify(tmp_path, "frontend/a2_e1.llmll")
    assert p.returncode == 1 and "liquid-fixpoint: {" not in _out(p), _out(p)
    assert _refuted_fns(p) == ["h1", "h2", "h3"], _out(p)
    p = _verify(tmp_path, "frontend/a2_e1b.llmll")
    assert p.returncode == 1, _out(p)
    assert _refuted_fns(p) == ["k3"], _out(p)
    assert "W-BODY-FALLBACK" not in _out(p), _out(p)


def test_pnp5_pair_result_controls_unchanged(tmp_path):
    # 50cf2f9c: a1_pairresult SAFE, a1_pairresult_bug refuted (unchanged)
    _assert_clean_safe(_verify(tmp_path, "verifier/a1_pairresult.llmll"), "a1_pairresult.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/a1_pairresult_bug.llmll"), "c2")


def test_pls6_if_valued_let_of_a_projected_call_result(tmp_path):
    # 50cf2f9c: 'use' fell back (Refused by: let), SAFE partial. The let's
    # if-arms project a pair-valued call result; leafSort sorts the leaf.
    _assert_clean_safe(_verify(tmp_path, "verifier/a1_if_leaf.llmll"), "a1_if_leaf.llmll")
    _assert_refuted(_verify(tmp_path, "verifier/a1_if_leaf_bug.llmll"), "use")


def test_pls7_json_ast_op_node_projection_is_sorted_too(tmp_path):
    # a1 written as JSON-AST with `first` as an "op" node (an EOp, not an EApp).
    # 50cf2f9c: solver crash ("_bv_p_0" sorted int), positive records demoted.
    # aoc-sound1 step 10 (ADV10S1-JSON-OP-UNARY, user-approved 2026-12-17): an
    # "op" node is the builtin only for the names codegen lowers; codegen emits
    # an "op" `first` as its bare argument (build-json fails on v0.49.0), so
    # `c1` falls back instead of ✅. The crash this cell was written for stays
    # pinned: exit 0, no solver crash dump, `ok1` still body-faithful.
    p = _verify(tmp_path, "verifier/a1_op.ast.json")
    out = _out(p)
    assert p.returncode == 0, out
    assert "liquid-fixpoint: {" not in out, out  # no solver crash dump
    assert "body-faithful: ok1" in out, out
    assert "body-fallback: c1" in out, out
    assert "✅ a1_op.ast.json" not in out, out
