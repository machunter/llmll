---
name: name-resolve-proposal
title: "NAME-RESOLVE-1: resolve every name once, so that no later stage reads a builtin by its spelling"
status: "Rev 3, SETTLED 2026-12-20. Folds name-resolve-review.md (H1 to H13) and name-resolve-review-2.md (R2-1 to R2-9). Option 3 (a name-resolution pass) was chosen by the user. The user accepted D1 to D9 as recommended under 'Decisions for the user' (D2 deferred to after A7; D5 no)."
date: 2026-12-20
author: language-team
rows: "NAME-RESOLVE-1 (G1, DECIDE). Closes JSON-OP-LOWER-1 and PBT-QUAL-STALE-1 item 2. Related: WEAKNESS-CAPTURE-1, S1-ADV-RESIDUE-1 items 6 and 7, TEST-TYPECHECK-1, MOD-SPELLING-1, RESERVED-NAME-1 residue (2), LAMBDA-BYTES-LEN-1, NOPOST-BODY-VC-1."
consumers: [user, professor, compiler-engineer, soundness-adversary]
---

# NAME-RESOLVE-1: resolve every name once

> **Cite base.** Code claims are about v0.50.0 (commit `72c1b7b3`), and cite functions and not lines. Items marked **measured** were run on the v0.50.0 binary on 2026-12-20. The Rev 3 probes are in the session scratchpad, directory nr2/r3. The indexed-types draft was read at its Rev 2 (uncommitted, main checkout).

## Restatement

The compiler decides "is this the builtin?" by comparing text. It does so at about 300 places, and each one must also know which user names are in scope. The AoC soundness batch found nine bugs with this one cause, and several of them were false proofs.

This proposal adds one pass that looks up each name once, just after parsing. It records the answer in the syntax tree. Later stages read the recorded answer and never the spelling. LLMLL programs do not change, except for a few that are refused today at a later stage, and JSON `op` nodes that the published schema already forbids.

## Professor review log

| Review | Reviewed | Verdict | Folded in |
|---|---|---|---|
| [name-resolve-review.md](name-resolve-review.md) | Rev 1, 2026-12-18 | Accept with changes (H1 to H13) | Rev 2 |
| [name-resolve-review-2.md](name-resolve-review-2.md) | Rev 2, 2026-12-20 | Accept with changes; D4 and D9 change (R2-1 to R2-9) | Rev 3 |

Both review files stay as they are. On settlement, both are ready for fold-and-archive.

## What changed from Rev 2

| Finding | Change in Rev 3 |
|---|---|
| R2-1, releases 1 and 2 bring back `ADV10S1-JSON-OP-UNARY` | **Closed by the new D4.** A1 refuses every `op` name outside the schema at load. A2 changes the verifier's reading after that, in the same release. Section 4, "Order check" |
| R2-2, D4 contradicts the schema | **D4 changed** (user decision). Refuse, do not lower. The A6 lowering and the release-3 `codegen_semantics_version` increase are dropped |
| R2-3, the 14 names have more readers | Every reader is listed with its step (section 4, "The 14 names"). The list was checked against the source and is longer than the review's. The lint gets a retired-spellings list. `spelledNames` loses each name at a stated step. The `consumed_guarantees` gap is closed in A2 |
| R2-4, D9 and the indexed-types draft | **D9 changed** (user decision). Section 8 is rewritten against indexed-types Rev 2, with three items for that design |
| R2-5, nodes built after resolution | New entry assertion at each migrated stage (section 4) |
| R2-6, the walk skips clause lists | The walk is built on `travContract` (section 3) |
| R2-7, six builtin constructors | They are not in `PSource`. They are constructors, with `Success` and `Error` (section 2) |
| R2-8, D6 measured for two binder forms | **Measured** for lambda, `for-all` and `do` binders. No wrong verdict (section 7). D6 holds |
| R2-9, `bytes#` | Reachable at load (measured). Capture not reproduced. A3 closes it with `PBytesVal` |

**One difference from review 2.** R2-3 says that `spelledNames` must keep `==`, `/=`, `≠`, `≤`, `≥`, `%`, `^` and `**` until their last reader goes. These eight names cannot be a binder in either front end, so their entries protect nothing. They still leave at the stated step, for a simple rule (section 4).

## What changed from Rev 1

| Finding | Change in Rev 2 |
|---|---|
| H1, the `upgrade` bridge is unsound | **Removed.** Every place that builds a builtin node is converted in A1 |
| H2, evidence hashes move | Accepted and declared: one move, in the first release (section 6) |
| H3, A1 is larger than stated | Restated: one mechanical commit over 24 modules and the tests |
| H4, a qualified name captured by a local binder | **Shipped in v0.50.0** (`stripModuleQualifiers` renames the binder). Out of scope here |
| H5, a builtin used as a value | New form `FormVar` (section 2) |
| H6, names inside types | The walk is specified (section 3) |
| H7, A6 changes programs that build today | Superseded in Rev 3: no program that loads changes (D4) |
| H8, guard flag in the wrong field | The guard is part of the operator, `PGuarded` |
| H9, the solver boundary | Measured, and smaller than stated (section 7) |
| H10, the 14 extra names | Partitioned by measurement. **The table needs no alias** (section 2) |
| H11, the evaluator's lists | New internal operators for list cells (A3); `bytes#` added in Rev 3 |
| H12, derived instances read the spelling | R3 is restated |
| H13, `builtinBySpelling` as a new text match | The lint restricts its callers |

## Context located

1. `Syntax.hs`: `type Name = Text`; `EApp Name [Expr]`, `EOp Name [Expr]` and `EVar Name` hold text. `TDependent` holds expressions inside types. `Contract` holds the scalar `contractPre` and `contractPost` and the lists `contractPreClauses` and `contractPostClauses`; the scalar is the fold of the list.
2. `TypeCheck.hs`: `builtinEnv`, 150 entries. Six are constructors: `RNone`, `RText`, `RCode`, `RErr`, `RList`, `RBytes`. `spelledNames` adds 14 more. `checkBuiltinBinders` is the step-12 refusal, and the only walk that already enters types. It reads only the scalar contract fields.
3. `FixpointEmit.hs`: `markCtorRefsIn` with `boundHeadTag`, and the step-13 helper `joinClausePieces` with `compilerHeadTag`. Both put name resolution into a text prefix.
4. `CodegenHs.hs`: `emitApp`, `emitOp`, `buildRenameMap`, `spellingLoweredNames`. `Contracts.hs`: `evalC`, `evalBuiltinApp`, `evalOp`, the `clause%` heads, the value tag `bytesValTag`.
5. `BuildScope.hs`: `stripModuleQualifiers` (step 14) is a scope-aware walk over expressions. `travContract` visits both the scalar contract fields and the clause lists.
6. `PBT.hs`: `canonicalExpr` is exact, but `canonicalParam` and `canonicalBinding` print types with `show`. `EvidenceKey.hs` does the same for parameters, returns and type declarations.
7. Programs are parsed at these places: `Main.hs` (`parseSrc`, `parseSrcBS`, the REPL, checkout and patch), `Module.parseFile`, `Serve.hs`, `PatchApply.hs` and `HubQuery.hs`.
8. Size on v0.50.0: Rev 2 counted 296 builtin names written as literals after `EApp` or `EOp` in 16 modules. Review 2 counted 230 in 19 modules with a different pattern. The lint states its own pattern and takes its baseline at A0 (section 4).
9. `docs/llmll-ast.schema.json`, definition `ExprOp`: `op` is an enum of 16 names: `+ - * / = != < > <= >= and or not mod => <=>`. `ParserJSON.hs` does not check the enum.
10. `ParserJSON.hs`, `binderNameAs`: a JSON name that is only symbols (`operatorSymbolName`) is refused, and so is a name with `%`, `$` or `.`. A name with `#` is accepted. The S-expression lexer (`Lexer.pWord`) reads letters, digits, `-`, `_`, `.` and `?` only.
11. `LLMLL.md` §2.1 lists `result` as a reserved identifier. §8.5 states the binder rule of v0.50.0.
12. `scripts/tests/test_adv10s1_json_op_unary_builtin.py` (the JSON `op` false proof) and the AoC fixture `scripts/tests/fixtures/aoc2026/verifier/a1_op.ast.json` (`first` as an `op` node, read by `scripts/tests/test_aoc_loops_pairs.py`) are the only repository files with a non-schema `op` name.

### Findings

**N1. Nine hand-kept lists of builtin names** stand for properties of builtins: `spelledNames`, `calleeArmSkips`, `codegenBuiltinOp`, `spellingLoweredNames`, `isOperator`, `modeledBuiltins`, `exactLengthBuiltins`, the list in `collectContractedCalls`, and the list in `RefineReuse.hs`. Section 4 lists the other readers of the 14 extra names, with a step for each.

**N2. An interface method with a builtin's name gives a program that is proved and does not build (measured).** The interface declares `[abs (fn [int] -> int)]` and a body calls `(abs x)`. `verify` reads the builtin and reports SAFE. Codegen calls the interface's Haskell class method, and GHC refuses it.

**N3. `result` is reserved in the spec and not in the checker (measured).** A parameter named `result` passes `check`. `verify` then withdraws the function's proof (`W-FQ-NAME-COLLIDE`). A `let`, `match`, lambda, `for-all` or `do` binder named `result` gives correct verdicts (section 7).

**N4. A user type may have the name of a builtin constructor (measured).** `(type RNone (where [x: int] (>= x 0)))` passes `check`. This matters for section 8, Z10.

## Design proposal

### 1. The evidence

| Finding of the batch | What happened | Effect on v0.49.0 |
|---|---|---|
| F1, F8-PARAM-MOD, ADV9S1-JSON-BOOLOP, ADV11-MAP-PARAM, ADV11-RESPFACT-SECOND | The verifier read a user binder as the builtin | false proof |
| ADV10S1-JSON-OP-UNARY | Verifier and codegen disagreed about a JSON `op` node | false proof, false refutation |
| ADV10B-FIRST-PARAM | Codegen called the builtin instead of the binder | false refutation |
| ADV12-IMPLICIT-CAPTURE | A user binder captured a name that the compiler wrote | false refutation |
| H4 | A local binder captured `lib.f` | false proof |

v0.50.0 closes each one. The fixes are separate, and the next place that reads or writes a builtin's name is not protected.

### 2. The representation

Rev 1 compared five options. The review agrees with option C, so the others are not repeated here.

```haskell
-- LLMLL/Builtin.hs (new): the single table
data Builtin = BAdd | BSub | ... | BListLength | ... | BWasiFsRead   -- 144: the builtinEnv keys that are not constructors

data PrimOp
  = PSource Builtin         -- a builtin that a program can name
  | PGuarded Builtin        -- the clause form: one more argument, and it stops the run
  | PClauseError            -- today "clause%runtime-error"
  | PCompare CmpShape       -- Specialize's compare%<shape>
  | PListCons | PListNil    -- list cells of the test evaluator
  | PBytesVal               -- the byte-value tag of the test evaluator, today "bytes#"

data PrimForm = FormApp | FormOp | FormVar
data PrimSrc  = PrimSrc { psForm :: PrimForm, psSpelling :: Name }   -- as written

builtinBySpelling :: Name -> Maybe Builtin    -- one spelling for each builtin
builtinSpelling   :: Builtin -> Name          -- its inverse
builtinType       :: Builtin -> Type
builtinCtors      :: Map Name Type            -- RNone, RText, RCode, RErr, RList, RBytes
prim              :: Builtin -> [Expr] -> Expr

-- builtinEnv = builtinType over all Builtin, plus builtinCtors: still 150 keys.

-- Syntax.hs: EOp is renamed and retyped. EApp and EVar keep Name.
data Expr = ... | EApp Name [Expr] | EPrim PrimOp PrimSrc [Expr] | ...
```

**Rules after resolution**

- **R1.** Every use of a builtin is an `EPrim`: a call, an operator, or a value.
- **R2.** No `EApp` and no `EVar` refers to a builtin.
- **R3.** No analysis decision depends on `PrimSrc`. Derived `Eq` and `Ord` do read it. There it only makes two keys different, as today, and never makes two different nodes equal.
- **R4.** `EPrim op (PrimSrc FormVar _) []` is the builtin as a value, as in `(list-map xs string-length)`. An analysis that matches a call must check that the form is not `FormVar`. The exceptions are builtins with no parameters, such as `json-object`.
- **R5.** `PGuarded`, `PClauseError`, `PCompare`, `PListCons`, `PListNil` and `PBytesVal` have no source spelling. `builtinBySpelling` never returns them.
- **R6 (new, R2-7).** The six builtin constructors `RNone`, `RText`, `RCode`, `RErr`, `RList` and `RBytes` are not `Builtin` values. In expressions and in patterns they stay `Name`, as `Success` and `Error` do. Phase B gives all eight their identity.

**Why R6.** A pattern `PConstructor "RText" [..]` keeps its `Name`, because constructor patterns are Phase B. If the expression `(RText s)` became `EPrim`, an analysis would compare a `Builtin` with a `Name`. The test evaluator would also need a second value form for a `Response`. With R6 both sides use the same `Name`. A user cannot define these six as a function or a constructor, so step 2 of the lookup order meets them only as built-in constructors. The top-level refusal set does not change: it is still the 150 `builtinEnv` keys.

**Why `EOp` is retyped and no constructor is added.** Many functions end with a catch-all case. A new constructor would fall into it silently. Retyping `EOp` makes GHC list every place.

**The 14 extra names.** Each one was tried as a JSON `op` and as an `app` node, or as a top-level function (measured):

| Names | Today | In the table? |
|---|---|---|
| `==`, `/=`, `≠`, `≤`, `≥`, `%` | `verify` and `build` refuse `≥`, `==`, `/=`, `≠` and `%` as unknown. The S-expression lexer turns `≥` into `>=` first. No front end accepts any of the six as a binder | No. The arms that read them are dead after A1 and go |
| `rem`, `^`, `**` | `rem` is refused as unknown when nothing defines it. A user function `rem` is legal, and a call to it loses its proof. `^` and `**` cannot be a binder in either front end | No. The user function then keeps its proof |
| `cons`, `nil` | Legal as user functions, with correct results. The evaluator uses the same names for its lists | No. `PListCons` and `PListNil` replace them |
| `runtime-error` | Legal as a user function, and codegen renames it correctly | No. `PClauseError` replaces it |
| `Success`, `Error` | Constructors | No. They belong to Phase B |

So `builtinBySpelling` accepts the 144 non-constructor names. With the six constructors of R6, that is exactly the 150 names that a top-level definition or a constructor may not take today. No refusal has to grow for it.

### 3. The pass

`LLMLL.Resolve.resolveProgram` runs once for each module, after parsing and before `TypeCheck`. It returns `newtype Resolved = Resolved [Statement]`. A migrated stage takes `Resolved`, so a caller cannot give it an unresolved program. `--emit`, checkout and patch keep the tree as written, and then resolve their result like any other program.

**Order for a name at a use.** (1) A local binder. (2) A top-level name, import, FFI entry or constructor, including the built-in constructors of R6. (3) A builtin. (4) Otherwise the name is unchanged, and `TypeCheck` reports it. Steps 2 and 3 never compete, except for interface methods (D7). Review 2 checked this claim against the source and agrees.

**The scope walk.** It covers these binders: parameters, `let`, `match`, lambda, `do`, `where`, `for-all`, and `result` in a `post`. It covers these positions:

- function bodies and property bodies
- contracts, through `BuildScope.travContract`, so both the scalar fields and the clause lists are resolved (R2-6). `checkBuiltinBinders` visits only the scalar fields. The resolver must not copy that walk
- types in signatures, aliases, constructor fields, `let` annotations, lambda parameters, interface signatures and delegate returns
- `decreases` measures, interface laws and hole `on-failure` expressions

**A type's predicate is resolved once, where the type is declared.** Its scope there is its own binder, the top-level names and the builtins. When the type is used later, a binder at that place cannot capture a builtin in the predicate.

**A size-type use is a second type position (R2-4).** The indexed-types design adds uses such as `(Vec e (+ n 1))`, whose value arguments are expressions. These are resolved at the use, in the scope of the use: the parameters, the index variables and the constructors. This design does not add size types. It states the rule that their change must keep (section 8).

**What the compiler writes.** Parsers and later stages build builtin nodes with `prim`. Such a node is never looked up, so no user binder can capture it. Names that the compiler invents keep characters that no program can write.

**The step-12 check does not move before A6.** A list literal is written with `list-prepend`. Today `checkBuiltinBinders` refuses a program where a binder of that name would capture it. If that check read the resolved tree, it would no longer see the literal. Codegen, which is migrated only in A6, would still call the binder. So until A6 the check reads the `legacy` form.

### 4. Migration

**One bridge.** `legacy` turns an `EPrim` with `FormApp` back into `EApp`, and one with `FormVar` back into `EVar`. An unmigrated module applies it at its entry and reads the same tree as today. There is no bridge in the other direction.

| Step | Content | Extra gate | The adversary attacks |
|---|---|---|---|
| **A0** | `Builtin.hs`. The nine lists of N1 come from the table, except the parts that the table section below assigns to later steps. The lint and its baseline | Each derived list equals the old one | A list that lost or gained a name |
| **A1** | `Resolve.hs`; `EOp` becomes `EPrim` everywhere; every place that builds a builtin uses `prim`; `canonicalType`. The JSON loader refuses an `op` name outside the schema enum (D4) | The round trip below, on every program in the repository. For each `builtinEnv` name outside the 16, a JSON `op` node is refused at load | A binder form or a type position that the walk misses; a value use of a builtin; a JSON entry path that skips the enum check |
| **A2** | `FixpointEmit`. The `rem`, `^` and `**` entries of the `collectContractedCalls` list | One must-fail mutation for each builtin arm. The ADV10S1 test. A user function `rem` with a false caller post is refuted | An arm that no longer fires, so that a proof becomes a fallback |
| **A3** | `Contracts` and `PBT`: the test evaluator, the guarded clause forms, the list cells, the byte-value tag | `llmll test` output is the same on the corpus | Evaluator and codegen disagree; a guard is lost |
| **A4** | `GuardClassifier`, `ObligationAssembly`, `HoleAnalysis`, `Syntax.isCoreBodySyntactic`, `LeanTranslate` | Same verdicts and same Lean output on the corpus | A guard that no longer classifies |
| **A5** | `RespFact` | The RESP-FACT witnesses | A projection through a user function |
| **A6** | `CodegenHs`; the step-12 check reads the resolved tree | Generated Haskell is the same, except for a list with a reason for each file | A binder emitted as a builtin, and the reverse |
| **A7** | All other modules. `legacy` is deleted | Lint at 0 for analysis modules; the full pass | A remaining text match |

**A1 is one large mechanical commit.** The rewrite is `EOp op as` to `EPrim _ (PrimSrc FormOp op) as`, so the old logic on `op` does not change. It must not use `builtinSpelling`. About 320 literals in existing tests change in the same way, which needs the user's approval (D8).

**The `op` refusal (D4).** The check is in the JSON expression decoder that every JSON entry path uses: file load, patch, `Serve` and `HubQuery`. It refuses an `op` name that is not one of the 16 schema names. The message names the 16 names and says that a builtin call is written as an `app` node. The S-expression front end makes `op` nodes only for the 16 names (`Parser.isOperator`), so it needs no change. Two repository files change their expected results in A1. The ADV10S1 tests now expect the load refusal. The AoC fixture `a1_op.ast.json` is refused at load, and its test still passes, because it only asserts that the file is not verified.

**Order check (R2-1).** The false proof of ADV10S1 needs two things: the verifier reads a non-schema `op` node as the builtin, and codegen still prints it as its argument. The verifier changes its reading in A2 (R3 then holds in `FixpointEmit`). The load refusal lands in A1. A1 and A2 ship together in release 1, and A1 comes first in the commit order. So from the first commit that changes the verifier's reading, no non-schema `op` node reaches any stage. Every one of the 16 schema names is computed correctly by `emitOp` on v0.50.0. So no release has a window in which the verifier and codegen read an `op` node differently.

**The A1 gate.** For every program, `legacy (resolve p)` equals `p`, apart from operator nodes, which now have a type. This covers values (`FormVar`), both contract representations and the predicates inside types. The gate also compares the complete text that goes into each evidence hash, not only `canonicalExpr`. The only difference allowed there is the printing of types.

**The entry assertion (R2-5).** The A1 gate checks only the resolver's output. Nodes that a stage builds later are not checked by it: the `and` joins in `TrustReport` and `Feasibility`, the `RespFact` templates, the `Contracts` instrumentation, and later the indexed-types elaboration. So each migrated stage asserts this at its entry: no `EApp` and no `EVar` has a table name unless an enclosing local binder binds it. While the step-12 refusal stands, a stronger form also holds for a program that passes `check`: no `EApp` head is a table name. The assertion runs in the test suite and in a debug build.

| Stage | Assertion added in |
|---|---|
| `FixpointEmit` | A2 |
| `Contracts`, `PBT` | A3 |
| `GuardClassifier`, `ObligationAssembly` | A4 |
| `RespFact` | A5 |
| `CodegenHs` | A6 |

`llmll test` does not run `check` (`TEST-TYPECHECK-1`). On that path the assertion uses the first form only.

**The A2 gate.** "No verdict changes on the corpus" sees only the arms that the corpus uses. So for each builtin with an arm in `exprToPredWD` or `bodyToPredM`, name one fixture whose verdict changes when the arm is deleted. List each builtin that has none.

**The 14 names: readers, steps and `spelledNames` (R2-3).** This list is a `grep` for the 14 names as Haskell string literals in `compiler/src/LLMLL/`, run on 2026-12-20. It confirms review 2's list and adds five places that it missed: `PBT.generateValue`, `PBT.unreducedReason`, `RespFact.evalClosedBool`, `Contracts.clauseErrorName` and the `cons` and `nil` cases of `Contracts`.

| Module and function | Names read | What a user name gets today | Step |
|---|---|---|---|
| `FixpointEmit`: `wholeArrEqClause`, `boolMapClauseUnsafe`, `exprToPredWD` (equality and order cases), `isPureIfArm`, `strEqOperandVars` | `==`, `/=`, `≠`, `≤`, `≥` | Dead: no node has these names | A2 |
| `FixpointEmit`: `bodyHasOverflowArith`, `exprToPredWD` (nonlinear case), `appLabel`, `bodyToPredM`, `calleeArmSkips` | `rem`, `^`, `**` | A user `rem` falls back (fails closed) | A2 |
| `FixpointEmit.codegenBuiltinOp` | `%` | Dead | A2 |
| `ObligationAssembly.collectContractedCalls` | `rem`, `^`, `**` | A user `rem` is dropped from `consumed_guarantees` and call-pre text | A2 (moved from A4) |
| `Contracts`: `clauseGuardedOps`, `clauseErrorName`, `evalBuiltinApp` and the list helpers (`listE`, `consToList`, `foldCons` and others) | `%`, `runtime-error`, `cons`, `nil` | Evaluator tags | A3 |
| `PBT`: `generateValue`, `unreducedReason` | `cons`, `nil` | The generator builds evaluator lists | A3 |
| `GuardClassifier`: `classifyGuardM`, `lookupPredOp` | `rem`; `==`, `/=`, `≠`, `≤`, `≥` | Falls back (fails closed); dead | A4 |
| `HoleAnalysis.isNonLinear` | `rem`, `^`, `**` | Flagged nonlinear (conservative) | A4 |
| `Syntax.isCoreBodySyntactic` (`isLinearOp`) | `rem` | Treated as nonlinear (conservative) | A4 |
| `LeanTranslate`: `binOps`, `nonlinearOps` | `==`, `/=`, `≠`, `≤`, `≥`; `rem`, `^`, `**` | Dead; treated as nonlinear | A4 |
| `RespFact.evalClosedBool` | `/=` | Dead | A5 |
| `CodegenHs`: `emitExpr`, `emitApp`, `emitOp`, `clauseGuardHelpers`, `spellingLoweredNames` | `runtime-error`, `%` | Renamed correctly; dead | A6 |
| `TypeCheck.spelledNames` and `checkBuiltinBinders` | all 14 | The binder refusal | see below |

Two literal matches are not readers. `CodegenHs.hsPreludeNames` holds the Haskell name `rem`, and it stays with a `-- spelling-ok` mark. `ParserJSON.binderNameAs` refuses `%` in a name, and it stays. `Success` and `Error` are Phase B and are not in this table.

**When `spelledNames` loses each name.** A name leaves in the step that removes its last reader.

| Names | Last reader goes in | Leaves `spelledNames` in |
|---|---|---|
| `cons`, `nil` | A3 | A3 |
| `rem`, `^`, `**` | A4 | A4 |
| `==`, `/=`, `≠`, `≤`, `≥`, `%` | A6 | A6 |
| `runtime-error` | A6 | A6 |
| `Success`, `Error` | Phase B | Phase B |

For `^`, `**` and the six names of row 3, the entry protects nothing at any step: `ParserJSON.binderNameAs` refuses a name of symbols only, and `Lexer.pWord` cannot read one. They leave with their last reader so that the rule has no exception. The Spec.hs pins on `spelledNames` change in the same steps.

**The `consumed_guarantees` gap.** A2 proves a call to a user function `rem`. Rev 2 left the `collectContractedCalls` list to A4. Then the release-1 trust report of a caller would omit a guarantee that its proof used. The verdict is correct, but the report is incomplete. Rev 3 moves the removal of `rem`, `^` and `**` from that list into A2. The list applies only to names in the contract environment, so the change affects only user functions with these names. The release-1 gate checks the trust report of a caller of a user `rem`.

**What the patches of the batch lose, and when**

| Removed | Step |
|---|---|
| `calleeArmSkips`, `codegenBuiltinOp`, `compilerHeadTag` and `joinClausePieces`, the builtin part of `boundHeadTag`, the `rem` entries of `collectContractedCalls` | A2 |
| The `clause%` prefix; the fallback from a user name to a builtin while a test runs; the `bytes#` tag | A3 |
| The rest of the copied list in `collectContractedCalls`; the dead alias cases | A4 |
| The `spellingLoweredNames` part of `buildRenameMap` | A6 |

`fnParamCallees` stays, because a function-typed parameter is still an opaque callee. The step-13 sweep test stays as the regression test. It gains five kinds of program: top-level functions named `rem`, `cons`, `nil` and `runtime-error`; interface methods; JSON `app` against `op`; a type predicate used under a binder with a builtin's name; and lambda, `for-all` and `do` binders named `result`.

**The lint.** For each module it counts Haskell string literals whose text is in one of two sets, outside comments and outside lines marked `-- spelling-ok: <reason>`. It fails if a count rises. The first set is the table: the 144 builtin spellings and the six constructors. The second set is the retired spellings (D5): the 14 extra names, `bytes#`, and `result` where the code means the contract result. The pattern is fixed in the lint, and A0 records the baseline with it. The counts in Context 8 are not the baseline. The lint also fails if anything except `Resolve.hs` and the two parsers calls `builtinBySpelling`.

### 5. Releases

| Release | Steps | What a user sees |
|---|---|---|
| 1 | A0, A1, A2 | One recheck of saved proofs and test records. A JSON `op` node outside the 16 schema names is refused at load. A call to a user function `rem` is proved, and the trust report lists its guarantee |
| 2 | A3, A4, A5 | `llmll test` handles a lambda parameter named `cons` |
| 3 | A6, A7 | Nothing. The refactor is complete, and the lint is at 0 for analysis modules |

Release 1 is the large one. It contains the verifier, where most of the bugs were. It rebases on `LAMBDA-BYTES-LEN-1` and `NOPOST-BODY-VC-1` if they land first (D9).

### 6. Version stamps

| Stamp | Change |
|---|---|
| `checker_soundness_version` | Increases in release 1. "No verdict changed on the corpus" is a measurement and not a proof |
| `pbtGeneratorTag` | Increases in release 1. `canonicalType` changes the hash of every definition with a parameter, so all test records are made again once |
| `codegen_semantics_version` | **No change** (Rev 3). No program that loads changes its output. If the A6 comparison shows a change in behavior, it increases there |
| JSON-AST schema | No change. The loader now enforces the existing `ExprOp` enum |
| Trust report, verify JSON, proof artifact | No change |

A1 and A2 ship together so that users recheck once and not twice. No saved record rests on a refused `op` node. On v0.50.0 such a body, its `pre` and its callers' call-pre all fall back, and `evalOp` returns `Stuck` (measured by review 2).

### 7. Phase B and the solver boundary

Phase A closes the class for builtins. It does not cover two *user* names that clash, such as a local binder and a top-level function. Separate code handles those today, and no bug is known in it. Phase B would give each local binder and constructor its own identity, as GHC does. Its numbering must be deterministic and must never enter an evidence hash.

The review's list for the solver file, measured again:

| Item | Result on v0.50.0 |
|---|---|
| A program that writes a `_bv_` name | Closed. Both front ends refuse it |
| A parameter named `v` | Not reproduced. Two programs, each with a correct and a wrong caller, gave the same verdicts as with the name `w` |
| A parameter named `result` | Fails closed: the proof is withdrawn (N3, D6) |
| Two names that print alike, such as `a-b` and `a_b` | Fails closed: the proof is withdrawn |
| A parameter named `mod`, `not`, `data` and others | The solver stops for the whole file. It fails closed. Recorded on the roadmap row, not run again here |

The last item is the most visible one, and it does not need Phase B. Escaping the solver's keywords when the file is printed is a small fix. *Recommended: file it as its own row.*

**Binders named `result` (R2-8, measured).** Each probe had a correct function, a wrong function, and the same pair with the binder renamed as a control.

| Binder form | `verify` | `llmll test` | Generated Haskell |
|---|---|---|---|
| Lambda parameter, in a `let` and in a `list-fold` | Falls back, as the control does | Wrong functions fail with a counterexample; correct ones pass | The lambda binds its own `result`; the post check reads the outer one |
| `for-all` binding | Not applicable | The wrong property fails (`result = 0`), the correct one passes, as with the name `r` | Not applicable |
| `do` step binder | Falls back (`contract-signature-outside-fragment`), as the control does | Not run | The step binder is inner; the post check reads the outer `result` |

No form gave a wrong verdict. So the parameter is the only binder form that loses its proof, and D6 can refuse only it. One reading remains for the adversary: `RefineReuse.alphaRenameMap` may give a function `f [result: int]` and a function `g [x: int]` the same key (review 2, witness needed). D6 removes that case.

### 8. Interaction with the indexed-types draft

Another session is designing indexed types (`indexed-types-proposal.md`, Rev 2 draft, not committed). This section read that draft on 2026-12-20 and does not change it.

**Order (D9, changed).** Indexed-types stage 1 now holds `LAMBDA-BYTES-LEN-1`, `NOPOST-BODY-VC-1` and `(impossible)`. Its §9 states that `LAMBDA-BYTES-LEN-1` is a false `SAFE` on v0.50.0. A known false proof must not wait for this refactor. So `LAMBDA-BYTES-LEN-1` and `NOPOST-BODY-VC-1` ship now, independent of this design, and release 1 rebases on them. `(impossible)` and indexed-types stage 3 (3a and 3b) start after release 1. Their stage 0 (hole rows) and stage 2 (agent test on prototypes) run in parallel with this work.

**Items for the indexed-types design to adjust.** This design does not edit that file. Each item states the constraint that this design keeps.

1. **I9 names a function that A2 deletes.** I9 says that the compiler joins clauses with `joinClausePieces`. A2 removes `joinClausePieces` and `compilerHeadTag`. After release 1 the rule is: the compiler builds the join with `prim BAnd`, so no binder can capture it. Until release 1 the v0.50.0 function stays. I9 should state the rule and not the function.
2. **Z10 gives name resolution a job that Phase A does not do.** Z10 says that name resolution decides whether an argument of `(Name a b)` is a type or a value. Phase A resolves value names against builtins only. It does not resolve type names. The owner of that decision is `TypeCheck`, which knows the type declarations and the imports. The constraint that this design keeps: the resolver does not resolve such an argument as an expression before `TypeCheck` decides. Otherwise a user type named `RNone` (N4) would be read as the built-in constructor. After the decision, `TypeCheck` resolves each value argument with the resolver's expression function, in the scope of the use.
3. **The walk position for a size-type use.** The predicate is resolved at the declaration, in the scope of Z2: its own name, its parameters and the builtins. The value arguments are resolved at the use, in the scope of the use: the parameters, the index variables and the constructors (Z3). The entry assertion of section 4 then also covers the elaboration's output, because the elaboration runs before the migrated stages.

**The other rows of Rev 2 still hold.**

| Their rule | Effect of this proposal |
|---|---|
| Z2: a size type's predicate uses only its own names and total builtins | Those builtins are `EPrim` from the declaration on. No binder at a use can capture them |
| The compiler writes conditions such as `(= (list-length b) y)` | It must build them with `prim`. Otherwise a value parameter named `list-length` captures the head, which is ADV12 again |
| I5: a binder may not hide a parameter that a generated condition uses | **Still needed.** It is a clash of two user names, which Phase A does not cover. Phase B would remove the reason for it |
| `:index` variables exist in types and clauses, and not in bodies | The resolver gets one more binder form. This belongs to their change, and it is one place |
| `(impossible)` is a new syntax node | Every function with a catch-all case must be checked for it. This proposal does not add that node |
| Their one elaboration step runs after type checking | The order is: resolve, check, elaborate, then the other stages. The elaboration builds its terms with `prim` |
| They add to the evidence key and change how types are printed | `canonicalType` is the place for it |

## Edge cases and degenerate inputs

1. **Positive witness: a value binder with a builtin's name beside a compiler-written clause.** `(def-shell f [and: int b: bytes[4]] -> int (pre (>= and 0)) (post (>= result 0)) (bytes-get b 0))`. The compiler joins the length fact with `prim BAnd`. The verdict equals the one with the binder renamed. Channel: contract.
2. **A shadowed builtin value.** `(let [[json-object 3]] (+ json-object 1))`. The use is the local. Without the `let`, it is `EPrim` with `FormVar`. Channel: type.
3. **A builtin as an argument.** `(list-map xs string-length)` is `FormVar`, not a call with no arguments. It is proved today and stays proved (measured). Channel: contract.
4. **A JSON `app` node for an operator.** `{"kind":"app","fn":"+"}` works today as the operator (measured). It becomes `EPrim` with `FormApp`, and `canonicalExpr` prints it as before. The schema enum restricts `op` nodes, not `app` nodes. Channel: contract.
5. **A JSON `op` node outside the schema.** `{"kind":"op","op":"abs"}` is refused at load from A1. The message names the 16 legal names and the `app` form. Channel: type (load).
6. **A user function named `rem`.** `(def-shell rem [a: int b: int] -> int (post (= result 7)) 7)` and a caller with the same post. Today the caller falls back (`nonlinear:rem`, measured). From A2 it is proved, and its trust report lists the guarantee. With `(post (= result 8))` in the caller it must be refuted. Channel: contract.
7. **A type predicate used under a binder with a builtin's name.** `(type Short (where [s: string] (< (string-length s) 4)))`, used in a function with a parameter `string-length: int`. A wrong caller is refuted today (measured) and must stay refuted. Channel: contract.
8. **A program that `check` refuses, run by `llmll test`.** A function-typed parameter named `first` is a local, so the evaluator calls the parameter. The gap that `llmll test` does not run `check` stays open (`TEST-TYPECHECK-1`). Channel: trust.
9. **An interface method named `abs`** (N2). Refused by `check` if D7 is accepted. Channel: type.
10. **A JSON function named `bytes#`.** It loads and passes `check` (measured). A call to it with a byte list, and a byte value passed through a user function, both gave correct `llmll test` results (measured), so no capture was reproduced. From A3 the evaluator tag is `PBytesVal`, and no name can meet it. Channel: trust (test evaluator).
11. **A user type named `RNone`** (N4). It passes `check` today. Under R6 the expression `RNone` resolves at step 2. A size-type use `(T RNone)` is decided by `TypeCheck` (section 8, item 2). Channel: type.
12. **A lambda parameter named `result`.** `(let [[g (fn [result: int] result)]] (g x))` under `(post (= result 5))`. `llmll test` refutes it, and the post check in generated code reads the outer `result` (measured). D6 does not refuse it. Channel: contract.

## Verification mapping

The proposal adds no proof obligation, predicate or clause form. Each constraint is one that the verifier already emits for the same builtin, so the fragment does not change (`LLMLL.md` §5.3.3 and §5.3.5), and nothing new goes to Lean. Programs that move from a fallback to a proof, such as edge case 6, use rules that exist today. The `op` refusal removes inputs; it adds no obligation.

The claim to defend is about the compiler: for a program that passes `check`, each name means the same thing to the verifier, the evaluator and the generated code. The A1 round trip, the entry assertions, the A2 mutations, the A6 comparison of generated code and the sweep test check it.

## Affected surface

1. New: `Builtin.hs` and `Resolve.hs` in `compiler/src/LLMLL/`, the lint with its count file and its retired-spellings list, and a CI step.
2. `Syntax.hs`, and every module that uses `EOp`. Then each module in the order of section 4, including `HoleAnalysis.hs` and `LeanTranslate.hs` in A4.
3. Every place that parses a program (Context 7). The JSON expression decoder in `ParserJSON.hs` gets the enum check.
4. Tests: about 320 literals in `Spec.hs`, `ModuleSpec.hs` and `DivSpec.hs`. The ADV10S1 pytest file changes its expected results (section 4).
5. `LLMLL.md` §8.5: one sentence. A name means the innermost binder, then a top-level or imported definition, then a builtin. With D6 and D7, also §2.1 and the interface section. The JSON-AST section states that the loader refuses an `op` name outside the enum.
6. JSON-AST schema: no change. The loader accepts fewer files: those that the schema already refuses.
7. No new builtin, syntax, FFI tier or capability.

## Risks and open questions

1. **A proof silently becomes a fallback in A2** (verification-ergonomics). The mutation for each arm and the corpus comparison are the protection. Complicates A2.
2. **The walk misses a position** (soundness). A migrated stage then sees a builtin as a user name. Most such cases become a fallback. The round trip alone does not find this, because an unresolved name also survives it. The entry assertion of section 4 finds it at each migrated stage. Blocks A2 until that assertion exists.
3. **A stage builds a node with text after resolution** (soundness, low). The entry assertion finds it. Most such cases fall back, so the effect is coverage.
4. **The size of A1 and A2** (scope). A2 can be split into the parts that read and the parts that write clauses.
5. **Conflicts with the indexed-types work** (scope). See D9 and section 8.
6. **`FormVar` is forgotten in a match** (soundness). A value would be read as a call with no arguments. A helper that returns only complete calls reduces this. Complicates A2, A3 and A6.
7. **`evalOp` has no `mod` case** (verification-ergonomics). `llmll test` returns `Stuck` on a JSON `op` `mod` node, and codegen computes it. No wrong verdict. A3 adds the case.

## Decisions for the user

- **D1. Recheck saved proofs and test records once, in release 1?** *Recommended: yes.* No change from Rev 2.
- **D2. Phase B now, later or never?** *Recommended: decide after A7.* No known bug needs it. No change.
- **D3. Make the guarded clause builtins part of the operator (`PGuarded`)?** *Recommended: yes, in A3.* No change.
- **D4. Refuse a JSON `op` node whose name is not one of the 16 schema names, when the file is loaded, in A1 (release 1)?** *Recommended: yes* (accepted by the user, changed in Rev 3). The A6 lowering of builtin `op` nodes is dropped, and so is its `codegen_semantics_version` increase. The schema does not change. This closes R2-1 and `JSON-OP-LOWER-1`.
- **D5. Does the lint need a version written in LLMLL?** *Recommended: no.* It checks Haskell sources. Rev 3 adds the retired-spellings list (section 4).
- **D6. Enforce that `result` is reserved?** The spec says so, and `check` allows it as a binder. *Recommended: refuse it as a parameter only.* That is the case that loses its proof. The precondition of review 2 is met: lambda, `for-all` and `do` binders named `result` were measured and give correct verdicts (section 7). A `let`, `match`, lambda, `for-all` or `do` binder named `result` stays legal, and the spec then says so. One test fixture uses such a parameter. This breaks any user program that has one.
- **D7. Refuse an interface method with a builtin's name?** *Recommended: yes.* A call to it is proved and then does not build (N2). No change.
- **D8. May A1 edit about 320 literals in existing tests?** *Recommended: yes, with a script, and with no change to any expected result.* The ADV10S1 tests are the one exception, under D4. No other change.
- **D9. Order with indexed types.** *Recommended (changed, accepted by the user):* `LAMBDA-BYTES-LEN-1` and `NOPOST-BODY-VC-1` ship now, independent of this design, and release 1 rebases on them. Only `(impossible)` and indexed-types stage 3 wait for release 1. Their stage 0 and stage 2 continue now.

Rev 1's D6 (merge A4 into A2) is withdrawn: the order stays, as the first review recommends.

## Hand-off on settlement

The user settled D1 to D9 on 2026-12-20. The settled revision is Rev 3. The standalone reviews `name-resolve-review.md` and `name-resolve-review-2.md` are then ready for fold-and-archive (M2). The work is code-track. The engineer hand-off is sections 2 to 6, with D1 to D9 as settled.
