> Reviewer's report, 2026-12-23, kept as written except that local paths were removed. The decisions are in [`../assessment-2026-12.md`](../assessment-2026-12.md); where the two differ, that page wins.

# Compiler assessment, v0.52.0 (fd49bbc2), 2026-12-23

Labels: **[M]** measured in this pass; **[R]** read from CHANGELOG, roadmap or loop reports; **[I]** inferred.

## 1. Defect trend

### Counting rule
One defect is one distinct root cause that (a) gave a wrong verdict or a clean headline/strict gate over an unchecked obligation, (b) was present in a tagged release, and (c) was fixed in v0.34.0 to v0.52.0. The release is the one that fixed it.
FV = false verified. FR = false refutation. DO = obligation dropped with a clean headline or gate. SC = stale proof reused.
Not counted: solver crashes, disclosed fallbacks, lost refutations, defects found and fixed on a branch, and two false `tested` records (PBT-CALLEE-PRE-1, PBT-FUEL-PASS-1).
When one CHANGELOG bullet covers several separately found sites, I count the sites (this affects v0.50.0). A count by bullet would give v0.50.0 6 or 7, not 9.

### Per release (releases not listed: 0)

| Release | FV | FR | DO | SC | Tags | Found by |
|---|---|---|---|---|---|---|
| 0.34.0 | | 1 | | | ABSTRACTION-VERDICT-1 | internal design witness |
| 0.36.0 | | 2 | | | CALLEE-POST-UNASSUMED-1, BYTES-SET-CLAUSE-LEN-1 | professor reviews |
| 0.37.0 | 1 | | | | CLAUSE-WELLDEF-1 | professor review |
| 0.37.1 | 3 | | | | FQ-NAME-COLLIDE-1, its `v` capture (also an FR), FQ-OUT-SPECIAL-1 | internal (origin not stated in what I read) |
| 0.40.1 | 1 | | | | BYTES-MAKE-ALIAS-1 | professor's witness |
| 0.43.0 | 1 | | | | clause `mod` over a parameter `mod` | internal, during DIV-VAR-1 |
| 0.44.0 | 1 | | | | AST-NAME-DOT-1 | adversary |
| 0.44.1 | 1 | 2 | | | cycle closed through a function value; DESCENT-SCC-1, BUILTIN-PRE-LET-1 | adversary; external (AoC) x2 |
| 0.44.2 | | | 2 | | CORE-GATE-LAMBDA-SKIP-1, NOPOST-CALLPRE-HEADLINE-1 | external x2 |
| 0.45.1 | 3 | | | | SCRUT-SHADOW-TAG-1, PAYLOAD-REFINE-GUARD-1, SCRUT-UNSEEDED-TAG-1 | adversary x3 |
| 0.45.2 | 1 | 1 | | | BV-NAME-RESERVE-1; SCRUT-UNLINKED-REFUTE-1 | adversary x2 |
| 0.46.0 | | | 6 | | STRICT-LETREC-1, SELFCALL-, MAIN-, XMOD-STRICT-, LAMBDA-CALLPRE, CALLPRE-HEADLINE-JSON-1 | adversary x4, internal plan x2 |
| 0.46.1 | | 2 | | | SCRUT-DEAD-ARM-PRE-1, SCRUT-SEEDED-ALIAS-1 | adversary x2 |
| 0.47.0 | 6 | 3 | | | uppercase binder, catch-all named as constructor, arm shadow, constructor `result`, solver sort name, n-arm payload; SCRUT-IMPORTED-TAG-1, SCRUT-CALL-ENUM-1, path-blind payload | external x2 (I35, I36/I42), adversary x7 |
| 0.47.1 | 1 | 1 | | | PAYLOAD-RETURN-CHECK-1; CALLRES-MATCH-PAYLOAD-1 | adversary; external (I49) |
| 0.48.0 | | 1 | | | STRLIT-LET-FACT-1 | adversary |
| 0.49.0 | 1 | | | | ENUM-MATCH-EXHAUST-1 | adversary |
| 0.50.0 | 8 | 1 | | | REFINED-PARAM-UNCHECKED-1, F1, F8-PARAM-MOD, JSON-BOOLOP, JSON-OP-UNARY, MAP-PARAM, RESPFACT (twins), H4; FIRST-PARAM | adversary x8, review x1 (H4) |
| 0.51.0 | 1 | | | | LAMBDA-BYTES-LEN-1 | design review |
| 0.52.0 | 1 | 2 | | 1 | PAYLOAD-REFL-DEPENDENT; parameter-predicate scope, unread payload fact; KEY-NAME-QUOTE | adversary x4 |
| **Total** | **30** | **16** | **8** | **1** | **55** | adversary 35, external 7, review 6, internal 7 |

Uncertain: the 0.44.1 FV. The stamp comment (`VerifiedCache.hs:448`) says stamp "11" could record it; working notes say the branch introduced it. My probe did not decide it.

### Trend

| Fixed in | FV | FR | DO | SC | All |
|---|---|---|---|---|---|
| 31 Oct to 15 Nov | 4 | 3 | 0 | 0 | 7 |
| 16 to 30 Nov | 2 | 0 | 0 | 0 | 2 |
| 1 to 8 Dec | 6 | 3 | 8 | 0 | 17 |
| 9 to 15 Dec | 8 | 7 | 0 | 0 | 15 |
| 16 to 23 Dec | 10 | 3 | 0 | 1 | 14 |

- 6 of the 17 releases before v0.44.0 fixed an escaped wrong verdict; 14 of the 15 since did (all but v0.45.0).
- The raw rate rose, then stayed flat at a high level. Total count is flat (17, 15, 14); false verified still rises (6, 8, 10).
- Adversary effort also rose in December, so the rise is not evidence that the compiler got worse [I]. It is evidence that the stock of old defects is not exhausted: in aoc-sound1, every full pass on steps 7 to 11 found a pre-existing HIGH or CRITICAL, step 12 found a new HIGH, and steps 13 and 14 found neither. The next run (name-resolve-1) found two more old false proofs.

### Introduced or old

- Shown to be introduced inside the window: BYTES-MAKE-ALIAS-1 (v0.40.0, about a day), SCRUT-UNLINKED-REFUTE-1 (v0.45.1), SELFCALL and JSON headline (v0.44.2), LAMBDA-BYTES-LEN-1 [M: warning on v0.48.0 and earlier, clean pass on v0.50.0; [R]: present from v0.49.0, about 6 days].
- The rest existed in at least one earlier release. **[M]** My witnesses for 11 of the 55 already misbehave on v0.43.0, the oldest binary I have: ENUM-MATCH-EXHAUST, PAYLOAD-RETURN-CHECK, REFINED-PARAM, F8 `mod`, PAYLOAD-REFL-DEPENDENT, constructor `result`, SCRUT-SHADOW-TAG, PAYLOAD-REFINE-GUARD, n-arm payload, NOPOST-CALLPRE headline, STRLIT-LET. The enum lowering dates from 2026-06-26 (`f1b3c450`), so that false proof stood for up to 5.5 months.
- Four of my own witnesses (uppercase, dead arm, unseeded tag, arm shadow) did not reproduce the old bug on old binaries. My shapes differ from the recorded ones; this is not evidence against the records.

### Root-cause classes

| Class | Count | Removed by structure? |
|---|---|---|
| A. A name read as text: capture, collision, spelling | 22 (20 FV/SC, 2 FR) | Partly |
| B. An implicit obligation or call edge that one path does not see | 12 | Yes, with one edge inventory |
| C. Facts about sums, tags and payloads: missing, unguarded or dropped | 11 (3 FV, 8 FR) | Partly |
| D. Builtin facts: partiality, lengths, literals | 5 | Partly (one table) |
| E. Call-result abstraction | 2 | Done (AbstractionVerdict) |
| F. Termination graph | 2 | Fixed at instance level |
| G. Solver file handling | 1 | Done (private file and constraint count) |

- **A.** Phase A of NAME-RESOLVE-1 covers names of builtins: 9 of the 22. The other 13 are user names against user names, internal names or solver names, which is Phase B (one identity per binder). The settled design defers Phase B because "no known bug needs it". That is true only because each was patched one at a time.
- **B.** Seven of the 12 were found one edge at a time: no-post caller, self, main, import, lambda, letrec, refined parameter. One list in which every call edge is proved, disclosed or refused would remove the class. NOPOST-BODY-VC-1 is part of it.
- **C.** The recurring mechanism is a fact dropped with no mark, so a correct function is refuted. PAYLOAD-FACT-DROP-1 is still open. `FixpointEmit.hs` replaces an untranslatable predicate with true (`fromMaybe FQTrue`) at 8 places (lines 1546, 2624, 3685, 8921, 9138, 9192, 9857, 9873); I did not audit which of them set a mark.

Module: `FixpointEmit.hs` is touched by 30 of the 46 fix commits I listed; next are Main.hs 9, TypeCheck.hs 7 and ParserJSON.hs 7 (VerifiedCache.hs 13 is stamps).

### Wrong today on v0.52.0
- **[M] false refutation:** `(let [[r (ok 5)]] (match r ...))` (SCRUT-RESULT-LET-1), refuted on every binary from v0.43.0.
- **[M] false refutation:** a payload fact through an `if`-let (PAYLOAD-FACT-DROP-1). v0.45.1 fell back; v0.46.1 and later refute.
- **[M] clean pass over an unverified wrong function:** an uninstantiated generic with a false post prints `SAFE` with a check mark (GENERIC-UNINST-HEADLINE-1).
- **[M] whole-file solver error:** a parameter named `data`.
- **[R] open route to a false proof:** LEAN-STMT-BIND-1. `--leanstral` never compares the checked theorem with the emitted one. Opt-in only.
- **[R]** SCRUT-RECURSIVE-REMATCH-1 (false refutation) and REPLAY-VC-BIND-1.

## 2. Structure

| File | Lines 31 Oct | Lines 23 Dec | Churn since 31 Oct (commits) |
|---|---|---|---|
| FixpointEmit.hs | 6642 | 12046 (+81%) | 9302 (81) |
| Main.hs | 3664 | 3986 | 793 (23) |
| TypeCheck.hs | 4840 | 5594 | 948 (24) |
| CodegenHs.hs | not measured | 4458 | 564 (14) |

FixpointEmit has 42% of all source churn (9302 of 22298 lines) and is in 81 of 144 source commits [M]. Three functions hold a third of it: `bodyToPredM` 1663 lines (line 7170), `emitFnConstraints` 1507 (2189), `emitFixpointWithCache` 854 (1200).

**Duplication with a measured cost**
- *Builtin meaning.* Written separately in the verifier, codegen, evaluator, type checker and guard classifier. JSON-OP-UNARY, FIRST-PARAM and H4 are defects of disagreement between two of these. Body and clause length facts are also written twice, and only cell BSL-9 keeps them equal (BUILTIN-REFINED-SIG-1).
- *Binding structure.* 20 modules match on `EMatch`. Pattern-variable collection exists separately in CodegenHs, Resolve, RespFact and Specialize; substitution or renaming in at least FixpointEmit, ObligationAssembly, RespFact, Contracts and TypeCheck. Class A lives here.
- *The NAME-RESOLVE bridge.* FixpointEmit resolves at its boundary and converts back through about 20 `legacy*` helpers (lines 11125 to 11335). The lint baseline still holds 208 builtin literals in FixpointEmit, 185 in Contracts and 138 in CodegenHs. This is a half-migrated state.

**Refactors with evidence:** (1) finish NAME-RESOLVE Phase A and decide Phase B; (2) one call-edge inventory; (3) "a dropped fact must mark the constraint" as a type, not a convention.
**Taste, not evidence:** splitting FixpointEmit by size alone. No counted defect was caused by file length. Split `bodyToPredM` only along the seams that (1) to (3) create.

## 3. Tests and CI

- **[M] 58 of 180 pytest files (533 cells) run in no CI step.** Method: the full log of run 51364978243; a file counts as run if any cell did not skip. All 58 are skipped in the no-compiler job and are absent from the compiler job. They include the end-to-end witnesses for FQ-NAME-COLLIDE-1, FQ-OUT-SPECIAL-1, CLAUSE-WELLDEF-1, ABSTRACTION-VERDICT-1, CALLEE-POST-UNASSUMED-1 and the v0.47.0 sort-name, constructor-`result` and payload fixes. The roadmap knows part of this (B2A-PIN-GAPS-1, B2B-ADV-RESIDUE-1), not the size. hspec covers some of the same rules; I did not measure how much. Local full pytest does run them.
- **Runtime.** Green main runs took 35 to 64 min from 3 to 15 November and 73 to 91 min since 20 December. In the last run C5 has 104 sequential steps in 80 min: ports and their differential covers 1654 s, solver/toolchain cells 1701 s, hspec 660 s. The doc-claim port alone is 819 s. All are in one job, so they can run in parallel.
- **Pins.** 106 "N passed" strings in the workflow, 98 commits to it since 31 October, 217 added lines with a pinned count. The pin caused the red main of 1 to 2 November (68 against 69 cells) and one more on 8 November.
- **Red main since 3 November: 7 runs.** 8 Nov: pinned count. 2 Dec: a counterexample value (`u=-9`) that differs on the CI solver. 8 Dec (v0.45.2): the timing example. 10 Dec x2: a test that expects one named schema error. 15 and 21 Dec: missing skip guards. All seven were test or harness faults; none was a compiler regression.
- **TIMING-TEST-FLAKE-1** was filed 23 December as "fails under load", low. It already failed the v0.45.2 release run on 8 December.
- **[M] The commands disagree.** Small programs on v0.52.0:

| Program | check | verify | test | build |
|---|---|---|---|---|
| unknown type `Zorp` | pass | clean SAFE | exit 0 | GHC error |
| constructor pattern of another type | warning | clean SAFE | exit 0 | GHC error |
| two `check` names that sanitise alike | pass | clean SAFE | exit 0 | GHC error |
| call to an unknown function | warning | error | exit 0 | error |
| another function is ill-typed | error | error | exit 0 | not run |

These match open rows UNKNOWN-TYPE-1, MATCH-PAT-TYPE-1, CHECK-PROP-NAME-1, UNKNOWN-FN-1 and TEST-TYPECHECK-1. A clean SAFE on a program that cannot build is the user-visible form.

## 4. Unfinished work

| Item | State | Cost if left |
|---|---|---|
| NAME-RESOLVE-1 A3, A4, D6 | Release 1 shipped | No known false proof. The evaluator still reads spellings, so `llmll test` can disagree with the built program; a parameter named `result` passes `check` and then loses its proof in `verify` [M]; two reading rules must be maintained |
| NAME-RESOLVE-1 A5 to A7 | Not planned in detail | The bridge stays; codegen keeps 138 spelling literals |
| NOPOST-BODY-VC-1 | Decided 20 Dec to ship before NAME-RESOLVE release 1 (D9); not shipped, still PLAN | Calls and `decreases` in a no-post function stay unproved, though disclosed |
| POST-CONJ-SPLIT-1, PAIR-REFINE-ENTRY-1, CTOR-DECL-GUARD-1 | Settled 4 Nov, not built | Designs go stale: POST-CONJ-SPLIT's version numbers are already wrong |
| contract-call (B12), verdict-promise (B3) | Settled in December | Blocks usability work, not soundness |
| `shell-call-pre-1/part2-walker` | Only unmerged branch; 2 commits, about 1000 lines, 1 Oct, parked | FixpointEmit has nearly doubled since. Treat it as a design reference; do not rebase it |

All other local and remote branches are fully merged. Two name-resolve worktrees and one detached one can be removed by their owner.

**Backlog.** Open rows went from 92 (31 Oct) to 210; G1 (soundness and disclosure) from 30 to 91 [M]. 91 of the 210 were filed in December. Filing outpaces closing.

## 5. Ranked actions

| # | Action | Size | Evidence | If not done |
|---|---|---|---|---|
| 1 | Run all solver cells in CI: replace per-step pins with one manifest and a "no unexpected skip" rule; split C5 into parallel jobs; fix the timing example | S to M | 533 cells never run; 7 of 7 red mains were harness faults; 80 min | A fixed false proof can return with CI green |
| 2 | Fix what is wrong today: SCRUT-RESULT-LET-1, PAYLOAD-FACT-DROP-1, GENERIC-UNINST-HEADLINE-1; make a dropped fact always leave a mark | M | reproduced on v0.52.0; class C, 11 defects | Correct programs refuted; wrong generic shown as SAFE |
| 3 | One call-edge inventory plus NOPOST-BODY-VC-1 | M to L | class B, 12 defects found edge by edge | The next edge is found the same way |
| 4 | NAME-RESOLVE release 2 (A3, A4, D6) | M | bridge in place; 185 + 68 literals in Contracts | Evaluator and codegen can drift |
| 5 | Decide Phase B now, and escape solver keywords | S to decide, L to build | 13 of 22 name defects are outside Phase A; `data` stops a file | More single patches |
| 6 | `check` refuses what `build` refuses; `test` runs `check` | M | table in section 3 | Clean SAFE on programs that do not build |
| 7 | Bind the Lean theorem, or disable `--leanstral` until then | S | LEAN-STMT-BIND-1 | An open route to a false `verified-lean` |
| 8 | Triage G1: merge rows by class, close or park the rest | S | 30 to 91 rows | Priorities stay unreadable |

Sizes are engineering judgement [I], not estimates from a plan.

## Verdict

**The next month should go to consolidation, aimed at soundness: actions 1 to 4, no new verifier features.** FixpointEmit grew 81% in eight weeks while the false-verified count per period kept rising, and two classes explain 34 of 55 defects.
Stop condition: two consecutive full adversary passes on unrelated changes that find no pre-existing HIGH or CRITICAL. Then return to features.

## Not covered
- hspec, pytest and rebuilds were not run, as instructed.
- v0.49.0 was not run: the only binary is not available to the reviewer, and neither implementation cost nor gate timing is reported.
- Ages before v0.43.0 rest on code dates, not on runs.
- Finder and age come from the project's own records. I did not re-derive them, and I did not read every closed row.
- I did not audit TrustReport, the LSP or the hub, and I did not look for new defects systematically.
- Another agent used the solver during my runs; verdicts were not at a resource limit.
