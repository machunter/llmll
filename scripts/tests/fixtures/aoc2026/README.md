# Advent of Code 2026 report: reproduction witnesses

Minimal programs that reproduce the items of an external report written while
agents solved Advent of Code 2026 Days 1 and 2 in LLMLL on v0.43.1. Every file
was run on a stack build of `562c5c7b` (v0.43.1) with liquid-fixpoint 0.9.6.3.7
on 2026-12-02. The roadmap rows filed from the report (`docs/compiler-team-roadmap.md`,
commit `30e7541c`) quote the decisive witness inline; these files are the full set.

They are frozen witnesses: a row's fix should turn its witness into a test.
`scripts/tests/test_pbt_callee_pre_1.py` (`PBT-CALLEE-PRE-1`) reads the
`verifier/g1*` files. `scripts/tests/test_aoc_loops_pairs.py` reads the
`verifier/i3_*` files (`MAP-PUT-NEG-1`) the `verifier/i1_*` files (`DESCENT-SCC-1`), and the `verifier/a1*` and
`frontend/a2*` files (`PAIR-LET-SORT-1`, `PAIR-NEST-PROJ-1`).
`scripts/tests/test_aoc_batch2.py` reads the `verifier/pll_*` (`PAIR-LET-LIT-1`),
`verifier/bpl_*` (`BUILTIN-PRE-LET-1`), `verifier/i5_*` and `verifier/rbl_*`
(`REC-BOOL-LET-1`) and `verifier/dm_*` (`DECREASES-MSG-1`) files and the
`pbt/fm_*` files (`PBT-FUEL-MSG-1`). `scripts/tests/test_aoc_batch4.py` reads the
`verifier/i24_*` files (`POST-SELF-EQ-1`) the `pbt/i25/` files (`PBT-XMOD-CTOR-1`) and the `verifier/i21_*` files
(`ARM-CALL-FREEVAR-1`). `scripts/tests/test_aoc_batch4_adversary.py` reads the
`verifier/adv4/` files (`SCRUT-SHADOW-TAG-1`, `PAYLOAD-REFINE-GUARD-1`) and
`scripts/tests/test_aoc_batch4_adversary_r2.py` the `verifier/adv4/r2/` files (`SCRUT-UNSEEDED-TAG-1`). `scripts/tests/test_aoc_b2c.py` (`PAYLOAD-RETURN-CHECK-1`, AoC B2c) reads the `day05/` files, byte copies of the AoC 2026 Day 5 cores (`solution-{a,b,c}-core.llmll`). No test reads the others yet. Some files fail `check` on purpose (B1, B4, B9, B10, F8).

The filename prefix is the report's item ID. The `verifier/i*` files are from the
report's Day 3 section (I1 to I10). They were run on `main` `c019d1b4` (v0.44.0 plus
`PBT-CALLEE-PRE-1`) on 2026-12-03, and the rows filed from them quote the result.

| Prefix | Row(s) | What the witness shows on v0.43.1 |
|---|---|---|
| `verifier/g6*` | `NOPOST-CALLPRE-HEADLINE-1`, `NOPOST-BODY-VC-1` | a no-post shell breaks a callee pre; clean `✅ SAFE`, exit 0. After the fix the headline is `⚠️` and names `nopost-bad -> dist`, and the strict-core error names the callee (`test_aoc_batch3.py` NC1, NC2) |
| `verifier/a7*` | `NOPOST-BODY-VC-1` | a non-decreasing measure on a no-post shell; `SAFE, nothing proved`, exit 0 |
| `verifier/g1*` | `PBT-CALLEE-PRE-1` | `llmll test` passes or skips with a callee pre broken, exit 0 |
| `verifier/f1*` | `ABSTRACTION-CTRL-DEP-1` | a bug unrelated to `string-code-at` reported assumed; `*_split*` is the refuted workaround |
| `verifier/f2*`, `verifier/a1*` | `VERIFY-NOVERDICT-HEADLINE-1`, `PAIR-LET-SORT-1` | no headline on refutation or crash; unrelated proofs reported `asserted`. Added 2026-12-03: `a1_bug`, `a1_three_level*`, `a1_mixed_components*` (bool and string components), `a1_if_leaf*` (an `if`-valued let over a projected call result), `a1_op.ast.json` (a1 as JSON-AST with `first` as an op node). `f2.llmll` ends with a `❌ … REFUTED` headline after the fix, and with `SOLVER ERROR` or `NO VERDICT` under a fake solver (`test_aoc_batch3.py` NV1-NV3) |
| `verifier/a6*` | `ALIAS-TUPLE-RET-1` | a refinement alias in a tuple return; `a6_ctrl`, `a6_bare` are the controls |
| `verifier/g3*` | `PATH-CAP-TERM-1` | 12 let-bound ifs prove, 13 exceed the 4096-path cap |
| `verifier/f4*` | `FREEVAR-PARAM-1` | `W-FQ-FREEVAR` from a callee post naming `s`; `*_withs*` is the workaround |
| `verifier/f6*` | `TRUST-GAP-PRE-1` | drift warning on a SAFE run when the caller has no pre |
| `frontend/a2*` | `PAIR-NEST-PROJ-1`, `FALLBACK-ATTRIB-2` | nested projection in value, bool and argument position. Added 2026-12-03: `a2_nest_bug` (must be refuted). The `a2_e1`/`a2_e1b` probes post `(>= result 0)` over unconstrained ints, which is false: after the fix `h1`-`h3` and `k3` are refuted, not assumed |
| `frontend/a5*` | `ALIAS-WF-1` | `first`/`second` in an alias predicate translate and verify |
| `frontend/b1/` | `SAME-FILE-DEF-1`, `CORE-SYNTAX-MSG-1` | same-file `def` call; order-dependent on the sidecar |
| `frontend/b2*`, `frontend/b3*`, `frontend/b4*` | `POST-CALL-XMOD-1`, `CONTRACT-IF-1`, `AND-NARY-1` | a user function, an `if`, a three-argument `and` in a contract |
| `frontend/b5*` | `LIST-TAIL-MATCH-1`, `MAP-PUT-LET-1` | list access and map/list construction fall back |
| `frontend/b7*` | `LEMMA-WEAKNESS-1` | weakness check on a lemma; CDP out of scope for a proved recursive shell |
| `frontend/b8/` | `VERIFY-DROPS-PBT-1` | tested evidence removed by `verify`; no-slot message per property |
| `frontend/b9*` | `UNKNOWN-FN-1` | unknown function: warning in `check`, error in `verify` |
| `frontend/b10*` | `NEWTYPE-MATCH-1` | one-constructor match rejected; pair payload `match-payload-sort` |
| `frontend/f3*`, `frontend/g2*` | `IF-ARG-1`, `DECREASES-IF-GUARD-1`, `FALLBACK-ATTRIB-2` | `if` as an argument; `string-length` guard blamed as `if` or `string-code-at` |
| `frontend/f8*`, `frontend/g5*` | `CORE-GATE-LAMBDA-SKIP-1`, `PARSE-NEST-MSG-1` | core gate and no-post shells; paren mismatch in a `post`. The split is the int parameter, not lambda use: a function with no int-sorted parameter and no contract was skipped by the gate. `g5_str.llmll` (a string-only no-post shell) and `g5_callpre.llmll` (a string-only shell that breaks a callee pre) pass `--strict-verified-core` on `480a046c` and fail it after the fix, as does `g5b.llmll`'s `lam` (`test_aoc_batch3.py` CG1-CG3) |
| `frontend/g4/` | `UPPER-BINDER-1` | `g4.llmll`: an uppercase `let` binder passed `check` and failed `build` on `480a046c`; `g4_kinds.llmll`: an uppercase parameter, lambda, match, function and check binder. Both build after the fix (`test_aoc_batch3.py` UB1, UB2) |
| `verifier/i1*` | `DESCENT-SCC-1` | a measured shell calling another measured shell outside its cycle; `i1_descent_wrap` is the workaround. Added 2026-12-03: `_bad_inner`, `_outer_bad`, `_mutual_bad`, `_mutual_ok`, `_mutual_outside` (descent must still fail on a real cycle edge, and only there); `_hof_loop`, `_hof_loop_both`, `_hof_ok` (a function passed as a value closes a cycle) |
| `verifier/i3*` | `MAP-PUT-NEG-1`, `POST-SELF-EQ-1` | `-1` as a `map-put` value crashes the solver (`_pos` is the control); a post true for every input crashes it too. Added 2026-12-03: `_neg_get` (reads `-1` back), `_neg_bug` (a `-2` post, must be refuted) and `i3_neg_args` (`-1` under `-`, `*`, `if` and `pair`; only `pair` crashed). `i3_post_self_eq` verifies after the `POST-SELF-EQ-1` fix |
| `verifier/i4*` | `MAP-IF-1` | an `if` whose two branches are map variables falls back; one `map-put` branch proves |
| `verifier/i5*` | `REC-BOOL-LET-1` | a let-bound `map-has` result gives `W-FQ-FREEVAR` in a recursive shell; `_ctrl` is non-recursive and proves |
| `verifier/i7*`, `verifier/i8*` | `STRING-RESULT-FRAG-1` | `string-concat` and `int-to-string` bodies fall back with a length post |
| `verifier/i9*` | `PBT-CALLEE-PRE-1` | `and` in `llmll test`: skipped on v0.43.1, passes on `main` after the fix |
| `verifier/i10*` | `TABULATE-MAP-ARG-1` | `bytes-tabulate` with a map extra argument falls back; the generator's pre is unchecked |
| `verifier/pll_*` | `PAIR-LET-LIT-1` | a let of a pair literal or a pair variable, then projected; crashed the solver on `ec36e98d`; `_bug` twins are refuted |
| `verifier/bpl_*` | `BUILTIN-PRE-LET-1` | Day 4 I18: a let-bound `bytes-length` and a builtin's call-site pre; `bpl_get*` are controls; `bpl_vparam` names a parameter `v` |
| `verifier/rbl_*` | `REC-BOOL-LET-1` | a bug twin and a non-decreasing twin of `i5_rec_bool_let` |
| `verifier/dm_*` | `DECREASES-MSG-1` | Day 4 I13: a measure that can be negative under the pre, and one that does not decrease |
| `pbt/fm_*` | `PBT-FUEL-MSG-1` | Day 4 I19: a property 300 calls deep (skipped, names the limit), `fm_mixed` (false only on samples that reach the limit; passed on `ec36e98d`, skipped after) and a 50-deep control |
| `verifier/i24*` | `POST-SELF-EQ-1` | Day 5 I24: a post or callee pre that compares a term with itself (`(= k k)`, `(>= x x)`, a reflexive refinement) stopped the solver with `RHS without single conjunct` on `62cc7400`. After the fix the reflexive goals are decided, `bad-gt`, `bad-mix` and `bad-call` are refuted and `nd` stays ill-defined (`test_aoc_batch4.py` PS1-PS4) |
| `pbt/i25/` | `PBT-XMOD-CTOR-1` | Day 5 I25: `llmll test` skipped a property that reaches an imported constructor (`calls Append via score -> mk, which the test evaluator does not model`), exit 0, on `62cc7400`. After the fix `harness.llmll` passes 4 of 4 (one through an unexported type), `harness_bug.llmll` fails with a counterexample, and the built `core_main.llmll` prints `3 0` (`test_aoc_batch4.py` PX1-PX4) |
| `verifier/i21*` | `ARM-CALL-FREEVAR-1` | Day 5 I21: a call inside a `match` arm on a payload sum withdrew the body VC (`W-FQ-FREEVAR … naming bt_tag`) and assumed the post, exit 0, on `62cc7400`, wrong programs included. After the fix `i21_t2` verifies (and passes `--strict-verified-core`), and `bad`, `twoarm`, `badpost`, the `walk` descent and `pk-bad` are refuted (`test_aoc_batch4.py` AC1-AC6) |
| `verifier/adv4/` | `SCRUT-SHADOW-TAG-1`, `PAYLOAD-REFINE-GUARD-1` | AoC batch 4 soundness adversary, ADV-F1 and ADV-F2: false `verified` results on the batch-4 branch, the body-post forms (`f1_post*`, `f2_post`, `f2_result`) on v0.44.2 and v0.45.0 as well. F1: a `match` on a parameter a `let` shadows reused the parameter's tag, so the live inner arm was vacuous (`f1_*`, `xm/m3`; `f1_letlet` shadows a let name and was always refuted); after the fix each is refuted or falls back. F2: an empty payload type on one constructor made every constraint vacuous (`f2_*`); after the fix each is refuted (`test_aoc_batch4_adversary.py`) |
| `verifier/adv4/r2/` | `SCRUT-UNSEEDED-TAG-1`, `PAYLOAD-REFINE-GUARD-1` | AoC batch 4 soundness adversary, round 2, ADV2-G1: a `match` with a wildcard arm on a scrutinee with no seeded tag (a let-bound value, a call result, an alias of a parameter, nested lets of one name) took every constructor tag as 0, so the wildcard arm was vacuous and the function was reported verified, on v0.45.0 too (`g1_*`, `xm/main`; `g1_param_ok` is the parameter control and was always refuted). After the fix each is refuted or falls back. The `f2_*` files are PAYLOAD-REFINE-GUARD-1 probes; `f2_result_rev` and `f2_linked_leaf` kill two mutants the round-1 cells missed (`test_aoc_batch4_adversary_r2.py`) |
