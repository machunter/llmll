---
title: "LAMBDA-BYTES-LEN-1: implementation plan"
status: "Rev 0a, APPROVED 2026-12-20 (user). Rev 0a corrects three expected results found during step 1; see Amendment."
roadmap: LAMBDA-BYTES-LEN-1 (G1 PLAN)
base: main at 72c1b7b3 (v0.50.0)
---

# LAMBDA-BYTES-LEN-1: implementation plan

## Restatement

An unannotated lambda parameter has the type `TCustom "_"`. The type checker lets that type meet a `bytes[32]` parameter. The verifier does not check calls inside a lambda body. So `verify` prints `✅ SAFE` for a call that passes a `bytes[16]` where `bytes[32]` is required. The fix gives the lambda parameter its real type from the call, and adds a second check where an untyped value meets a `bytes[n]` or `map[k,bool]` type.

## Context located

1. `docs/roadmap/active.md` row `LAMBDA-BYTES-LEN-1`: the filed row and its "both halves" next action.
2. `docs/design/indexed-types-review-2.md` K1, K2: the finding, witnesses `b4_list`, `b9_run`, `b12_ret`.
3. `docs/design/finding-arg-position-false-safe.md`: the earlier false proof of the same family (SAFE-ARG / WILD-ASSUME).
4. `compiler/src/LLMLL/TypeCheck.hs:3855-3857`: `inferExpr (ELambda ...)` synthesizes; the parameter stays `TCustom "_"`.
5. `compiler/src/LLMLL/TypeCheck.hs:3726-3770`: the non-generic call path. Each argument is synthesized with `inferExpr`, then `structuralUnify`.
6. `compiler/src/LLMLL/TypeCheck.hs:4962-4974`: `checkLambdaAgainst`. It already gives an unannotated parameter the expected type, but only at generic calls (`inferGenericApp`, `:4748`).
7. `compiler/src/LLMLL/TypeCheck.hs:5097-5116`: the `structuralUnify` seam for a bare `TVar` wildcard. It uses `wildAssumeRejects`.
8. `compiler/src/LLMLL/TypeCheck.hs:5153-5156`: `(TCustom "_", _)` and `(_, TCustom "_")` pass with no check.
9. `compiler/src/LLMLL/TypeCheck.hs:5209-5213`: the same two arms in `compatibleWith`, and the guarded `TVar` arm above them.
10. `compiler/src/LLMLL/TypeAdmissibility.hs:703-736`: `admits` (map[k,bool], a soundness gate) and `wildAssumeRejects` (adds every byte type).
11. `compiler/src/LLMLL/TypeAdmissibility.hs:647-660`: `bytesLenOf` (sized only) and `isBytesTy` (sized and unsized).
12. `compiler/src/LLMLL/FixpointEmit.hs:10498-10502`, `:10657-10661`: `bytesLenParamPre` and `bytesLenRetPost`. Only a top-level `bytes[n]` earns a length.
13. `compiler/src/LLMLL/TrustReport.hs:1418-1432`: `implicitParamPre` leaves out the length "because the type checker enforces the size at every call".
14. `compiler/src/LLMLL/TypeCheck.hs:150-161`, `:506`: builtins that take a function: `list-map`, `list-filter`, `list-fold`, `list-sort-by`, `bytes-tabulate`.
15. `compiler/src/LLMLL/VerifiedCache.hs:528`: `checkerSoundnessVersion = "20"`.

**Comment drift (a finding).** Three comments state a guarantee that does not hold for a call in a lambda body. `TypeAdmissibility.hs:715-721` and `TypeCheck.hs:5105-5111` say that the length hop "is refuted downstream". `TrustReport.hs:1429-1430` says that the type checker enforces the size at every call. Step 2 corrects all three.

## Measurements before the fix (v0.50.0, `/Volumes/MindExt/tmp/ix50/llmll50`)

Probe files: `experiments/value-types-1/indexed/lbl/` (`p*`) and `experiments/value-types-1/indexed/review2/` (`b*`). All use `cell [n i]` with `pre (< i n)` and `mid [b: bytes[32]]` that calls `(cell (bytes-length b) 31)`.

| File | Shape | `verify` today |
|---|---|---|
| `b4_list` | `(list-map xs (fn [x] (mid x)))`, `xs: list[bytes[16]]` | `✅ SAFE` (false) |
| `p17_let` | `(fn [x] (let [(y x)] (mid y)))` | `✅ SAFE` (false) |
| `p18_if` | `(fn [x] (mid (if (> 1 0) x z)))`, `z: bytes[16]` | `✅ SAFE` (false) |
| `p19_fst` | `ps: list[(bytes[16], int)]`, `(fn [p] (mid (first p)))` | `✅ SAFE` (false) |
| `p21_filter` | `(list-filter xs (fn [x] (> (mid x) 0)))` | `✅ SAFE` (false) |
| `p22_head` | `(fn [x] (mid (unwrap-or (list-head (list-prepend x (list-empty))) x)))` | `✅ SAFE` (false) |
| `p23_pairlam` | two `list-map`s, the second over pairs made by the first | `✅ SAFE` (false) |
| `b9_run` | `b4_list` in a program | partial (`out` assumed); the build stops with `Precondition violated in cell` |
| `b12_ret` | `mk` returns `bytes[32]` through `(fn [x] x)` | partial, `mk` assumed (disclosed, not false) |
| `b11_named`, `p24_namedfst` | a `def-shell` with an untyped parameter `[c]` | partial, the function is assumed (W-FQ-FREEVAR); GHC refuses the build |
| `p16_fnval` | `(list-map xs mid)` | refused: `type mismatch in 'list-map'` |
| `b15_annot` | `(fn [x: bytes[16]] (mid x))` | refused: `type mismatch in 'mid': expected bytes[32], got bytes[16]` |
| `b10_ctl` | `bytes[32]` data | partial (`out` assumed); runs correctly |

So the false proof is not one path. A lambda parameter of type `_` passes through `let`, `if`, `first`, `unwrap-or` and a second lambda. A fix at the `bytes[n]` seam alone does not cover `p19_fst`. There, `(first p)` gives a type variable, not `_`.

Corpus exposure: 23 of 1539 tracked `.llmll` files have an unannotated lambda parameter. One of them also mentions `bytes[` (`scripts/tests/fixtures/pbt_callee_pre_1/kill_battery.llmll`).

## Plan summary

Step 1 types the lambda argument of a builtin or non-generic call against the expected function type. It uses the existing `checkLambdaAgainst`. An unannotated parameter then takes the element type that the earlier arguments fixed. All seven false `✅` above become the error that `b15_annot` gives today. Step 2 adds a check where `TCustom "_"` meets a top-level `bytes[n]` or a `map[k,bool]` at the two seams. This covers an untyped `def-shell` parameter and any lambda that step 1 cannot type. It also corrects the three comments and increases `checker_soundness_version` to `"21"`. The cost is a small type-checker change, no verifier change, and no solver time.

**Deviation from the roadmap row (needs approval).** The row asks also for half (b): put the `bytes[n]` length into `implicitParamPre`, so the edge `h -> mid` is `call-pre unchecked`. This plan does not do (b). After step 1 and step 2, the type checker again enforces the length at every call that reaches a sized parameter. Half (b) would then add an `unchecked` report for a fact that the type checker already proves. Every fallback caller of a `bytes[n]` function would get such a report. Half (b) belongs to stage 3a of `docs/design/indexed-types-proposal.md`, where the emitter exports one shared list of assumed facts. Approving this plan approves that move.

## Affected surface

Entry point to output:

- `compiler/src/LLMLL/TypeCheck.hs:3741-3770` (non-generic `EApp` fold): a lambda argument is checked, not synthesized, when its expected type is ready (step 1).
- `compiler/src/LLMLL/TypeCheck.hs:4962-4974` (`checkLambdaAgainst`): reused unchanged. Its header comment says that it runs only at generic calls; update it (step 1).
- `compiler/src/LLMLL/TypeCheck.hs:4746-4747` (comment "Lambdas at builtin and non-generic calls keep the synthesis path"): becomes incorrect; update it (step 1).
- `compiler/src/LLMLL/TypeAdmissibility.hs:735` area: new predicate `untypedRejects am t = admits am t || isJust (bytesLenOf am t)`, exported (step 2).
- `compiler/src/LLMLL/TypeCheck.hs:5155-5156` (`structuralUnify` arms for `TCustom "_"`): guard the actual side with `untypedRejects` (step 2).
- `compiler/src/LLMLL/TypeCheck.hs:5212-5213` (`compatibleWith` arms for `TCustom "_"`): guard the actual side the same way (step 2).
- `compiler/src/LLMLL/TypeCheck.hs` near `tcWildAssumeError` (`:990`): new `tcUntypedParamError`, kind `type-mismatch`, text below (step 2).
- Comments: `TypeAdmissibility.hs:715-721`, `TypeCheck.hs:5105-5111`, `TrustReport.hs:1429-1430` (step 2).
- `compiler/src/LLMLL/VerifiedCache.hs:528`: `"20"` to `"21"`, with every pin (step 2).
- `compiler/test/Spec.hs`: a new `describe` block near the WILD-ASSUME block (`:2615`) (steps 1 and 2).
- `scripts/tests/test_lambda_bytes_len_1.py` and `scripts/tests/fixtures/lambda_bytes_len_1/` (steps 1 and 2).
- `.github/workflows/version-gate.yml`: a pinned step for the new pytest file (step 2).
- `docs/llmll-ast.schema.json`: no change. No node shape changes.
- `LLMLL.md`, `CHANGELOG.md`, `docs/getting-started.md`, roadmap: documentation-lead, after the merge.

## Verification impact

- **Solver time:** none. No `.fq` changes. Step 1 and step 2 refuse programs at `check`.
- **New obligations:** none.
- **Trust model:** a sidecar stamped `"20"` is revalidated (`checker_soundness_version` `"21"`). A cached `✅` for a program such as `b4_list` then fails at `check`.
- **Fragment:** unchanged (QF-LIA).
- **Strict-verified-core:** no function newly falls back. A program that this fix refuses no longer reaches `verify`.
- **What still is not checked:** a call in a lambda body still proves nothing about an explicit `pre` of the callee. That is disclosed today as `call-pre unchecked` (FN-PARAM-UF-1). This plan does not change it.

## Performance budget

- GHC build: two modules change (`TypeCheck.hs`, `TypeAdmissibility.hs`), and `VerifiedCache.hs` for the stamp. Most of the library recompiles, as for any `TypeCheck.hs` change.
- `check` time: no measurable change. `checkLambdaAgainst` does the work that `inferExpr` did.
- hspec: about 20 new examples, under one second.
- pytest: one new file, about 16 cells. Each cell runs `check` or `verify` on a small file: about 30 s in all.
- ProofCache and VerifiedCache: one revalidation of every cached sidecar, from the stamp.

## Contract plan

This change lands nothing in the provable fragment. It is a type-checker change in Haskell, and the compiler is not written in LLMLL.

## Test plan

- Baseline: run `stack test` and `python -m pytest scripts/tests/` on 72c1b7b3 in the worktree. The v0.50.0 CHANGELOG gives hspec 3915 and pytest 2953 passed, 39 skipped. Use the measured numbers.
- Fixtures: copy `b4_list`, `b9_run`, `b10_ctl`, `b11_named`, `b12_ret`, `b13_retctl`, `b15_annot` from `experiments/value-types-1/indexed/review2/` and `p16`-`p19`, `p21`-`p24` from `experiments/value-types-1/indexed/lbl/` into `scripts/tests/fixtures/lambda_bytes_len_1/`. Add `p25_ret`, `p26_map`, `p27_ok`, `p28_fold`, `p29_sortby` and `p30_tab` (defined in the step contracts).
- hspec: one `describe "LAMBDA-BYTES-LEN-1"` block. It type-checks each fixture shape in memory and asserts the exact message.
- pytest: `scripts/tests/test_lambda_bytes_len_1.py` runs the CLI. It covers `check` exit codes and messages, `verify` on the controls, and one build-and-run of `b10_ctl`.
- Corpus gate: `check` every tracked `.llmll` file before and after. Do the same for the AoC sources and for `examples/`. Every file that changes from accepted to refused is listed in the step report, with the reason.
- The fallback census (`scripts/fallback_census.py`): 0 per-file diffs are expected.

## Step contracts

#### Step 1: type a lambda argument against the expected function type

- commit: `fix(typecheck): an unannotated lambda parameter at a builtin or non-generic call takes the expected parameter type (LAMBDA-BYTES-LEN-1)`
- reaches:
  - `compiler/src/LLMLL/TypeCheck.hs:3741-3770`. In the fold over arguments, add a case before `_ ->`. Condition: the argument is `ELambda ps _`. Also, `zonk subst expected'` is `TFn eps _`, with `length eps == length ps`. Also, every `eps` at an unannotated parameter has no free type variables. Then call `checkLambdaAgainst eps lam`, and `structuralUnify` its result with the expected type. Otherwise keep `inferExpr`, as today.
  - Arguments are typed in order. `list-map`, `list-filter`, `list-fold` and `list-sort-by` put the list first, and `list-fold` puts the initial value second. So the element type is fixed before the lambda. Do not reorder arguments.
  - `compiler/src/LLMLL/TypeCheck.hs:4746-4747` and the header of `checkLambdaAgainst` (`:4955-4961`): state that it now runs at every call whose expected parameter types are ready.
  - `inferArrayOp` calls (`arrayOpNames`, `:3727-3728`) are out of scope. `bytes-tabulate` passes an `int` to its function, which earns no fact. Fixture `p30_tab` pins this.
  - `inferGenericApp`: unchanged.
- witnesses (`check`, after step 1):
  - `b4_list`, `p17_let`, `p18_if`, `p19_fst`, `p21_filter`, `p22_head`, `p23_pairlam`: refused, exit 1, `type mismatch in 'mid': expected bytes[32], got bytes[16]`. Before: accepted, and `verify` printed `✅ SAFE`.
  - `b9_run`: refused at `check`, so `build` refuses it. Before: built, then stopped at run time.
  - `b12_ret`: refused (`type mismatch in 'unwrap-or'` or `'mk'`, as `b13_retctl` today). Record the exact text.
  - `b10_ctl`: accepted; `verify` output byte-identical to v0.50.0; builds; (Rev 0a) the run exits 0 with no `Precondition violated`. It prints only `start`, because `done0` holds before the command of `step0` runs. The twin `b9_run` on v0.50.0 stops at the same point with `Precondition violated in cell`.
  - `b15_annot`, `b13_retctl`, `p16_fnval`: refused, with today's text.
  - `p27_ok`: `(list-map xs (fn [x] (bytes-length x)))` with `xs: list[bytes[16]]`. (Rev 0a) Before: refused, `function 'bytes-length' expects bytes[n] or bytes as argument 1, got _`. After: accepted, and `verify` prints `✅ SAFE`.
  - `p28_fold`: `(list-fold xs 0 (fn [acc x] (+ acc (mid x))))` with `xs: list[bytes[16]]`. Refused, as `b4_list`.
  - `p29_sortby`: `(list-sort-by xs (fn [x] (mid x)))` with `xs: list[bytes[16]]`. Refused, as `b4_list`.
  - `p30_tab`: `(bytes-tabulate 4 (fn [i] (+ i 1)))`. (Rev 0a) Refused before and after, with the same text: a `bytes-tabulate` generator must be a named top-level `def`.
  - `b11_named`, `p24_namedfst`: unchanged after step 1 (accepted, `bad` assumed). Step 2 changes them.
- invariants: an unannotated lambda parameter at a ready call has a concrete type in the checker environment. A lambda at a call that is not ready keeps today's behaviour. Test: hspec `LBL-1` (b4 shape refused with the `mid` text) and `LBL-NR` (a lambda whose expected type still has a free type variable is accepted as today).
- must-fail mutations:
  - Remove the new case, so every lambda goes back to `inferExpr`. Then hspec `LBL-1` to `LBL-7` and pytest `test_false_safe_refused[*]` must fail. Note that after step 2, `b4_list` is still refused, but with the step 2 text. The tests assert the step 1 text, so they still fail.
  - Drop the "no free type variables" condition. Then `LBL-NR` must fail with a spurious mismatch.
- protected changes: the GENERICS-1 comment at `:4746` changes meaning ("no existing verdict moves" no longer holds). (Rev 0a) Its regression pin `G1-S3-12` (`compiler/test/Spec.hs:28373`) is rewritten: the program `(list-map xs (fn [x] (string-length x)))` with `xs: list[int]` is now refused with `type mismatch in 'string-length': expected string, got int`. New fixture folder.
- extra gates: the corpus `check` sweep; the fallback census.
- counts: hspec +12, pytest +12 (approximate).

#### Step 2: refuse an untyped value at a `bytes[n]` or `map[k,bool]` seam; correct the comments; increase the stamp

- commit: `fix(typecheck): a value with no declared type never satisfies a bytes[n] or map[k,bool] type; checker_soundness_version 21 (LAMBDA-BYTES-LEN-1)`
- reaches:
  - `compiler/src/LLMLL/TypeAdmissibility.hs`: add and export `untypedRejects :: AliasMap -> Type -> Bool`, `admits am t || isJust (bytesLenOf am t)`. It leaves out the unsized `bytes`. `bytes-slice` and `bytes-concat` take `TBytesU` (`TypeCheck.hs:495-496`), and an unsized value earns no fact. So rejecting `_` there would refuse correct programs for nothing.
  - `compiler/src/LLMLL/TypeCheck.hs:5156`: replace `(_, TCustom "_") -> pure subst` with a guarded arm. If `untypedRejects am expected`, call `tcUntypedParamError func expected`. In either case, return `subst`. The expected side (`:5155`) stays unguarded, as for the `TVar` seam.
  - `compiler/src/LLMLL/TypeCheck.hs:5213`: before `compatibleWith _ _ (TCustom "_") = True`, add `compatibleWith am t (TCustom "_") | untypedRejects am t = False`.
  - New `tcUntypedParamError` beside `tcWildAssumeError` (`:990`). Kind `type-mismatch`. Text: `type mismatch in '<ctx>': expected <T>, got a value with no declared type (an unannotated parameter). A <T> value carries <noun>, and inference cannot supply it; annotate the parameter, for example [x: <T>].` Use `wildAssumeFactNoun` for `<noun>`.
  - Comments: `TypeAdmissibility.hs:715-721`, `TypeCheck.hs:5105-5111` and `TrustReport.hs:1429-1430`. Each states that a call in a lambda body earns no length obligation, so the type checker must enforce the length, and names this row.
  - `compiler/src/LLMLL/VerifiedCache.hs:528`: `"20"` to `"21"`. Pins: `compiler/test/Spec.hs:23653-23654`, `:30141`, `:32110-32111`, `:32131` (add a `"20"` is revalidated case); `scripts/tests/test_aoc_sound1.py:778`, `test_aoc_b5.py:947`, `test_sidecar_admit_1.py:61`, `test_aoc_b4.py:783`, `test_fq_name_collide_1.py:197`, `test_clause_welldef_1.py:170`, `test_aoc_batch4_adversary_r2.py:141`, `test_trust_report_gate_1.py:63`, `test_div_wd_1.py:127`. Run `grep -rn 'checker_soundness_version' compiler/test scripts tools` for any pin this list misses. Committed sidecars (for example `tools/llmll-driver/*.verified.json`) revalidate and need no edit.
  - `.github/workflows/version-gate.yml`: a pinned step for `test_lambda_bytes_len_1.py` with its measured cell count.
- witnesses (`check`, after step 2):
  - `b11_named`: refused, exit 1, the new text with `expected bytes[32]`. Before: accepted, `bad` assumed, and GHC refused the build.
  - `p24_namedfst`: record the exact result. `(first c)` gives a type variable, not `_`, so this seam may not fire. If it is accepted, it is still disclosed (`bad` assumed) and GHC refuses the build. Record which, and do not extend the step.
  - `p25_ret`: `(def-shell r [c] -> bytes[32] c)` with a caller. Refused at the return seam (`compatibleWith`), with the new text.
  - `p26_map`: `(def-shell g [m: map[int,bool]] -> int ...)` called from `(def-shell k [c] -> int (g c))`. Refused, with the new text and the map noun.
  - Step 1 witnesses: unchanged, including the exact texts.
  - A sidecar stamped `"20"` is revalidated.
- invariants: `admits am t ==> untypedRejects am t` and `untypedRejects am t ==> wildAssumeRejects am t`. Test: a QuickCheck property over the existing type generator used by the A2 properties in `Spec.hs`.
- must-fail mutations:
  - Remove the `structuralUnify` guard. Then hspec `LBL-S1` (b11) and pytest `test_untyped_seam[b11_named]` must fail.
  - Remove the `compatibleWith` guard. Then hspec `LBL-S2` (p25) must fail.
  - Change `untypedRejects` to `isJust . bytesLenOf` only. Then `LBL-S3` (p26, map) must fail.
  - Change `untypedRejects` to use `isBytesTy`. Then `LBL-S4` (a `bytes-concat` of an untyped lambda parameter is accepted) must fail.
  - Leave the stamp at `"20"`. Then `T-V24` and `RF-P4` must fail.
- protected changes: the stamp and all its pins; the new pinned CI step; the three corrected comments.
- extra gates: the corpus `check` sweep again; the fallback census; `scripts/version_gate.sh`.
- counts: hspec +8, pytest +4 (approximate).

## Amendment (Rev 0a, 2026-12-20)

Step 1 showed three wrong expectations in Rev 0. The fix itself behaved as planned on every false-`✅` witness, and the corpus `check` sweep over 1539 files showed 0 changes.

1. `G1-S3-12` pins the old synthesis behaviour that step 1 removes. It is rewritten to pin the new error. It is the test form of the protected comment change.
2. `p30_tab` was refused before the fix too. The expectation is now "refused, unchanged".
3. `b10_ctl` never printed `31`, on v0.50.0 either: the console loop settles when `done?` holds and does not perform the last command. The witness now asserts exit 0 with no precondition failure.
4. Step 1 also accepts programs that were refused only because the parameter had no type (`p27_ok`). This is the intended direction: the parameter now has its real type.

## Ready to run

- No open question blocks a step.
- User decisions this plan depends on: X5 (left-to-right evaluation) and X6 (libraries keep run-time checks), decided yes by the user on 2026-12-20. Neither changes this plan; both are recorded in `docs/design/indexed-types-proposal.md`.
- Needs approval: half (b) of the roadmap row moves to stage 3a of the indexed-types design (see "Deviation").
- Coordination: another session works on NAME-RESOLVE-1. Use a new worktree, `/Volumes/MindExt/llmll-worktrees/wt-lbl`, on branch `fix/lambda-bytes-len-1` off `72c1b7b3`. Do not touch `llmll-name-resolve`, `llmll-aoc-sound1`, or uncommitted name-resolve files on `main`.
- A fresh worktree has no compiler build. Build it there, and point `LLMLL_BIN` at that build for pytest.

## Rollback

Two commits. Each reverts alone. Step 2 depends on nothing in step 1, and step 1 depends on nothing in step 2. No schema change and no `.fq` change. Reverting step 2 returns the stamp to `"20"`; sidecars written under `"21"` then revalidate once. Worst-case unwind: one revert and one test run.

## Risks and unknowns

1. **Step 1 refuses correct programs that type-check today.** Class: DX. A lambda whose unannotated parameter was used at an inconsistent type passes today and fails after. Such a program is wrong, but it may build if GHC types it by chance. Exposure: 23 tracked files have an unannotated lambda parameter. The corpus sweep measures it. Bite: complicates, if any file moves.
2. **The order of arguments.** Class: build. Step 1 needs the list argument before the lambda. That holds for the four list builtins. A user `def-shell` that takes a function first and a list later has concrete parameter types, so the order does not matter. Bite: none known.
3. **`p24_namedfst` and similar shapes.** Class: verification. A type variable derived from `_` is not `_`, so step 2 does not see it. Today such a function is disclosed as assumed, and GHC refuses the build. Bite: only matters if a future change makes such a function proved. Step 2 records the result so that this is visible.
4. **Half (b) is deferred.** Class: scope. If a new path that gives `_` to a sized parameter appears later, nothing reports the lambda edge. The QuickCheck invariant in step 2 and the comment corrections reduce this. Stage 3a removes it.
