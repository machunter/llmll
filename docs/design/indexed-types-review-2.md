---
name: indexed-types-review-2
title: "Professor review 2: indexed types (Rev 1)"
status: "Review of indexed-types-proposal.md Rev 1, 2026-12-20. Standalone. Findings folded into Rev 2."
date: 2026-12-20
author: professor
consumers: [user, language-team, compiler-engineer]
---

# Review 2: indexed types (Rev 1)

**Verdict.**

- **Stages 0 and 1 can start.** They need two additions to section 5 (K9).
- **Section 6 is not sound as written.** Two programs satisfy the rule and call a member of `Need` with a false condition. I built and ran both. One of them gets `✅ SAFE` from v0.50.0.
- **The structure of section 6 is good.** The cause is item (d), and the correction is small. With K1, K2 and K3 corrected, I found no other wrong program.

Findings are K1 to K13. "Run" means that I ran it on v0.50.0. "Read" means source or text only.

## Restatement

A size type is an abbreviation for a condition on a length. Index variables are solved for a length and then removed. Generated conditions are proved and erased. A fixpoint over the call graph must show that no unproved call reaches an erased condition.

## Context located

1. `compiler/src/LLMLL/TrustReport.hs:1418-1450` (`implicitParamPre`): the proposal's definition of "assumes".
2. `compiler/src/LLMLL/FixpointEmit.hs:10498-10690`: the conditions that the emitter really adds to a `pre` or `post`.
3. `FixpointEmit.hs:2776-2860`: the payload, tag and `Response` facts for a body proof.
4. `compiler/src/LLMLL/TypeCheck.hs:5105-5125`, `:5155-5156`, `:5209-5213`: the checks on `bytes[n]`, and the two places that they miss.
5. `compiler/src/LLMLL/CallGraph.hs:50-135`, `ProgramGraph.hs:108-170`: the existing call edges.
6. `LLMLL.md` §4.7: the evaluation order is unspecified.
7. `docs/design/finding-arg-position-false-safe.md`: an earlier false proof of the same kind as K1.

**Probes** are in `/Volumes/MindExt/tmp/claude/claude-501/s/280633322235/scratchpad/ixreview2/`, called `Y/` below. `v.sh` verifies a file. `run.sh` builds and runs one.

## Gaps and hazards

### K1. The rule accepts a wrong program: the length of `bytes[n]` (soundness; blocks stage 3b) — run

Item (d) says that the type checker guarantees the length of a `bytes[n]` at every call. It does not. `compatibleWith` and `structuralUnify` accept an untyped lambda parameter, `TCustom "_"`, at any type.

`Y/b9_run.llmll`, shortened. `cell` is the rewritten form of `[n: int i: (Upto (- n 1))]`:

```lisp
(def-shell cell [n: int i: int] -> int (pre (and (>= i 0) (< i n))) (post (= result i)) i)
(def-shell mid [b: bytes[32]] -> int (post true) (cell (bytes-length b) 31))
(def-shell h [xs: list[bytes[16]]] -> list[int] (post true) (list-map xs (fn [x] (mid x))))
```

| Step | Result |
|---|---|
| `Need` | `cell` only. `implicitParamPre` is empty for `mid`, so `mid` "assumes nothing" |
| `Checked` | `cell` and `mid`. Both are proved. `h` is in neither set |
| B1 to B5 | All hold |
| The same functions alone (`Y/b4_list.llmll`) | `✅ SAFE`, exit 0, no unchecked call reported |
| Built and run | `Precondition violated in cell` |

With erasure, the run-time check on `cell` is not there.

**Controls.** With `(fn [x: bytes[16]] (mid x))`, `check` refuses the program (`Y/b15_annot.llmll`). With `bytes[32]` data, the program runs correctly (`Y/b10_ctl.llmll`).

**This is also a defect in v0.50.0 today**, without size types. File it. The run-time `pre` of `cell` stops this program only because `cell` has an explicit `pre`.

The compiler's two comments disagree. `TypeCheck.hs:5105-5112` says that the check is "a DIAGNOSTIC, not a soundness gate", because the length is proved at each call. `TrustReport.hs:1429` omits the length because "the type checker enforces the size at every call". A call in a lambda has neither guarantee.

A named function with an untyped parameter does the same in `verify` (`Y/b11_named.llmll`), but GHC then refuses the generated code. So the lambda is the path that runs.

**Correction.** Do both.

1. For section 6, "assumes" is the emitter's own list: `paramRefinementPieces`, which includes the length, and the payload facts. Then `mid` is in `Need`, and the edge from `h` is an error.
2. Extend the `bytes[n]` check to `TCustom "_"`.

### K2. "Promises" has the same omission (soundness; blocks stage 3b) — run

The text says that `g` promises something "if its return type carries such a fact". "Such" refers to the definition with `implicitParamPre`. The emitter also gives a caller the length of a `bytes[n]` **result** (`bytesLenRetPost`, `FixpointEmit.hs:10657`).

In `Y/b12_ret.llmll`, `mk` returns `bytes[32]`, has no `post` and has no body proof. Its body passes a `bytes[16]` through `(fn [x] x)`. `f` proves its call to `cell` from the length of `(mk xs d)`.

- `f` is a caller of `cell`, so it is in `Checked`, and it is proved.
- `mk` is not in `Checked`, because its return type has no fact in the sense of the definition. The rule accepts the program.
- Built and run: `Precondition violated in cell`.
- Today `verify` says that the post of `mk` is "assumed and not proved". So this is a defect of the rule as written, and not an unreported verdict.

**Control:** with `(fn [x: bytes[16]] x)`, `check` refuses it (`Y/b13_retctl.llmll`).

**Correction.** Define "promises" as a non-empty effective `post`: the `post`, `returnRefinementPieces`, `bytesLenRetPost`, and the payload facts of the return type.

### K3. The proof uses an order that the language does not promise (soundness; blocks the text of section 6) — run and read

Item (b) needs more than strictness. A call that does not end must also be **earlier** than the code that uses its promise.

```lisp
(def-shell ensure [i: int] -> int (post (and (and (>= i 0) (< i 10)) (= result i)))
  (if (and (>= i 0) (< i 10)) i (ensure i)))
(def-shell f [k: int] -> int (post true) (+ (ensure k) (cell 10 k)))
```

- v0.50.0 proves `f` for every `k` (`Y/o4_plus.llmll`; also `o2_let`, `o3_arg`). The result says "proved only if they terminate".
- With the two operands exchanged, `f` is refuted (`Y/o6_rev.llmll`). So the verifier assumes left to right.
- `LLMLL.md` §4.7 says that the order of arguments, and of independent `let` bindings, is **unspecified**.

Under §4.7, an implementation can run `(cell 10 -5)` before `(ensure -5)`. Then step 4 of the lemma is false: the fact comes from a call that is not complete.

The current generated code is correct. It uses nested `case` with strict patterns, from left to right (`Y/gen_o7_run/src/Lib.hs`). The built program does not end, and does not reach `cell` (`Y/o7_run.llmll`). The control stops in `cell` (`Y/o8_ctl.llmll`).

The related problem in lazy languages is well known. A function typed `{v | false}` that does not end makes a later division "safe" ([Vazou et al., *Refinement Types for Haskell*, ICFP 2014](https://goto.ucsd.edu/~rjhala/papers/refinement_types_for_haskell.html); summary only).

**Correction.** Change §4.7 to left to right for arguments and bindings, and add a permanent test of the generated order. Otherwise `Checked` members must also have a termination proof. The first is much cheaper. Add §4.7 to section 14.

### K4. Item (d): the differences (soundness) — read, with runs where noted

| Fact in a body proof | In `implicitParamPre`? | What guarantees it | Consequence |
|---|---|---|---|
| Refinement of a parameter; refined payload of a sum or `Result` | Yes | Proof at the call | Correct. Tested with about 20 parameter shapes (`Y/d/c*.llmll`) |
| Length of a `bytes[n]` parameter | No | Nothing at a lambda edge | **K1** |
| Length of a `bytes[n]` call result | Not a parameter | Only a body proof of the callee | **K2** |
| A `map[k,bool]` value is 0 or 1 | No | The Haskell type `Bool` | Safe, and not only because of the checker |
| An enum parameter or call result is in `0..n-1` (`emitParamBind`, `cceEnumArity`) | No. **The proposal does not list it** | The type checker, and the Haskell type | Safe; list it |
| A sum parameter has a tag from its own constructors (`tagKeys`) | No. Not listed | The type | Safe; list it |
| A `Response` payload satisfies a declared fact (`RespFact.hs`, `rpRefEnvs`) | No. Not listed | The delivery rules of the checker, in the entry module only | Safe as I read it; list it |
| Lengths are not negative; a byte is in 0 to 255; facts about string literals | No | True for all values | Safe |
| Two equal calls return equal results (`CALL-CONGRUENCE-1`) | Not a parameter | For a `haskell.*` export, only trust (`LLMLL.md` §5.3.3, §4.4.4) | **K5** |
| Refined payload that the emitter cannot use | Yes, and not assumed | — | `implicitParamPre` is larger here. Harmless |

Shapes where I found no assumed fact, all run:

- **Refuted:** a pair component, a map value, a pair inside a `Result`, a `Result` inside a pair, and the result of a function-typed parameter.
- **Fallback:** a list element, a nested payload, and a sum with one constructor.
- **Reported as unchecked:** a refined lambda parameter.

Three probe files have syntax or name errors and support no claim (`c15`, `c24`, `c30`).

**"It leaves out two facts" is therefore wrong.** The count is five type-level facts, and one of them has no guarantee. Do not maintain a second list. Export one function from `FixpointEmit.hs` that returns the assumed parameter facts, and use it in the emitter, the trust report and the rule.

### K5. One more assumption of the argument: Haskell functions are deterministic (soundness; text) — run for the verdict

`Y/e/g10_ffi.llmll` tests `(>= (w s) 0)` and then calls `(cell (w s))`. `w` wraps a Haskell import and has no body proof. `f` is proved by congruence, and the rule accepts it. Without the test it is refuted (`g11_ffictl`).

If `w` returns a different value on the second call, `cell` gets a false condition. The allowed packages are pure, so I have no program that does this. The trust report already lists `ffi_assumptions`. **Correction:** add item (e) to "What this rests on", and print these rows with the program record.

### K6. Definitions of edges and exports (soundness of the definition; complicates) — run

- **`check` blocks are not sources.** `(check "cells" (for-all [k: int] (= (cell 10 k) k)))` becomes `prop_cells` in `Lib.hs`, with an unguarded call (`Y/p1_check.llmll`). `Main` does not call it. Say that it is outside the claim, or do not emit it when `cell` is in `Need`. `llmll test --emit-only` also writes Haskell.
- **"Exported to handwritten Haskell" has no definition.** The generated file starts with `module Lib where`, and `package.yaml` exposes `Lib`. Each function is visible, and properties too. Read strictly, B3 refuses every program with a size type. **Correction:** the claim covers the built executable. For a library package, export a list without `Need`, or keep the checks of `Need`.
- **The existing graph does not read clauses.** `defsOf` gives only the body, so `qualifiedCallGraph` has no edge from a `pre`, `post` or `decreases`. The rule needs a new graph.
- **B3 is too strict for `bytes-tabulate`.** Its generator is a function value, but the verifier proves its `pre` at every index (`Y/e/i3_tab`, and `i4_tabbad` is refuted). `[i: (Upto 7)]` is the natural type for a generator. Exempt it, as `unprovedEdges` does.

### K7. `Need` and `Checked` can be computed, and `Checked` is almost the whole core (ergonomic; complicates) — run, approximate

**Computable: yes.** "A promise that is a fact in the proof" is every call that the body VC translates to a callee with a non-empty effective `post`. A syntactic closure over all named callees contains this set, so it is safe. The emitter does not return the exact set today, and a sidecar does not store it. Use the syntactic closure.

**One obstacle.** For an imported function, the only record of a body proof is a sidecar entry with a `post`. The comment at `ProgramGraph.hs:108-123` says that `NOPOST-BODY-VC-1` must add a flag there. Section 9 must include it.

**Size.** `Y/size.py` applies the definitions to source text. It treats each function whose `pre` names a length as a size-type function.

| Program | Functions | `Need` | `Checked` |
|---|---|---|---|
| AoC day 2, a | 20 | 1 | 7 |
| AoC day 6, a | 62 | 5 | 56 |
| AoC day 9, b | 93 | 30 | 87 |
| AoC day 12, a | 70 | 22 | 63 |
| `netpbm-swarm/main` | 106 | 7 | 75 |
| `y4m/main` | 84 | 8 | 18 |

`Need` stays small. `Checked` grows to every contracted function in most programs, even from one size type (day 5, b-core: 5 of 44 functions give 44 of 44). So the rule means "the whole contracted core is proved, and the outer shell is free". This is practical for the AoC cores, which are already proved. But one unproved helper in a large program stops the build. Say this in "What it costs".

### K8. The folds of Z2 and Z7 are not complete (soundness of a claim, ergonomic; complicates stage 3b) — run

- **(a) Order has an effect.** Z2 says that it has none. That is true for the generated condition and false for the author's clause. `(= (bytes-get b 0) 1)` before the length condition is refused as not defined (`Y/e/w1_order`). After it, it is proved (`w2_order`). **Rule:** generated conditions come first. Today `augmentContractPre` puts the explicit `pre` first.
- **(b) `(Vec Nat n)` makes a false promise.** A list that holds -5 is accepted as `list[Nat0]`, with `✅ SAFE` (`Y/e/g2_vecnat`). This contradicts the reason for Z4. Nothing uses the fact, so no proof is wrong.
- **(c) A refined element type breaks correct code.** `head` for any `e` is proved at `int` (`g4_hdint`). At `Nat0` its result must be `Nat0`, the list gives no such fact, and the function falls back (`g3_appnat`). Here a fallback is a build error. **Rule for (b) and (c):** refuse a refined type as a type argument of a size type.
- **(d) `Buf` does not accept `bytes[32]`.** `bytes` and `bytes[n]` do not convert in either direction (`Y/e/i1_buf`; control `i2_bufctl`). `(Buf 32)` and `bytes[32]` have the same meaning and are incompatible. Give the conversion, or say it in section 11.
- **(e) Syntax.** In `(Vec e n)` and `(Stride w Old)`, the parser cannot know if an argument is a type or a value. The declaration may be in an import. The parser must keep both readings, and name resolution decides. `(T1, T2)` is a pair type, so a comma is sufficient to separate the two forms. Today `:type-params` on `type` is a parse error.
- **(f) An alias for a size type is not covered.** `(type Row (Vec int 8))` is neither a parameter nor a return type. `expandAlias` would give `list[int]` and lose the size. Refuse it, or expand it before Z4. Do the same for `def-interface` entries and Haskell import entries.

### K9. Generic functions, `(impossible)` and B4 (ergonomic; small blocks on stages 1 and 3b) — run

- **A generic function with no caller is not verified.** `tl` with the body `(list-empty)` and a wrong `post` gives `✅ SAFE` (`Y/e/g1_uninst`). With one caller it is refuted (`g12_inst`). `app` and `tail1` in section 1 are generic, so a library author sees `SAFE` for anything. The safety of a program is not affected. **Correction:** `verify` proves one instance at an opaque type, or it reports "not verified" in the headline.
- **M2 does not cover a lambda.** In a proved function, a lambda body has no proof. The absurd call there is only "unchecked" (`Y/e/g8_lambdaimp`). State M2 for "a place with no proof": a lambda, and a generic function with no instance.
- **M1 must include a fallback.** A counterexample that depends on a partly known builtin gives a fallback, and not a refutation.
- **B4 has no implementation.** v0.50.0 reports `✅ SAFE` for a contradictory `pre` (`Y/e/v1_vac`, `v2_vac`, `v3_vac`). `--strict-verify` prints only "Trivial valid implementation". `Feasibility.hs` tests spawned holes only, supports `int` and `bool` only, and accepts when it cannot decide. So edge case 10 has no tool. B4 is not needed for the claim; file it as a prerequisite or remove it.

### K10. The program record (soundness; complicates) — read

The idea is correct. Add these points.

- The hash covers the **resolved** import closure. `LLMLL.md` §8.2 uses two roots, so a new local file can replace a module from `~/.llmll/modules/`. The build must compute the closure again, and compare path and content.
- The build uses the same bytes that it hashed. If it reads a file twice, an edit between the two reads is accepted.
- Include the entry file, the grammar mode, the selected rule (`Need` or strict), and expanded `?scaffold` text.
- An import is proved by its sidecar, and not by this run. Record the sidecar's evidence keys, or verify all modules again.
- Do not accept a result from `--leanstral-mock`.
- Routes that the list omits: `test`, `test --emit-only` and `build --wasm`. Put the check in the code generator's entry point, and not in each command.
- Nothing protects the generated Haskell after it is written. State this limit.

### K11. Index variables: attacks and small rules (ergonomic; does not block)

| Attack | Result |
|---|---|
| I1 with `n + k`, `k` a value parameter | Correct. `n = length - k`, and I4 gives the condition. A `drop` that accepts a negative `k` is refuted, not accepted (`Y/e/i6_neg`) |
| `k` with a type that names `n`, such as `(Upto n)` | No cycle. `n` is a length minus `k`, and the type of `k` becomes a condition |
| Two parameters that fix `n` | Correct by I3. The order of parameters changes the term and not the meaning |
| `(* rows cols)` with the factors exchanged | Proved (`Y/e/i5_mat`) |
| A parameter or binder with the name `list-length` | `check` refuses it when it is applied (`g5`, `g7`). A top-level `list-length` is refused (`g6`) |
| `c - n` | Not listed in I1. Say that it does not fix `n` |

Three rules are missing.

1. An index variable cannot have the name of a parameter, a type parameter or a constructor.
2. The replacement must use the existing safe join (`joinClausePieces`, `compilerHeadTag`). I5 covers variables, and not a legal binder called `and`. v0.50.0 corrected this same defect (`ADV12-IMPLICIT-CAPTURE`).
3. Section 11 must say that a matrix has no index variables. `(= (list-length xs) (* r c))` does not have the form of I1, so `r` and `c` are ordinary arguments.

### K12. Section 9 is not complete (scope)

Add these rows:

| Item | Source |
|---|---|
| The `bytes[n]` check for an untyped lambda parameter | K1 |
| Evaluation order in `LLMLL.md` §4.7 | K3 |
| A body-proof flag in the sidecar for a function with no `post` | K7 |
| Generic functions with no instance; a vacuity check | K9 |
| A conversion between `bytes` and `bytes[n]` | K8 (d) |
| `Result` with a payload refined by `string-length`: solver error | Run, `Y/d/c26_str` |
| `(if (map-get p 1) 1 0)` on a `map[int,bool]`: solver error | Run, `Y/d/c27_boolmap` |
| A function parameter that returns a `Result`, then `match`: solver error | Run, `Y/d/c13_fnres` |

The solver errors stop with exit 1, so they accept nothing.

### K13. States and literature, brief (scope)

- T7 turns a state index into a marked condition, and that condition is also erased. But `Need` starts only from a **size** type. Write "size or state type".
- `-Werror=incomplete-patterns` applies to the whole generated file. The file has a runtime prelude and other matches, so T8 needs a test on existing programs, or a separate module.
- Section 17: I found no wrong citation. Add *Refinement Types for Haskell* for item (b).

## The folds of the first review

| Finding | Fold |
|---|---|
| J1 | **Incomplete.** The source is right for payloads and wrong for `bytes[n]` (K1, K4) |
| J2 | Correct in structure. "Promises" is too small (K2) |
| J3 | Correct for clauses, lambdas and `def-main`. `check` blocks are missing (K6) |
| J4, J6, J7, J8 | Correct |
| J5 | Correct for variables. Use the existing tags for heads (K11) |
| J9 | Correct. (b) creates K8 (b) and (c) |
| J10 | Correct rows; more are necessary (K12) |
| J11 | Correct; two cases to add (K9) |

## The lemma, step by step

| Step | Result |
|---|---|
| 1 | Valid. "Start time" needs a total order, so it needs K3 |
| 2 | Valid when B3 and the edge definition are corrected (K6). A lambda activation belongs to the function that contains it |
| 3 | "There is nothing to break" is false for `mid` in K1 |
| 4 | Valid with K2 and K3. It also needs "earlier on this path" |
| 5 | Valid |

**Can a fact from a call be used before the call is proved and done?** I found no case. The probes in `eager/` use only a callee with a `pre`. I used a callee with **no** `pre` whose promise is true only if it ends. This is a stronger test. In eight programs, the call was in a place that is skipped at run time: the right side of `or`, `and` and `=>`, an `if` arm, a `match` arm, and an `if` inside an argument. All eight are refuted (`Y/s1` to `s6`, `s8`, `s10`). The control with an unconditional call is proved (`s7`). Add these to the permanent test.

Other attacks that failed:

- Two modules with different types called `Idx`: refused as a duplicate (`Y/x/a1`, `a3`).
- A function parameter that returns `Nat0`: not assumed (`Y/d/c12`).
- A generic instance at `Nat0` with an unrefined payload: refuted (`c31`).
- `await`: no runtime creates a promise, so concurrency does not apply (read).

## Recommendation

1. **Start stages 0 and 1 now.** Write M1 and M2 as in K9 first.
2. **File K1 as a soundness defect of v0.50.0** and correct it before stage 3. It does not need this design.
3. **Write Rev 2 of section 6 before stage 3a:** one shared list of assumed facts (K1, K2, K4), left-to-right order in §4.7 (K3), items for FFI and order in "What this rests on", and exact meanings of edge and export (K6).
4. **Keep the rule.** Do not replace it with the strict gate. But describe `Checked` honestly as "nearly the whole contracted core".
5. **Put `b9_run` and `b12_ret` in the witness table**, with the controls.
6. **In section 3:** put generated conditions first, and refuse a refined type argument.

## Open questions for the language-team

1. Is the claim about the built executable only, or also about a library package? B3 depends on this answer.
2. Does left-to-right order in §4.7 conflict with any accepted program or planned optimization?

## Limits of this review

- No tool implements the rule. I applied it by hand. The runs show `verify` verdicts and built programs with run-time checks on, and not erased code.
- The numbers in K7 come from a text-based script, and not from the emitter. Lambda edges inside `Checked` were not counted.
- I did not run `def-main` programs with a `Response` fact, `def-interface` laws, `letrec` (my probe had a syntax error), or a `let` with a refined annotation. The S-expression parser refused my form of that annotation.
- I did not find a nondeterministic Haskell export for K5.
- I did not test states, and I did not build a parser for the new syntax.
- Generated order was read in the Haskell text and run once. I did not examine GHC's optimized output.
