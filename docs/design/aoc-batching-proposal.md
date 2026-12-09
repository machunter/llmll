---
name: aoc-batching-proposal
title: "AoC batching: the open Advent of Code 2026 rows, grouped by shared fix"
status: "Rev 0b, DRAFT 2026-12-09. Order adjudicated by the user (usability first, section 4). Orders 1-4 (B4, B5, B12, B3) are SETTLED in their own design records (Rev 1, 2026-12-09). B6 and the decisions of B8a, B8b, B9, B10 and B11 are still open. Rev 0b places the seven Day 6-9 rows."
date: 2026-12-08
author: language-team
rows: "74 Active Items rows (table in section 1): rows filed from or evidenced by the external Advent of Code 2026 report (Days 1-9), by the PBT-CALLEE-PRE-1 and AoC batch 1-4 plans, or by the soundness-adversary passes of those batches and v0.45.2. Pulled in because they share a fix, not because of AoC: XMOD-CTOR-POST-1, LIST-LEN-AXIOM-1, ABSTRACTION-RESULT-LEN-1 (in the table), and PBT-VACUITY-1 (named in B8b only)."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

> **User decisions 2026-12-08.** Order: usability first (§4). Approved for B5: the §13.12 axiom set opens for length facts. B12: a contract-call cycle is a `check` error. B3: `W-DEF-FALLBACK` stays a warning until B4/B5 ship. B1 (decision-free) starts in the engineer track while the professor reviews B4, B5, B12 and B3.

> **Rev 0b (2026-12-09).** Status: B1 shipped in v0.46.0 and B2a in v0.46.1. B2b is running as a loop and takes three Day 6-9 rows (UPPER-BINDER-VERIFY-1, SCRUT-CALL-ENUM-1, DECREASES-LIT-COMPONENT-1). The user settled the four usability design records at Rev 1 on 2026-12-09, with the professor review ([`aoc-designs-review.md`](aoc-designs-review.md)) folded: [`if-term-proposal.md`](if-term-proposal.md) (B4), [`container-length-proposal.md`](container-length-proposal.md) (B5), [`contract-call-proposal.md`](contract-call-proposal.md) (B12) and [`verdict-promise-proposal.md`](verdict-promise-proposal.md) (B3). So the filler phase ends with B2b, and B4 is the next engineer batch, based on the B2b release commit. The other four Day 6-9 rows: CHECK-FIXED-1 and CHECK-PROP-NAME-1 join B8b, MUL-DISTRIB-1 joins B7, and BYTES-ARRAY-DOC-1 rides the next doc pass. Release grouping is unchanged: one batch, one release. B4 and B5 stay separate (risk 4).


# AoC batching: the open Advent of Code 2026 rows, grouped by shared fix

## Restatement

Since 2026-12-02 the AoC report and four adversary passes filed or extended about fifty Active Items rows. Batches 1-4 and v0.45.2 fixed them a few at a time, and each adversary pass filed new rows. This proposal groups the open rows by the compiler mechanism or the spec rule that a fix changes. It settles the open design questions per batch, not per row, and it gives a batch order: verdict soundness first, then the decisions that unblock the most rows, then messages.

## Context located

- `docs/compiler-team-roadmap.md`, Active Items G1, G3, G6, G7, G8: the row text quoted below, read at `33257cca`.
- `scripts/tests/fixtures/aoc2026/README.md`: the witness table, item ID to row.
- `~/llmll-worktrees/plans/aoc-loops-pairs/`, `aoc-batch2/`, `aoc-batch3/`, `aoc-batch4/`: the batch plans that filed the adversary rows.
- `LLMLL.md` §4.4.2 (run-time assertion modes), §4.4.5 (PBT evidence), §5.3.3 (scope), §5.3.4 (body-faithful VC, strict-core gate), §5.3.5 (matrix, the `EIf` row, the 4096-path cap), §8.5.1 (qualified access), §13.12 (`bytes-tabulate`).
- `compiler/src/LLMLL/FixpointIR.hs` `FQIte` and `GuardClassifier.reflectMinMaxAbs`: an `ite` term already exists for `min`/`max`/`abs` (MINMAX-FRAG-1). Batch B4 extends its use; it adds no new IR.
- `compiler/src/LLMLL/FixpointEmit.hs`, the 4096-path counters (`FallbackPathCap`), and `TrustReport.uncheckedCallPres`: the two modules most batches touch.
- **Spot checks on llmll 0.45.2 (= main minus TMPDIR-HONOUR-1), one run each:** `a6_bug` (ALIAS-TUPLE-RET-1) still `post-unassumed:app:step`; `f4_bug` (FREEVAR-PARAM-1) still `W-FQ-FREEVAR … naming s`; `a7_bug` (NOPOST-BODY-VC-1) still `W-DECREASES-UNDISCHARGED … (no-post)`; `f6b` (TRUST-GAP-PRE-1) still prints two `depends on dist which is asserted` drifts under `--trust-report`. No row in scope is fixed on main by accident.
- **Spec drift, already recorded in rows, restated because a batch closes it:** §5.3.5 marks `EIf` ✅ in the SMT-contract column (CONTRACT-IF-1 measures ❌); §4.4.2 says `--contracts none` removes every assertion (CONTRACTS-NONE-1 measures that every `pre` stays); §3.4.4 omits `first`/`second` from Σ_ref while they translate (ALIAS-WF-1); §5.3.3 admits let-bound put/get pipelines across calls (MAP-PUT-LET-1 measures fallback).

## Design proposal

### 1. Rows in scope

| Row | G | Marker | Plain restatement |
|---|---|---|---|
| STRICT-LETREC-1 | G1 | PLAN | `--strict-verified-core` passes a legacy `letrec`, which has no body VC. Critical. |
| XMOD-STRICT-CALLPRE-1 | G1 | PLAN | An imported no-post shell that breaks a callee `pre` passes the importer's strict gate. |
| MAIN-CALLPRE-1 | G1 | PLAN | A call in `def-main` that breaks a `pre` gets ✅ and passes the strict gate. |
| SELFCALL-HEADLINE-1 | G1 | PLAN | A self-call that breaks the function's own `pre` keeps ✅ in the headline. |
| LAMBDA-CALLPRE-STRICT-1 | G1 | MEASURE | A `pre`-carrying call inside a lambda passes the strict gate unchecked. |
| CALLPRE-HEADLINE-JSON-1 | G1 | PLAN | `--json` says `all_proved: true` where the text headline is ⚠️. |
| SCRUT-DEAD-ARM-PRE-1 | G1 | PLAN | A callee `pre` in an unreachable `match` arm on a let-bound value is refuted. False refutation. |
| SCRUT-SEEDED-ALIAS-1 | G1 | MEASURE | A let alias of a seeded sum parameter, matched again, is refuted. False refutation. |
| SCRUT-IF-FREEVAR-1 | G1 | PLAN | A `match` on a let-bound payload value inside one `if` branch withdraws the VC (`W-FQ-FREEVAR`). |
| FQ-CTOR-SYM-COLLIDE-1 | G1 | PLAN | Two constructor spellings that print as one `.fq` symbol stop the solver (fails closed). |
| XMOD-CTOR-POST-1 | G1 | PLAN | An imported sum has no `data` declaration in the importer's `.fq`; contracts and matches on it crash the solver. Pulled in: B2b's root. |
| SCRUT-IMPORTED-TAG-1 | G1 | PLAN | A `match` on a let-bound value of an imported sum is refuted on an unreachable arm. False refutation. |
| CALLEE-POST-CTOR-EQ-1 | G1 | DECIDE | A callee post `(= bt Oct)` over a payload sum is not assumed at the call site. |
| NOPOST-BODY-VC-1 | G1 | DECIDE | A function with no `post` gets no body VC, so its call-pres, its `decreases` and its core admission are lost. |
| STRICT-VERIFY-GATE-1 | G1 | DECIDE | `--strict-verify` exits 0 and prints 100% coverage when every post is assumed. |
| CHECK-FRAGMENT-1 | G3 | DECIDE | A `def` passes `check` and then falls back in `verify`. |
| SAME-FILE-DEF-1 | G6 | DECIDE | A `def` cannot call a same-file `def` until a `verify` run has recorded it. |
| SHELL-CALL-PRE-1 | G1 | MEASURE | Calls from a fallen-back shell prove nothing about callee pres (Part 2 parked). |
| IF-ARG-1 | G1 | PLAN | An `if` in argument position makes the whole `def` fall back. |
| PATH-CAP-TERM-1 | G1 | DECIDE | Over 4096 paths the body falls back and also loses its termination proof. |
| CONTRACT-IF-1 | G7 | DECIDE | An `if` inside a `pre` or `post` is outside the contract fragment. |
| MAP-IF-1 | G3 | DECIDE | An `if` that returns one of two maps (or bytes) falls back. |
| DECREASES-IF-GUARD-1 | G1 | MEASURE | A recursion guarded by a length `if` falls back, so its length measure never discharges. |
| LIST-TAIL-MATCH-1 | G1 | DECIDE | `list-tail`/`list-head` results carry no length fact, so list descent never discharges. |
| LIST-LEN-AXIOM-1 | G1 | DECIDE | Pulled in: the same length-fact channel for list builtins. |
| LIST-SLICE-1 | G7 | PLAN | `list-take`/`list-drop`/`list-split-at` with length facts (decided 2026-11-02). |
| STRING-RESULT-FRAG-1 | G3 | DECIDE | `string-concat` and `int-to-string` bodies fall back under a length post. |
| TABULATE-MAP-ARG-1 | G7 | DECIDE | `bytes-tabulate` with a map extra argument falls back; the generator `pre` goes unchecked. |
| MAP-PUT-LET-1 | G1 | MEASURE | A let-bound or argument-position `map-put`/`map-empty` falls back although §5.3.3 admits it. |
| CONE-DEF-DIRECTION-1 | G1 | DECIDE | A let-bound index used for a second slice read keeps the abstraction mark. |
| ABSTRACTION-CTRL-DEP-1 | G1 | DECIDE | A bug wrong for every value of an abstracted read is reported assumed when the read reaches an `if` guard. |
| ABSTRACTION-RESULT-LEN-1 | G1 | DECIDE | Pulled in: the same cone question at the return position. |
| FREEVAR-PARAM-1 | G1 | MEASURE | A wrong post is assumed when a parameter is missing from the constraint environment. |
| ALIAS-TUPLE-RET-1 | G1 | MEASURE | A refinement alias inside a tuple return makes the callee post unassumed. |
| VERIFY-DROPS-PBT-1 | G1 | DECIDE | `verify` removes recorded `tested` evidence; a property over a no-post subject records nothing. |
| VERIFY-REFUTED-SIBLING-1 | G1 | DECIDE | A refuted run reports every proved sibling `asserted` and writes no sidecar. |
| LEMMA-WEAKNESS-1 | G1 | DECIDE | The weakness check flags a lemma whose body is the claim; CDP skips proved recursive shells. |
| PBT-NOREDUCE-PASS-1 | G1 | DECIDE | Samples that do not reduce are discarded and the property still records `tested`. |
| PBT-CALLEE-POST-1 | G1 | DECIDE | `llmll test` does not check callee posts. |
| PBT-PRE-NESTED-1 | G1 | DECIDE | A `pre` that halts during evaluation discards the sample silently. |
| PBT-GEN-MAP-1 | G1 | PLAN | The PBT generator draws a `map[int,int]` parameter as the int `0`. |
| LEGACY-SHORTCIRCUIT-1 | G1 | DECIDE | The legacy evaluator does not short-circuit `and`/`or`/`=>`. |
| TEST-FUEL-1 | G3 | PLAN | The 256-call fuel limit of `llmll test` cannot be raised. |
| TEST-BUILD-SCOPE-1 | G3 | PLAN | `llmll test` runs properties of a closure that `check` rejects. |
| PBT-BLAME-RENDER-1 | G3 | PLAN | A blame counterexample prints bytes, maps or `Result` as raw AST. |
| CONTRACTS-NONE-1 | G3 | DECIDE | `--contracts none` keeps every `pre` check. |
| CONTRACTS-ENTRY-STRIP-1 | G3 | PLAN | `--contracts unproven` keeps a verified entry-module `post` check. |
| PERF-TEXT-1 | G8 | MEASURE | Built programs spend about 10 µs per sample on `String` and `Integer` plumbing. |
| UNKNOWN-FN-1 | G3 | PLAN | A call to an unknown function is a `check` warning and a `build` error. |
| CORE-SYNTAX-MSG-1 | G3 | PLAN | The non-core-syntax error names no construct and repeats per call site. |
| FALLBACK-ATTRIB-2 | G3 | PLAN | `Refused by:` names desugared terms, verified callees, or one cause of several. |
| PARSE-NEST-MSG-1 | G3 | PLAN | A missing paren is reported far from its cause. |
| TRUST-GAP-PRE-1 | G3 | PLAN | `check` and `verify` warn "asserted" for every callee `pre`, even with a verified post. |
| REFUTE-ONLY-TEXT-1 | G1 | PLAN | A refuted function also prints "post not proved" and "call unchecked". |
| JSON-ENVELOPE-1 | G3 | MEASURE | Some `--json` outputs disagree with the exit status. |
| INVALID-NAME-JSON-1 | G3 | PLAN | The `invalid-name` refusal differs between the two front ends. |
| AST-NAME-DOT-1 residue (1) | G3 | DECIDE | The JSON-AST schema accepts binder names that both readers refuse. |
| SPEC-PRE-RUNTIME-1 | G3 | DECIDE | `llmll spec` prints four pres that differ from the run-time stop condition. |
| REPL-EVAL-1 | G3 | PLAN | `llmll repl` only parses; its help does not say so. |
| GS-SUCCESS-VALUE-1 | G3 | DOC | The getting-started common mistakes omit "`Success` is a pattern, not a value". |
| FQ-DEBUG-SYMLINK-1 | G1 | PLAN | The default `.fq` debug copy is written through a plantable symlink and never cleaned up. |
| AND-NARY-1 | G7 | DECIDE | `and`/`or` take exactly two arguments; there is no `cond`. |
| AOC-HELPERS-1 | G7 | DECIDE | `string-join`, `string-index`, `list-all`, `list-nth-or` do not exist. |
| QUAL-CTOR-PAT-1 | G3 | DECIDE | A qualified constructor pattern `core.Append` fails `check`. |
| NEWTYPE-MATCH-1 | G3 | PLAN | A `match` over a one-constructor sum is rejected in a `def`. |
| ALIAS-WF-1 | G3 | MEASURE | The §3.4 alias well-formedness check does not run. |
| POST-CALL-XMOD-1 | G1 | DECIDE | A contract cannot name a verified user function. The report's largest cost. |
| UPPER-BINDER-VERIFY-1 | G1 | PLAN | An uppercase binder name prints as a constructor in the `.fq`: a false `verified` on a broken callee `pre`, or a solver stop. Day 6-9; B2b. |
| SCRUT-CALL-ENUM-1 | G1 | PLAN | A `match` directly on an enum call result is refuted, or fails descent, although the callee post pins the constructor. Day 6-9; B2b. |
| DECREASES-LIT-COMPONENT-1 | G1 | PLAN | A literal component in a `decreases` measure stops the solver. Day 6-9; B2b. |
| CHECK-FIXED-1 | G1 | DECIDE | A `check` that ignores its `for-all` variable runs once per sample, and a guard meant to run it once is vacuous. Day 6-9; B8b. |
| CHECK-PROP-NAME-1 | G3 | PLAN | Two `check` descriptions that sanitise to one name pass `check` and `test`, then fail `build` with a GHC duplicate. Day 6-9; B8b. |
| MUL-DISTRIB-1 | G7 | MEASURE | A post that is a linear multiple of the body's product (`2·result = k·(k-1)`) falls back as nonlinear. Day 6-9; B7. |
| BYTES-ARRAY-DOC-1 | G7 | DOC | The guide does not say that `bytes` work as a proved bounded table. Day 6-9; next doc pass. |

### 2. Batches

Each batch shares one module or one spec rule. "Soundness" names the worst wrong verdict the batch's rows show today, or the worst one a wrong fix could add.

**B1. Strict gate and call-pre holes.** Rows: STRICT-LETREC-1, XMOD-STRICT-CALLPRE-1, MAIN-CALLPRE-1, SELFCALL-HEADLINE-1, LAMBDA-CALLPRE-STRICT-1, CALLPRE-HEADLINE-JSON-1. Shared cause: the strict gate reads `erBodyFallback` and an imported contract level, and `uncheckedCallPres` builds its edge list from `normalizeDefStmt` with a `c /= f` filter. A function that is in neither emitter list, an imported no-post callee, a `def-main`, a self-call and a lambda call each escape one of those two readers. No decision is open: §5.3.4 already puts the transitive call graph under the gate (XMOD-STRICT-CALLPRE-1 says so). LAMBDA-CALLPRE-STRICT-1 is a MEASURE whose likely answer is "fail the gate", as the other four do. Soundness: the gate passes programs that stop at run time on a `pre` violation. No false `verified`, but the strict gate is the project's recommended CI gate. Size M. Three strict xfail cells already exist in `test_aoc_batch3_adversary.py`. `verify_json_version` 1.4.0 for the JSON row.

**B2a. Sum-tag facts, local sums.** Rows: SCRUT-DEAD-ARM-PRE-1, SCRUT-SEEDED-ALIAS-1, SCRUT-IF-FREEVAR-1, FQ-CTOR-SYM-COLLIDE-1. Shared cause: the `_bv_tagfact_N` bindings and payload arm links of SCRUT-UNLINKED-REFUTE-1 / SUM-VALUE-1 sit in the wrong constraint environments, and `fqCtorSym` is not injective. No decision is open. Soundness: two false refutations (dead arm, seeded alias), one withdrawn VC, one solver crash (fails closed). Size M. Each row names its witness and its must-fail twin.

**B2b. Imported sums.** Rows: XMOD-CTOR-POST-1 (pulled in), SCRUT-IMPORTED-TAG-1, CALLEE-POST-CTOR-EQ-1; Rev 0b adds UPPER-BINDER-VERIFY-1, SCRUT-CALL-ENUM-1 and DECREASES-LIT-COMPONENT-1 (Day 6-9, same `.fq` naming and tag-fact code). Shared cause: the importer's `.fq` declares no datatype for an imported sum, and a callee post `(= v Ctor)` over a payload sum keeps a data term at the call site. XMOD-CTOR-POST-1 is the root; SCRUT-IMPORTED-TAG-1's PLAN depends on it. Soundness: one false refutation (imported tag), solver crashes (fail closed), one lost assumption (fail safe). Size M. Depends on B2a only for shared test fixtures.

**B3. What a verdict promises.** Rows: NOPOST-BODY-VC-1, STRICT-VERIFY-GATE-1, CHECK-FRAGMENT-1, SAME-FILE-DEF-1; SHELL-CALL-PRE-1 narrows as a consequence. Shared question: which functions get a body VC, which flag is the gate, and when `check` speaks for `verify`. All AoC agents hit these, and each workaround (trivial posts, `def-shell` everywhere, `--strict-verify` read as a gate) lowered what was proved. Soundness: today wrong programs exit 0 under `--strict-verify` (assumed posts count as covered). A fix adds obligations; it can add refutations, so the census must show each new refutation is a real bug. Size M after the decisions.

**B4. `if` as a term.** Rows: IF-ARG-1, PATH-CAP-TERM-1, CONTRACT-IF-1, MAP-IF-1, DECREASES-IF-GUARD-1 (guard half). Shared rule: an `if` is translated by path enumeration at the body's top and refused everywhere else, although `FQIte` exists for `min`/`max`/`abs`. One rule for `if` in every term position covers all five rows and removes the path-cap pressure that the let-bound workaround creates. Soundness: a wrong `ite` sort or a missing well-definedness context per arm gives a false `verified`. The MUL-VAR-1 witnesses A5/AF3 and `a2_nest_bug` are must-fail cells. Size L. Professor review. Stamp raise.

**B5. Container length facts.** Rows: LIST-TAIL-MATCH-1, LIST-LEN-AXIOM-1 (pulled in), LIST-SLICE-1, STRING-RESULT-FRAG-1, TABULATE-MAP-ARG-1, MAP-PUT-LET-1, DECREASES-IF-GUARD-1 (descent half). Shared rule: which builtin results carry a length fact into Σ_auto, and through which channel (reflection or a sealed-builtin assumed post under TRUST-AXIOM). Recursion over lists and strings never discharges `decreases` today, so every agent rewrote list walks as index maps. Soundness: an axiom that is wrong for one input gives a false `verified`; each axiom needs a PBT parity cell. Size L. Professor review of the axiom set. Stamp raise.

**B6. Abstraction cone precision.** Rows: CONE-DEF-DIRECTION-1, ABSTRACTION-CTRL-DEP-1, ABSTRACTION-RESULT-LEN-1 (pulled in). Shared mechanism: `AbstractionCone.hs` and the CALL-RESULT-MARK-1 cone (byte-io Amendment Rev 2b). Precision only today: wrong programs are reported `abstraction-unsafe`, exit 0 except under `--strict-verified-core`. Soundness of the fix: a new `refuted` verdict must not rest on a value the abstraction cannot take. Size M. Professor review. Stamp raise.

**B7. Lost-fact measurements.** Rows: FREEVAR-PARAM-1, ALIAS-TUPLE-RET-1, SCRUT-SEEDED-ALIAS-1's MEASURE half, JSON-ENVELOPE-1, ALIAS-WF-1, PERF-TEXT-1, MUL-DISTRIB-1 (Rev 0b). These are MEASURE rows with no decision. One engineer sweep turns each into a PLAN or a DECIDE. Size S each. Runs any time, serially, under the gate scaling rule.

**B8a. Evidence records.** Rows: VERIFY-DROPS-PBT-1, VERIFY-REFUTED-SIBLING-1, LEMMA-WEAKNESS-1. Shared module: `TrustReport.hs` and the sidecar writer. Soundness: VERIFY-REFUTED-SIBLING-1 would write `verified` in a refuted run; a wrong constraint-id map gives a false `verified`. Size M.

**B8b. `llmll test` semantics.** Rows: PBT-NOREDUCE-PASS-1, PBT-VACUITY-1 (pulled in), PBT-CALLEE-POST-1, PBT-PRE-NESTED-1, PBT-GEN-MAP-1, LEGACY-SHORTCIRCUIT-1, TEST-FUEL-1, TEST-BUILD-SCOPE-1, PBT-BLAME-RENDER-1, CHECK-FIXED-1 and CHECK-PROP-NAME-1 (Rev 0b). Shared module: the evaluator and PBT driver in `Contracts.hs` / `PBT.hs`. Soundness (evidence): PBT-NOREDUCE-PASS-1 and PBT-GEN-MAP-1 record `tested` for vacuous runs today. Size M.

**B9. Run-time contract modes.** Rows: CONTRACTS-NONE-1, CONTRACTS-ENTRY-STRIP-1, PERF-TEXT-1 (follow-up after its B7 measure). Shared module: `Contracts.instrumentClosure` / `instrumentStatement`. No verdict changes; run-time behaviour only. CONTRACTS-ENTRY-STRIP-1's blocker, CLAUSE-WELLDEF-1, shipped in v0.37.0, so that row is ready. Size S.

**B10. Messages and repair distance.** Rows: UNKNOWN-FN-1, CORE-SYNTAX-MSG-1, FALLBACK-ATTRIB-2, PARSE-NEST-MSG-1, TRUST-GAP-PRE-1, REFUTE-ONLY-TEXT-1, INVALID-NAME-JSON-1, AST-NAME-DOT-1 residue (1), SPEC-PRE-RUNTIME-1, REPL-EVAL-1, GS-SUCCESS-VALUE-1, FQ-DEBUG-SYMLINK-1. No verdict changes. UNKNOWN-FN-1 is the exception in kind: it turns a warning into an error and removes the silent-pass path of AOC-HELPERS-1. FQ-DEBUG-SYMLINK-1 is security hygiene and rides here because it is small. Size M in total; rows are independent and can split.

**B11. Surface additions.** Rows: AND-NARY-1, AOC-HELPERS-1, QUAL-CTOR-PAT-1, NEWTYPE-MATCH-1. Shared rule: the scope policy for additions (a written soundness argument, the group rule for a second consumer). Size S to M.

**B12. Contracts that name user functions.** Row: POST-CALL-XMOD-1. Kept alone because it changes the contract fragment of §5.3.5 and needs its own design record. The report names it as its largest cost. Size L. Professor review. Stamp raise.

### 3. Decisions, with the recommended answer

Each answer is a recommendation for the user to accept, change or reject.

- **NOPOST-BODY-VC-1 (B3, §5.3.4).** Give a lambda-free function with no `post` a body VC with post `true`. Its call-site pres and its `decreases` are then checked. `--strict-verified-core` then admits it when that VC is body-faithful; `no-post` stops being a fallback cause. Fragment: unchanged, QF-LIA where the body is. This narrows SHELL-CALL-PRE-1 Part 2 to shells that fall back for another reason, and makes SELFCALL-HEADLINE-1 moot for no-post shells (not for others).
- **STRICT-VERIFY-GATE-1 (B3, §5.3.4, `verify --help`).** Keep `--strict-verify` a reporting flag with exit 0. Count an assumed post as not covered in `Effective coverage`. Change the help text to name `--strict-verified-core` as the gate. Reason: changing the exit of a reporting flag breaks scripts, and one gate is enough.
- **CHECK-FRAGMENT-1 (B3, §4.1, §5.3.3).** `check` runs the fragment classifier on each `def` and warns, naming the refused construct (shares the B10 attribution work). It does not error: the classifier's answer depends on sidecars of callees, and `check` must not depend on command history (see the next item).
- **SAME-FILE-DEF-1 (B3, §4.1, STRICT-SIBLING disposition).** The reopening trigger is met: three of three agents avoided the rule, and `check` passes or fails by command history. Admit a same-file `def` callee in the same run, verified in call-graph order inside one `verify`; `check` admits it by its syntactic core status, not by its sidecar. Professor review, because the STRICT-SIBLING disposition declined exactly this.
- **PATH-CAP-TERM-1, CONTRACT-IF-1, MAP-IF-1 (B4, §5.3.5).** One rule: an `if` whose condition is in Σ_auto and whose two arms translate at one sort translates to `FQIte` in every term position: argument, let RHS, contract clause, and at sorts `int`, `bool`, map and bytes. Each arm gets the CLAUSE-WELLDEF-1 context of its branch (the condition, or its negation). Path enumeration stays only for an `if` whose arms do not translate as terms. A let-bound `if` then joins paths, so the cap is rarely reached. Where it is still reached, §5.3.5 states that the `decreases` discharge is lost too. Fix the §5.3.5 `EIf` row when this ships.
- **LIST-TAIL-MATCH-1, LIST-LEN-AXIOM-1 (B5, §13, TRUST-AXIOM).** Carry length facts as sealed-builtin assumed posts, through the channel LIST-SLICE-1 already decided: `Success t` from `list-tail xs` gives `listLen t = listLen xs - 1`; `Error` gives `listLen xs = 0`; `list-head` gives `listLen xs >= 1` on `Success`. QF-LIA. Each fact gets a PBT parity cell and is disclosed as an axiom in the trust report.
- **STRING-RESULT-FRAG-1 (B5, §13).** Give `string-concat` the length-only reflection `strLen(concat a b) = strLen a + strLen b` and `int-to-string` the fact `strLen result >= 1`. Both QF-LIA. Reject the alternative (a gate exemption for generators reached only from `check` blocks): it would make the gate's answer depend on where a function is called from.
- **TABULATE-MAP-ARG-1 (B5, §13.12).** Admit map extra arguments. The generator's `pre` becomes a call-site obligation instantiated with the map term, as for `int`. §13.12 stays as written.
- **CONE-DEF-DIRECTION-1, ABSTRACTION-RESULT-LEN-1 (B6, byte-io Amendment Rev 2b).** A definition `r = t` of a fresh binder links only `t → r`, so a let-bound index stays outside the marked set D. Treat the return position by the same rule.
- **ABSTRACTION-CTRL-DEP-1 (B6).** Report `refuted` when the goal under a guard over a marked binder is UNSAFE in both polarities of the guard. The abstraction over-approximates the read, so "fails for every abstract value" implies "fails for the real value". This is the soundness argument the professor should check.
- **CALLEE-POST-CTOR-EQ-1 (B2b, §5.3.4).** A constructor equality over a payload-sum argument in a callee post is in the fragment, in the tag form `is$C(v)`. It is assumed at the call site when the caller's tag map seeds the argument (a constructor literal or a seeded parameter); otherwise it stays unassumed, as today.
- **VERIFY-DROPS-PBT-1 (B8a, §4.4.5).** The sidecar keeps both levels: `verified` and the `tested` record with its witnesses. A property over a no-post subject records `tested (no spec)` on the property, which does not raise the function's level. Print the no-slot diagnostic once per subject.
- **VERIFY-REFUTED-SIBLING-1 (B8a).** A refuted run keeps `verified` for a function none of whose constraint ids is in liquid-fixpoint's Unsafe list, excluding the refuted function and every transitive caller of it. The run writes a sidecar with the refuted function marked refuted, never as cached `verified`.
- **LEMMA-WEAKNESS-1 (B8a, weakness check).** No new `lemma` form. The weakness check does not report a "trivial implementation" that is alpha-equal to the function's own body: that implementation is the function. CDP includes proved recursive shells. Render the contract in LLMLL syntax.
- **PBT-NOREDUCE-PASS-1, PBT-VACUITY-1 (B8b, §4.4.5).** A sample that does not reduce is counted apart from `pre` discards. The property records `tested` only if the reduced samples reach the same floor that `pre` discards use; otherwise it is `skipped`, naming the unmodelled form.
- **PBT-CALLEE-POST-1 (B8b).** Measure with per-argument caching first. Check callee posts by default if the census slowdown stays under 1.3×; otherwise add an opt-in flag and record the mode in the evidence.
- **PBT-PRE-NESTED-1 (B8b).** Keep the discard and count it in the skip reason. A false failure is worse than a lost sample.
- **LEGACY-SHORTCIRCUIT-1 (B8b, §13.3).** Short-circuit in legacy mode too, matching §13.3 and the built program. Diff `DivergenceCheck` and `evalContract` output before and after.
- **CONTRACTS-NONE-1 (B9, §4.4.2).** `none` strips `pre` checks too, as the spec says. The code moves, not the spec.
- **AST-NAME-DOT-1 residue (B10, schema).** Add the patterns and raise the schema to 0.16.1. The readers already refuse these names, so no accepted program changes; it is a correction, not a shape change.
- **SPEC-PRE-RUNTIME-1 (B10, §13).** `llmll spec` prints both: the verifier obligation, labelled, and the run-time stop condition where it differs. The size limits of `bit-shl`, `bytes-make` and `bytes-tabulate` stay in §13 text, not in the `pre`.
- **AND-NARY-1 (B11, §12, §13.3).** Make `and`/`or` n-ary, desugared to the right-nested binary chain in both front ends, so the verifier sees no change. Add `cond` desugared to nested `if` after B4 ships, so that `cond` arms verify.
- **AOC-HELPERS-1 (B11).** Ship none of the four on this evidence. The harm was the silent warning, which UNKNOWN-FN-1 removes. Reopen a name when a second consumer appears.
- **QUAL-CTOR-PAT-1 (B11, §8.5.1).** §8.5.1 covers constructor patterns, so `core.Append` resolves in a pattern with `import` alone. An unqualified pattern of an imported constructor without `open` gets a warning now and an error one minor release later.
- **POST-CALL-XMOD-1 (B12, §5.3.5).** A contract may name a verified, body-faithful, terminating, lambda-free function whose post is an equation `result = e` with `e` in Σ_ref. The verifier unfolds the call to `e`. The callee's `pre` becomes a well-definedness obligation at the clause (CLAUSE-WELLDEF-1). No uninterpreted-function axioms in this revision.

### 4. Order

**User decision 2026-12-08: usability first.** The AoC agents must stop hitting the same walls, so the batches that remove the most frequent "falls back, nothing proved" and "rejected" causes go first. The Rev 0 order (wrong verdicts first) is superseded. The soundness batches are not dropped: B1 and B2a need no decision, so they fill the engineer's time while the language team and the professor settle the usability decisions, and they never delay a usability batch that is ready.

| Order | Batch | Rows | Size | Decisions first | Professor | Stamp raise | Why here |
|---|---|---|---|---|---|---|---|
| 1 | B4 `if` as a term | 5 | L | settled 2026-12-09 | yes | yes | the most frequent fallback cause in the report (`Refused by: if` on Days 1-5) |
| 2 | B5 container length facts | 7 | L | settled 2026-12-09 | yes (axiom set) | yes | list, string, bytes and map loops that cannot be proved or shown to terminate |
| 3 | B12 contracts naming user functions | 1 | L | settled 2026-12-09 | yes | yes | the report names it as its largest cost |
| 4 | B3 what a verdict promises | 4 (+1 narrowed) | M | settled 2026-12-09 | SAME-FILE-DEF-1 only | yes (new body VCs) | every agent hit it; SAME-FILE-DEF-1 makes `check` depend on command history |
| 5 | B10 messages | 12 | M | two | no | no | repair distance on the errors agents saw most |
| 6 | B11 surface additions | 4 | S-M | three | no | no | n-ary `and` (and `cond` after B4), qualified constructor patterns |
| 7 | B8b `llmll test` semantics | 11 | M | six | no | no (`pbt` tag raise instead, as gen4) | agents rely on `llmll test`; silent passes and skips |
| 8 | B6 abstraction cone | 3 | M | all three | yes | yes | |
| 9 | B8a evidence records | 3 | M | all three | no | yes for VERIFY-REFUTED-SIBLING-1 | |
| 10 | B9 run-time contract modes | 3 | S | CONTRACTS-NONE-1 | no | no | |
| fill | B1 strict gate and call-pre holes | 6 | M | none | no | yes | shipped v0.46.0 |
| fill | B2a sum-tag facts, local | 4 | M | none | no | yes | shipped v0.46.1 |
| fill | B2b imported sums | 6 | M | CALLEE-POST-CTOR-EQ-1 | no | yes | running 2026-12-09; last filler batch |
| any | B7 measurements | 7 | S each | none | no | no | between batches |

**Parallel tracks.** One design pass settles the decisions of B4, B5, B12 and B3 (the professor reviews B4, B5, B12 and SAME-FILE-DEF-1 together), then B10 and B11. While that runs, the engineer ships B1 then B2a. Gates stay serial (gate scaling rule): one batch's gates at a time.

**Dependencies.** B2b needs XMOD-CTOR-POST-1 before SCRUT-IMPORTED-TAG-1. B4 before AND-NARY-1's `cond`. B4 and B5 together close DECREASES-IF-GUARD-1. B3's NOPOST-BODY-VC-1 before a re-measure of SHELL-CALL-PRE-1. B10's attribution work (FALLBACK-ATTRIB-2) before CHECK-FRAGMENT-1's warning text. PERF-TEXT-1's measure (B7) before its B9 follow-up. B12 builds on B4 (an unfolded callee body may contain an `if`).

### 5. Duplicates, merges and close candidates

- **MAP-IF-1** is the map/bytes-sort case of the B4 rule. Merge into the B4 decision record; keep the row as a cell.
- **DECREASES-IF-GUARD-1** has no fix of its own: its guard half is B4 and its descent half is B5. Close it when both ship, citing them.
- **PATH-CAP-TERM-1** loses most of its cause under B4. What remains is one §5.3.5 sentence about the lost `decreases` discharge.
- **LIST-LEN-AXIOM-1** and **LIST-TAIL-MATCH-1** are one decision. Settle them together.
- **CONE-DEF-DIRECTION-1**, **ABSTRACTION-RESULT-LEN-1** and **ABSTRACTION-CTRL-DEP-1** are one cone record.
- **PBT-NOREDUCE-PASS-1** and **PBT-VACUITY-1** are one rule.
- **SHELL-CALL-PRE-1** narrows under NOPOST-BODY-VC-1; re-measure, do not close.
- **SELFCALL-HEADLINE-1** is moot for no-post shells after NOPOST-BODY-VC-1, but not for shells that fall back for another cause. Ship it in B1 anyway: it is small and B3 is later.
- **AOC-HELPERS-1**: recommend closing as "declined on one consumer" once UNKNOWN-FN-1 ships.
- **CONTRACTS-ENTRY-STRIP-1**: its "ships after CLAUSE-WELLDEF-1" gate is met (v0.37.0). The row text is out of date on this point.
- **GS-SUCCESS-VALUE-1**: `docs/getting-started.md` §4.20 already says `Success`/`Error` are patterns; only the common-mistakes entry is missing. A one-line doc fix; fold into the next doc pass.
- **No row is fixed on main by accident.** Four witnesses reproduce on 0.45.2 (see Context located).

## Edge cases and degenerate inputs

1. **A no-post function whose body VC now refutes a call-pre (B3).** Input: `(def-shell bad [p: int] -> int (need (- 0 p)))` with `need` requiring `n >= 0`. Today: ⚠️ `call-pre unchecked`. After NOPOST-BODY-VC-1: refuted, exit 1. Channel: contract. This is a positive witness for the new obligation; the census must list every such new refutation and confirm each is a real `pre` violation (`scripts/tests/fixtures/aoc2026/verifier/g6*`).
2. **An `if` arm that is ill-defined under the other arm's condition (B4).** Input: `(post (>= (if (> d 0) (/ x d) 0) 0))`. Expected: the `/` well-definedness obligation is emitted under `d > 0` only, so the clause is well-defined. Channel: contract (CLAUSE-WELLDEF-1). Without the per-arm context the clause would be ill-defined everywhere, which is a false `ill-defined` verdict.
3. **Both polarities UNSAFE but the abstraction is empty (B6).** Input: a marked read whose call-site `pre` is unsatisfiable. Expected: the function is already refuted or vacuous on the `pre`; the new rule must not report `refuted` on a path no run reaches. Channel: contract; the rule requires the `pre` to be satisfiable (the existing vacuity canary).
4. **`list-tail` on an empty list (B5).** Input: `(match (list-tail []) ((Success t) …) ((Error e) …))`. Expected: the `Success` arm is dead (`listLen [] = 0` contradicts `listLen t = -1 ≥ 0`), the `Error` arm carries `listLen xs = 0`. Channel: contract; must-fail cell: a post that claims the `Success` arm runs.
5. **A refuted run with a caller of the refuted function (B8a).** Input: `bad` refuted, `top` calls `bad`, `good` independent. Expected: `good` keeps `verified`, `top` is not cached as `verified` (it is in `refutedClosure`). Channel: trust.

## Verification mapping

- B1, B2a, B2b: no new obligation kinds; existing call-pre, tag and payload constraints move to the correct environments. QF-LIA plus the existing datatype theory. Contract channel.
- B3: one new body VC per lambda-free no-post function, with post `true`; its call-pre and descent obligations are QF-LIA where the body is (§5.3.3).
- B4: `FQIte` at sorts int, bool, map, bytes. QF-LIA plus the array theory already used for maps. A product in an arm stays in the MUL-VAR-1 class (b).
- B5: length axioms are linear equalities and inequalities over `listLen`/`strLen`. QF-LIA, trust channel disclosure as sealed-builtin axioms.
- B6: no new obligation; a second polarity query per guarded goal. QF-LIA.
- B12: unfolding gives a QF-LIA term when the callee's `e` is in Σ_ref; the callee `pre` is a well-definedness obligation, QF-LIA. A callee whose post is not an equation stays refused (no Lean route).
- B8, B9, B10, B11: no solver obligations.

## Affected surface

- `compiler/src/LLMLL/TrustReport.hs` (`uncheckedCallPres`, the strict gate, sidecar writer): B1, B3, B8a.
- `compiler/src/LLMLL/FixpointEmit.hs` (tag facts, `fqCtorSym`, imported `data` declarations, `if` translation, path counters, `translateCallArg`): B2a, B2b, B3, B4, B5.
- `compiler/src/LLMLL/GuardClassifier.hs`, `AbstractionCone.hs`: B4, B6.
- `compiler/src/LLMLL/Contracts.hs`, `PBT.hs`: B8b, B9.
- `compiler/src/LLMLL/TypeCheck.hs`, `Parser.hs`, `ParserJSON.hs`: B10, B11.
- `LLMLL.md` §4.1, §4.4.2, §4.4.5, §5.3.3, §5.3.4, §5.3.5, §8.5.1, §13, §13.3, §13.12: doc-lead promotes each settled answer after its batch ships.
- `docs/llmll-ast.schema.json`: B10 (0.16.1), B11 (`and`/`or` arity, `cond` node if added).
- Additions with an owed soundness argument: `cond` (B11, desugaring only), the length axioms (B5), contract unfolding (B12).

## Risks and open questions

1. **New refutations from B3 on the corpus.** Verification-ergonomics. Body VCs for no-post functions will refute real `pre` violations in `tools/` and `examples/`. Complicates: the census must classify each before release.
2. **B4 per-arm well-definedness.** Soundness. A wrong context gives a false `verified` or a false `ill-defined`. Blocks B4 until the professor review and the must-fail cells.
3. **B5 axioms are trusted.** Soundness. A wrong axiom proves a false post. Each needs a PBT parity cell; the professor reviews the set.
4. **Batch size against adversary rounds.** Scope. Batches 3 and 4 each needed two or three adversary rounds. Larger batches give larger rounds. Recommendation: one adversary pass per batch, at the final step, per the gate scaling rule.
5. **Row text out of date.** Spec-drift. CONTRACTS-ENTRY-STRIP-1 and the §5.3.5 `EIf` row describe states that no longer hold. Only matters at doc-pass time.

## Open questions for the professor

1. **B6:** Is "UNSAFE in both polarities of a guard over an over-approximated read" a sound refutation criterion when the read is also used in the goal, not only in the guard? The answer decides whether the rule covers ABSTRACTION-CTRL-DEP-1's witness only or every marked goal.
2. **B4 with B3:** When an `if` is a term in a `decreases` measure or a recursive-call argument, does the descent obligation need the branch condition as a hypothesis, or is the `ite` term enough? The answer decides whether IF-ARG-1's recursive form needs path splitting at call sites.
