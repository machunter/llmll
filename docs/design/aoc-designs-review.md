---
name: aoc-designs-review
title: "Professor review: the four usability-batch drafts (B4 if-term, B5 container-length, B12 contract-call, B3 verdict-promise)"
status: "Review, 2026-12-08. Standalone; the language-team folds it on revision."
date: 2026-12-08
author: professor
reviews:
  - if-term-proposal.md (Rev 0)
  - container-length-proposal.md (Rev 0)
  - contract-call-proposal.md (Rev 0)
  - verdict-promise-proposal.md (Rev 0)
base: "branch docs/roadmap-readable, 88e3b98c"
---

# Professor review: B4, B5, B12 and B3

## Restatement

The four drafts widen the verifier fragment for the shapes that the AoC agents hit most often.

- B4 translates an `if` in every position. It lifts an `if` in atom position to a `let` (R1). It joins a pure let-bound `if` to one `ite` binding (R2). It keeps the path split at the tail (R3).
- B5 gives about twenty list and string builtins an assumed, disclosed length lemma on a fresh result term.
- B12 lets a clause name a user function. The emitter replaces the call with a defining term: an equation post (E1) or a non-recursive exact body (E2).
- B3 gives a no-post function a body VC with post `true`, makes the strict flags say what they do, and lets a `def` call a same-file `def` in one solver run.

The user decisions at the top of each draft are settled. This review does not reopen them. No decision creates a soundness problem.

## Context located

1. `compiler/src/LLMLL/FixpointEmit.hs:5652-5672` (`atomize`): the hoist does not descend into `ELambda` (the `_` case). R1 inherits this, which it needs.
2. `FixpointEmit.hs:5255`: the emitted constraints have no κ variables, so qualifiers feed only `wf` inference. Each constraint is a closed QF formula. This decides the B4 completeness question.
3. `compiler/src/LLMLL/AbstractionCone.hs:127-150, 221-227`: ABSTRACTION-LEN-EXACT-1 frees `L_x` from the abstraction set D only for an **exact length equation**, listed in `exactLengthBuiltins`. A lemma counts only when its call is on the path of that constraint.
4. `LLMLL.md:3069, 3079, 3112, 3113, 3117, 3125, 3142`: the signatures. `list-append` adds one element. `range` is half-open. `string-slice` clamps. `string-char-at` returns `""` out of range.
5. `compiler/src/LLMLL/RuntimePure.hs:107-127, 172-173, 241-245, 482-490` and `CodegenHs.hs:304`: the evaluator uses `String` and `Data.Char` simple case mapping, so `string-upper` keeps the length. Codegen has a separate cached-array path for `string-char-at` and `string-slice` (STR-INDEX-LINEAR-1). So there are two implementations, not one.
6. `RuntimePure.hs:173`: `string-trim` uses `isSpace`. `isSpace` also strips `\v`, `\f` and U+00A0. `LLMLL.md:3117` names four characters only. This is spec drift. The B5 lemma `S(r) ≤ S(s)` stays true.
7. `LLMLL.md:335-343` (§0.1 strict-tier statement) and `:1269` (strict-core conjuncts): the strict core admits recursive cycles at partial correctness. These sentences are DRIFT-CT-3 governed (`scripts/norm-claims/registry.json`).
8. External sources:
   - Flanagan and Saxe, "Avoiding exponential explosion: generating compact verification conditions", POPL 2001.
   - Leino, "Efficient weakest preconditions", IPL 93(6), 2005.
   - Vazou et al., "Refinement Reflection: Complete Verification with SMT", POPL 2018.
   - The Liquid Haskell `inline` annotation (non-recursive functions inlined into the logic).
   - Clarke et al., "Counterexample-guided abstraction refinement", CAV 2000.
   - Jackson, *Software Abstractions* (small-scope hypothesis).

I ran no `llmll verify` for this review. Each claim below rests on the code and spec lines cited.

## Gaps and hazards

Ranked by severity.

### H1. B5 calls every admitted lemma "exact", but three lemmas are bounds. Soundness (false refutation).

**Source.** container-length §"The admission rule", last paragraph: "A lemma that meets the rule is exact in the ABSTRACTION-LEN-EXACT-1 sense". `AbstractionCone.hs:221` admits only exact equations.

**Why the claim is false.** A refutation that rests only on lengths is real when every length model of the constraint is realizable by concrete containers. A *functional* lemma defines `L(r)` from argument lengths and integer arguments, so any model is realizable. A *bound* lemma is not functional:
- `list-filter`: `0 ≤ L(r) ≤ L(xs)`;
- `string-trim`: `0 ≤ S(r) ≤ S(s)`;
- `int-to-string`: `S(r) ≥ 1`.

The true length depends on content or on `n` (the digit count is not linear). A model can pick a length that no run produces. This is the spurious-counterexample case of CEGAR.

**Counterexample.**

```
(def-shell digits [n: int] -> int
  (pre (and (>= n 0) (< n 10)))
  (post (<= result 1))
  (string-length (int-to-string n)))
```

The post is true for every `n` in `[0, 9]`. The solver finds `S(r) = 2`, which satisfies `S(r) ≥ 1`. If `int-to-string` enters `exactLengthBuiltins`, the verdict is `refuted` and the exit is 1, for a correct program.

**Bite.** The proposal as written blocks on this. The fix is a membership list (Recommendation B5-1).

### H2. B12: E2 must reuse the body translation of `f`, and the meet must follow contract-reference edges everywhere. Soundness (false `verified`).

**Source.** contract-call §2 (E2 "translates exactly"), §3 U3 ("translates with `exprToPred`"), §5 (meet, evidence key, strict core).

**Two separate defects.**

(a) **Two translators.** The proposal defines the E2 term with the clause translator `exprToPred` (`FixpointEmit.hs:4705`). The body of `f` is verified with `bodyToPredM`. These are different functions. If they ever disagree on a construct, the unfolded term is not the value that `f` computes. Examples of such constructs: a constant divisor, a `strLen` reflection, a lowered `and`. E2 is sound only when the defining term is the same closed term the body VC of `f` used.

(b) **Contract-reference edges must reach every function whose constraints hold the unfolding.** This is not only the function that names `f`. Take a refuted E1 source:

```
(def-shell inc [x: int] -> int (post (= result (+ x 1))) (+ x 2))   ; refuted
(def-shell g [a: int] -> int (pre (= (inc a) (+ a 1))) a)
(def-shell h [] -> int (post (= result 5)) (g 5))
```

After unfolding, the call-site obligation of `h` is `5 + 1 = 5 + 1`, which is valid. At run time, `inc 5 = 7`, so the `pre` of `g` fails. `h` is sound only if its level meets the level of `g`, and the level of `g` meets `inc` through a contract edge. The same holds across modules: an importer's call-site obligation unfolds the `pre` of `g`. The draft's section 5 states the meet "for a clause". It must state the meet for the function record. It must also add contract edges to three places: the strict-core closure, the evidence key, and the importer's sidecar read.

**Bite.** (a) needs no extra code if the term is taken from the body emission. (b) is specification text plus one graph union, and the soundness adversary must test it.

### H3. B5 parity cells sample. They do not decide the lemmas, and codegen has a second implementation. Soundness (false `verified`).

**Source.** container-length "PBT parity cells" and Risk 1. `CodegenHs.hs:304` (cached-array path) and `RuntimePure.hs:482-490` (the `_ref` versions).

**Why it matters.** A random property run tests the lemma at random points. A wrong lemma gives a false `verified` on every program that relies on it.

The inputs that matter are small and structured:
- the empty container;
- a one-element container;
- negative, zero and out-of-range indices;
- a transposed slice pair;
- `ß` and other characters with a non-simple case mapping;
- a lone surrogate.

The small-scope hypothesis applies directly here.

**Bite.** It complicates the release gate. It does not block the design (Recommendation B5-2).

### H4. B4 question: does the mixed join and split encoding lose completeness? No, for R2 as drafted. Completeness (answer).

**Reasoning.**
- The constraints contain no κ variables (Context 2). Each constraint is a closed QF-LIA formula, possibly with uninterpreted `strLen`/`listLen`.
- For a pure `if`, `t = ite(c, a, b)` is equivalid with the two-path split. This is the passive-form equivalence of Flanagan and Saxe, and Leino.
- Descent obligations stay complete. A recursive call never sits in a joined arm, because a call is not pure. So the descent obligation of each call keeps its arm guard in its environment. A joined sibling contributes only a valid equation to that environment.
- Termination is therefore unaffected.

The cost of the join is only in localization. That is the reason R3 keeps the tail split.

### H5. B4 question: may R2 extend to arms that hold a call? Yes, under guarding, not under "the result is unused". Soundness (scope of a later revision).

**The test.** The proposed criterion ("the call's result is unused by the post") is the wrong test. A call adds three items:
- a `pre` obligation;
- a descent obligation;
- the callee's post as a hypothesis.

The post hypothesis can make the other arm vacuous even when nothing reads the result. The correct rule is the guarded encoding (Flanagan and Saxe §4):
- emit each obligation of an arm with the arm guard in its environment;
- give the continuation each fact of the arm only as `c ⇒ fact`;
- bind `t = ite(c, r_a, r_b)`.

**Two costs.**
- Every fact source must take a guard premise: callee posts, DIV-VAR-1 `D0`/`G` facts (`ProductFacts.hs:84`), payload tag facts, and B5 lemmas. One unguarded source makes the other arm vacuous. That is the SCRUT-* false-`verified` pattern again.
- The cone's position rule (`AbstractionCone.hs:143-150`) counts a lemma only when its call is "on this constraint's path". A joined call is on no single path, so the cone rule must be restated for guarded facts.

**Bite.** It does not affect Rev 0. Defer it to a later revision with its own adversary pass.

### H6. B5 question: is a refutation that rests on a tag-correlated `Result` lemma still exact? Yes, on two conditions. Soundness (answer).

**Why it is exact.** The arm lemmas of `list-head`, `list-tail` and `list-nth` together characterize the tag by lengths, in both directions:
- Success when `L(xs) ≥ 1` (or `0 ≤ i < L(xs)`);
- Error when the condition is false.

So the arm in a model is the arm that a concrete list of that length takes. A list exists for every length, with unconstrained elements. So a model that rests on these lemmas and on functional lemmas only is realizable. The bug twin of edge case 1 is a genuine refutation.

**Condition 1.** Both arm lemmas must be emitted. An Error-arm lemma alone is a bound, which falls under H1.

**Condition 2.** Each lemma must sit only in its own arm's constraints. If the refutation also reads the payload content (the element from `list-head`), the existing cone rule makes it fall back, and that is correct.

### H7. B3 question: does proving a same-file caller and callee in one solver run create a circular assumption? No, given acyclicity and the post-solver meet. Soundness (answer, two amendments).

**Why it is sound.**
- The constraints are independent closed formulas (Context 2). An UNSAFE callee constraint does not change the validity of the caller constraint.
- The caller constraint is valid *relative to* the callee post. That is assume-guarantee over a call graph.
- The `core-recursion` error makes the same-file `def` graph acyclic. Over a DAG, the composition is sound by induction on topological order (the non-recursive procedure rule of Hoare logic). Circularity needs a cycle, and the draft forbids one.
- The separate-run sidecar gave no extra soundness. It gave the same meet, persisted.

**Amendment 1.** The meet and the post-solver gate must treat every non-SAFE callee result as not `verified`: `refuted`, `ill-defined`, `resource-limit` and solver `error`. The draft names only "assumed, refuted or ill-defined".

**Amendment 2.** The draft must say how the sidecar is written when the callee fails. VERIFY-REFUTED-SIBLING-1 (B8a) must exclude same-file callers, transitively. Otherwise a partial-run sidecar can record a caller as `verified`.

### H8. B12 E2 is the Liquid Haskell `inline`, not reflection. Scope (answer, side conditions).

**Precedent.** E2 unfolds a non-recursive, total definition into the logic. In Liquid Haskell this is `{-@ inline @-}`, not `reflect`. Reflection (Vazou et al. 2018) is for recursive definitions. It adds an uninterpreted symbol with an equation that is instantiated at each call, and it needs PLE for completeness. E2 needs no axiom, so the draft's soundness argument holds.

**Side conditions beyond totality and exactness:**
- (i) The term is the body-VC term of `f` (H2a).
- (ii) Unfolding substitutes into the *translated, name-resolved* term. Free names in the body bind at the definition site, so a shadowing name at the call site cannot capture them.
- (iii) Let-binders in the body are substituted away before the term enters a clause, so the clause gets no binder.
- (iv) The evidence key folds the body of `f`, which the draft already says.

**On question 2 (E1).** The evidence meet is the right composition. The `pre` of `f` enters as a proof obligation (`wd`), not as an assumption. So it needs no place in the trust closure. The post of `f` is verified relative to that `pre`, and to the callees of `f` through the transitive meet. U5 adds termination. Under those conditions, `f(t̄) = e[t̄/x̄]` holds at every site where the `wd` obligation holds. H2b is the one condition the draft lacks.

### H9. B3 NOPOST-BODY-VC-1 changes DRIFT-CT-3-governed text. Spec drift.

**What changes.** `LLMLL.md:1269` (conjunct (a), "covers every function with a body and no `post`") becomes false.

**What else must change.** The §0.1 statement at `:335-343` must say "no assumed fact", not "every function proves a post". In the same change, each registry row that pins this text must be updated. Otherwise `scripts/norm_claims_gate.py` fails the pull request.

**Partial correctness.** A recursive no-post `def-shell` with no discharged `decreases` is admitted at partial correctness. That matches the existing strict-tier policy (`:337`, "recursive cycles included at partial correctness"). The draft should say so, so that no reader takes "body checked" to mean total.

### H10. Minor findings. Ergonomic and drift.

1. **B3: base "Proved" on the meet.** A function whose own VC is SAFE but whose callee is assumed must not count as proved.
2. **B4: lift with `normTail`.** The R1 lift must normalize the lifted `if` with `normTail`, as the AND-GUARD-PRE-1 case already does (`FixpointEmit.hs:5656-5659`). If it normalizes with `atomize` instead, a call in an arm can move out of the arm.
3. **B5: `string-trim` drift.** Correct `LLMLL.md:3117` to say "Unicode whitespace (`isSpace`)", or narrow the runtime. This is outside this batch's scope; file it as a row.

## Recommendation

**B4 (if-term): settle with amendments.**

- **B4-1.** Define one purity predicate. Share it between R2 and the R2 tests (draft Risk 1).
- **B4-2.** The R1 lift normalizes the `if` with `normTail` and never crosses an `ELambda` (H10.2, Context 1).
- **B4-3.** Record the H4 answer. R2 as drafted loses no completeness, and that includes termination.
- **B4-4.** Defer R2 for arms that hold a call to a later revision, under the guarded rule of H5. Drop the "result unused" criterion.
- **B4-5.** Land drift fixes D1 and D2 in the same release.

**B5 (container-length): settle with amendments.**

- **B5-1.** Exactness covers functional lemmas only. Add these to `exactLengthBuiltins`:
  - lists: `list-empty`/`[]`, `list-prepend`, `list-append`, `list-reverse`, `list-sort`, `list-sort-by`, `list-map`, `range`, `list-take`, `list-drop`, `list-split-at`, and the paired arm lemmas of `list-head`, `list-tail` and `list-nth`;
  - strings: `string-concat`, `string-slice`, `string-char-at`, `string-upper`, `string-lower`.

  `list-filter`, `string-trim` and `int-to-string` stay bounds. A refutation that rests on one of them falls back as `abstraction:app:<name>` (H1).
- **B5-2.** Run each lemma as an exhaustive small-scope check, in addition to a random property. Check both runtimes, including the codegen cached-array path. Scope: every string up to length 3 over an alphabet with ASCII, `ß`, a non-BMP character and a lone surrogate. Every list up to length 4. Every integer argument in `[-3, 6]` (H3).
- **B5-3.** Emit both arm lemmas of each `Result` builtin, and only in their own arms. Keep the payload content abstract (H6).
- **B5-4.** Disclose each lemma per function: the trust-report line of a function names the lemmas its verdict rests on, as `collectBuiltinAxioms` does for the existing fourteen.

**B12 (contract-call): settle with amendments.**

- **B12-1.** Take the E2 defining term from the body emission of `f`, not from a second translation (H2a). Apply side conditions (ii) to (iv) of H8.
- **B12-2.** Attach the meet to the function record, not to a clause. Union the contract-reference edges into four places: the trust meet, the strict-core closure, the evidence key, and the importer's sidecar read. Add the `inc`/`g`/`h` program of H2b as a must-fail adversary cell.
- **B12-3.** Cite the Liquid Haskell `inline` as the precedent for E2, and reflection as the route for a later recursive E2 (H8).
- **B12-4.** Edge case 4 and Risk 4 still describe the contract cycle as a warning. Change both to the settled `check` error.

**B3 (verdict-promise): settle with amendments.**

- **B3-1.** The meet and the gate treat `refuted`, `ill-defined`, `resource-limit` and solver `error` alike, as not verified (H7).
- **B3-2.** State that a sidecar written after a failed same-file callee never records a transitive caller as `verified`. Coordinate this with VERIFY-REFUTED-SIBLING-1 (H7).
- **B3-3.** Update the DRIFT-CT-3 registry rows for `LLMLL.md` §0.1 and `:1269` in the same change. State the partial-correctness status of a recursive no-post function (H9).
- **B3-4.** Compute "Proved" at the meet level (H10.1).

**Order.** None of these findings changes the usability-first order. H1 and H2 are the two findings that the soundness adversary must target first in B5 and B12.

**Decisions for the user.** None of these findings needs a user decision. The one optional decision is the timing of H5, the guarded join for arms that hold a call. I recommend a later revision.
