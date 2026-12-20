---
name: name-resolve-proposal
title: "NAME-RESOLVE-1: resolve every name once, so that no later stage reads a builtin by its spelling"
status: "Rev 1, DRAFT 2026-12-18. Option 3 (a name-resolution pass) chosen by the user; this record designs it. No surface-language change and no JSON-AST schema change. Awaits user decisions D1 to D6."
date: 2026-12-18
author: language-team
rows: "NAME-RESOLVE-1 (G1, design row filed by the aoc-sound1 doc pass). Related: CLAUSE-SHADOW-BUILTIN-1 (G1, MEASURE), MOD-SPELLING-1 (G3, DECIDE), RESERVED-NAME-1 residue (2) (G3, MEASURE), B5-ADV-RESIDUE-1 item 4."
consumers: [user, professor, compiler-engineer, soundness-adversary]
---

# NAME-RESOLVE-1: resolve every name once, so that no later stage reads a builtin by its spelling

> **Cite base.** Every `file:line` below is on branch `aoc-sound1/step-1` at commit `ee25fcf7` (step 12 committed). Step 13 was running when this record was written, so `FixpointEmit.hs` in the worktree had uncommitted edits and its line numbers will move. Paths are relative to `compiler/src/LLMLL/` unless they say otherwise.

## Restatement

Builtins and user binders share one namespace, and each compiler stage decides "is this the builtin?" by comparing a `Text` with a string literal. A stage that forgets the binder scope reads a user binder as a builtin. A stage that writes a builtin head into user scope lets a user binder capture it. The aoc-sound1 batch found eight wrong-verdict bugs of this one class. This proposal designs option 3, which the user chose. One pass resolves each name once, to builtin, top-level or local. It records the result in the AST. Every later stage matches the resolved form and never a spelling. The surface language does not change.

## Context located

1. `Syntax.hs:137`: `type Name = Text`. `Syntax.hs:366-379`: `Expr`; `EApp Name [Expr]` and `EOp Name [Expr]` carry the head as text.
2. `TypeCheck.hs:114-620`: `builtinEnv`, 150 entries, the only list of builtins. `TypeCheck.hs:2374-2377`: `spelledNames`, `builtinEnv` plus 14 names that some reader matches by spelling (`rem`, `^`, `**`, `%`, `==`, `/=`, `≠`, `≤`, `≥`, `runtime-error`, `cons`, `nil`, `Success`, `Error`).
3. `TypeCheck.hs:2427` `checkBuiltinBinders` and `:2382` `builtinBinderError` (step 12): a function-typed or applied binder spelled like a builtin is the check error `builtin-redefinition`. `TypeCheck.hs:2569-2572`: a top-level definition spelled like a builtin is already refused. So a top-level user name never collides with a builtin.
4. `FixpointEmit.hs:10887-10990`: `markCtorRefs`, `markBodyCtorRefs`, `calleeArmSkips`, `codegenBuiltinOp`, `boundHeadTag = "bound-head%"`, `markCtorRefsIn`. These rename bound heads to a spelling that no builtin arm matches. That is name resolution encoded in a string.
5. `FixpointEmit.hs:6768` `fnParamCallees` and `:6760` `scopedContractEnv`: the binder scope that the verifier threads by hand.
6. `CodegenHs.hs:4049` `buildRenameMap`, `:4097` `renameStatements`, `:3803` `spellingLoweredNames`: codegen already has a scope-aware rename. It is the nearest thing to a resolver in the compiler today.
7. `Contracts.hs:683-824` `evalC`: the `llmll test` and PBT evaluator resolves at run time (environment, then user function, then builtin, `:741-772`).
8. `PBT.hs:1127-1143` `canonicalExpr`: the evidence hash prints `(app <name>` and `(op <name>` from the spelling. `VerifiedCache.hs:527-528`: `checkerSoundnessVersion = "20"`.
9. `BuildScope.hs:398-409` `descendExpr` and `:349` `stripModuleQualifiers`: the shared traversal ends in `_ -> pure e`. Across the compiler there are 216 such wildcard alternatives (grep `_ -> e`, `_ -> pure e`, `_ -> []`, `_ -> False` and similar; not all are over `Expr`).
10. `Parser.hs:592-595` `foldClauses`, `:778` and `:1004-1012` (list literal and `string-concat` sugar), `:1064` `isOperator`, `:1274` `reservedWords`; `ParserJSON.hs:381` (clause fold), `:813` (list literal), `:913-921` (operator-symbol binder refusal). The parsers write builtin heads before any scope exists.
11. `app/Main.hs:489-498` `parseSrc` / `parseSrcBS` and `Module.hs:239` `parseFile`: the three parse entry points. `app/Main.hs:813`: `--emit` writes `emitJsonAST` from a fresh parse. Checkout and patch work on the JSON value and parse again (`app/Main.hs:3314-3348`).
12. `/Volumes/MindExt/llmll-worktrees/loop-runs/aoc-sound1/plan.md`, operator amendments 2 to 9: the eight findings, their witnesses and their fixes.
13. `docs/roadmap/active.md`: CLAUSE-SHADOW-BUILTIN-1 (`:585`), RESERVED-NAME-1 residue (2) (`:1233`), MOD-SPELLING-1 (`:1481`). Each is one more instance of the class. This proposal subsumes CLAUSE-SHADOW-BUILTIN-1. It removes the cause of MOD-SPELLING-1 (an operator that parses as an application), but the grammar question in that row stays open. It does not address RESERVED-NAME-1 residue (2), which is a capture in the generated Haskell harness.

No in-flight draft on this topic exists in `docs/design/`. `ctor-as-value-proposal.md` and the RESERVED-NAME-1 work are earlier, narrower fixes in the same area.

**Drift (finding N1).** `spelledNames` (`TypeCheck.hs:2374`), `calleeArmSkips` (`FixpointEmit.hs:10922`), `codegenBuiltinOp` (`FixpointEmit.hs:10931`), `spellingLoweredNames` (`CodegenHs.hs:3803`), `isOperator` (`Parser.hs:1064`), `modeledBuiltins` (`Contracts.hs:1203`), `exactLengthBuiltins` (`AbstractionCone.hs:333`), the callee-exclusion list in `ObligationAssembly.collectContractedCalls` (`ObligationAssembly.hs:1119`) and the name list in `RefineReuse.hs:292` are nine hand-kept subsets of one fact. `Spec.hs` pins some of them against each other. The `collectContractedCalls` list is a literal copy of the pre-step-10 `calleeArmSkips` list and is not pinned. It is not a wrong verdict today, because `cenv` holds only user functions. It is the kind of copy that causes the next one.

## Design proposal

### 1. The problem, with the batch's evidence

A builtin is recognised by its spelling at about 300 sites (section 4). Each site must also know the binder scope to be correct. Most sites do not know it. The batch found the class in both directions.

| Finding | Direction | Where the spelling was read or written | Effect on v0.49.0 | Patch in aoc-sound1 |
|---|---|---|---|---|
| F1 | binder read as builtin | `FixpointEmit.bodyToPredM` builtin arms (`:7080` ff.) and the ABSTRACTION name tests `builtinBinder` (`:9572`), `collectCallBinders` (`:9538`): a `let` or `match` binder of function type named `string-length`, `bytes-get`, ... | false ✅ | step 8: `markBodyCtorRefs` (`:10915`) renames every bound head to `bound-head%<name>` |
| F8-PARAM-MOD | binder read as builtin | `FixpointEmit.bodyToPredM` callee arm guard (`:7168`) skipped the names `not and or * / mod rem ^ **` even for a key of `fnParamCallees` | false ✅ | step 9: `calleeArmSkips` (`:10922`); parameter heads in that set renamed |
| ADV9S1-JSON-BOOLOP | binder read as builtin | `FixpointEmit.bodyToPredM` arms `EApp "not"/"and"/"or"` (`:7553-7570`), `lookupArithOp` / `lookupPredOp` arms (`:7469`, `:7479`), `EApp "*"` (`:7509`), and `GuardClassifier.classifyGuardM` (`:140`, `:194`, `:198`, `:209`): a JSON `app` through a parameter `not`/`and`/`or` | false ✅ | step 10: `markBodyCtorRefs` renames these parameter heads; `ParserJSON.hs:913-921` refuses operator-symbol binders |
| ADV10S1-JSON-OP-UNARY | node read as builtin, codegen disagrees | `CodegenHs.emitOp` (`:2807`) emits a JSON `op` node it does not lower (`abs`, `first`, `max`) as its argument; the verifier read it as the builtin | false ✅, false refutation, ✅ on an unbuildable program | step 10: `codegenBuiltinOp` (`:10931`); other `op` names renamed in `markCtorRefsIn` (`:10958`) and fall back |
| ADV10B-FIRST-PARAM | codegen emits builtin for a binder | `CodegenHs.emitApp "first"` / `"second"` (`:2706-2707`) ignore a parameter `first` | false refutation | step 11: `buildRenameMap` renames names in `spellingLoweredNames` (`:4068`) |
| ADV11-MAP-PARAM | binder read as builtin | `FixpointEmit.mapRetChainC` (`:4484`) and `mapPairTermsBWith` (`:4300`) read a parameter `map-put` / `map-empty` as the builtin | false ✅ | step 12: `builtin-redefinition` refusal (`TypeCheck.hs:2427`) |
| ADV11-RESPFACT-SECOND | binder read as builtin | `RespFact` `projDefs` (`:605`) and `isProjectedTag` (`:701-711`) read a binder `second` as the projection | false ✅ | step 12: the refusal, plus `spShadow` (`RespFact.hs:575`) for user-defined projection names |
| ADV12-IMPLICIT-CAPTURE | compiler head captured by a binder | `FixpointEmit` writes `(and pre ref)`, `(= (bytes-length b) n)` in `paramRefinementPre` (`:10488`), `bytesLenParamPre` (`:10470`), `augmentContractPre` (`:10496`), `returnRefinementPost` (`:10549`), `bytesLenRetPost` (`:10530`), `augmentContractPost` (`:10558`), `payloadRefinement` (`:10400`); `markCtorRefs` (`:10887`) then renames them when a legal value binder is named `and` or `bytes-length` | false refutation; lost refutation | step 13 (running): one shared hygiene helper and a metamorphic sweep |

Each patch closes one reader or one writer. The next reader or writer is not closed. Step 12's refusal removes most binder-side inputs. It does not protect compiler-written heads (ADV12). It does not protect a stage that runs on a program `check` refused (`llmll test`, a filed gap). It does not protect nullary builtins read through `EVar`.

### 2. The resolved representation

Five options were compared. Option C is recommended.

**Option A. `newtype Name` that carries its resolution.** `data Name = Name { nameText :: Text, nameRes :: Resolved }`, with `data Resolved = RBuiltin Builtin | RTop QName | RLocal Text Int`. `Name` is used for every map key (`ContractEnv`, `TypeEnv`, `AliasMap`), every statement field and every type. With an `IsString Name` instance, every literal pattern still compiles and still matches by spelling, so nothing is gained. Without that instance, about 1,760 literal sites and every `Name`-keyed map break at once. **Rejected:** the largest change, and no step can ship alone.

**Option B. Hygienic spelling.** The resolver renames each local binder whose spelling is a builtin to a spelling no builtin has (`and` becomes `and%L3`). No type changes and no site changes. This is what `bound-head%` and `buildRenameMap` already do in two stages. It closes the binder direction at once. It keeps ~300 string sites, nine hand-kept name sets, and alias lists such as `lookupPredOp "≥"`. Diagnostics, `canonicalExpr` and every name printer must strip the tag. A site that strips it for printing and then compares has the bug again. **Rejected as the end state.** Section 5 uses one part of it, the `legacy` view, as a bridge during migration.

**Option C (recommended). A closed `Builtin` sum, and `EPrim` replaces `EOp`.**

```haskell
-- LLMLL/Builtin.hs (new): the single table.
data Builtin = BAdd | BSub | BMul | BDiv | BMod | BEq | BNeq | BLt | BLe | BGt | BGe
             | BAnd | BOr | BNot | BImplies | BIff
             | BListLength | BListHead | ... | BFirst | BSecond | BPair
             | BWasiFsRead | ...
             | BCompare (Maybe CmpShape)       -- Specialize's compare%<shape>
  deriving (Eq, Ord, Show, Generic)

data PrimForm = FormApp | FormOp deriving (Eq, Ord, Show, Generic)
data PrimSrc  = PrimSrc { psForm :: PrimForm, psSpelling :: Name }  -- as written
  deriving (Eq, Ord, Show, Generic)

builtinSpelling :: Builtin -> Name            -- canonical spelling, total
builtinBySpelling :: Name -> Maybe Builtin    -- aliases included: "≥", "==", "/=", "≠"
builtinType :: Builtin -> Type                -- builtinEnv is derived from this
builtinForm :: Builtin -> PrimForm            -- what the S-expression parser writes
-- plus attribute functions that replace the nine name sets:
-- isPredOp, arithOp, isLazyOp, isClauseGuarded, lengthLemma, ...

-- Syntax.hs: EOp is renamed and retyped. EApp and EVar keep Name.
data Expr = ... | EApp Name [Expr] | EPrim Builtin PrimSrc [Expr] | ...

prim :: Builtin -> [Expr] -> Expr             -- how the compiler builds a node
prim b = EPrim b (PrimSrc (builtinForm b) (builtinSpelling b))
```

After resolution, these invariants hold:

- **R1.** Every builtin occurrence is an `EPrim`: an application, an operator node and a nullary builtin value alike.
- **R2.** No `EApp f` and no `EVar x` has a builtin as its referent. `EApp` names a user function, an imported or FFI function, an interface method or a local binder.
- **R3.** `psSpelling` is read only by printers: `canonicalExpr`, `AstEmit`, and diagnostic and trust-report rendering. Analysis reads only the `Builtin`.

Why `EPrim` replaces `EOp` and is not a new constructor: every traversal in the compiler already has an `EOp` arm, so it descends into the arguments of an `EPrim`. A new constructor would fall into the 216 wildcard alternatives (Context 9), and a free-variable walk or binder walk would skip its arguments without an error. Retyping `EOp` makes every `EOp "<literal>"` pattern a type error. There is no `IsString Builtin` instance, so GHC lists those sites.

**Option D. `EApp Head [Expr]` and `EVar Ref` with `data Ref = RBuiltin Builtin | RTop QName | RLocal Name Int | RCtor Name`.** This is option C plus local and constructor identity in one change. Every one of the 531 `EApp` lines and every `EVar` line in 28 modules must change in the same commit. **Not recommended as a first move.** Section 5 reaches it as Phase B, after Phase A has removed all literal `EApp` patterns. At that point the change of the head's type is mechanical (`calleeName`).

**Option E. Keep `Name` and add a side table** (`Map ExprId Resolved`). `Expr` has no node identity, so this needs ids on every node first. **Rejected.**

Comparison on the six criteria the brief names:

| Criterion | A newtype Name | B hygienic spelling | **C Builtin + EPrim** | D full Head/Ref |
|---|---|---|---|---|
| Existing code that must change | ~all modules, at once | none at first; ~300 sites stay strings | ~300 literal sites and the `EOp` arms, one module at a time | all 531 `EApp` lines and the `EVar` lines, at once |
| JSON-AST schema | none | none | none | none |
| Generated nodes | `Name` with `RBuiltin` | builtin spelling (safe only if every binder is renamed) | `prim b args`; no scope can rename it | `EApp (RBuiltin b)` |
| Diagnostics print source names | `nameText` | must strip tags everywhere | `psSpelling` as written; `EApp`/`EVar` unchanged | `refText` |
| Evidence hash and sidecars | must exclude `nameRes` | moves for programs with such binders | unchanged by construction (`canonicalExpr` prints `psForm` and `psSpelling`) | unchanged if printers use source text |
| Modules and qualified names | `RTop` carries the module | unchanged | unchanged in Phase A (`EApp "m.f"` stays a user name) | `RTop QName` |

**Module imports and exports (option C).** A top-level user name is never spelled like a builtin (`TypeCheck.hs:2569`), in any module. So qualified names (`m.f`), open imports, exports and `ModuleEnv` contents are user names in every case. Phase A does not touch them. The dotted builtins (`wasi.fs.read`, ...) are whole spellings in the table. A user module path cannot begin with `wasi`, `haskell` or `c` (`Module.hs:63-67`), so a qualified user name never equals a dotted builtin spelling. Each module is resolved when it is loaded, against its own scope, so an imported module's cached statements are already resolved.

### 3. Where the pass runs

**Placement.** The pass is `LLMLL.Resolve.resolveProgram :: Scope -> [Statement] -> Resolved`, where `newtype Resolved = Resolved [Statement]`. It runs once per module, after parsing and before `TypeCheck`. It runs in the loader that `check`, `verify`, `build`, `test` and `serve` share. It does not run inside `parseTopLevel` or `parseJSONAST`, because `--emit` (`app/Main.hs:813`), checkout and patch must see the parse as written. A migrated stage takes `Resolved` (or the statements from it) in its entry type, so a caller cannot hand it an unresolved program by mistake.

**Resolution order for a name `n` at a use site.** (1) A local binder in scope: parameter, `let`, `match` payload, lambda, `do` step, refinement binder (`TDependent`), `for-all` binder, and `result` inside a `post`. (2) A top-level name of this module, an import, an FFI entry or a constructor. (3) A builtin, by `builtinBySpelling`. (4) Otherwise unchanged; `TypeCheck` reports an unknown name as today. Steps (2) and (3) never compete for a function name, because top-level builtin spellings are refused. One exception is an interface method spelled like a builtin. `renameStatements` (`CodegenHs.hs:4104-4107`) treats a call as the builtin's only when the spelling is in `spellingLoweredNames`. The resolver states one rule: the builtin wins. Edge case 5 covers it.

**Parser desugaring.** The parsers write builtin heads (`Parser.hs:595`, `:778`, `:1009-1012`; `ParserJSON.hs:381`, `:813`). They build them with `prim`, so they are already resolved and the resolver does not look them up in scope. This closes ADV11-CONCAT-SUGAR and ADV11-CLAUSE-FOLD-AND by construction. A parser operator node (`Parser.isOperator`, JSON `"kind":"op"`) is always the builtin. That is already the rule (plan amendment 4, item 2). So the parsers write `EPrim` for operator nodes. A JSON `op` node whose name is not a builtin has no `Builtin`. It is refused at load (decision D4).

**TypeCheck.** `inferExpr` types `EPrim b` by `builtinType b`, so it no longer looks up builtins in `TypeEnv`. Step 12's `checkBuiltinBinders` stays (decided). It reads the binder list that the resolver reports and no longer repeats the scope walk. Its `literalLen` test of the `string-concat` sugar (`TypeCheck.hs:2453-2455`) is no longer needed, because sugar nodes are `EPrim`.

**Generics.** `Specialize` (`Specialize.hs:107`) rewrites `compare` to `compare%int` and similar names. With option C it writes `prim (BCompare (Just shape))`. The emitter reads the shape and not a name suffix.

**ANF and verifier-internal rewriting.** `aNormalizeBody` (`FixpointEmit.hs:6894`), `expandMapLets` (`:4607`), `desugarCtorValuesCov` (`:5224`) and `resolveQualCtors` (`:11009`) run inside `verify` on resolved bodies. The local names they introduce (`fat$arg`, `p$1`, `anf` temporaries) contain `$` or `%`, which no user name can contain, so these names do not collide with user names. They keep building `EApp` for user calls and use `prim` for builtins.

**Holes, checkout and patch.** These work on the JSON value and parse again (`app/Main.hs:3314-3348`), so the loader resolves the patched program like any other. `Checkout.buildScopeEntries` prints source names; `EApp` and `EVar` keep them.

**`llmll test` and PBT.** `Contracts.evalC` dispatches `EPrim b` on `b` and `EApp f` on the environment and the function table. This removes its run-time fallback from user name to builtin (`Contracts.hs:770-772`). That fallback is where `test` and `build` can disagree on a program that `check` refuses.

### 4. Survey of the spelling-match sites

Two measurements, made with a script over the `ee25fcf7` sources with comments removed. The builtin set is the 150 `builtinEnv` keys plus the 14 extra `spelledNames`.

- **Head literals:** a builtin spelling as a string literal directly after `EApp` or `EOp`. This count is exact. It is 298 occurrences in total. The brief's figure of ~285 came from a similar pattern. Per-module figures differ a little (the brief had FixpointEmit 121, GuardClassifier 30), because the brief also counted `lookup*Op` equations and `emitApp` arms. Those are in the "dispatch" column here.
- **All literals:** every builtin spelling as a string literal in code, 1,762 in total. This is an upper bound. It includes printers, the `builtinEnv` table itself and output text that happens to equal a builtin spelling (the solver's `mod`, Haskell `+`).

| Module | Head literals | All literals | Kinds of match (dispatch = equation or case on a name; set = name list) | Difficulty |
|---|---|---|---|---|
| `FixpointEmit.hs` | 137 | 528 | `exprToPredWD` and `bodyToPredM` builtin arms; `mapRetChainC`, `mapPairTermsBWith`; ABSTRACTION name tests; generated clause heads (`:10470-10558`, `:10532`); `calleeArmSkips`, `codegenBuiltinOp`; 298 set entries (length, cone and congruence tables) | high: 11,486 lines, most bug sites |
| `Contracts.hs` | 76 | 340 | `evalC`/`evalBuiltinApp`/`evalOp` interpreter dispatch (99 equations); runtime instrumentation (`wrapPreIn` `:333`, `clause%` heads `:440-445`); `modeledBuiltins` `:1203` | medium: a pure dispatch, `Builtin` cases fit it directly |
| `GuardClassifier.hs` | 22 | 49 | `classifyGuardM` arms (`:64-223`); `lookupArithOp` (`:363`), `lookupPredOp` (`:397`) with alias spellings; `EOp`-to-`EApp` fold (`:209`) | low: 409 lines |
| `RespFact.hs` | 17 | 35 | `seq-commands`, `first`/`second` projection readers (`:605`, `:702`, `:724-725`); fact templates built with `EOp ">="` (`:156-174`) | low; the user-defined projection names (`spShadow`) are Phase B |
| `CodegenHs.hs` | 5 | 153 | `emitApp` equations (27), `esLazyOps` (`:4341`), `clauseGuardHelpers`, `spellingLoweredNames`, `buildRenameMap`; most other literals are emitted Haskell text | medium: the rename map must stay for Haskell reserved names |
| `TypeCheck.hs` | 6 | 241 | `builtinEnv` table (moves to `Builtin.hs`); `spelledNames`; step-12 checks; a few inference special cases | low |
| `Parser.hs` | 6 | 41 | sugar construction; `isOperator`; reserved words (legitimate surface) | low |
| `ParserJSON.hs` | 3 | 7 | sugar construction; operator-symbol refusal (legitimate surface) | low |
| `WeaknessCheck.hs` | 6 | 6 | head matches | low |
| `LeanTranslate.hs` | 7 | 43 | head matches (`:157`); output table `("and", "∧")` (`:168`) | low |
| `TrustReport.hs` | 3 | 7 | **construction** of `EApp "and"` joins (`:1436`, `:1446`, `:1478`) | low; generated-node site |
| `Feasibility.hs` | 1 | 13 | **construction** `EApp "and"` (`:186`); solver output text | low |
| `PBT.hs` | 4 | 10 | head matches; `canonicalExpr` (printer) | low |
| `Syntax.hs` | 3 | 30 | `constArith` (`:1045-1123`) dispatch on `*`, `/`, `mod`, `rem` | low |
| `ObligationAssembly.hs` | 0 | 37 | `==` tests on names; the copied exclusion list (`:1119`) | low |
| `AbstractionCone.hs`, `ContainerLength.hs`, `RefineReuse.hs` | 0 | 51 | name-keyed tables (`exactLengthBuiltins`, the lemma table, `:292`) | low: become `Builtin` attributes |
| `CallGraph.hs`, `Checkout.hs`, `HoleAnalysis.hs`, `Specialize.hs`, `TypeAdmissibility.hs` | 2 | 42 | head matches; display tables | low |
| `Lexer.hs`, `AgentSpec.hs`, `Diagnostic.hs`, `DiagnosticFQ.hs`, `FixpointIR.hs`, `ProductRecheck.hs`, `ProductNF.hs`, `SpecCoverage.hs`, `JsonPointer.hs`, others | 0 | ~130 | surface tokens, agent-spec printing, solver and Haskell output text | none: legitimate |

**Sites that keep the spelling.** Printers keep it: `canonicalExpr`, `AstEmit`, diagnostics, trust-report rendering (via `psSpelling`) and `AgentSpec` (via `builtinSpelling`). Surface recognition keeps it: `Lexer`, `Parser.reservedWords`, the JSON loader's name checks. Output text keeps it: emitted Haskell and `.fq` text such as `"(fst "` and the solver's `mod`. All other sites must move. That is every analysis decision and every name set that stands for a property of builtins.

### 5. Migration plan

**Bridges.** Two functions in `Resolve.hs` let one module migrate while the others have not:

- `legacy :: Expr -> Expr` turns `EPrim b src as` with `psForm src == FormApp` back into `EApp (psSpelling src) as`. An unmigrated module applies it at its entry and sees what it sees today.
- `upgrade :: Expr -> Expr` turns `EApp f as` into `prim b as` where `builtinBySpelling f = Just b`. A migrated module applies it to an expression that an unmigrated module built (for example a `TrustReport` join). It needs no scope. It is sound only on a program that passed `check`: step 12 guarantees that no applied binder there has a builtin spelling. Each use cites that precondition, and the adversary tests it.

Both bridges are deleted in the last step. The lint (below) counts their call sites.

**Gates.** The gate scaling rule holds: targeted gates on intermediate steps, one full pass at the final step of a release, no parallel gates. Phase A is meant to keep every verdict. The census, fixtures, examples and AoC-cores signature diffs against the v0.50.0 binary must show 0 changes, unless a step lists a move under its own name. The step-13 metamorphic sweep (`scripts/tests/test_adv12_value_binder_sweep.py`) runs at every step. It stays as the regression guard after the migration.

**Lint (`scripts/builtin_spelling_lint.sh`).** The lint reads the spelling list from `LLMLL/Builtin.hs`. For each module it counts four things: a spelling literal after `EApp` or `EOp`; a spelling literal as an equation argument or case alternative; a spelling literal in an `==`, `/=` or `elem` test; and a list literal of two or more spellings. It skips `Builtin.hs`, `Lexer.hs`, and a line that ends with `-- spelling-ok: <reason>` (printers and output text). It compares the counts with `scripts/builtin-spelling-ratchet.txt` and fails if any module count rises. Each step lowers that module's count. At the end of Phase A, the count is 0 in every analysis module. CI runs the lint in the `version-gate` workflow. Decision D5 asks whether the lint needs an LLMLL port like `build_smoke.sh` has.

**Phase A: builtins.**

| Step | Content | Gate | What the adversary attacks | Patches that become removable |
|---|---|---|---|---|
| A0 | `LLMLL/Builtin.hs`: `data Builtin`, the table, attribute functions. `builtinEnv`, `spelledNames`, `calleeArmSkips`, `codegenBuiltinOp`, `spellingLoweredNames`, `isOperator`, `esLazyOps`, `exactLengthBuiltins` and `modeledBuiltins` (`Contracts.hs:1203`) are derived from the table. Pure refactor. | hspec pins each derived set equal to its old literal; targeted | a set that changed membership; an alias (`≥`, `==`) that maps to a different `Builtin` than the reader assumed | none (the sets are derived, not removed) |
| A1 | `Resolve.hs` and the `Resolved` newtype. `EOp` is retyped and renamed `EPrim`. The parsers build sugar and operator nodes with `prim`. All consumers receive `legacy (resolve p)`. Lint with the baseline ratchet. | property over every corpus program: `legacy (resolve p)` equals `p` with operator nodes typed; `canonicalExpr` byte-equal for every definition; census 0 diffs; targeted | a binder form the resolver misses (refinement binder in a type alias, `for-all`, `do`, lambda, nested constructor payload, `decreases`, hole `on-failure`, interface law); `result` in a `post` beside a parameter `result`; a nullary builtin as `EVar`; a JSON program whose `app` and `op` forms differ | none |
| A2 | `FixpointEmit` migrates. It takes `Resolved`. `exprToPredWD`, `bodyToPredM`, `mapRetChainC`, `mapPairTermsBWith`, ABSTRACTION name tests and ANF match `EPrim`. Generated clauses are built with `prim`. `classifyGuardM` is called through `legacy` until A4. | census, fixtures and examples 0 diffs; the sweep; the eight witnesses' files; full gate if A2 ends a release | a builtin arm that now never fires (silent coverage loss: a ✅ becomes fallback); a generated head built with `EApp` that `markCtorRefs` still renames; `upgrade` on an expression from `TrustReport` or `Feasibility`; a cached sidecar proved before A2 | `calleeArmSkips` and its `Spec.hs` pin; `codegenBuiltinOp`; the builtin part of `boundHeadTag` renaming in `markCtorRefsIn` (its uppercase-constructor part stays until B1); the step-13 hygiene helper in `FixpointEmit`; the spelling parts of `fnParamCallees` use (the `Set.notMember` tests at `:2201`, `:2825`); `fnParamCallees` itself stays, because it states that a function-typed parameter is an uninterpreted callee |
| A3 | `Contracts` migrates: `evalC`, `evalBuiltinApp`, `evalOp` dispatch on `Builtin`; instrumentation builds `prim`; the `clause%` heads become a guarded-variant attribute of `Builtin` (decision D3). | `llmll test` and PBT outputs equal on the corpus; build-smoke; targeted | the evaluator and codegen disagree on a node (PBT counterexample replay); a `clause%` head that loses its guard | `clauseGuardTag` renaming (if D3 accepts); the run-time user-to-builtin fallback in `evalC` (`:770-772`) |
| A4 | `GuardClassifier` migrates: `classifyGuardM` matches `EPrim`; `lookupArithOp` and `lookupPredOp` become `Builtin -> Maybe FQBinOp`; alias spellings are gone, because the resolver maps them to one `Builtin`. `ObligationAssembly.collectContractedCalls` drops its copied list. | 0 diffs; targeted | a guard alias that no longer classifies (`≠`, `/=`); the JSON `EOp`-to-`EApp` fold (`:209`) removed but one caller still relies on it | the alias equations in `lookupPredOp`; the list at `ObligationAssembly.hs:1119` |
| A5 | `RespFact` migrates: projection and `seq-commands` readers match `EPrim BSecond` and others; fact templates use `prim`. | 0 diffs; RESP-FACT witnesses; targeted | a projection through a user-defined one-line def (`projDefs`), which is still name-based until B1 | the step-12 builtin-name half of `RespFact`'s binder checks |
| A6 | `CodegenHs` migrates: `emitApp` and `emitOp` become one `emitPrim :: Builtin -> [Expr] -> Text`; `EApp` always emits a call of the named binding. | build-smoke; generated Haskell byte-identical on the corpus except files that list a reason; replay of every refutation witness; targeted | a binder emitted as a builtin, or a builtin emitted as a call (compare generated Haskell); a Haskell reserved-name collision that `spellingLoweredNames` used to hide | the `spellingLoweredNames` clause in `buildRenameMap` (`:4068`) and in `renameStatements` (`:4107`); `buildRenameMap` stays for Haskell reserved names and `a-b`/`a_b` collisions |
| A7 | The rest: `TypeCheck` (`EPrim` typing; step-12 check reads the resolver's binder report), `WeaknessCheck`, `TrustReport` and `Feasibility` (joins built with `prim`), `PBT`, `LeanTranslate`, `Syntax.constArith`, `CallGraph`, `AbstractionCone`, `ContainerLength`, `RefineReuse`, `Specialize` (`BCompare shape`). Both bridges deleted. Ratchet at 0 for analysis modules. | full gate; the lint at 0; the sweep | an `upgrade` call left behind; a printer that prints a canonical spelling where the source wrote an alias; Lean output for an `EPrim` | `legacy`, `upgrade`; the step-13 helper in every module that still uses it |

The order follows the brief: it is ordered by where the batch's bug sites were. Six of the eight findings had their reader or writer in `FixpointEmit`, so A2 removes the most bug sites. `GuardClassifier` is migrated after `Contracts` because `legacy` at the `classifyGuardM` call keeps A2 shippable alone. If the user wants fewer bridge calls, A4 can merge into A2.

**Phase B: local and constructor identity (decision D2).** After Phase A, no analysis site matches a literal `EApp` head. Then `EApp Name` can become `EApp Callee` with `data Callee = CTop QName | CLocal Name Int | CCtor Name`, and `EVar` likewise. Most of the change is mechanical (`calleeName`).

| Step | Content | Removable |
|---|---|---|
| B1 | `Callee` and the `EVar` reference type; the resolver numbers locals. | `scopedContractEnv` and `localBinderNames` (`FixpointEmit.hs:6760`, FN-SHADOW-1); the `bound` sets of `markCtorRefsIn`, `desugarCtorValuesCov` and `resolveQualCtors`; `boundHeadTag`; `RespFact.spShadow`; the RESULT-CTOR-CAPTURE and QU1 special cases, if the constructor namespace is resolved too |
| B2 | Target names come from identity: `.fq` binder names and Haskell local names are derived from `CLocal n k` and not from the spelling. | ADV12-FQ-WORDS (a value binder `mod` or `not` written into `.fq` verbatim) and the capture risk in `stripModuleQualifiers` (`BuildScope.hs:349`, where `m.f` becomes `f` beside a local `f`) |

Phase B is a separate bug class (local versus top-level, and binder versus constructor). It has its own history (FN-SHADOW-1, UPPER-BINDER-VERIFY-1, RESULT-CTOR-CAPTURE). It ships only if the user decides to do it.

**Version stamps.** `canonicalExpr` output does not change by construction, so evidence hashes and cache keys do not move. `checker_soundness_version` (20 after aoc-sound1) is raised once, in the release that ships A2. A2 changes how the checker decides what a node means. Corpus neutrality is a measurement, not a proof, so a sidecar proved before A2 is not trusted after it (decision D1). `trust_report_version`, `verify_json_version`, `proof_artifact` and `codegen_semantics_version` stay. A6 may change generated Haskell only for programs that `check` refuses today. If any program that builds today computes a different result after A6, `codegen_semantics_version` is raised and the program is listed.

**Performance.** The pass is one traversal per module, linear in the AST, with an `O(log n)` scope lookup per name. Its cost is small compared with parsing and much smaller than one solver call. Later stages become slightly faster, because a `case` on a `Builtin` replaces `elem` scans over lists of 10 to 30 strings, which today run at every node in `bodyToPredM` and `classifyGuardM`. A `Builtin` with a derived `Ord` is a smaller map key than `Text`. Memory per node is unchanged except for the `PrimSrc` field on builtin nodes. The `PrimSrc` text is shared with the parsed spelling.

## Edge cases and degenerate inputs

1. **Positive witness: a value binder named like a builtin beside a compiler-written head.** `(def-shell f [and: int b: bytes[4]] -> int (pre (>= and 0)) (post (>= result 0)) (bytes-get b 0))`. `augmentContractPre` joins the written pre with the implicit length pre as `(and (>= and 0) (= (bytes-length b) 4))`, and `markCtorRefs` renames the head `and`, because a parameter is named `and` (ADV12). After A2 the join is `prim BAnd [...]` and the length fact is `prim BBytesLength [...]`. `markCtorRefs` renames only `EApp` heads, so neither is renamed. The verdict equals the verdict with the binder renamed `x`. Channel: contract. Cite: `FixpointEmit.hs:10470-10558`, the step-13 sweep.
2. **A nullary builtin value shadowed by a value binder.** `json-object` is a value, not a function (`TypeCheck.hs:611`). In `(let [(json-object 3)] (+ json-object 1))` the resolver makes the `EVar json-object` a local, because the `let` binds it. An unshadowed `json-object` becomes `EPrim BJsonObject`. No stage can read the local as the builtin value. Channel: type (it is an `int`). Cite: resolution order step (1).
3. **A JSON `app` node for an operator.** `{"kind":"app","fn":"and","args":[...]}` with no binder `and` in scope. It resolves to `EPrim BAnd (PrimSrc FormApp "and")`. Analysis treats it as the operator. `canonicalExpr` prints `(app and ...` as today, so its hash does not move. With a function-typed parameter `and` in scope it is refused at `check` (step 12). Channel: type (refusal) or contract. Cite: `PBT.hs:1134-1135`, `TypeCheck.hs:2427`.
4. **A JSON `op` node whose name is a builtin that codegen does not lower as an operator.** `{"kind":"op","op":"abs","args":[x]}`. Under option C it is `EPrim BAbs` and A6's `emitPrim` lowers it as `abs`, so the verifier and codegen agree. Today it falls back (ADV10S1). This is a verdict move from fallback to the correct verdict. It is listed at A6. A JSON `op` with a non-builtin name is refused at load (D4). Channel: contract. Cite: `FixpointEmit.hs:10931`, `CodegenHs.hs:2807`.
5. **An interface method spelled like a builtin.** An interface declares a method named `list-length`, and a body calls `(list-length xs)`. The resolver makes the call the builtin, because `check` resolves no call to a method. Today codegen gives that answer only for names in `spellingLoweredNames` (`CodegenHs.hs:4104-4107`), so a method named like another builtin may be emitted as a call of the method. A1's equality property shows whether any corpus program has such a method. Spec is silent (gap — flag). Cite: resolution order step (3).
6. **`result` in a `post` with a parameter named `result`.** The resolver binds `result` in a `post` as the implicit result binder, innermost. A parameter `result` is shadowed inside the `post` and is visible in the `pre` and the body. Today `TypeCheck.hs:2655` refuses `result` in a `pre`. Whether a parameter may be named `result` at all is not stated in `LLMLL.md`. Spec is silent (gap — flag). The resolver must keep today's behaviour, and A1's equality property checks that.
7. **A program that `check` refuses, run by `llmll test`.** Today `evalC` falls back from a user name to a builtin at run time. After A3 a resolved `EApp` never reaches `evalBuiltinApp`, and `upgrade` is never applied on this path, because its precondition (the program passed `check`) does not hold. Channel: trust (the filed `llmll test` check-error gap). Cite: `Contracts.hs:770-772`.

## Verification mapping

This proposal introduces no proof obligation, no refinement predicate and no clause form. It changes which `.fq` constraints the existing translation emits only where today's emission was wrong: the eight findings, and edge cases 1 and 4. Every constraint it emits is one that `exprToPredWD` or `bodyToPredM` already emits for the same builtin, so the fragment is unchanged: QF-LIA where it is QF-LIA today, with the same nonlinear restrictions (`MUL-VAR-1`, `DIV-VAR-1`) and the same Lean routing (`LLMLL.md §5.3.3`, `§5.3.5`). The soundness claim of the proposal is a refinement-preservation claim about the compiler and not about a program. For a program that passes `check`, the resolved meaning of every name equals the meaning codegen gives it. A1's round-trip property, A6's byte-identical generated Haskell and the step-13 sweep are the executable forms of that claim.

## Affected surface

1. New modules: `compiler/src/LLMLL/Builtin.hs` (the table) and `compiler/src/LLMLL/Resolve.hs` (the pass and the bridges).
2. `Syntax.hs`: `EOp` becomes `EPrim Builtin PrimSrc [Expr]`; Phase B changes `EApp` and `EVar`.
3. Every module in the section 4 table, in the order of section 5.
4. `app/Main.hs` and `Module.hs`: the loader calls the resolver; the `--emit`, checkout and patch paths do not.
5. `compiler/test/Spec.hs`: the derived-set pins (A0), the round-trip and hash properties (A1); the pins against `spelledNames` are replaced.
6. `scripts/builtin_spelling_lint.sh`, `scripts/builtin-spelling-ratchet.txt`, and a step in `.github/workflows/version-gate.yml`.
7. `LLMLL.md`: no change in Phase A. §14 gains one sentence: a name means the innermost binder, then a top-level or imported definition, then a builtin. That is today's rule stated once. Phase B adds nothing to the surface.
8. `docs/llmll-ast.schema.json`: no change. If D4 is accepted, the loader refuses a JSON `op` node with a non-builtin name. The schema does not change, but the loader accepts fewer programs.
9. No new builtin, construct, FFI tier or capability.

## Risks and open questions

1. **Silent coverage loss during migration.** Classification: verification-ergonomics. A migrated arm that never fires turns a ✅ into a fallback and does not fail any test that checks only soundness. Cite: section 5, A2. Effect: it complicates A2, and the census 0-diff gate catches it.
2. **`upgrade` applied outside its precondition.** Classification: soundness. `upgrade` is sound only on a program that passed `check`. If it is applied in `llmll test`, in `serve` before `check`, or to a refused program, a binder can be read as a builtin again. Cite: section 5, bridges; edge case 7. Effect: it complicates A2 to A6. Each call cites the precondition, the adversary attacks it, and A7 deletes it.
3. **Wildcard traversals.** Classification: soundness. Option C avoids the hazard by retyping `EOp`. Phase B changes the type of the `EApp` head and does not add a constructor, so it avoids it too. Any new constructor added later meets the 216 wildcards. Cite: Context 9. Effect: only at scale.
4. **Size of A2.** Classification: scope. `FixpointEmit.hs` has 137 head literals and 298 set entries in 11,486 lines. Split A2 into A2a (translation readers) and A2b (generated clauses and patch removal) if one loop step cannot finish it. Effect: complicates the schedule.
5. **Phase B may not pay for itself.** Classification: scope. Its bug class has had separate patches and few recent findings. Effect: it does not block Phase A (D2).
6. **Spec gap on `result` as a parameter name** (edge case 6). Classification: spec-drift. Effect: it does not block; the resolver keeps today's behaviour.

## Open questions for the user (DECIDE)

- **D1. Stamp.** Raise `checker_soundness_version` once, in the release that ships A2, even if the corpus shows 0 diffs? Recommendation: yes. Neutrality is a measurement, and a sidecar proved by the spelling-based checker should not be trusted by the resolved one.
- **D2. Phase B.** Do Phase B (local and constructor identity, `Callee` heads, identity-derived `.fq` and Haskell names) after Phase A, or stop at Phase A? Recommendation: decide after A7. File B1 and B2 as rows now, with ADV12-FQ-WORDS and the `stripModuleQualifiers` capture risk as their evidence.
- **D3. `clause%` heads.** Should the runtime clause guards (`Contracts.hs:440-445`, `CodegenHs` `clauseGuardHelpers`) become a guarded variant of each `Builtin` (`EPrim b` with a guard flag in `PrimSrc`), or keep their `clause%` spelling? Recommendation: make them a variant, in A3. They are the last head names built by string concatenation.
- **D4. JSON `op` nodes.** Refuse a JSON `op` node whose name is not a builtin at load, and lower every builtin `op` node by its `Builtin` (edge case 4, a fallback-to-verdict move for `abs`, `first`, `max`)? Recommendation: yes for both. They follow from R1, and the second makes the verifier and codegen agree.
- **D5. Lint port.** Must `scripts/builtin_spelling_lint.sh` have an LLMLL port, as `build_smoke.sh` and `version_gate.sh` have? Recommendation: no. The lint checks compiler sources and not LLMLL programs.
- **D6. Merge A4 into A2.** Migrate `GuardClassifier` with `FixpointEmit`, which removes the `legacy` call at `classifyGuardM`, or keep the brief's order? Recommendation: keep the order, unless A2 is split anyway (risk 4). Then A2b and A4 can go together.
