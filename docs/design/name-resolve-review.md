---
name: name-resolve-review
title: "Professor review: NAME-RESOLVE-1 Rev 1 DRAFT"
reviews: docs/design/name-resolve-proposal.md (Rev 1 DRAFT, 2026-12-18, uncommitted on main)
date: 2026-12-18
author: professor
verdict: "accept with changes"
---

# Professor review: NAME-RESOLVE-1 Rev 1 DRAFT

> **Cite base.** Every `file:line` is on commit `ee25fcf7` (worktree `llmll-aoc-sound1`), read with `git show ee25fcf7:<path>`. Paths are relative to `compiler/src/LLMLL/` unless they say otherwise. Nothing was built or run. A claim marked **(witness needed)** is a reading of the code, and the soundness-adversary must confirm it with a program.

**Verdict: accept with changes.** Option C is the right representation. GHC and the hygiene literature both point to it. Five changes are necessary before settlement: H1 to H5 below. H1 and H2 correct two claims that the proposal states as true "by construction" and that the code does not support. H3 corrects the size of step A1. H4 is a capture that Phase A leaves open and that can give a wrong verdict today. H5 is a gap in the representation.

## Restatement

The proposal adds a resolution pass that runs once per module after parsing. The pass maps each name occurrence to a builtin, a top-level or imported name, or a local binder. It records builtin occurrences as `EPrim Builtin PrimSrc [Expr]`, a retyped `EOp`, so that analysis matches a closed sum and never a `Text`. Phase A covers builtins only. Phase B (optional) adds identities for locals and constructors. Two bridges, `legacy` (resolved to spelled) and `upgrade` (spelled to resolved, scope-free), let the modules migrate one at a time. The proposal claims that evidence hashes do not move, that A2 to A7 keep every verdict on the corpus, and that `upgrade` is sound on programs that passed `check`.

## Context located

1. `Syntax.hs:366-379` `Expr` has derived `Show, Eq`; `Syntax.hs:180` `TDependent Name Type Expr` puts expressions inside types.
2. `PBT.hs:1131-1133` `canonicalExpr` prints `(var n)`, `(app n ...)`, `(op n ...)`. `PBT.hs:1147` `canonicalBinding` and `PBT.hs:1159` `canonicalParam` print types with `show`.
3. `EvidenceKey.hs:106-109` and `:137` print callee parameter types, return types and type declarations with `tshow` (derived `Show`).
4. `VerifiedCache.hs:338-351`, `:527-528`: a sidecar with a different `checkerSoundnessVersion` is discarded.
5. `TypeCheck.hs:2374-2377` `spelledNames` is `builtinEnv` plus 14 names. `TypeCheck.hs:2566-2572` refuses a top-level name only when it is a key of `builtinEnv`. `TypeCheck.hs:2199-2203` refuses a constructor only for `builtinEnv` keys.
6. `TypeCheck.hs:2427-2500` `checkBuiltinBinders` walks types (`TDependent`, `TFn`, sums) and interface signatures, but not interface method names (`:2491`).
7. `TypeCheck.hs:3409-3420` `inferExpr (EVar name)` types a builtin name used as a value, for example a builtin passed to `list-map` (`TypeCheck.hs:150`).
8. `BuildScope.hs:349-361` `stripModuleQualifiers` rewrites `M.f` to `f` with no scope. Its callers are `CodegenHs.hs:202` and `PBT.hs:212`, not the verifier.
9. `BuildScope.hs:372-415` `travStmtExprs` skips `STypeDef` and `SDefInterface`; `descendExpr` does not enter the `Maybe Type` of a `let` or the parameter types of a lambda.
10. `CodegenHs.hs:2807-2823` `emitOp`: the default equation prints a unary operator node as its argument, so a JSON `op` node `abs` builds and computes the identity.
11. `Contracts.hs:434`, `:438-445`: a guarded builtin is `EApp ("clause%" <> op) (ELit ctx : as)`, one more argument than the builtin. `Contracts.hs:863-889`, `:1250`: the `llmll test` evaluator uses `EApp "cons"`/`EApp "nil"` as its list values.
12. `Contracts.hs:741-772` `evalC`: environment, then user function, then constructor, then `evalBuiltinApp`.
13. `FixpointIR.hs:306-333` `sanitizeFQId` is not injective. `FixpointIR.hs:802-833` `fqNameCollisions` withdraws a constraint when two names meet in one symbol or when a bind name is repeated in one environment.
14. `FixpointEmit.hs:6750-6754` `freshName` writes `_bv_<base>_<n>`. `Lexer.hs:314-315` accepts a name that starts with `_`, so a source program can spell `_bv_x_0`.
15. `FixpointEmit.hs:1482-1483` (`FQReft "v"` over a caller pre), `:2031-2035`, `:3269-3272` (comments that a parameter named `v` would be captured, and that "the language reserves" `result`). `TypeCheck.hs:2655`, `:2666`: `result` is refused only in a `pre`; no rule refuses a parameter named `result`.
16. `FixpointEmit.hs:10432-10444` `renameVar` and `ObligationAssembly.hs:1098-1105` `substExpr`: substitution is capture-free only because refinement predicates are first-order and closed (REF-META-3).
17. `FixpointEmit.hs:7161-7168` callee arm, `:7549-7550` non-linear arm, `:10922-10925` `calleeArmSkips`; `GuardClassifier.hs:202-209` (desugars `=>`, folds `EOp` to `EApp`; output is `FQPred`).
18. Grep of `EOp ` over `compiler/src/LLMLL/` at `ee25fcf7`: about 170 occurrences in 24 modules (FixpointEmit 87, RespFact 14, Syntax 11, Contracts 8, TypeCheck 7, CodegenHs 6, and 18 others).
19. `docs/design/`: no other draft on this topic. `ctor-as-value-proposal.md` is an earlier, narrower fix in the same area.

## Gaps and hazards

### H1. The `upgrade` precondition is false as stated (soundness; blocks the bridge design)

The proposal says `upgrade` is sound on any program that passed `check`, because step 12 refuses every applied binder spelled like a builtin. Three name sources are outside that guarantee.

1. **Top-level names.** The top-level refusal tests `Map.member n builtinEnv` (`TypeCheck.hs:2566-2572`). The `Builtin` table is planned to cover `builtinEnv` plus the 14 extra `spelledNames` (proposal §4, A0). So `(def-logic rem [a: int b: int] -> int ...)`, a top-level `cons`, `nil` or `runtime-error` passes `check`. `upgrade` then maps the user's `EApp "rem"` to the builtin. Today the verifier only loses coverage on such a call (`FixpointEmit.hs:7168` skips the callee arm and `:7550` returns `Nothing`). After A6, codegen would emit the builtin for a user call, which is a wrong program. The proposal's Context 3 sentence "a top-level user name never collides with a builtin" is true only for the 150 `builtinEnv` keys.
2. **Interface methods.** No rule refuses a method name spelled like a builtin (`TypeCheck.hs:2491` walks only the signature types). Edge case 5 answers with "the builtin wins". That contradicts the stated resolution order, where step (2) precedes step (3).
3. **Paths that do not require `check`.** The proposal names `llmll test`. Every caller of `upgrade` would need a proof that its path ran `check` without errors. That is an obligation on 20+ call sites, checked only by review.

`upgrade` is also unnecessary. After A1 retypes `EOp`, every operator node is an `EPrim` at construction. The only producers of a spelled builtin `EApp` in an unmigrated module are the construction sites that §4 already lists (`TrustReport.hs:1436`, `:1446`, `:1478`; `Feasibility.hs:186`; the `RespFact` templates; `Contracts` instrumentation). Converting those sites to `prim` in A1 removes every consumer of `upgrade`. `legacy` stays: it reproduces exactly the input that an unmigrated module reads today, and the A1 round-trip property checks it.

### H2. Evidence hashes move; "unchanged by construction" is false (spec-drift in the proposal; complicates A1)

`canonicalExpr` is not the only printer in the hash preimage. `canonicalParam` (`PBT.hs:1159`) and `canonicalBinding` (`PBT.hs:1147`) print types with derived `show`. `EvidenceKey.hs:106-109` prints callee parameter and return types with `tshow`, and `EvidenceKey.hs:137` prints every reached type declaration the same way. A type holds expressions through `TDependent` (`Syntax.hs:180`). After the retype, derived `Show` prints `EPrim BAnd (PrimSrc {...}) [...]` where it printed `EOp "and" [...]` or `EApp "and" [...]`. So the hash moves for every definition whose parameters, `let` annotations, lambda parameters, callees or reached type declarations carry a refinement predicate. That is a large share of the corpus.

The A1 gate "`canonicalExpr` byte-equal for every definition" therefore fails, or it passes only because it checks `canonicalExpr` and not the full preimage. The second case is worse: the gate would pass while the hashes move.

The consequence for proof sidecars is small, because D1 discards them anyway (`VerifiedCache.hs:351`). The consequence for PBT evidence (`DLTested`) and the RefineReuse and Specialize keys (`RefineReuse.hs:139`, `Specialize.hs:330`, `:451`) is a one-time cache miss. That is acceptable if it is declared. Recommendation: add a `canonicalType` printer that renders `TDependent` through `canonicalExpr`. Use it in the three hash sites. Accept one declared hash move in the A1 release, and increase the PBT evidence tag in that release. Do not write a hand-made `Show Expr` that imitates the old text. It hides the dependency and fails at the next change to `Type`.

### H3. A1 is a change to the whole compiler, not a bridge step (scope; complicates the schedule)

Retyping `EOp` makes about 170 `EOp` occurrences in 24 modules into type errors in the same commit (Context 18). `legacy` cannot hide them. It maps `FormApp` nodes back to `EApp`, but `EOp` no longer exists, so a `FormOp` node reaches every unmigrated module as an `EPrim`. The proposal's A1 row says "All consumers receive `legacy (resolve p)`". It omits the edit of every `EOp` arm.

This is not a reason to change option C. The forced edit is the point of retyping: no `EOp` arm can survive by a wildcard. A1 must say what the mechanical rewrite is. The safe form binds the source spelling, `EPrim _ (PrimSrc FormOp op) as`, and leaves the old `op`-based logic unchanged. It must not use `builtinSpelling b`, because that maps the alias `≥` to `>=` and changes what `lookupPredOp` sees. A bidirectional pattern synonym `EOp` is the alternative. Reject it, because it removes the forced visit that justifies the retype.

### H4. `stripModuleQualifiers` capture can make the built program differ from the verified one (soundness; pre-existing; Phase A does not close it)

`stripModuleQualifiers` (`BuildScope.hs:349-361`) rewrites `m.f` to `f` with no scope. It runs for codegen (`CodegenHs.hs:202`) and for PBT (`PBT.hs:212`), not for the verifier. Its comment argues only that no other top-level declaration can be captured. A local binder can be captured. Example: `(def-logic g [f: fn[int] -> int x: int] -> int (post ...) (m.f x))`. The verifier reads the call through `m.f`'s contract. Codegen and PBT read `(f x)` and call the parameter. Step 12 does not refuse this binder, because `f` is not a builtin spelling. **(witness needed)** If the adversary confirms it, it is a false ✅ class today. The proposal files it under B2, which "ships only if the user decides". It is a defect of this release line and needs its own row now. The minimal fix needs no Phase B: strip to a reserved spelling that no source name can hold (`m%f`, as `bound-head%` already does), or refuse a local binder that equals the bare name of a qualified callee in its scope.

### H5. A builtin used as a value has no form in the representation (scope; complicates A1, A3, A6)

`TypeCheck.hs:3409-3420` types `EVar "string-length"` as a function value, so `(list-map xs string-length)` is legal. R1 makes it an `EPrim`. `PrimForm` has only `FormApp` and `FormOp`, so there are two defects.

1. The node `EPrim BStringLength src []` cannot be told apart from a call with no arguments. The verifier arm, the evaluator and `emitPrim` must know whether the node is a reference or a saturated call.
2. `canonicalExpr` prints `(var string-length)` today (`PBT.hs:1131`). With `FormApp` it prints `(app string-length)`, so the hash moves. `legacy` produces `EApp "string-length" []` instead of `EVar`, so the A1 round-trip property fails.

Add `FormVar`. `legacy` maps it back to `EVar`. State that an `EPrim b (PrimSrc FormVar _) []` is a function value of arity `builtinArity b`, and that every analysis arm matches only saturated calls. The nullary builtins (`json-object`, `map-empty`) are `FormVar` with arity 0. Edge case 2 covers only the nullary case.

### H6. The resolver must walk types, and must resolve a type alias where it is declared (soundness; complicates A1)

Refinement predicates live inside types (Context 1). The shared traversals do not enter types, and `travStmtExprs` skips `STypeDef` and `SDefInterface` (Context 9). If `Resolve` is built on them, every predicate in a signature, alias, constructor field, `let` annotation, lambda parameter, interface signature and delegate return type stays unresolved. A migrated reader then sees a spelled `EApp "and"` that it no longer matches. Most such cases fail closed, as a fallback. The A1 binder list names "refinement binder in a type alias", but the walk itself is not specified. `checkBuiltinBinders` (`TypeCheck.hs:2441-2452`, `:2479-2483`, `:2491-2492`) is the correct template, because it already walks every one of these positions.

The second half is scope. An alias predicate is a closed term over its own binder, builtins and top-level names. It must be resolved once, in the scope of its declaration. If the compiler expands it at a use site first and resolves it there, a local binder at the use site captures a name in the predicate. That is the macro case. Hygiene literature calls the required property referential transparency of introduced references (Clinger and Rees 1991).

### H7. A6 and D4 change programs that build today (spec-drift in the version section; complicates A6)

The version section says that A6 changes generated Haskell only for programs that `check` refuses. That is not so. `emitOp`'s default equation (`CodegenHs.hs:2822-2823`) prints a unary operator node with no infix as its argument. A JSON `{"kind":"op","op":"abs","args":[x]}` builds today and computes `x`. A unary `first` node prints as its pair argument, and it builds only where the context accepts a pair. After A6 it computes `abs x`. That is a semantics change for a program that builds, so `codegen_semantics_version` increases in the A6 release, with the affected programs listed. The binary `max` form does not build today, because `(a max b)` is ill-typed Haskell. Only the unary forms change silently.

### H8. D3 as proposed breaks R3 (soundness of the discipline; complicates A3)

D3 puts the clause guard in `PrimSrc` as a flag. R3 says that only printers read `PrimSrc`. A guarded builtin is a different operation. It takes one more argument, the context string (`Contracts.hs:434`), and it raises an error instead of returning a value. An analysis that ignores `PrimSrc`, which R3 requires, reads `clause%bytes-get ctx b i` as `bytes-get` with three arguments. Put the guard in the operator identity: `BGuarded Builtin` in the sum, or a separate field of `EPrim` that analysis must match.

### H9. Phase A leaves name capture at the solver boundary (soundness; does not block Phase A; needs a row)

The `.fq` printer emits source spellings (`sanitizeFQId`, `FixpointIR.hs:326-329`). Phase A changes only the AST. Today, four gaps at this boundary are closed by detection and not by construction.

1. `sanitizeFQId` is not injective. `fqNameCollisions` withdraws the VC, so it fails closed but loses coverage (`FixpointIR.hs:802-833`).
2. `freshName` writes `_bv_<base>_<n>`, and a source program can spell that name (Context 14). The duplicate-bind test (`r2`, `FixpointIR.hs:828-830`) catches the clash only when both binders are in one constraint environment.
3. The constraint value variable is `v` at 34 sites, and `result` at the body-post sites. The emitter comments that a parameter named `v` "would be captured" (`FixpointEmit.hs:3269-3272`), and they choose other names at some sites. `FixpointEmit.hs:1482-1483` builds `FQReft "v"` over a caller pre that names the source parameters. A parameter named `v` there refers to the value variable. That reading weakens the hypothesis, so it is probably incomplete but not unsound. **(witness needed)**
4. The emitter comment at `FixpointEmit.hs:2031-2032` says "the language reserves" `result`. No rule does (Context 15). This is drift between the code and the spec. Edge case 6 notes the spec gap but not the solver-level consequence.

Liquid Haskell avoids the whole class by printing every local binder as a symbol that includes its GHC unique. So a program binder can never equal a theory symbol, a measure or a generated name (Vazou et al., ICFP 2014, §4; the `Language.Haskell.Liquid.Bare` resolution phase resolves spec symbols to GHC `Name`s before constraint generation). B2 is the LLMLL counterpart. B2 also needs an injective `sanitizeFQId`; that change alone removes the coverage that `fqNameCollisions` withdraws.

### H10. Names in the table that are not source builtins (ergonomic; complicates A0)

The 14 extra `spelledNames` are not one kind of name. `==`, `/=`, `≠`, `≤`, `≥` are aliases. `rem`, `^` and `**` are read by verifier arms (`FixpointEmit.hs:7550`, `:10925`), but no source program can call them as builtins: `rem` is not in `builtinEnv` and not in `isOperator` (`Parser.hs:1064-1067`). `cons` and `nil` are the evaluator's value tags (`Contracts.hs:863`, `:1250`). `Success` and `Error` are constructors, and the constructor namespace is Phase B. `runtime-error` is a lowering target. If `builtinBySpelling` accepts all 14, the resolver turns a user's top-level `rem` into a builtin (H1). Split the table into three parts. Source builtins have a spelling. Internal operators (the guarded form, `BCompare`, a lowering target) have no source spelling. Constructors stay out of `Builtin`. Delete the dead `rem`/`^`/`**` arms, or justify them. The `builtinBySpelling` domain must then equal the set that the top-level, constructor and binder refusals test.

### H11. The evaluator's value domain is spelled (soundness of A3; does not block)

`evalC` returns `Expr` values whose heads are spellings (`EApp "cons"`, constructor `EApp`s; `Contracts.hs:760-772`, `:863-889`). A3 changes dispatch only. A user may define a top-level `cons` today (H1). A value tagged `EApp "cons"` and a user call `(cons a b)` then share one form. A3 must give list values their own representation, either `EPrim BCons` with no source spelling or a separate `Value` type.

### H12. R3 is not true at the level of instances (ergonomic; does not block)

Derived `Eq`, `Ord` and `Show` on `Expr` read `PrimSrc`. `Expr` equality is used for keys: congruence keys, dedup, and the `canonicalExpr`-based keys in `RefineReuse` and `Specialize`. The effect is conservative. Two nodes that differ only in spelling or form are distinct keys. That gives fewer congruence facts and fewer dedups, and never a wrong merge. It is also what happens today, so A1 stays neutral. State R3 as: "no analysis decision depends on `PrimSrc`, except through derived instances, where it only makes keys more distinct." Do not change the instances in Phase A; that would move verdicts.

### H13. `builtinBySpelling` becomes the new string match (ergonomic; matters at scale)

After A7, a call of `builtinBySpelling` outside the resolver re-creates the scope-free reading that caused the eight findings. `upgrade` is that call. The lint counts literals, not this function. Add a lint rule: `builtinBySpelling` may be called only in `Resolve.hs`, the two parsers and the JSON loader. Without `IsString Builtin`, the type checker already enforces the rest.

## Recommendation

**Option C is correct. Keep it.** It is the design that GHC uses and that the hygiene literature recommends for compiler-introduced references.

- *GHC.* The renamer maps each `RdrName` to a `Name`. A `Name` carries an `OccName` (the spelling, for printing) and a `Unique` (the identity, for every comparison). That is `PrimSrc` plus `Builtin`. The desugarer and the type checker refer to library entities through *known-key* and *wired-in* names, never by an occurrence lookup in user scope (GHC Commentary, "Compiler/NameType"). That is `prim`. GHC's `RebindableSyntax` is the opposite choice: desugared heads are looked up in user scope. The ADV12 and concat-sugar bugs are that behaviour, unintended. Option C makes LLMLL "non-rebindable" by construction, which is the correct default for a verifier.
- *Hygiene.* Kohlbecker et al. (LFP 1986) and Clinger and Rees (POPL 1991) state two conditions. An introduced reference resolves in the environment where it was written. An introduced binder does not capture a user reference. `prim` satisfies the first condition for builtins. The `$`/`%`/`##` naming of emitter binders satisfies the second, except for `_bv_` (H9.2). Sets of scopes (Flatt, POPL 2016) solve a problem that LLMLL does not have, because LLMLL has no user macros. Do not adopt it. The compiler's own rewrites (sugar, ANF, contract augmentation, alias expansion) are the only "macros". For those, resolution at construction is sufficient and simpler.
- *ML.* The Definition of Standard ML (Milner et al., 1997, §2.9) forbids rebinding a small core (`=`, `true`, `false`, `nil`, `::`, `ref`, `it`) and leaves the basis rebindable. LLMLL has made the same split: step 12 refuses applied binders, and value shadowing stays legal. `result` belongs in the non-rebindable core by the same argument (H9.4). That is a spec decision for the language-team, and it does not reopen the user's rejection of reserving builtins.
- *Locally nameless and de Bruijn.* Charguéraud (JAR 2012) and Aydemir et al. (POPL 2008) give capture-free substitution by construction. They are the wrong tool here. Every substitution site, every printer and every `.fq` name would change. Phase B's `CLocal Name Int` is the GHC unique discipline instead: the Barendregt convention, enforced by globally unique stamps (Peyton Jones and Marlow, "Secrets of the GHC inliner", JFP 2002, §3, the "rapier"). That is the right choice. Two rules apply to it: the stamp must not enter any hash preimage, and the numbering must be deterministic.
- *Liquid Haskell.* LH resolves names in refinement predicates in a separate phase (`Bare`) against GHC's resolved names, at the declaration site. It emits local binders to the solver with their unique, so a measure or theory symbol is never captured. That supports H6 (resolve predicates where they are declared) and H9/B2 (derive solver names from identity).

**Does Phase A alone close both directions?** Phase A closes both directions for builtins, at the AST level, under four conditions. (a) The resolver walks types (H6). (b) The `builtinBySpelling` domain equals the refused set (H1, H10). (c) No stage after resolution calls `builtinBySpelling` (H13). (d) `upgrade` is removed (H1). Those conditions cover the eight findings. Phase A does not make the verifier hygienic in general. The verifier's soundness on local-versus-top-level names still rests on hand-kept patches: `scopedContractEnv` (FN-SHADOW-1, `FixpointEmit.hs:6756-6768`), `fqNameCollisions`, and the closed first-order fragment that makes `renameVar` and `substExpr` safe (Context 16). Those patches are not known to be wrong. Phase B is therefore not needed to make Phase A sound. It is needed to retire those patches. One capture, H4, is a live verifier-versus-build disagreement. It must not wait for Phase B.

**Changes to make before settlement, ranked.**

1. Remove `upgrade`. Convert the spelled-builtin construction sites to `prim` in A1 (H1).
2. Make the `builtinBySpelling` domain exactly the source builtins plus the aliases. Extend the top-level and constructor refusals to that domain. Refuse interface methods spelled like a builtin, and delete edge case 5's "builtin wins" rule (H1, H10).
3. Correct the hash claim. Add `canonicalType`, declare a one-time hash move in A1, and test the complete preimage in the A1 gate, not only `canonicalExpr` (H2).
4. Restate A1 as a whole-compiler mechanical commit with the `PrimSrc FormOp op` rewrite (H3).
5. Add `FormVar` and the arity rule (H5).
6. Specify the resolver's walk over types and the declaration-site resolution of aliases (H6).
7. Correct the version section for A6 (H7). Move the clause guard into the operator identity (H8).
8. File H4 as its own row now, with an adversary witness. File H9 (injective `sanitizeFQId`, reserved `result`, reserved `_bv_`) as a row under B2's evidence.

**Gates and adversary targets.** The 0-diff census gate is necessary. It is not sufficient for "silent coverage loss" (proposal risk 1), because it sees only the arms that the corpus exercises. Add a per-arm must-fail mutation at A2: for each `Builtin` that has an arm in `exprToPredWD` or `bodyToPredM`, name one fixture whose verdict changes if the arm is deleted. A `Builtin` with no such fixture is listed. Extend the step-13 metamorphic sweep in four directions:

- top-level user functions named `rem`, `cons`, `nil` and `runtime-error`;
- interface methods spelled like a builtin;
- JSON `app` versus `op` forms of every operator;
- an alias predicate that uses a builtin, expanded under a value binder of that builtin's name.

The A1 round-trip property is the strongest gate in the plan. Keep it. Run it on the complete hash preimage (H2), on `FormVar` nodes (H5) and on predicates inside types (H6).

**Generics, patch and holes, modules.** No new hazard here beyond the items above. `Specialize` runs after `TypeCheck`, so `BCompare` has no source spelling. `prim` must print it as `compare%<shape>`, or the `Specialize.hs:330` key moves. Checkout and patch parse again and then resolve, which is correct. `Checkout.buildScopeEntries` should list the resolver's scope, so that the scope shown to an agent equals the scope used to resolve. The module argument in §2 holds for `builtinEnv` keys. With item 2 above it holds for the whole table.

**D1 to D6.**

- **D1 (stamp): yes.** Increase `checker_soundness_version` in the release that ships A2. Also increase the PBT evidence tag in the A1 release, because hashes move (H2). Increase `codegen_semantics_version` in the A6 release (H7).
- **D2 (Phase B): decide after A7, as proposed, with two items taken out.** The `stripModuleQualifiers` capture (H4) gets its own row and ships before or with A2. The solver-boundary items (H9) become a row with B2 as their planned fix. Specify Phase B as global deterministic uniques, not locally nameless.
- **D3 (`clause%` heads): yes, make them part of the representation in A3, but not as a `PrimSrc` flag.** Use `BGuarded Builtin` or an analysis-visible field (H8).
- **D4 (JSON `op` nodes): yes to refusing an `op` node whose name is not a builtin.** Yes to lowering every builtin `op` node by its `Builtin`, with the A6 `codegen_semantics_version` increase and the list of affected programs (H7). The other choice is to refuse an `op` node whose builtin is not an operator-form builtin. That keeps codegen semantics stable, but it rejects programs that verify today. The lowering is the better choice, because it makes verify and build agree with no loss of programs.
- **D5 (lint port): no LLMLL port.** The lint checks compiler sources. Add the `builtinBySpelling` call-site rule (H13).
- **D6 (merge A4 into A2): keep the order.** `classifyGuardM` returns `FQPred` (Context 17), so `legacy` at its call is one-way and cannot leak a spelled head back into `FixpointEmit`. Merge only if A2 is split (proposal risk 4).

## Open questions for the language-team

1. Decide whether `result` (and, for the solver, the prefix `_bv_`) is a reserved binder name. Then state it in `LLMLL.md`. The emitter already assumes `result` is reserved (`FixpointEmit.hs:2031-2032`), and the checker does not enforce it (`TypeCheck.hs:2655`).
2. Give the exact partition of the 14 extra `spelledNames` into source builtins, aliases, internal operators and constructors (H10). Confirm that the top-level, constructor and binder refusals test the same set as `builtinBySpelling`.
