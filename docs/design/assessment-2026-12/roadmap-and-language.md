> Reviewer's report, 2026-12-23, kept as written except that local paths were removed. The decisions are in [`../assessment-2026-12.md`](../assessment-2026-12.md); where the two differ, that page wins.

# LLMLL portfolio review, 2026-12-23

Repo at `fd49bbc2` (v0.52.0). Nothing in the repo was changed. "Verified" means that I ran it on the 0.52.0 binary or counted it with a script. "Inferred" means my judgement. `A:n` is `docs/roadmap/active.md` line n.

## 0. The short answer

- The backlog is not converging. Since 1 October, 316 rows were filed and 154 left it, about 2 to 1.
- The verifier core works on real programs. All 24 AoC core modules (Days 5 to 12) pass `--strict-verified-core` on 0.52.0. All 36 full solutions fail it, and 260 of the 261 function-level causes are one cause: the function has no `post`. (Verified.)
- I found no false `verified` for a function's own post. I found correct ordinary programs that are refuted, hang or crash the solver, and a few green headlines that hide something. (Verified, on small witnesses.)
- The next work should be: correct programs that get a wrong answer, then B3, then B12. All of it is already filed, and B3 and B12 are already settled. New type-system work should wait.

## 1. Shape (verified)

Census: 210 rows, 209 live.

| Group | Live rows | PLAN | DECIDE | MEASURE | DOC |
|---|---|---|---|---|---|
| G1 verdict | 91 | 43 | 31 | 17 | 0 |
| G2 crash-freedom | 3 | 0 | 2 | 1 | 0 |
| G3 check, build, messages | 53 | 35 | 12 | 5 | 1 |
| G4 | 2 | 1 | 1 | 0 | 0 |
| G5 | 2 | 1 | 0 | 0 | 1 |
| G6 | 5 | 2 | 2 | 1 | 0 |
| G7 capability | 22 | 7 | 10 | 4 | 1 |
| G8 internal | 31 | 23 | 5 | 2 | 1 |
| **Total** | **209** | **112** | **63** | **30** | **4** |

Age by filing month: Aug 1, Sep 8, Oct 53, Nov 42, Dec 91, undated 14 (11 of them in G8). 21 rows are marked low.

| Month | Filed | Left | Open at end | Releases |
|---|---|---|---|---|
| Sep | 61 | 57 | 47 | not counted |
| Oct | 116 | 72 | 91 | 29 |
| Nov | 71 | 28 | 134 | 16 |
| Dec, to the 23rd | 129 | 54 | 209 | 14 |

Method: first-parent git history of the Active Items table. A row filed and closed between two first-parent commits is not counted, so both columns are low.

G3 is where messages and repair live. In November and December, 40 rows were filed there and 8 left. G1 had 122 filed and 61 left in the same time.

**Where the rows come from.** I searched each record for a source. Of 208 records matched, 77 cite an outside report or a program build, 37 cite only an adversary pass or an internal build run, and 94 cite neither. This is a text search and it is rough: some rows in the last group have program evidence in their proposal (CTOR-DECL-GUARD-1 is one). The direction is clear: much of the backlog is made by our own reviews.

## 2. Quality of the backlog

### Fixed on 0.52.0, or answered (verified on witnesses)

| Row | What I ran | Proposal |
|---|---|---|
| CTOR-DECL-GUARD-1 (A:419) | All three cases. Recursive sum, also mutual and wrapped: disclosed fallback `ctor-carrier-collapse`. Imported sum, plain and wrapped: verified; wrong twin refuted. `bytes[4]` field: verified; wrong twin refuted. No crash in any program I wrote from the proposal's shapes. | Close after its own eight witnesses run |
| CALLEE-PRE-CTOR-EQ-1 | Correct call verified, wrong call refuted | Close: the MEASURE question is answered |
| BYTES-WHOLE-EQ-1 | `same` now names `guard:whole-structure-eq`; the AoC `keep` case verifies | Close; keep FALLBACK-ASSUME-MSG-1 |
| MUL-DISTRIB-1 | Both triangular forms verify and a wrong one is refuted. The even/odd split still falls back | Narrow to the even/odd split |
| NOPOST-BODY-VC-1, symptom 2 | `down` is now refuted, but a contradictory "no descent obligation" warning is still printed | Correct the record |

PAYLOAD-MATCH-UNUSED-1 is **not** fixed: a simpler form passes, and the shape in the record still falls back.

### Stale markers (verified by reading)

- POST-CALL-XMOD-1 (A:373), STRICT-VERIFY-GATE-1 (A:775), CHECK-FRAGMENT-1 (A:1873) and SAME-FILE-DEF-1 (A:2289) say DECIDE. The B12 and B3 designs settled them.
- NAME-RESOLVE-1: the record header says DECIDE, the index says PLAN.
- `ROADMAP.md:23` says that no G2 item is open. Three are. It also lists shipped work as open, for example byte-level file I/O, path normalization, regex capture and PBT-QUAL-1.
- `ROADMAP.md:22` says that no open item has a demonstrated false SAFE. PAIR-REFINE-ENTRY-1 and GENERIC-UNINST-HEADLINE-1 give a green headline on a breach or an unchecked function, so the sentence needs a qualification.

### Duplicates and merges (inferred from the records)

- LET-PAT-HANG-1 (A:157) = VERIFY-DESTR-LET-HANG-1 (A:1171).
- UNPROVEN-ENTRY-1 = CONTRACTS-ENTRY-STRIP-1.
- PBT-NOREDUCE-PASS-1 + PBT-VACUITY-1 + CHECK-FIXED-1: one rule about what counts as a passed sample.
- PBT-REFINE-ARG-1 + PBT-CALLEE-POST-1. TEST-BUILD-SCOPE-1 + TEST-TYPECHECK-1.
- CONE-DEF-DIRECTION-1 + ABSTRACTION-CTRL-DEP-1 + ABSTRACTION-RESULT-LEN-1 residue + TABULATE-RESULT-LEN-1: one design record on the abstraction cone.
- REPLAY-CODEGEN-VERSION-1 + REPLAY-VC-BIND-1 + FIXPOINT-VERSION-1: one replay row.
- IMAGE-SOLVER-MEM-1 + TABULATE-GEN-COST-1.
- FFI-TIER2-1 is answered by FFI-KERNEL-1.
- B1-PIN-GAPS-1, B2A-PIN-GAPS-1, B2B-ADV-RESIDUE-1, B4-ADV-RESIDUE-1, B5-ADV-RESIDUE-1 and S1-ADV-RESIDUE-1: one checklist. First lift out the live defects named in section 3.

### Park: no program found behind them (inferred)

- **FFI and capability:** FFI-CONTRACT-1, FFI-UNINTERP-1, FFI-OPAQUE-1, FFI-NARROW-1, FFI-KERNEL-1, FFI-DETERM-GATE-1, FFI-SIG-TABLE-1, RESP-FACT-2, RESP-FACT-OBLIG-1, GENERICS-2, PLATFORM-1, BYTES-READ-RANGE-1, MUL-SLACK-1.
- **Exotic verifier shapes:** FQ-IF-NEST-1, FQ-QUAL-DUP-1, DISCLOSURE-BINDER-1, STR-PARAM-SORTENV-1, PAYLOAD-NESTED-RETURN-1, IFACE-LAWS-1, LEGACY-SHORTCIRCUIT-1, PBT-PRE-NESTED-1, SCRUT-RECURSIVE-REMATCH-1.
- **Internal instruments (G8):** DLTOJSON-PARTIAL-1, SPEC-LAYOUT-1, HOLE-KIND-PIN-1, SRC-CITE-DRIFT-1, RECORD-FRESH-1, FRONTMATTER-GATE-1, PATHLINT-UNREAD-1, CENSUS-PRE-1, CENSUS-POP-1, and the residues of NORM-CLAIM-1, TOOL-ORACLE-1 and SCHEMA-TRUTH-1.

That is 34 rows to park. With the merges it would remove about 50 rows from the active table without code. This does not fix any defect; it only makes the table readable.

## 3. What matters

### Live G1 defects in ordinary programs, ranked

All reproduced on 0.52.0 unless marked. Witnesses: the reviewer's temporary folder (not kept). The ranking is mine.

1. **A correct program is refuted.** PAYLOAD-FACT-DROP-1 (A:1293): a callee returns a `Result` with a refined payload and has no post; its correct caller is REFUTED. SCRUT-RESULT-LET-1 (A:1015): a `match` on a let-bound `(ok 5)`. An agent then "repairs" correct code.
2. **A bad call is not checked.** NOPOST-BODY-VC-1 (A:743): a function without a post calls `lt` with -5 against `pre a >= 0`. The result is `call-pre unchecked` and exit 0. WD-PRE-NOPOST-1 (A:493) is the same family. The headline is a warning, not green, so this is disclosed.
3. **Green on a breached type.** PAIR-REFINE-ENTRY-1 (A:463) and LIST-REFINE-ENTRY-1 (A:479): passing 9 where the component type says 0 to 3 gives ✅. The assumption is not used by the callee, so I did not get a false proof from it.
4. **`verify` hangs.** LET-PAT-HANG-1: a documented pair pattern in `let` did not finish in 60 s.
5. **The solver crashes and the whole file loses its verdict.**
   - a parameter named `data` (recorded only as evidence in NAME-RESOLVE-1; it needs its own row)
   - a bool map read in an `if` guard, and a function that returns a refined string (both inside S1-ADV-RESIDUE-1, A:1335)
   - an alias to a sum (ALIAS-SUM-SORT-1, A:433), a type name with a dash (FQ-TYPE-DASH-SORT-1, A:1157)
   - a `match` on a call of a function parameter (FNPARAM-RESULT-MATCH-1)
   - a nullary function with an uppercase name (NULLARY-UPPER-CALL-1; unusual style)
   - a name bound twice in one `let` at two types: `check` prints OK (LET-REBIND-TYPE-1)
6. **Green over an unchecked generic.** GENERIC-UNINST-HEADLINE-1 (A:25): a wrong generic that nobody calls gives ✅, also under the strict gate. It affects library authors.
7. **`--strict-verify` says 100% coverage with 0 verified.** STRICT-VERIFY-GATE-1 (A:775). The name misleads.
8. **`llmll test` counts empty evidence.** PBT-REFINE-ARG-1 (A:861) passes 50 to a 0 to 9 type. PBT-VACUITY-1 (A:313), PBT-NOREDUCE-PASS-1 (A:341) and CHECK-FIXED-1 (A:1071) count vacuous or constant properties as passed.

**Exotic, or safe but incomplete:** SCRUT-RECURSIVE-REMATCH-1, TRUST-IMPORT-DEPTH-1, WEAKNESS-CAPTURE-1, UNWRAP-OR-LEN-1, HEAD-OF-TAIL-CMP-1, RESULT-LET-SCRUT-LEN-1, FREEVAR-PARAM-1 and PAYLOAD-MATCH-UNUSED-1. The FFI, replay and qualifier rows were judged from their records only.

**G2:** PRE-FAIL-EXIT-1, DELEGATE-RUN-1 and RESULT-LIT-ARM-EXHAUST-1 were read, not run. None looks as common as items 1 to 5.

### G3 to G8 rows with the most effect on one-shot correctness

| Rows | Why |
|---|---|
| SAME-FILE-DEF-1 (A:2289) | One `def` cannot call another in the same file. Three of three AoC report agents had to work around it. Reproduced: one error per call site |
| UNKNOWN-FN-1 (A:1481), UNKNOWN-TYPE-1 (A:1467), MATCH-PAT-TYPE-1, LAMBDA-BODY-UNTYPED-1 | `check` prints OK on a program that is wrong. An unknown type passes `verify` too. Reproduced |
| HOLE-IF-POINTER-1 (A:1643), HOLE-BRANCH-TYPE-1 (A:1657), HOLE-CONTRACT-RENDER-1 | Reproduced: for a hole in a `then` branch, checkout gives no path condition, no expected type and no scope. A `match` contract arrives as a Haskell value, `EMatch (EVar "c") …`. This is the main path for swarm work |
| REFUTE-LOC-1 (A:1733), PARSE-NEST-MSG-1, TRUST-GAP-PRE-1 | They lengthen each repair. A refutation says "constraint #4" |
| MAP-IF-1 (A:1961), CALLEE-MAP-RET-SORT-1, TEST-FUEL-1 (A:2015) | They shaped the AoC programs: loops that build maps, and unrolled steps to fit 256 units of fuel |
| PATCH-LOCK-1 (A:1615) | Parallel hole filling. Read, not reproduced |

**Missing row.** The AoC team wrote a proposal for input contracts (`LLMLL-PROPOSAL-INPUT-CONTRACTS.md` in that project). No roadmap or design file mentions it. It says that the real wrong-answer risks came from shared assumptions about the input, which proofs and agreement tests did not catch. File one MEASURE row and triage it after B12.

## 4. Decisions for the user

| # | Question | Recommendation | What it blocks |
|---|---|---|---|
| 1 | Ship B3 before B12? Your settled order is B12, then B3. | Yes. "No post" is 260 of 261 fallback causes in the AoC solutions, and B3 closes the unchecked calls | The next two batches |
| 2 | Move rows with no program behind them to a parked list, and keep adversary leftovers in one checklist per batch? | Yes | Backlog growth |
| 3 | Hold indexed types from stage 1 on until POST-CALL-XMOD-1 ships and a three-arm test shows a benefit? Stage 0 ships alone. | Yes | The compiler loop's next slot |
| 4 | Should a contract-free `def` get a verification record with post `true`, so that another `def` can call it? (NO-CONTRACT-RECORD-1) | Yes, inside B3. An inferred post can wait | The B3 record format |
| 5 | Should `check` warn that a refinement inside a list or map element is not enforced? (LIST-REFINE-ENTRY-1) | Yes, warn only | The refinement batch |
| 6 | Should `llmll test` stop counting vacuous and constant samples, and fail a property below a minimum of real ones? | Yes | The test batch |
| 7 | Should `--contracts none` also remove `pre` checks, as the spec says? (CONTRACTS-NONE-1, A:1511) | Yes | The AoC speed complaint |

Not on the list: VERIFY-REFUTED-SIBLING-1 is a good change and blocks nothing. ABSTRACTION-CTRL-DEP-1 needs a professor review, not a yes or no.

## 5. Settled or drafted designs that have not shipped

| Order | Design | Demand evidence | Verdict |
|---|---|---|---|
| 1 | B3, verdict promise | AoC reports, and today's sweep | Ship |
| 2 | B12, contract calls | AoC feedback asks for user predicates in contracts; agents copy them inline | Ship |
| 3 | PAIR-REFINE-ENTRY-1 | Workaround in `examples/netpbm-swarm/types.llmll:35-44`; green on a breach | Ship |
| 4 | Indexed types, stage 0 | Hole defects reproduced today; useful without the types | Ship as hole fixes |
| 5 | NAME-RESOLVE-1 release 2 | Internal soundness work. The design's own measurements found no wrong verdict for lambda, `for-all` and `do` binders | Ship A3 with the test batch; A4 later |
| 6 | POST-CONJ-SPLIT-1 | 8 netpbm transforms | Ship after the above. Its version numbers are out of date |
| 7 | LIST-SLICE-1 | Netpbm, Y4M and AoC all wrote slices by hand | Ship when a capability slot is free |
| - | Indexed types, stage 1 and later | Requested by the user. The pilots showed no clear gain in pass rate or cost. One strength experiment was positive, and the review calls its claim too strong. Rev 2 is still a DRAFT | Hold for the test |
| - | CTOR-DECL-GUARD-1 | Its cases no longer crash | Do not build. Close |
| - | DECIMAL-1 | One CSV probe | Hold for a second user |
| - | FFI buffers (FFI-KERNEL-1), FFI-BYTES-1, BITWISE-WIDTH-1 | No named program waits | Shelve |
| - | Reflection | Shelved on 2026-12-19 | Keep shelved |
| - | Type classes | Rev 1 draft, unsettled | Keep closed |

## 6. Proposed order

Before the first theme: one documentation pass, no code. Close or narrow the rows in section 2, correct the markers, merge, park, and correct `ROADMAP.md`.

1. **Correct programs get a correct answer.** PAYLOAD-FACT-DROP-1, SCRUT-RESULT-LET-1, LET-PAT-HANG-1 (with its duplicate), ALIAS-SUM-SORT-1, FQ-TYPE-DASH-SORT-1, FNPARAM-RESULT-MATCH-1, LET-REBIND-TYPE-1, S1-ADV-RESIDUE-1 parts 2 and 3, and a new row for `data`. *Before 2:* B3 sends many more functions to the solver, so each false refutation or crash would hit more programs (inferred).
2. **B3, verdict promise.** NOPOST-BODY-VC-1, WD-PRE-NOPOST-1, STRICT-VERIFY-GATE-1, CHECK-FRAGMENT-1, SAME-FILE-DEF-1, plus NO-CONTRACT-RECORD-1 and GENERIC-UNINST-HEADLINE-1. *Before 3:* it closes unchecked calls and the main strict-gate blocker. Real causes hidden behind "no post", such as lambdas and folds, will then appear; the solutions will not all pass.
3. **B12, contract calls.** POST-CALL-XMOD-1. *Before 4:* it affects every contract that reuses a predicate, and input contracts and indexed types may need it.
4. **Refinements inside pairs and lists.** PAIR-REFINE-ENTRY-1, LIST-REFINE-ENTRY-1 (warning). *Before 5:* a green headline on a breached type is worse than a late error.
5. **`check` refuses what cannot build, and messages point at the code.** UNKNOWN-FN-1, UNKNOWN-TYPE-1, MATCH-PAT-TYPE-1, LAMBDA-BODY-UNTYPED-1, REFUTE-LOC-1, PARSE-NEST-MSG-1, TRUST-GAP-PRE-1. *Before 6:* every author meets these; only hole users meet the next.
6. **Hole briefs.** HOLE-IF-POINTER-1, HOLE-BRANCH-TYPE-1, HOLE-CONTRACT-RENDER-1, PATCH-LOCK-1. *Before 7:* a missing path condition misleads each filler; weak test evidence ranks below proof.
7. **Honest `llmll test`.** PBT-VACUITY-1, PBT-NOREDUCE-PASS-1, CHECK-FIXED-1, PBT-REFINE-ARG-1, TEST-BUILD-SCOPE-1, TEST-TYPECHECK-1, TEST-FUEL-1, with NAME-RESOLVE-1 A3. *Before 8:* it corrects evidence; the next adds reach.
8. **Loops that build maps.** MAP-IF-1, CALLEE-MAP-RET-SORT-1, then POST-CONJ-SPLIT-1.

I give no dates. Themes 1 to 3 are the commitment; 4 to 8 should be re-ranked after B12.

## 7. Stop doing

1. Filing one roadmap row for each adversary leftover or missing pin.
2. Putting new soundness batches or designs ahead of the settled usability order, unless there is a false `verified` in an ordinary program.
3. Starting type-system designs before a demand test.
4. Growing the FFI without a named program.
5. Leaving settled rows at DECIDE.
6. Keeping repo-instrument rows in the main table.
7. Letting `ROADMAP.md` drift. Check it at each release.

The adversary passes themselves should continue: they found the false proofs that v0.50.0 to v0.52.0 closed.

## 8. Not covered

- No `build` and no full test suite. Claims about generated code come from the records.
- The PLAN and DECIDE rows of G4 to G7 were mostly read as index lines, and about half of the G3 records in full. All G1 and G2 records were read.
- The AoC sweep ran `verify --strict-verified-core` only. The strict gate stops before the solver for the 36 solutions, so I do not know their plain verdicts.
- CTOR-DECL-GUARD-1: I wrote programs from the proposal's shapes and did not run its eight files.
- TABULATE-RESULT-LEN-1 was not measured (my witness was rejected), and RESULT-LIT-ARM-EXHAUST-1 was not built.
- llmll-raster was not read. netpbm, swarm and Y4M evidence comes from their notes and the records.
- Program frequency ("ordinary", "exotic") is my judgement, not a count.
