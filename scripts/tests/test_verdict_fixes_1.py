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

Step 4 (PAYLOAD-FACT-DROP-1): a match payload lost its declared refinement in
three shapes, with no mark, so correct code was refuted. The proved one (P2, an
`if`-let over calls) is now carried. The two that nothing proves (P3, a callee
with no post; P4, a refinement below the top of the payload type) are not
assumed: a failed proof that depends on one is "not proved", not REFUTED.

Step 5 (GENERIC-UNINST-HEADLINE-1): a generic is verified once per concrete type
that a call gives it. A generic with a contract and no such call was not read at
all, and the file still got the check mark. The headline, the JSON verdict and
the strict gate now name it.

Every cell runs under a 20 s limit: the base compiler does not finish on these
files. Each cell copies the fixtures into `tmp_path`, so no `.verified.json` is
written in the repo.
"""
import json
import os
import re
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


def test_a_variable_named_pat_beside_a_pair_pattern_is_proved(tmp_path):
    # `freshName` calls the user's `pat` `_bv_pat_<n>`; the split name must differ.
    rc, out = _verify(tmp_path, "link_ok_pat", "--strict-verified-core")
    assert rc == 0 and "✅ link_ok_pat.llmll — SAFE" in out, out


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


# ---- step 4: PAYLOAD-FACT-DROP-1 ---------------------------------------------

S4_T = "(type S4 (where [s: int] (< s 4)))"
S4_MK = S4_T + "(def-shell mk [n: int] -> Result[S4, string] (ok 3))"            # no post
S4_MKP = S4_T + "(def-shell mk [n: int] -> Result[S4, string] (post true) (ok 3))"
S4_MK9 = "(def-shell mk9 [n: int] -> Result[(where [s: int] (< s 9)), string] (post true) (ok 8))"
S4_ADT = S4_T + "(type T (| A S4) (| B) (| D int))(def-shell mt [n: int] -> T %s (A 3))"
S4_NAT = "(type Nat (where [x: int] (>= x 0)))"
S4_NEED = "(def-shell need [q: int] -> int (pre (< q 4)) (post true) q)"


def _assert_payload_fallback(rc, out, src):
    assert rc == 0 and "REFUTED" not in out and "✅" not in out, out
    assert f"abstraction fallback: c (payload-fact:{src})" in out, out


# P2: the fact of each call reaches the match, through any nest of `if` and `let`.
@pytest.mark.parametrize("post,body,proved", [
    ("(< result 9)", "(let [[r (if b (mk n) (mk9 n))]] (match r ((Success k) k) ((Error e) 0)))", True),
    ("(< result 4)", "(let [[r (if b (mk n) (mk9 n))]] (match r ((Success k) k) ((Error e) 0)))", False),
    ("(< result 4)", "(let [[r (if b (mk9 n) (mk n))]] (match r ((Success k) k) ((Error e) 0)))", False),
    ("(< result 4)", "(let [[r (if b (let [[q (mk n)]] q) (if (> n 0) (mk n) (mk 7)))]]"
                     " (let [[r2 r]] (match r2 ((Success k) k) ((Error e) 0))))", True),
], ids=["both", "then-only", "else-only", "nested"])
def test_an_if_let_carries_the_fact_of_each_call(tmp_path, post, body, proved):
    """`then-only` and `else-only`: the post holds for one callee, so a fact carried
    from one leaf to the other would prove it."""
    src = f"{S4_MKP}{S4_MK9}(def-shell c [b: bool n: int] -> int (post {post}) {body})"
    rc, out = _verify_src(tmp_path, src, "--strict-verified-core")
    if proved:
        assert rc == 0 and "✅ p.llmll — SAFE" in out, out
    else:
        assert rc == 1 and "❌ p.llmll — REFUTED (liquid-fixpoint): c" in out, out


def test_an_if_let_over_a_user_sum_carries_the_fact(tmp_path):
    src = (S4_ADT % "(post true)") + ("(def-shell c [b: bool n: int] -> int (post (< result %d))"
           " (let [[r (if b (mt n) (mt 7))]] (match r ((A k) k) ((B) 0) ((D j) 1))))")
    rc, out = _verify_src(tmp_path, src % 4, "--strict-verified-core")
    assert rc == 0 and "✅ p.llmll — SAFE" in out, out
    rc, out = _verify_src(tmp_path, src % 3)
    assert rc == 1 and "❌ p.llmll — REFUTED" in out, out


def test_a_carried_fact_reads_the_argument_of_its_own_call(tmp_path):
    src = ("(def-shell mk [cap: int] -> Result[(where [s: int] (< s cap)), string] (post true) (ok (- cap 1)))"
           "(def-shell c [b: bool x: int y: int] -> int (pre (and (> x 0) (> y 0))) (post (< result %s))"
           " (let [[r (if b (mk x) (mk y))]] (match r ((Success k) k) ((Error e) 0))))")
    rc, out = _verify_src(tmp_path, src % "(+ x y)", "--strict-verified-core")
    assert rc == 0 and "✅ p.llmll — SAFE" in out, out
    rc, out = _verify_src(tmp_path, src % "x")
    assert rc == 1 and "❌ p.llmll — REFUTED" in out, out


def test_an_empty_payload_type_in_an_if_let_proves_nothing(tmp_path):
    """The fact holds in its own arm only. `mk` never returns, but the path that does
    not match, and the `pre` of the calls, must still be checked."""
    empty = "(where [s: int] (> s s))"
    src = (f"(def-shell mk [n: int] -> Result[{empty}, {empty}] (pre (> n 0)) (post true) (mk n))"
           "(def-shell c [b: bool n: int] -> int (post (= result 1)) (let [[r (if b (mk n) (mk 1))]] (if b 1 2)))")
    rc, out = _verify_src(tmp_path, src)
    assert rc == 1 and "call-site precondition of 'mk' not satisfied in 'c'" in out, out
    assert "body verification of 'c' failed" in out, out


# The witnesses of the plan.
def test_a_proved_payload_fact_is_used(tmp_path):
    for name in ("c_p2", "c_p3_post"):
        rc, out = _verify(tmp_path, name, "--strict-verified-core")
        assert rc == 0 and f"✅ {name}.llmll — SAFE" in out, out
    rc, out = _verify(tmp_path, "c_p2_wrong")
    assert rc == 1 and "❌ c_p2_wrong.llmll — REFUTED (liquid-fixpoint): c" in out, out


@pytest.mark.parametrize("name,src", [
    ("c_p3", "mk"),
    ("c_p3wrongcallee", "mk"),   # `mk` breaks its type, so a proof here would be false
    ("c_p4", "r"),               # a Result in a Result
    ("c_p4alias", "r"),          # the same through a type alias
    ("c_p4b", "r"),              # a pair in a Result
    ("c_p4c", "p"),              # a Result in a pair
])
def test_a_payload_fact_that_nothing_proves_is_not_proved(tmp_path, name, src):
    rc, out = _verify(tmp_path, name)
    _assert_payload_fallback(rc, out, src)
    rc, out = _verify(tmp_path, name, "--strict-verified-core")
    assert rc == 1 and "✅" not in out, out
    rc, doc = _json(tmp_path, name)
    assert rc == 0 and doc["body_fallback_causes"]["c"] == "abstraction-unsafe", doc
    assert doc["body_fallback_constructs"]["c"] == [f"payload-fact:{src}"], doc


@pytest.mark.parametrize("defs,sig,body,src", [
    (S4_ADT % "", "[n: int] -> int (post (< result 4))",
     "(match (mt n) ((A k) k) ((B) 0) ((D j) 1))", "mt"),
    (S4_MK, "[n: int] -> int (post (< result 4))",
     "(let [[r (mk n)]] (match r ((Success k) (let [[z (+ k 0)]] z)) ((Error e) 0)))", "mk"),
    (S4_MK, "[n: int] -> int (post (= result 0))",
     "(match (mk n) ((Success k) (if (< k 4) 0 1)) ((Error e) 0))", "mk"),
    (S4_MK + S4_NEED, "[n: int] -> int (post true)",
     "(match (mk n) ((Success k) (need k)) ((Error e) 0))", "mk"),
    (S4_MK, "[n: int] -> int (post (< result 4))",
     "(let [[p (pair (mk n) 1)]] (match (first p) ((Success k) k) ((Error e) 0)))", "mk"),
    (S4_MK + S4_MK9, "[b: bool n: int] -> int (post (< result 9))",
     "(let [[r (if b (mk n) (mk9 n))]] (match r ((Success k) k) ((Error e) 0)))", "mk"),
    (S4_MK, "[n: int] -> int (pre (> n 0)) (post (< result (* 4 n)))",
     "(match (mk n) ((Success k) (* k n)) ((Error e) 0))", "mk"),
    (S4_NAT + "(def-shell mk [n: int] -> Result[(Nat, int), string] (post true) (ok (pair 1 2)))",
     "[n: int] -> int (post (>= result 0))", "(match (mk n) ((Success q) (first q)) ((Error e) 0))", "mk"),
    (S4_T, "[r: Result[Result[S4, string], string] b: bool] -> int (post (< result 4))",
     "(match r ((Success q) (let [[w (if b q q)]] (match w ((Success k) k) ((Error e) 0)))) ((Error e) 0))", "r"),
    (S4_T, "[r: Result[S4, string]] -> int (post (and (< result 4) (or true (is-ok r))))",
     "(let [[q r]] (match q ((Success k) k) ((Error e) 0)))", "r"),
], ids=["user-sum", "let", "guard", "call-pre", "built-pair", "one-leaf", "product",
        "call-pair", "if-let-nested", "param-alias"])
def test_each_way_to_need_an_unproved_fact_falls_back(tmp_path, defs, sig, body, src):
    rc, out = _verify_src(tmp_path, f"{defs}(def-shell c {sig} {body})")
    _assert_payload_fallback(rc, out, src)


def test_a_descent_that_needs_the_fact_falls_back(tmp_path):
    src = ("(def-shell mk [n: int] -> Result[(where [s: int] (and (> s 0) (< s 2))), string] (ok 1))"
           "(def-shell c [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (decreases n)"
           " (match (mk n) ((Success k) (if (<= n 1) 0 (c (- n %s)))) ((Error e) 0)))")
    rc, out = _verify_src(tmp_path, src % "k")
    _assert_payload_fallback(rc, out, "mk")
    rc, out = _verify_src(tmp_path, src % "0")   # does not descend, whatever `k` is
    assert rc == 1 and "the measure does not decrease" in out, out


def test_a_function_that_does_not_need_the_fact_is_proved(tmp_path):
    src = S4_NAT + "(def-shell c [r: Result[(Nat, int), string]] -> int (post %s) (match r ((Success q) %s) ((Error e) 0)))"
    for post, arm in (("(>= result 0)", "1"), ("(>= (* 2 result) (+ result result))", "(second q)")):
        rc, out = _verify_src(tmp_path, src % (post, arm), "--strict-verified-core")
        assert rc == 0 and "✅ p.llmll — SAFE" in out, out


@pytest.mark.parametrize("defs,sig,body", [
    (S4_MK, "[n: int] -> int (post (< result 4))", "(match (mk n) ((Success k) 7) ((Error e) 0))"),
    (S4_MK, "[n: int] -> int (post (< result 4))", "(match (mk n) ((Success k) k) ((Error e) 9))"),
    (S4_ADT % "", "[n: int] -> int (post (< result 4))", "(match (mt n) ((A k) k) ((B) 7) ((D j) 0))"),
    (S4_ADT % "", "[n: int] -> int (post (< result 4))", "(match (mt n) ((A k) k) (_ 9))"),
    # the payload of the arm that has no refinement
    (S4_ADT % "", "[n: int] -> int (post (< result 4))", "(match (mt n) ((A k) k) ((B) 0) ((D j) j))"),
    (S4_MK + S4_NEED, "[n: int] -> int (post true)", "(match (mk n) ((Success k) (need n)) ((Error e) 0))"),
    (S4_NAT, "[r: Result[(Nat, int), string]] -> int (post (>= result 0))",
     "(match r ((Success q) -1) ((Error e) 0))"),
    (S4_NAT, "[r: Result[(Nat, int), string]] -> int (post (>= result 0))",
     "(match r ((Success q) (first q)) ((Error e) -1))"),
], ids=["same-arm", "other-arm", "sum-nullary", "sum-wildcard", "sum-sibling", "call-pre", "param", "param-other-arm"])
def test_a_wrong_program_that_does_not_need_the_fact_stays_refuted(tmp_path, defs, sig, body):
    rc, out = _verify_src(tmp_path, f"{defs}(def-shell c {sig} {body})")
    assert rc == 1 and "❌ p.llmll — REFUTED (liquid-fixpoint): c" in out, out


def test_a_refuted_function_names_the_unproved_fact_as_a_may_fail(tmp_path):
    """One arm fails without the fact, the other only with it: REFUTED, and the
    second is a warning."""
    (tmp_path / "p.llmll").write_text(
        f"{S4_MK}(def-shell c [n: int] -> int (post (< result 4)) (match (mk n) ((Success k) k) ((Error e) 9)))")
    p = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    kinds = sorted((d["kind"], "payload-fact:mk" in d["message"])
                   for d in json.loads(p.stdout)["diagnostics"] if d.get("kind") in ("lh-unsafe", "lh-may-fail"))
    assert p.returncode == 1 and kinds == [("lh-may-fail", True), ("lh-unsafe", False)], p.stdout


# A definition is read in one direction: `m` does not depend on what is computed
# from `m` and the payload, so a post that `m` breaks stays refuted.
S4_DEFS = {
    "let": ("", "(let [[y (+ k m)]] %s)"),
    "if": ("", "(let [[y (if b k m)]] %s)"),
    "post-inequality": ("(def-shell g [x: int z: int] -> int (post (>= result (+ x z))) (+ x z))",
                        "(let [[y (g k m)]] %s)"),
    "congruence": ("(def-shell g [x: int] -> int (post (>= result x)) x)",
                   "(let [[y (g k)] [z (g m)]] (let [[m z]] %s))"),
    "built-pair": ("", "(let [[p (pair k m)]] (let [[y (first p)] [m (second p)]] %s))"),
    "pair-from-a-call": ("(def-shell g [x: int z: int] -> (int, int) (post (and (= (first result) x)"
                         " (= (second result) z))) (pair x z))",
                         "(let [[p (g k m)]] (let [[y (first p)] [m (second p)]] %s))"),
}


@pytest.mark.parametrize("name", list(S4_DEFS))
def test_a_value_does_not_depend_on_what_is_computed_from_it(tmp_path, name):
    defs, body = S4_DEFS[name]
    src = (f"{S4_MK}{defs}(def-shell c [b: bool n: int] -> int (post (<= result n)) (let [[m (+ n 9)]]"
           f" (match (mk n) ((Success k) {body}) ((Error e) n))))")
    rc, out = _verify_src(tmp_path, src % "m")
    assert rc == 1 and "❌ p.llmll — REFUTED (liquid-fixpoint): c" in out, out
    rc, out = _verify_src(tmp_path, src % "y")   # `y` does depend on the payload
    _assert_payload_fallback(rc, out, "mk")


@pytest.mark.parametrize("sig,arm,msg", [
    ("int (post true)", "(let [[w (need %s)]] 0)", "call-site precondition of 'need' not satisfied in 'c'"),
    ("Result[S4, string] (post true)", "(ok %s)", "the payload of the returned 'ok'"),
], ids=["call-pre", "return-payload"])
def test_the_direction_holds_for_every_kind_of_check(tmp_path, sig, arm, msg):
    err = "(err e)" if "Result" in sig else "0"
    src = (f"{S4_MK}{S4_NEED}(def-shell c [n: int] -> {sig} (let [[m (+ n 9)]]"
           f" (match (mk n) ((Success k) (let [[y (+ k m)]] {arm})) ((Error e) {err}))))")
    rc, out = _verify_src(tmp_path, src % "m")
    assert rc == 1 and msg in out and "❌ p.llmll — REFUTED" in out, out
    rc, out = _verify_src(tmp_path, src % "k")
    _assert_payload_fallback(rc, out, "mk")


# ---- step 5: GENERIC-UNINST-HEADLINE-1 ---------------------------------------

S5_HEAD = "SAFE (liquid-fixpoint)"
SCHEMA = Path(__file__).resolve().parents[2] / "docs" / "llmll-verify.schema.json"


def _verify_in(cwd, name, *flags):
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", f"{name}.llmll", *flags],
                       cwd=cwd, capture_output=True, text=True, timeout=LIMIT_S)
    return p.returncode, p.stdout + p.stderr


def _generic(tmp_path, name, *flags):
    """The fixtures sit in a directory named `generics`: the corpus example
    G1-S5-1 in Spec.hs reads every other fixture as a program with no generic."""
    shutil.copy(FIX / "generics" / f"{name}.llmll", tmp_path)
    return _verify_in(tmp_path, name, *flags)


def _generic_json(tmp_path, name, *flags):
    shutil.copy(FIX / "generics" / f"{name}.llmll", tmp_path)
    p = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", f"{name}.llmll", *flags],
                       cwd=tmp_path, capture_output=True, text=True, timeout=LIMIT_S)
    doc = json.loads(p.stdout)
    assert doc["exit_code"] == p.returncode, doc
    return p.returncode, doc


@pytest.mark.parametrize("name,line,hint,names", [
    # its body does not meet its post; `c_g1` proves one other function
    ("c_g1", "1 of 1 contracted functions proved; 1 generic not verified (no call gives it a type): tl",
     "(call it once at a concrete type in this file to verify it)", ["tl"]),
    # only the generic: the old reason, "no function carries a postcondition", was wrong
    ("c_g2", "nothing proved: 1 generic not verified (no call gives it a type): tl",
     "(call it once at a concrete type in this file to verify it)", ["tl"]),
    # a refined return type is a post
    ("gen_refined_return", "1 of 1 contracted functions proved; 1 generic not verified (no call gives it a type): g",
     "(call it once at a concrete type in this file to verify it)", ["g"]),
    ("gen_pre_only", "1 of 1 contracted functions proved; 1 generic not verified (no call gives it a type): g",
     "(call it once at a concrete type in this file to verify it)", ["g"]),
    # a call from another generic with no instance gives no type
    ("gen_chain", "1 of 1 contracted functions proved; 2 generics not verified (no call gives them a type): g, h",
     "(call each once at a concrete type in this file to verify it)", ["g", "h"]),
    # beside a function that is assumed
    ("gen_partial", "partial: 1 of 2 contracted functions proved; 1 assumed, not proved: sq; "
     "1 generic not verified (no call gives it a type): g",
     "(call it once at a concrete type in this file to verify it)", ["g"]),
])
def test_a_contracted_generic_with_no_instance_is_not_a_proof(tmp_path, name, line, hint, names):
    rc, out = _generic(tmp_path, name)
    assert rc == 0 and f"⚠️  {name}.llmll — {S5_HEAD}, {line}\n" in out, out
    assert hint in out and "✅" not in out and "carries a postcondition" not in out, out
    rc, doc = _generic_json(tmp_path, name)
    assert rc == 0 and doc["solver_verdict"] == "safe", doc
    assert doc["all_proved"] is False and doc["generic_unverified"] == names, doc
    rc, out = _generic(tmp_path, name, "--strict-verified-core")
    assert rc == 1 and S5_HEAD not in out, out
    (err,) = [l for l in out.splitlines() if "not verified (no call gives it a type), call each" in l]
    assert err.startswith("ERROR: --strict-verified-core: ") and err.endswith(": " + ", ".join(names)), out


def test_the_strict_refusal_has_its_own_cause(tmp_path):
    rc, doc = _generic_json(tmp_path, "c_g1", "--strict-verified-core")
    assert rc == 1 and doc["solver_verdict"] == "not-run" and "generic_unverified" not in doc, doc
    assert [(e["cause"], e["fns"]) for e in doc["strict_errors"]] == [("generic_uninstantiated", ["tl"])], doc


def test_a_call_gives_the_generic_a_type_and_it_is_refuted(tmp_path):
    for flags in ([], ["--strict-verified-core"]):
        rc, out = _generic(tmp_path, "gen_caller", *flags)
        assert rc == 1 and "REFUTED (liquid-fixpoint): tl@[int]" in out, out
        assert "not verified (no call gives it a type), call each" not in out, out


def test_a_generic_with_no_contract_is_not_named(tmp_path):
    rc, out = _generic(tmp_path, "c_g3_nocontract", "--strict-verified-core")
    assert rc == 0 and f"✅ c_g3_nocontract.llmll — {S5_HEAD}\n" in out, out
    rc, doc = _generic_json(tmp_path, "c_g3_nocontract")
    assert doc["all_proved"] is True and doc["generic_unverified"] == [], doc


def test_an_imported_generic_is_the_library_s_own_result(tmp_path):
    for f in ("glib", "guse"):
        shutil.copy(FIX.parent / "generics" / "xmod" / f"{f}.llmll", tmp_path)
    # the library alone: `bump-first` has a post and no instance
    rc, out = _verify_in(tmp_path, "glib")
    assert rc == 0 and "1 generic not verified (no call gives it a type): bump-first" in out, out
    # an importer that calls it, and one that does not: neither names it
    rc, out = _verify_in(tmp_path, "guse", "--strict-verified-core")
    assert rc == 0 and f"✅ guse.llmll — {S5_HEAD}\n" in out, out
    for i, opened in enumerate(["", "(open glib (bump-first))\n"]):
        (tmp_path / f"idle{i}.llmll").write_text(
            f"(import glib)\n{opened}(def-shell ok1 [n: int] -> int (post (= result n)) n)\n")
        rc, out = _verify_in(tmp_path, f"idle{i}", "--strict-verified-core")
        assert rc == 0 and f"✅ idle{i}.llmll — {S5_HEAD}\n" in out, out


def test_the_published_schema_admits_what_verify_prints(tmp_path):
    props = json.loads(SCHEMA.read_text(encoding="utf-8"))["properties"]
    _, doc = _generic_json(tmp_path, "c_g1")
    assert doc["verify_json_version"] == props["verify_json_version"]["const"] == "1.7.0"
    assert props["generic_unverified"]["items"] == {"type": "string"}
    # step 4's construct; the 1.4.0 pattern rejected it
    _, doc = _json(tmp_path, "c_p3")
    pattern = props["abstraction_fallback"]["additionalProperties"]["pattern"]
    (construct,) = doc["abstraction_fallback"].values()
    assert construct.startswith("payload-fact:") and re.search(pattern, construct), doc
    assert not re.search(pattern, "post-unassumed:app:mk")
