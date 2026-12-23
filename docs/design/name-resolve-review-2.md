---
name: name-resolve-review-2
title: "Professor review 2: NAME-RESOLVE-1 Rev 2 DRAFT"
reviews: docs/design/name-resolve-proposal.md (Rev 2 DRAFT, 2026-12-20, uncommitted on branch design/name-resolve)
date: 2026-12-20
author: professor
verdict: "accept with changes; D4 and D9 change"
---

# Professor review 2: NAME-RESOLVE-1 Rev 2 DRAFT

> **Cite base.** Every `file:line` is on commit `72c1b7b3` (v0.50.0), in the worktree `llmll-name-resolve`. Paths are relative to `compiler/src/LLMLL/` unless they say otherwise. The indexed-types draft is the uncommitted `docs/design/indexed-types-proposal.md` in the main checkout, read on 2026-12-20; its status line says **Rev 2**. Items marked **measured** were run with the v0.50.0 binary; the probe files are in the session scratchpad, directory `nr2/r2d4`. A claim marked **(witness needed)** is a reading of the code, and the soundness-adversary must confirm it with a program.

**Verdict: accept with changes.** Rev 2 answers most of the first review. The representation, the removal of `upgrade`, the declared hash move and `PGuarded` are correct. Two changes are necessary before settlement.

- **R2-1.** The migration order opens a verify-versus-build window in releases 1 and 2. That window brings back the false proof `ADV10S1-JSON-OP-UNARY`.
- **R2-2.** The second half of D4 contradicts the JSON-AST schema. The schema already limits `op` to 16 names. The smaller change is to enforce that limit when the file is loaded, in release 1. That change also removes R2-1.

The decision to keep the table at the 150 `builtinEnv` names is sound as an end state. The plan to get there is incomplete (R2-3). D9 needs one change, because the indexed-types draft moved a live false-`SAFE` fix into its stage 1 (R2-4).

## Restatement

Rev 2 keeps option C. One pass resolves each name after parsing. A builtin use becomes `EPrim PrimOp PrimSrc [Expr]`, with three forms: call, operator and value. The builtin table holds exactly the 150 `builtinEnv` keys. The 14 extra names of `spelledNames` leave the table, and their readers go. Migration has one bridge (`legacy`), three releases, and one declared move of every evidence hash in release 1. D4 refuses an unknown JSON `op` name when the file is loaded, and A6 makes every builtin `op` node compute its builtin.

## Context located

1. `TypeCheck.hs:114-621` `builtinEnv`: 150 keys (**measured**: extracted and counted). Six of them are constructors: `RNone`, `RText`, `RCode`, `RErr`, `RList`, `RBytes`.
2. `TypeCheck.hs:2374-2377` `spelledNames`: the 150 keys plus 14 names. `TypeCheck.hs:2427-2500` `checkBuiltinBinders` tests binders against `spelledNames`, not against `builtinEnv`.
3. `TypeCheck.hs:2546-2571`: the top-level refusal tests functions and FFI entries against `builtinEnv`. `TypeCheck.hs:2199-2203` refuses a constructor of a `builtinEnv` name. `Module.hs:64` makes every `wasi.*` import a host import, so no user module can supply a `wasi.*` name.
4. `docs/llmll-ast.schema.json:1044-1053` `ExprOp`: `op` is an `enum` of 16 names, `+ - * / = != < > <= >= and or not mod => <=>`.
5. `ParserJSON.hs:843-847`: the loader accepts any `op` string. No code validates against the schema.
6. `Parser.hs:1064-1067` `isOperator` and `Parser.hs:595`, `ParserJSON.hs:381` (`foldClauses`): the S-expression front end and the clause join make `EOp` only for schema names. A grep for `EOp "<literal>"` over all modules finds no name outside the 16 (**measured**).
7. `FixpointEmit.hs:11062-11065` `codegenBuiltinOp` and `FixpointEmit.hs:11086-11090`: the verifier renames an `op` node outside the list to `bound-head%<name>`, so the function falls back.
8. `CodegenHs.hs:2819-2823` `emitOp`: the default equation prints a one-argument node as its argument.
9. `Contracts.hs:1574-1600` `evalOp` handles ten names. It has no case for `mod` or `abs`, so `llmll test` returns `Stuck` on such an `op` node.
10. Lists of the 14 extra names outside N1's nine: `FixpointEmit.hs:3978`, `:4218`, `:5456`, `:5764-5772`, `:5793`, `:6284`, `:6862`, `:7573`, `:10038`; `GuardClassifier.hs:138`, `:399-408`; `HoleAnalysis.hs:378`; `Syntax.hs:1203` (`isLinearOp`); `LeanTranslate.hs:163-176`; `Contracts.hs:454` (`clauseGuardedOps` holds `%`); `CodegenHs.hs:2672`, `:2729`, `:2792`, `:2821`.
11. `ObligationAssembly.hs:1112-1119` `collectContractedCalls` skips `rem`, `^`, `**`. Its callers are `assembleConsumedGuarantees` (`:1059-1075`) and the call-pre rendering (`:1528-1538`).
12. `Contracts.hs:1376-1388` `bytesValTag = "bytes#"`: an evaluator value tag. Its comment says "the lexer admits no `#`". `ParserJSON.hs:905-925` `binderNameAs` does not refuse `#`.
13. `Syntax.hs:479-502` `Contract`: the scalar `contractPre`/`contractPost` and the lists `contractPreClauses`/`contractPostClauses`, with the invariant "scalar = fold of the list". `BuildScope.hs:517-523` `travContract` visits both. `checkBuiltinBinders` (`TypeCheck.hs:2488`) visits only the scalars.
14. `RefineReuse.hs:103-107` `alphaRenameMap` maps `result` to `v` only when no parameter is named `result`.
15. `BuildScope.hs:341-447` `stripModuleQualifiers`: the H4 fix renames a capturing binder to `freshBinder`. `Syntax.hs:251-261` `isReservedInternalName` refuses `_bv_` in both front ends.
16. `scripts/tests/test_adv10s1_json_op_unary_builtin.py`: the regression test for the JSON `op` false proof. It asserts that `{"op":"abs"}` is not verified.
17. Indexed-types draft Rev 2: §1 (stage list), §3 Z2 and Z10, §4 I2, I5, I8 and I9, §10 (stage 1 is `LAMBDA-BYTES-LEN-1`, `NOPOST-BODY-VC-1` and `(impossible)`), §9 (`LAMBDA-BYTES-LEN-1` is a false `SAFE` on v0.50.0).

**Probes (measured, v0.50.0).** A JSON program with `{"op":"abs"}` in a `pre` falls back (`contract-pre-outside-fragment`, `Refused by: app:abs`). A caller of that function gets `call_pre_unchecked` and falls back too. So no v0.50.0 proof rests on an `op` node outside the schema. The language-team's probe `iface.llmll` (interface method `list-length`) gives `verified` in its sidecar, which confirms N2.

## Gaps and hazards

### R2-1. Releases 1 and 2 bring back `ADV10S1-JSON-OP-UNARY` (soundness; blocks the release plan)

Rev 2 §4 removes `codegenBuiltinOp` in A2, which ships in release 1. Rule R3 (§2) says that no analysis decision depends on `PrimSrc`. So after A2 the verifier reads `EPrim (PSource BAbs) (PrimSrc FormOp "abs") [x]` as the builtin `abs`. Codegen is migrated only in A6, in release 3. Until then it reads the node through the A1 rewrite, and `emitOp` prints `x` (`CodegenHs.hs:2823`). Edge case 5 says the same thing: the node "becomes `abs` in every stage from A6 on".

The result is the v0.49.0 defect. A post `(>= result 0)` over `{"op":"abs"}` is proved, and the built program returns -5. The test in Context 16 fails at the A2 gate. Then the implementer must either keep a form-dependent exception in `FixpointEmit`, which breaks R3, or ship the false proof. The plan does not say which.

The fix costs nothing extra. Enforce the schema in A1 (R2-2). Then no `op` node outside the 16 names reaches any stage, and every one of the 16 is computed correctly by `emitOp` today.

### R2-2. D4 contradicts the JSON-AST schema; refuse, do not lower (spec-drift and compatibility; changes D4)

The schema already restricts `op` to 16 names (Context 4). `{"op":"abs"}` is not a valid document. The loader accepts it only because nothing validates the enum (Context 5). Rev 2 says "JSON-AST schema: no change". That is true only for the first half of D4. The second half, "compute every builtin `op` node correctly", makes `abs`, `first` and 132 other names legal `op` values. That is a schema change, and the schema version must then increase.

The first review recommended the lowering. That recommendation missed the enum. It is withdrawn here.

**Recommended form of D4.** Refuse an `op` node whose name is not one of the 16 schema names, when the file is loaded, in A1. This gives four results.

1. **Soundness.** No stage can read such a node, so R2-1 cannot occur, and R3 holds in every release.
2. **Version stamps.** No program that loads changes its output, so `codegen_semantics_version` does not change. The schema does not change. `checker_soundness_version` increases in release 1 for other reasons (Rev 2 §6).
3. **Evidence.** No proof or test record rests on such a node. On v0.50.0 the body, the `pre` and the caller's call-pre all fall back (measured), and `evalOp` returns `Stuck` (Context 9). Release 1 discards every sidecar anyway. Sidecars from v0.49.0 and earlier were discarded by earlier stamp increases.
4. **Compatibility.** A program that loses is a program that the published schema already refused. In the unary case it built a program that did not compute its own name. A warning period protects nothing. One diagnostic is sufficient. It must name the 16 legal names and say that a builtin call is written as an `app` node.

Edge case 4 (`{"kind":"app","fn":"+"}`) is not affected. The enum restricts `op` nodes, not `app` nodes.

One residue stays. `evalOp` has no `mod` case, so `llmll test` returns `Stuck` on a JSON `op` `mod` node, while codegen computes it. That gives no wrong verdict. It is a coverage gap for A3.

### R2-3. The 14 names have more readers than Rev 2 removes, and the lint cannot see them (soundness of the transition; complicates A0, A2, A7)

Rev 2 §2 says that the arms which read `==`, `/=`, `≠`, `≤`, `≥` and `%` "are dead and go", and N1 lists nine lists. The source has at least 17 more places that read these names or `rem`, `^`, `**` and `runtime-error` (Context 10). §4 assigns no step to `HoleAnalysis`, `Syntax.isLinearOp`, `LeanTranslate`, `clauseGuardedOps` or the `emitOp "%"` equations. The A0 gate compares only the nine lists. So the claim "the table needs no alias" rests on a removal that the plan does not list.

The lint does not close this. It counts *builtin names* written as text (§4, "The lint"). `rem`, `==` and `%` are not builtin names after A0. So a list that keeps `"rem"` after A7 is invisible to the lint, and it reads a user function by its spelling. That is the defect class that the proposal exists to remove.

**What each reader does with a user function `rem`.** This was checked against the source; it was not run.

- `FixpointEmit` arms and `GuardClassifier.hs:138` return `Nothing`. The function falls back, so they fail closed.
- `HoleAnalysis.hs:378` over-flags the call as non-linear, which is conservative.
- `ObligationAssembly.hs:1119` drops the call from `consumed_guarantees` and from call-pre rendering. A2 proves a call to a user `rem` in release 1, and A4 fixes this list only in release 2. In release 1 the trust report therefore omits a guarantee that the proof used. The verdict is correct; the report is incomplete.

No reader found gives a wrong verdict. The transition still needs three changes.

1. List every reader in Context 10 in the A0 inventory, and give each one a step.
2. Give the lint a fixed list of retired spellings: the 14 names, plus `cons`, `nil`, `bytes#` and `result` where the code means the builtin or the evaluator. Fail when a count of that list rises, as for builtin names.
3. Say when `spelledNames` loses the 14 names. The step-12 binder refusal must keep each name until the last reader of that name is migrated: `rem`, `^` and `**` after A4, `cons` and `nil` after A3, `runtime-error` after A6. Rev 2 does not state this, and A0 ("the nine lists come from the table") suggests an earlier change.

The module count in Rev 2 Context 8 depends on the search pattern. A grep for `(EApp|EOp) "<builtin>"` gives 230 heads in 19 modules (130 in `FixpointEmit.hs`); Rev 2 gives 296 in 16. The lint baseline must state its pattern, or the first count after A1 cannot be compared.

### R2-4. D9 holds back a false-`SAFE` fix, and the two drafts disagree on three names (scope; changes D9)

Rev 2 §8 read the indexed-types draft at Rev 1. That draft is now Rev 2, and its stage 1 changed. Stage 1 now holds `LAMBDA-BYTES-LEN-1`, `NOPOST-BODY-VC-1` and `(impossible)` (indexed-types §10). Its §9 states that `LAMBDA-BYTES-LEN-1` is a **false `SAFE`** on v0.50.0. D9 makes every indexed-types compiler stage from stage 1 wait for release 1 of this proposal. Release 1 is the largest release of the plan. A known false proof must not wait for a refactor.

Three further points conflict.

1. **I9 names a function that A2 deletes.** I9 says "The compiler joins clauses with its tagged heads (`joinClausePieces`)". Rev 2 §4 removes `joinClausePieces` and `compilerHeadTag` in A2. After release 1, the rule is "the compiler builds the join with `prim BAnd`". Rev 2 §8 says this in its second row, but I9 still names the old function.
2. **Z10 gives this pass a job that Phase A does not do.** Z10 says that "name resolution decides" whether an argument of `(Name a b)` is a type or a value, with the declaration, which can be in an import. Phase A resolves only value names against builtins. It does not resolve type names. The owner must be stated. The correct owner is `TypeCheck`, where type declarations and imports are known. The resolver must not resolve such an argument as an expression first. A user type that has the name of a builtin constructor, such as `RNone`, would then become a builtin value (**witness needed**: the type namespace does not refuse `RNone`, Context 3).
3. **A new position for the walk, with a different scope.** Rev 2 §3 resolves a type's predicate once, where the type is declared. A size-type *use* has value arguments, such as `(Vec e (+ x y))`. These are expressions in the scope of the *use*: the index variables and the parameters. The walk in §3 lists no such position, because `checkBuiltinBinders` has none today. The walk must resolve the predicate at the declaration and the arguments at the use.

The remaining rows of Rev 2 §8 hold. I5 stays necessary. The elaboration runs after resolution and must build its terms with `prim`. `canonicalType` is the single place for type printing.

### R2-5. The A1 gate does not check nodes that the compiler builds after resolution (soundness; complicates A1 to A6)

The round trip `legacy (resolve p) = p` checks parsed programs. Risk 2 adds a check that no free `EApp` or `EVar` has a builtin's name after resolution. Both checks run on the resolver's output. Neither runs on nodes that a stage builds later: `TrustReport.hs:1436`, `:1446`, `:1478`, `Feasibility.hs:186`, the `RespFact` templates, the `Contracts` instrumentation, and in future the indexed-types elaboration. A1 says these sites use `prim`. Nothing tests it. A site that builds `EApp "list-length"` and feeds a migrated `FixpointEmit` gives a user-call reading. Most such cases fall back, so the bite is coverage, not a false proof.

A cheap invariant closes this. While the step-12 refusal stands, a program that passes `check` has no applied binder with a builtin's name (`TypeCheck.hs:2427-2500`). So in a resolved tree, no `EApp` head is a table name. Assert that invariant at the entry of every migrated stage, in tests and in a debug build, and not only after resolution.

### R2-6. The walk template skips the per-clause contract lists (soundness, low; complicates A1)

Rev 2 §3 says the walk covers "the same positions as `checkBuiltinBinders`". That walk reads only `contractPre` and `contractPost` (`TypeCheck.hs:2488`). It does not read `contractPreClauses` or `contractPostClauses` (Context 13). Today the readers of those lists use only their source text, and `Specialize` rewrites them (`Specialize.hs:308-315`, `:543-544`). So no verdict changes now. But the invariant "scalar = fold of the list" breaks, and the next reader of `pcExpr` gets an unresolved tree. Build the resolver on `travContract`, which visits both.

### R2-7. Six table entries are constructors, and patterns stay text (ergonomic)

`RNone`, `RText`, `RCode`, `RErr`, `RList` and `RBytes` are `builtinEnv` keys (Context 1). Under R1 a use in an expression becomes `EPrim`. A pattern `PConstructor "RText" [..]` keeps its `Name`, because constructors are Phase B. An analysis that relates a constructed `Response` to a matched one must then compare a `Builtin` with a `Name`. State the rule in §2: these six are builtins in expressions and names in patterns until Phase B. Or keep them out of `PSource` and treat them with `Success` and `Error`.

### R2-8. D6 is measured for two binder forms only (ergonomic; supports D6)

N3 measured a parameter, a `let` binder and a `match` binder named `result`. It did not measure a lambda parameter, a `for-all` binding or a `do` binder. D6 proposes to refuse only a parameter. That is safe only if the other forms are correct. Add them to the step-13 sweep. One more reader supports refusing the parameter. `RefineReuse.alphaRenameMap` (`RefineReuse.hs:103-107`) maps a parameter named `result` to `p<i>`, so that `result` in the post then means the parameter. A function `f [result: int]` and a function `g [x: int]` with posts over `p0` can then share a key (**witness needed**).

### R2-9. A3 covers `cons` and `nil` but not `bytes#` (soundness, low; complicates A3)

The evaluator also tags byte values with `EApp "bytes#" [..]` (Context 12). Its comment says no program can capture the tag, because the lexer refuses `#`. The JSON front end does not refuse `#` (`ParserJSON.hs:905-925`). A JSON function named `bytes#` then shares a form with the tag, which is H11 again (**witness needed**). A3 must move every evaluator tag to its own operator, not only the list cells. Or the JSON front end must refuse `#` in a name, as it refuses `%` and `$`.

## Scope item 1: H1 to H13

| Finding | Rev 2 | Status | Sound? |
|---|---|---|---|
| H1 `upgrade` | Removed; construction sites use `prim` in A1 | Answered | Yes. The gate for the construction sites is missing (R2-5) |
| H2 hashes move | One declared move in release 1; `canonicalType`; full-preimage gate; `pbtGeneratorTag` increases | Answered | Yes |
| H3 size of A1 | One mechanical commit; `PrimSrc FormOp op`; no `builtinSpelling` | Answered | Yes |
| H4 qualifier capture | Shipped in v0.50.0 | Answered | Yes. `BuildScope.hs:341-447` renames the capturing binder |
| H5 builtin as a value | `FormVar`, R4 | Answered | Yes. R4 should name the nullary constructors too (R2-7) |
| H6 types | Walk specified; predicate resolved at declaration | Partly | The template skips clause lists (R2-6). The size-type use is a new position with use-site scope (R2-4) |
| H7 A6 changes programs | `codegen_semantics_version` increases in release 3 | Answered, superseded | The better path needs no increase (R2-2) |
| H8 guard flag | `PGuarded` in the operator | Answered | Yes |
| H9 solver boundary | Measured; `_bv_` closed; `v` not reproduced; keyword escaping as a row | Partly | The measurements are correct (Context 15). No row for an injective `sanitizeFQId`; it fails closed, so this is coverage only |
| H10 the 14 names | Disagreed: shrink the table to 150, do not grow refusals | Disagreed, with a reason | The end state is sound: no user name meets the table, except interface methods (D7). The removal plan is incomplete, and the lint cannot see it (R2-3) |
| H11 evaluator lists | `PListCons`, `PListNil` | Partly | `bytes#` is not covered (R2-9) |
| H12 R3 and instances | R3 restated | Answered | Yes |
| H13 `builtinBySpelling` | Lint restricts callers to `Resolve.hs` and the two parsers | Answered | Yes. The lint also needs the retired spellings (R2-3) |

**Check of the claim in §3 that steps 2 and 3 never compete except for interface methods.** Top-level functions and FFI entries are refused for `builtinEnv` names (`TypeCheck.hs:2546-2571`). Constructors are refused (`TypeCheck.hs:2199-2203`). An import supplies only names that its own module could define. No user module can supply a `wasi.*` name (`Module.hs:64`). Interface method names are not tested (N2). The claim holds, with D7.

## Recommendation

**Keep option C, the 150-name table and the three-release structure.** Make these changes before settlement, in this order.

1. **Change D4.** In A1, refuse an `op` node whose name is not one of the 16 schema names, when the file is loaded. Drop the A6 lowering and the release-3 `codegen_semantics_version` increase. Keep the schema unchanged (R2-2). This also closes R2-1.
2. **Complete the inventory of the 14 names.** Give each reader in Context 10 a step. Add a retired-spellings list to the lint. State when each name leaves `spelledNames` (R2-3).
3. **Change D9.** `LAMBDA-BYTES-LEN-1` and `NOPOST-BODY-VC-1` ship now, independent of this proposal. Release 1 rebases on them. Only `(impossible)` and indexed-types stage 3 wait for release 1. Update §8 to the indexed-types Rev 2. Ask the indexed-types draft to restate I9 with `prim` and to give Z10 to `TypeCheck` (R2-4).
4. **Add the stage-entry invariant** "no `EApp` head is a table name" (R2-5).
5. **Build the walk on `travContract`**, and add the size-type use position with use-site scope (R2-6, R2-4).
6. State the rule for the six builtin constructors (R2-7). Extend the D6 measurement (R2-8). Cover `bytes#` in A3, or refuse `#` in JSON names (R2-9).

**Why refusal and not lowering.** A schema that the loader does not enforce is a second, informal grammar. Item 1 makes the loader's grammar equal to the published one, at the boundary, so that no later phase meets a node outside it. That is the discipline of King, "Parse, don't validate" (2019): the type of the parsed tree, here the 16-name `op` set, carries the check to every consumer. The lowering is the opposite choice. It makes the grammar larger to fit an accident of the loader, and it adds a second spelling (`op` and `app`) for 134 builtins.

**D1 to D9.**

- **D1: yes.** No change.
- **D2: decide after A7.** No change.
- **D3: yes, in A3.** No change.
- **D4: change.** Refuse names outside the 16 schema names, in A1, release 1. Do not lower other builtins as `op` nodes. No `codegen_semantics_version` increase and no warning period are needed. Existing proofs and test records are not affected (R2-2).
- **D5: no LLMLL port.** No change. Add the retired-spellings list (R2-3).
- **D6: yes, as a parameter.** Measure lambda, `for-all` and `do` binders first (R2-8).
- **D7: yes.** No change.
- **D8: yes.** No change.
- **D9: change.** Release 1 comes before `(impossible)` and stage 3, not before `LAMBDA-BYTES-LEN-1` and `NOPOST-BODY-VC-1` (R2-4).

**Gates to add for the adversary.** At A1: a JSON `op` node for each of the 150 builtins outside the 16 is refused at load. At every migrated stage: the invariant of R2-5. At A2: the ADV10S1 test (Context 16) and a user function `rem` with a false caller post, which must be refuted. At release 1: the trust report of a caller of a user `rem` (R2-3).

## Open questions for the language-team

1. Give the complete list of the places that read the 14 names (Context 10 is the minimum), and the step that removes each one. Confirm that `spelledNames` keeps each name until its last reader is migrated.
2. State which stage of the two drafts owns Z10, the type-or-value decision for `(Name a b)`. State in which scope the resolver resolves a value argument of a size-type use.
