"""VERDICT-FIXES-1: correct code that `verify` refuted, did not finish or stopped on.

Step 1 (LET-PAT-HANG-1): a `let` with one binding and a pattern head made the
emitter rewrite the same `let` without end, so `verify` printed nothing and its
memory grew. A pair pattern is now rewritten to `first` and `second` before the
emitter reads it, and each other pattern makes the body fall back with the
construct `let-pattern`.

Step 2 (FQ-RESERVED-NAME-1): a parameter with the name of a solver keyword, such
as `data`, stopped the solver for the whole file. The name is now escaped in the
solver file. A parameter with the name of a solver function, such as `concat`,
withdraws the proof of its own function only.

Every cell runs under a 20 s limit: the base compiler does not finish on these
files. Each cell copies the fixtures into `tmp_path`, so no `.verified.json` is
written in the repo.
"""
import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

LIMIT_S = 20
FIX = Path(__file__).resolve().parent / "fixtures" / "verdict_fixes_1"


def _verify(tmp_path, name, *flags):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", f"{name}.llmll", *flags],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout + p.stderr


def _json(tmp_path, name):
    shutil.copy(FIX / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f"{name}.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, json.loads(p.stdout)


# ---- step 1: LET-PAT-HANG-1 --------------------------------------------------

@pytest.mark.parametrize("name", [
    "c_h1",              # the documented form: a pair parameter
    "c_h5",              # `_` alone
    "c_h6",              # nested pairs
    "pat_nested",        # nested on both sides, in a core `def`
    "pat_seq",           # a second pattern reads the names of the first
    "pat_shadow_param",  # the pattern swaps two parameters
    "pat_if_rhs",        # the right side is an `if`
    "pat_match_arm",     # inside a match arm
    "pat_call",          # over a call whose post gives `first` and `second`
    "pat_descent",       # a recursive call on a component owes its descent
    "map_no_capture",    # in front of a lifted map term
    "map_put_value",     # a component is a put value
])
def test_a_pair_pattern_is_proved(tmp_path, name):
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc == 0 and f"✅ {name}.llmll — SAFE" in out, out


@pytest.mark.parametrize("name", [
    "c_h1_wrong", "pat_seq_wrong", "pat_shadow_param_wrong", "pat_if_rhs_wrong",
    "pat_match_arm_wrong", "pat_descent_wrong",
    "map_key_shadow",    # the pattern shadows the key; the post names the parameter
])
def test_a_wrong_twin_is_refuted(tmp_path, name):
    rc, out = _verify(tmp_path, name)
    assert rc == 1 and f"❌ {name}.llmll — REFUTED" in out, out


# One file for each clause that looped: the body translator (c_h2 to c_h4), the
# map lift (kept_lift), its substitution (kept_subst) and the map-return chain
# (kept_map_return).
@pytest.mark.parametrize("name,fn", [
    ("c_h2", "a"), ("c_h3", "g"), ("c_h4", "g"), ("kept_in_branch", "a"),
    ("kept_dup_name", "f"), ("kept_lift", "f"), ("kept_subst", "f"),
    ("kept_map_return", "la"),
])
def test_another_pattern_falls_back(tmp_path, name, fn):
    rc, j = _json(tmp_path, name)
    assert rc == 0 and j["solver_verdict"] == "safe", j
    assert fn not in j["body_faithful"], j
    assert "let-pattern" in j["body_fallback_constructs"][fn], j
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc == 1 and "Refused by:" in out, out


@pytest.mark.parametrize("name", ["map_shadow", "map_component"])
def test_a_map_in_a_pair_finishes_and_falls_back(tmp_path, name):
    rc, out = _verify(tmp_path, name)
    assert rc == 0 and "1 assumed, not proved: la" in out, out


def test_the_right_side_is_evaluated_once(tmp_path):
    """The call on the right side owes its `pre` once, not once per component."""
    rc, out = _verify(tmp_path, "pat_call_pre_owed")
    assert rc == 1, out
    assert out.count("call-site precondition of 'mk' not satisfied in 'f'") == 1, out


def test_a_pattern_binder_does_not_capture_a_lifted_map_term(tmp_path):
    """`m2` holds the outer `k`; the pattern binds another `k` before `m2` is read.
    The program returns the outer `k`, so its post `(= result 7)` is false."""
    rc, out = _verify(tmp_path, "map_capture")
    assert "body-faithful: f" not in out and "— REFUTED" not in out, out
    assert rc == 0 and "1 assumed, not proved: f" in out, out


def test_a_pair_pattern_on_a_value_that_is_not_a_pair_falls_back(tmp_path):
    """`check` accepts it; the projection of an int would stop the solver."""
    rc, out = _verify(tmp_path, "pat_not_a_pair")
    assert rc == 0 and "SOLVER ERROR" not in out and "1 assumed, not proved: f" in out, out


# ---- step 2: FQ-RESERVED-NAME-1 ----------------------------------------------

# `reservedNames` of liquid-fixpoint 0.9.6.3.7 (src/Language/Fixpoint/Parse.hs),
# and `as` from SMT-LIB.
RESERVED = """
SAT UNSAT true false mod data Bexp import if then else func autorewrite rewrite
lit forall coerce exists module spec where decrease lazyvar LIQUID lazy local
assert assume automatic-instances autosize axiomatize bound class define
defineLocal defined embed expression include infix infixl infixr inline instance
invariant measure newtype predicate qualif reflect type using with in as
""".split()
# The S-expression parser of LLMLL keeps these for itself; the JSON-AST reader does not.
NOT_SEXPR = {"true", "false", "import", "if", "module", "where", "type"}
# `interpSymbols` of liquid-fixpoint 0.9.6.3.7 for z3 (src/Language/Fixpoint/Smt/Theories.hs),
# with `not` (a prefix operator of its parser) and two names of the `lam_arg` family.
THEORY = """
_ app bool_to_int concat extract repeat zero_extend sign_extend rotate_left rotate_right
Map_default Map_select Map_store arr_const_m arr_store_m arr_select_m
Set_card Set_emp Set_empty Set_sng Set_add Set_mem Set_cup Set_cap Set_dif Set_sub Set_com
Bag_empty Bag_sng Bag_count Bag_union Bag_union_max Bag_inter_min Bag_sub
strLen subString concatString strConcat strPrefixOf strSuffixOf strContains
bvnot bvneg bvand bvnand bvor bvnor bvxor bvxnor bvshl bvlshr bvashr
bvadd bvsub bvmul bvudiv bvurem bvsdiv bvsrem bvsmod
bvcomp bvult bvule bvugt bvuge bvslt bvsle bvsgt bvsge
int_to_bv8 int_to_bv16 int_to_bv32 int_to_bv64 bv8_to_int bv16_to_int bv32_to_int bv64_to_int
arr_const_s arr_select_s arr_store_s arr_map_not arr_map_or arr_map_and arr_map_imp
arr_const_b arr_select_b arr_store_b arr_map_plus arr_map_le arr_map_gt arr_map_ite
not lam_arg lam_arg-x
""".split()


def _run(tmp_path, name, *flags):
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", name, *flags],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout + p.stderr


def _proved_and_refuted(tmp_path, ok, wrong):
    rc, out = _run(tmp_path, ok, "--strict-verified-core")
    assert rc == 0 and f"✅ {ok} — SAFE" in out, out
    rc, out = _run(tmp_path, wrong)
    assert rc == 1 and f"❌ {wrong} — REFUTED" in out and "kw##" not in out, out


@pytest.mark.parametrize("word", [w for w in RESERVED if w not in NOT_SEXPR])
def test_a_solver_keyword_is_a_parameter(tmp_path, word):
    src = "(def-shell g [%s: int] -> int (post (= result %s)) %s)\n"
    (tmp_path / "ok.llmll").write_text(src % (word, word, word))
    (tmp_path / "wrong.llmll").write_text(src % (word, f"(+ {word} 1)", word))
    _proved_and_refuted(tmp_path, "ok.llmll", "wrong.llmll")


@pytest.mark.parametrize("word", RESERVED)
def test_a_solver_keyword_is_a_json_parameter(tmp_path, word):
    integer = {"kind": "primitive", "name": "int"}
    var = {"kind": "var", "name": word}

    def write(name, rhs):
        g = {"kind": "def-shell", "name": "g", "return_type": integer, "body": var,
             "params": [{"name": word, "param_type": integer}],
             "post": {"kind": "op", "op": "=", "args": [{"kind": "var", "name": "result"}, rhs]}}
        (tmp_path / name).write_text(json.dumps(
            {"llmll_version": "0.52.0", "schemaVersion": "0.16.0", "statements": [g]}))

    write("ok.ast.json", var)
    write("wrong.ast.json", {"kind": "op", "op": "+", "args": [var, {"kind": "lit-int", "value": 1}]})
    _proved_and_refuted(tmp_path, "ok.ast.json", "wrong.ast.json")


@pytest.mark.parametrize("name", [
    "c_bytesdata", "c_mapdata",
    "kw_pair_data",       # `data` beside `data_kw`
    "kw_mixed",           # pairs, sums, refinements, calls, products and recursion
    "kw_lowercase_ctor",  # a constructor named `data`
])
def test_a_program_with_keyword_names_is_proved(tmp_path, name):
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc == 0 and f"✅ {name}.llmll — SAFE" in out, out


@pytest.mark.parametrize("name", [
    "c_wrongdata", "kw_pair_data_wrong", "kw_two_words_wrong", "kw_product_wrong"])
def test_a_wrong_program_with_keyword_names_is_refuted(tmp_path, name):
    rc, out = _verify(tmp_path, name)
    assert rc == 1 and f"❌ {name}.llmll — REFUTED" in out and "kw##" not in out, out
    _, j = _json(tmp_path, name)
    assert "kw##" not in json.dumps(j), j


def test_the_counterexample_spells_the_name_as_the_program_does(tmp_path):
    _, out = _verify(tmp_path, "kw_product_wrong")
    assert "VC counterexample: data=" in out and " mod=" in out, out


@pytest.mark.parametrize("name", [
    "concat", "extract", "repeat", "Set_cup", "lam_arg", "strLen", "not"])
def test_a_solver_function_name_withdraws_one_function(tmp_path, name):
    (tmp_path / "t.llmll").write_text(
        f"(def-shell g [{name}: int] -> int (post (= result {name})) {name})\n"
        "(def-shell good [n: int] -> int (post (= result n)) n)\n")
    rc, out = _run(tmp_path, "t.llmll")
    assert rc == 0 and "body-faithful: good" in out and "1 assumed, not proved: g" in out, out
    assert f"W-FQ-NAME-COLLIDE: 'g' emitted a constraint that names '{name}'" in out, out
    rc, out = _run(tmp_path, "t.llmll", "--strict-verified-core")
    assert rc == 1 and "(fq-name-collision)" in out, out


def test_every_solver_function_name_is_known(tmp_path):
    """One file with one function for each name: a name missing from the list stops it."""
    fns = [f"(def-shell g{i} [{n}: int] -> int (post (= result (+ {n} 1))) (+ {n} 1))"
           for i, n in enumerate(THEORY)]
    (tmp_path / "all.llmll").write_text("\n".join(
        fns + ["(def-shell good [n: int] -> int (post (= result n)) n)"]))
    rc, out = _run(tmp_path, "all.llmll")
    assert rc == 0 and f"1 of {len(THEORY) + 1} contracted functions proved" in out, out
    assert out.count("which the solver defines itself") == len(THEORY), out


def test_a_withdrawn_function_leaves_the_file_readable(tmp_path):
    """The `let` of the withdrawn function has a bind that reads `not + 1`, which the
    solver cannot parse."""
    rc, out = _verify(tmp_path, "theory_in_let")
    assert rc == 0 and "body-faithful: good" in out and "1 assumed, not proved: bad" in out, out


def test_an_unused_parameter_with_a_solver_function_name_costs_nothing(tmp_path):
    rc, out = _verify(tmp_path, "theory_unused", "--strict-verified-core")
    assert rc == 0 and "✅ theory_unused.llmll — SAFE" in out, out

# ---- step 2, soundness adversary: KW-DISCLOSE-LEAK and APP-FALSE-VERIFIED -----

def _verify_src(tmp_path, src, *flags):
    (tmp_path / "p.llmll").write_text(src + "\n", encoding="utf-8")
    return _run(tmp_path, "p.llmll", *flags)


# One cell for each kind of builtin fact: lemma, reflection, guarded lemma, map
# reflection, string lemma. (id, program, a fragment the report must hold)
DISCLOSED = [
    ("list-append", "(def-shell g [data: list[int] x: int] -> list[int]"
     " (post (= (list-length result) (+ 1 (list-length data)))) (list-append data x))",
     "((listLen result) = ((listLen data) + 1))"),
    ("bytes-get", "(def-shell g [data: bytes class: int] -> int"
     " (pre (and (>= class 0) (< class (bytes-length data)))) (post (>= result 0)) (bytes-get data class))",
     "(result = (Map_select data class))"),
    ("list-nth", "(def-shell g [data: list[int] class: int] -> int (post (>= result 0))"
     " (match (list-nth data class) ((Success n) (if (> n 0) n 0)) ((Error e) 0)))",
     "(0 <= class && class < (listLen data))"),
    ("map-get", "(def-shell g [m: map[int, int] class: int in: int] -> int"
     " (pre (and (map-has m class) (not (= in class)))) (post (= result (map-get m class)))"
     " (map-get (map-put m in 4) class))",
     " in 4) class))"),
    ("string-concat", "(def-shell g [data: string class: string] -> string"
     " (post (= (string-length result) (+ (string-length data) (string-length class)))) (string-concat data class))",
     "(llmllStrCat data class)"),
]


@pytest.mark.parametrize("flags", [("--trust-report",), ("--trust-report", "--json")],
                         ids=["text", "json"])
@pytest.mark.parametrize("src,fact", [c[1:] for c in DISCLOSED], ids=[c[0] for c in DISCLOSED])
def test_kw_disclose_leak_the_trust_report_spells_the_program_name(tmp_path, src, fact, flags):
    _, out = _verify_src(tmp_path, src, *flags)
    assert fact in out, out
    assert "kw##" not in out, out


def test_kw_disclose_leak_the_obligation_report_spells_the_program_name(tmp_path):
    _, out = _verify_src(tmp_path, "(def-shell g [data: bytes class: int] -> int (pre (>= class 0))"
                     " (post (>= result 0)) (bytes-get data class))", "--obligation-report")
    assert "(result = (Map_select data class))" in out, out
    assert "kw##" not in out, out


@pytest.mark.parametrize("form", ["def", "def-shell"])
def test_app_false_verified_a_wrong_function_is_not_proved(tmp_path, form):
    """The solver's `app` is polymorphic: `app > 0` passed its sort check, and the
    false post was proved."""
    src = f"({form} g [app: int x: int] -> int (pre (> app 0)) (post (> result app)) x)"
    rc, out = _verify_src(tmp_path, src)
    assert "✅" not in out and "body-faithful: g" not in out, out
    rc, out = _verify_src(tmp_path, src, "--strict-verified-core")
    assert rc == 1, out


@pytest.mark.parametrize("flags", [("--trust-report",), ("--trust-report", "--json"),
                                   ("--cdp", "--trust-report", "--json")],
                         ids=["text", "json", "cdp"])
def test_the_reports_spell_a_match_payload_as_the_program_does(tmp_path, flags):
    """The payload `data` reaches the report through its own renaming, not as a parameter."""
    _, out = _verify_src(tmp_path, "(def-shell g [xs: list[int] class: int] -> int (post (>= result 0))"
                         " (match (list-tail xs) ((Success data) (list-length data)) ((Error in) 0)))", *flags)
    assert "(listLen data)" in out and "kw##" not in out, out
