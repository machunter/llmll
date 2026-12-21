---
name: contract-call-proposal
title: "Contract calls: a pre or post may name a user function (POST-CALL-XMOD-1)"
status: "Rev 2, SETTLED 2026-12-19 (user-approved) — condition U6 added; Rev 1 was settled 2026-12-09 with the professor amendments folded. Batch B12 of aoc-batching-proposal.md (Rev 0a, order 3, usability first). Review: docs/design/aoc-designs-review.md, folded in the appendix."
date: 2026-12-08
author: language-team
rows: "POST-CALL-XMOD-1 (G1, DECIDE). Touches CLAUSE-WELLDEF-1 (shipped v0.37.0), CALL-CONGRUENCE-1, HASH-PRE-ASYM (EvidenceKey), and B4 (if as a term, separate proposal)."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

> **User decisions 2026-12-08.** A cycle among contracts that name user functions is a `check` ERROR, not a warning (it would also loop at run time). The rest awaits the professor review. Settlement 2026-12-09: Rev 1 SETTLED as written.


# Contract calls: a `pre` or `post` may name a user function

> **Rev 2 (2026-12-19, user-approved).** Adds condition U6, attack A10 and edge case 9. An attack on a later design ([`reflection-attack-2.md`](reflection-attack-2.md), F1) found a false `verified` that U1 to U5 admit. A callee's proof assumes a refinement inside a payload type, such as `Result[Nat, string]`. That refinement is not in the callee's effective `pre`, so a contract call owed nothing for it. Nothing had shipped.

> **Rev 1 (2026-12-08).** Folds the professor review [`aoc-designs-review.md`](aoc-designs-review.md) (H2, H8; recommendations B12-1 to B12-4) and the user decision of 2026-12-08. Changes from Rev 0: (1) the E2 defining term is the term `f`'s own body VC used, taken from the body emission, not a second translation by `exprToPred` (H2a); (2) E2 is framed as the Liquid Haskell `inline`, with two more side conditions: names bind at the definition site, and `let` binders are substituted away (H8); (3) the evidence meet attaches to the function record, and contract-reference edges join the trust meet, the strict-core closure, the evidence key and the importer's sidecar read (H2b); (4) a new must-fail witness, `inc`/`g`/`h` (attack A9); (5) a contract cycle is a `check` error everywhere in the text (user decision; review B12-4). Both Rev 0 professor questions are answered. The full mapping is in the appendix.

## Restatement

Today a `pre` or `post` that applies a user function is outside the contract fragment. The function falls back with `contract-post-outside-fragment … Refused by: app:<f>`, and its post is assumed. Agents therefore restate every predicate inline in every contract. The AoC report names this as its largest cost: two of three agents generated their LLMLL from Python templates to do the inlining, and one solution is 23 KB, mostly repeated formulas. This proposal decides when a contract may name a user function and what the verifier does with the call.

## Context located

1. `docs/roadmap/active.md#post-call-xmod-1`: the row, the netpbm and swarm friction (`3*(w-1-i/3)+(i mod 3)` written nine times), and the AoC evidence (B2).
2. `scripts/tests/fixtures/aoc2026/frontend/b2.llmll`: witness. Measured on llmll 0.45.2 today: `nx` falls back, `contract-post-outside-fragment`, `Refused by: app:lt`, exit 0, `1 assumed, not proved: nx`.
3. `compiler/src/LLMLL/FixpointEmit.hs:4705` (`exprToPred`): the clause translator has no case for a user call (also recorded at `post-conj-split-proposal.md:79`).
4. `compiler/src/LLMLL/FixpointEmit.hs:2276-2290`: a clause that does not translate gives `FallbackContractPost` or `FallbackContractPre`.
5. `LLMLL.md §3.4.4` (W-Catalog, `Σ_ref`): user functions are excluded from refinement-alias predicates. This proposal does not change aliases (edge case 7).
6. `LLMLL.md §5.3.3` "Opaque calls add no symbol" and CALL-CONGRUENCE-1 (`FixpointEmit.hs:699-760`): how a body call is translated today (a fresh result variable plus the callee's post as a hypothesis).
7. `LLMLL.md §5.3.4`: a body VC is proved "relative to the callee contracts and builtin axioms it assumes". The trust report meets a caller's level with its callees' levels (`Syntax.hs:681`, `evidenceMeet`).
8. `docs/design/clause-welldef-proposal.md:164, :561`: CLAUSE-WELLDEF-1 lists a user call in a clause as "not admitted, run time only" and predicts that its `pre` becomes a well-definedness obligation by the same rule.
9. `compiler/src/LLMLL/EvidenceKey.hs:1-40` (HASH-PRE-ASYM): a record's key folds the contracts of the functions its BODY names. It does not fold functions that only its contracts name.
10. `docs/design/image-library-proposal.md:142, :459`: the raster library restates index arithmetic in each `*-at` post for the same reason.

No in-flight draft exists on this topic. Drift found: none between `LLMLL.md` and the code on this point. The spec says user calls are outside the contract fragment, and the code agrees.

## Design proposal

### 1. The rule in one paragraph

A clause (`pre`, `post`, and a refinement on a parameter or return, after `augmentContractPre`/`augmentContractPost`) may apply a user function `f` when `f` is **unfoldable**. The verifier replaces the call `(f a₁ … aₙ)` with the term `e[a₁/x₁ … aₙ/xₙ]`, where `e` is `f`'s **defining term**. The clause gets one well-definedness obligation per call: `f`'s effective `pre` at the arguments. The caller's clause evidence is met with `f`'s post evidence and termination evidence. No new function symbol enters the solver, so `Σ_auto` does not change.

### 2. The defining term

A function has a defining term when one of two sources gives one. The first source that applies wins.

- **(E1) Equation post.** `f`'s effective post has a top-level conjunct `(= result e)` or `(= e result)`, where `result` does not occur in `e`. Then `e` is the defining term. This is the netpbm and swarm case (`get-w`, `hflip-sample`).
- **(E2) Inlined body.** `f` is a non-recursive `def` (strict core, so it has no lambda), and its body translates **exactly**. Then the body is the defining term. "Exactly" means the translation adds no fresh variable: no call to an opaque or contracted function, no abstracted product or division, and no `string-code-at` or other partial axiom. A body that calls another unfoldable function is exact when that call unfolds. This is the AoC case: `(def lt [a: int b: int] -> bool (< a b))` needs no restating post.

E2 removes the friction that E1 leaves. With E1 alone, the agent must still write `(post (= result (< a b)))` above `(< a b)`. The AoC witness `b1.llmll` shows agents do write it, but only because the report's guide told them to.

**Precedent (Rev 1, H8, B12-3).** E2 is the Liquid Haskell `inline` annotation: a total, non-recursive definition is unfolded into the logic. It is not refinement reflection. Reflection (Vazou et al., *Refinement Reflection*, POPL 2018) is for recursive definitions: it adds an uninterpreted symbol with an equation instantiated at each call, and it needs proof by logical evaluation (PLE) for completeness. E2 adds no symbol and no axiom, so no instantiation strategy is needed. Reflection is the route for a later recursive E2. Until then, a recursive function gives no defining term by E2. It can still give one by E1, for example a closed-form post `(= result (/ (* n (+ n 1)) 2))` on a measured `sum-to`.

**Where the E2 term comes from (Rev 1, H2a, B12-1).** The E2 defining term is the closed term that `f`'s own body VC used. The emitter takes it from the body emission of `f` (`bodyToPredM`). It does not translate the body a second time with the clause translator `exprToPred` (`FixpointEmit.hs:4705`). The two translators are different functions. If they ever disagreed on a construct, the unfolded term would not be the value `f` computes, and the caller could verify against a value `f` never returns. Examples of such constructs are a constant divisor, a `strLen` reflection and a lowered `and`. Taking the term from the body emission removes the second translator, so no extra code is needed to keep two translators in step.

**Side conditions of E2 (Rev 1, H8).** Totality and exactness are not enough. E2 also needs these:

1. The term is the body-VC term of `f` (above).
2. The term is substituted *after* translation and name resolution. A free name in the body binds where `f` is defined. A name at the call site that shadows it cannot capture it.
3. Every `let` binder in the body is substituted away before the term enters a clause. A clause receives a closed term with no binder.
4. The evidence key folds the body of `f` (section 5).

### 3. Unfoldable

`f` is unfoldable at a call site when all of these hold. Each condition is decided before the solver runs, from source, so `check` and `verify` give the same answer. U6 is new in Rev 2.

| # | Condition | Why |
|---|---|---|
| U1 | `f` is a user `def` or `def-shell` of this module, or an exported one of an imported module. It is not a builtin, an FFI entry, or a function-typed parameter. | A builtin in a clause is already decided by `Σ_auto`. An FFI entry has no body or proved post. A parameter has no definition. |
| U2 | `f` has a defining term (E1 or E2). | Section 2. |
| U3 | The defining term translates at the clause position. An E1 term is a clause term already and translates with `exprToPred`. An E2 term is the body-VC term of `f` (section 2) and must be closed after `let` substitution. Without B4, an `if` in the term does not translate, so `f` is not unfoldable. | The unfolded term must stay inside the fragment. |
| U4 | The **contract-reference graph** is acyclic. Its nodes are functions. It has an edge `g → f` when `g`'s clauses or `g`'s defining term name `f`. A cycle is a `check` error that names it (user decision 2026-12-08), so no function on a cycle reaches the verifier. | Unfolding must terminate. At run time, a cycle of contract checks would also not terminate (edge case 4). |
| U5 | `f` is total. A non-recursive `f` whose body calls only total functions is total. A recursive `f` is total only when its SCC is descent-discharged (`erTerminationVerified`). | An equation post holds only on runs that end. A defining term of a function that may not end describes no value (edge case 3). |
| U6 | After aliases are expanded, no parameter type of `f` has a refinement or a `bytes[n]` length below its top level. This covers a `Result` or pair component, a list element, a map value, and a constructor payload. | The proof of `f` may assume such a refinement. `augmentContractPre` folds only top-level refinements and lengths into the effective `pre`, so the `wd` obligation of the call would not check it (A10). |

U5 has a same-run case. The descent result of a same-module recursive `f` is known only after the solver runs. The verifier unfolds `f` (E1), and the caller's evidence is met with `f`'s termination evidence (section 5). So a caller can be `verified` only if `f` is proved total in the same run. A call to an imported recursive `f` reads `erTerminationVerified` from `f`'s sidecar, as strict-core admission does today (`TypeCheck.hs:1398-1440`).

### 4. Semantics

Write `⟦c⟧` for the translation of clause `c` into the constraint language. The new case:

```
  f unfoldable,   def(f) = λx̄. e,   ⟦aᵢ⟧ = tᵢ
  ─────────────────────────────────────────────── (Unfold)
  ⟦(f a₁ … aₙ)⟧ = ⟦e⟧[t̄/x̄]

  wd obligations of the clause  +=  { H ∧ C ⟹ preₑff(f)[t̄/x̄] }
```

`H` is the clause's environment and `C` is the path condition at the call (CLAUSE-WELLDEF-1 Rev 3 §4.2). The `wd` obligation uses the existing `emitWd` (`FixpointEmit.hs:2295-2310`), so a call with a false `pre` gives the existing `ill-defined` verdict, not a fallback.

Substitution is capture-avoiding. Arguments are translated once and bound to fresh names before substitution when an argument is not a variable or a literal, so a large argument is not copied into each occurrence of its parameter. The defining term is substituted after name resolution, so its free names keep their definition-site binding (Rev 1, H8 condition 2). A `let` binder in an E2 term is substituted away before the term reaches the clause (Rev 1, H8 condition 3); Rev 0 said the binder is translated as the body translator does, which would put a binder into a clause.

**Polarity does not matter.** The unfolded term is an equal term, not a hypothesis. A post (a goal) and a pre (a hypothesis in the body VC, a goal at each call site) both use it unchanged. This is the main reason to prefer unfolding to an uninterpreted symbol with an assumed post (section 8).

**Why the unfolding is sound.** For E2 the defining term is the body itself, and the body is pure, total and non-recursive, so `f(t̄) = e[t̄/x̄]` holds for every argument in `f`'s domain. For E1, `f(t̄) = e[t̄/x̄]` holds wherever `f`'s `pre` holds and `f` ends, provided `f`'s post is true. The `wd` obligation supplies the first condition. U5 and the termination meet supply the second. The evidence meet supplies the third: if `f`'s post is only assumed, the caller is not `verified` (section 5).

**`pre(f)` is an obligation, not an assumption (Rev 1, H8, answers Rev 0 professor question 2).** The `pre` of `f` enters the caller as a `wd` proof obligation at each call. It is never assumed. So it needs no place in the trust closure. The post of `f` is verified relative to that `pre` and, through the transitive meet, to the callees of `f`. The evidence meet is therefore the right composition for E1. The one condition Rev 0 lacked is the edge set of the meet (section 5, H2b).

### 5. Evidence and trust

- **Meet on the function record (Rev 1, H2b, B12-2).** Rev 0 stated the meet for a clause. The meet attaches to the whole function record. A function whose clauses unfold `f` has the level `meet(own verdict, post level of f, termination level of f)`, transitively through `f`'s own unfolded calls. An E2 term rests on `f`'s body, not on its post. Its level is `meet(own verdict, termination level of f)`, and a non-recursive `def` is total by construction.
- **Contract-reference edges reach every consumer (Rev 1, H2b, B12-2).** A contract edge `g → f` exists when a clause or a defining term of `g` names `f`. These edges are unioned with the body-call edges in four places: the trust meet, the strict-core closure, the evidence key, and the importer's sidecar read. The edges matter beyond the function that names `f`. A caller `h` of `g` proves `g`'s `pre` at its call site, and that obligation contains the unfolding of `f`. So `h` rests on `f` through `g`. Attack A9 is the witness.
- **Trust report.** A caller line names each unfolded callee: `↳ unfolds lt (E2, body)` or `↳ unfolds get-w (E1, post: verified)`. An assumed E1 source shows as epistemic drift, as an assumed body callee does today (`LLMLL.md §5.3.3`, item 4).
- **Evidence key.** `evidenceKey` (`EvidenceKey.hs:56`) folds, for each function a clause or a defining term names, the same data it folds for a body callee today: name, parameter types, effective pre and post, return type, and measures. For an E2 source it also folds `f`'s body. Without this, an edit to `lt` leaves `lt3`'s record `verified` with the old meaning. That is the HASH-PRE-ASYM failure for contracts, and it is the main false-`verified` attack (section 7, A1).
- **Strict core.** `--strict-verified-core` treats an unfolded callee like a body callee: an assumed or refuted source fails the caller. The post-solver gate (`app/Main.hs:2330-2410`) already fails "assumed functions and their callers".
- **`checker_soundness_version`.** Increase it. A clause that fell back before can now be `verified`. A sidecar written by an older checker never claimed that, so old records stay valid. The increase is still needed because the evidence key changes shape for contracts that name a function. An older key would not fold those functions.

### 6. Run time, `llmll test`, and messages

- **Run time.** A contract that calls `f` already runs `f` at run time. The verifier's term and the run-time value agree whenever the unfolding is sound (section 4). U4 makes the run-time contract checks end: a contract of `f` that calls `g` whose contract calls `f` would otherwise check without end.
- **`llmll test`.** The static evaluator must evaluate a user call in a clause by running the function, not by unfolding. The engineer confirms today's behaviour. If the evaluator skips such clauses, that is a parity gap to fix in this batch. A PBT parity cell per E1 and E2 witness checks that the evaluator and the solver agree on a falsifiable clause.
- **Messages for an ineligible `f`.** The fallback keeps its cause (`contract-post-outside-fragment` or `contract-pre-outside-fragment`). `Refused by:` names the first failed condition: `app:lt (no defining term: add (post (= result …)) or make lt a def whose body translates)`, `app:walk (recursive and not proved to terminate)`, `app:h (defining term has 'if'; see B4)`, `app:g (FFI entry)`. Each text names one action the agent can take.

### 7. Attacks on the rule (false `verified`)

| # | Attack | Defence |
|---|---|---|
| A1 | Edit `lt`'s body or post after `lt3` is verified. `lt3`'s record is read back without the solver. | Evidence key folds clause callees and E2 bodies (section 5). Must-fail test: edit `lt`, reread `lt3` with `--trust-report`, expect the record dropped. |
| A2 | E1 post on a function whose post is false (an `asserted` or `refuted` `f`). | The meet gives the caller `asserted` at best. `--strict-verified-core` fails. |
| A3 | E1 post `(= result (+ x 1))` on a recursive `f` with no measure, which never ends. | U5 refuses unless descent is discharged. The caller falls back with `app:f (recursive and not proved to terminate)`. |
| A4 | A call whose arguments violate `f`'s `pre`, for example `(safe-div a 0)` in a post. | The `wd` obligation fails and the caller is `ill-defined`, as for a builtin division by zero under CLAUSE-WELLDEF-1. |
| A5 | E1 conjunct `(= result e)` where `e` names `result` (`(= result (+ result 0))`). | E1 requires `result ∉ FV(e)`. |
| A6 | Two definitions named `lt`: a local `lt` shadows an imported `lt`, or a parameter named `lt`. | Resolution goes through the existing name resolver (`tcFnResolve`). A parameter is not a user function (U1). Must-fail test with a shadowing local. |
| A7 | An E2 body that calls an opaque function, so its translation adds a fresh variable that a later step equates with something. | E2 requires an exact translation (no fresh variable). Such an `f` needs E1. |
| A8 | An overflow-tainted or abstracted-product body under E2. | Exactness excludes abstracted products and divisions. The `int-unbounded-1` semantics already applies to every body. |
| A9 | **A refuted E1 source reached through a caller's `pre` (Rev 1, review H2b).** `(def-shell inc [x: int] -> int (post (= result (+ x 1))) (+ x 2))` is refuted. `(def-shell g [a: int] -> int (pre (= (inc a) (+ a 1))) a)`. `(def-shell h [] -> int (post (= result 5)) (g 5))`. After unfolding, the call-site obligation of `h` is `5 + 1 = 5 + 1`, which is valid. At run time `inc 5 = 7`, so the `pre` of `g` fails. | `h`'s level meets `g`'s, and `g`'s meets `inc`'s through the contract edge, so `h` is not `verified` and `--strict-verified-core` fails it. The same holds when `g` and `inc` are imported: the importer's sidecar read follows the contract edge. Must-fail cell for the soundness adversary, in one module and across modules. |
| A10 | **A refinement inside a payload (Rev 2).** With `(type Nat (where [x: int] (>= x 0)))`: `(def-shell k [r: Result[Nat, string]] -> bool (post (= result true)) (match r ((Success n) (>= n 0)) ((Error e) true)))` is `verified`. `(def-shell g [r: Result[int, string]] -> bool (post (= result (k r))) true)` then unfolds to `result = true`. For `r = (ok -5)`, `g` returns true and `(k r)` is false. | U6 makes `k` not unfoldable, so `g` falls back with `app:k (parameter r has a refinement inside its type)`. A body call is already refused today, as `payload-sub`. Must-fail cell for the soundness adversary, in one module and across modules. |

### 8. Considered and not chosen for Rev 0

- **Uninterpreted symbol plus callee post as hypothesis (the body-call model).** It covers every post, not only equations. It needs a function symbol per callee for congruence, which CALL-CONGRUENCE-1 provides only for `int`, `bool` and `string` parameters. Its hypothesis also has a polarity: in a pre it must be added where the pre is assumed and where it is proved. Unfolding avoids both problems and covers the measured demand: every AoC and netpbm witness is an equation or a translatable body. Revisit when a witness needs a non-equation post.
- **Measures (user functions as uninterpreted measures).** The measure catalog is closed at `{string-length, list-length}` (`LLMLL.md §3.4.4`). Opening it is a separate decision with its own totality and range argument.

## Edge cases and degenerate inputs

1. **The AoC witness.** `(def lt [a: int b: int] -> bool (post (= result (< a b))) (< a b))` and `(def-shell nx [b: int] -> int (post (lt b result)) (+ b 1))`. Expected: `nx` verifies, E1 (E2 also applies; E1 wins). Positive witness for the new case. Channel: contract. Cite: Unfold rule, section 4.
2. **E2 without a post.** `(def in-range [i: int n: int] -> bool (and (>= i 0) (< i n)))` named in `(pre (in-range i (list-length xs)))`. Expected: the pre unfolds to the conjunction, and the body VC assumes `i ≥ 0 ∧ i < list-length xs` exactly as if the agent had written it inline. Channel: contract. This depends on NOPOST-BODY-VC-1 only for `in-range`'s own evidence, not for the unfolding.
3. **Recursive callee without a measure.** `(def-shell f [n: int] -> int (post (= result 0)) (if (<= n 0) 0 (f (- n 1))))` with no `decreases`, named in a caller's post. Expected: not unfoldable (U5); fallback with `app:f (recursive and not proved to terminate)`. With `(decreases n)` and `(pre (>= n 0))`, it unfolds to `0` and the caller's level meets `f`'s termination level. Channel: contract and trust.
4. **Contract cycle.** `f`'s post names `g`, and `g`'s post names `f`. Expected: `check` fails with an error that names the cycle, `contract cycle: f -> g -> f`, exit 1 (user decision 2026-12-08). At run time this program would check contracts without end, so rejecting it at `check` closes the run-time gap too. Channel: type (structural check). Cite: U4.
5. **Callee `pre` fails at the clause.** `(post (= result (safe-div x y)))` with `safe-div`'s pre `(!= d 0)` and no caller pre on `y`. Expected: `ill-defined` (exit 1), not `refuted` and not a fallback. Channel: contract (`wd`).
6. **Imported callee.** `base.get-w` with an E1 post, named in an importer's post (the row's minimal witness). Expected: verifies; the importer's evidence key folds `get-w`'s effective post. Edit `base` and reverify only the importer's trust report: the record is dropped. Channel: trust.
7. **Refinement alias naming a user function.** `(type Small (where [x: int] (lt x 10)))`. Expected: unchanged. W-Catalog still excludes it (`LLMLL.md §3.4.4`), and `ALIAS-WF-1` is still the row that makes `check` say so. Spec is silent (intentional): aliases erase at codegen with no residue, and a user call there would need a run-time story that this proposal does not give.
8. **`if` in the defining term.** `(def clamp0 [x: int] -> int (if (< x 0) 0 x))` named in a post. Expected before B4: not unfoldable (U3), message names B4. After B4: unfolds to an `FQIte` term. Channel: contract.

9. **A refinement inside a parameter's type (Rev 2).** The `k` and `g` of A10. Expected: `g` falls back and is not `verified`. A caller whose own parameter is also `Result[Nat, string]` falls back too. That loses a true proof, and it is accepted: a later design may put payload refinements into the effective `pre` at every depth. Channel: type (U6).

## Verification mapping

| Obligation | Channel | Fragment | Cite |
|---|---|---|---|
| The caller's clause after unfolding | contract | QF-LIA, or `Σ_auto` as the defining term is; unfolding adds no symbol | `LLMLL.md §5.3.3` solver-completeness statement; `FixpointEmit.hs:4705` |
| `pre(f)` at each unfolded call (`wd`) | contract | same fragment as `pre(f)`; a `pre(f)` outside it makes `f` not unfoldable (U3 applies to the pre too) | CLAUSE-WELLDEF-1, `clause-welldef-proposal.md` Rev 3 §4.2 |
| Totality of a recursive E1 source | contract (descent VC) | QF-LIA, existing descent emission | `LLMLL.md §5.3.3` Termination row |
| Unfoldability U1-U6 | type | structural, decidable; no SMT | this proposal, section 3 |
| Caller evidence after the meet | trust | none | `Syntax.hs:681` (`evidenceMeet`) |

No obligation escapes to Lean.

## Affected surface

1. `compiler/src/LLMLL/FixpointEmit.hs`: `exprToPred` gains the Unfold case; the clause path gains per-call `wd` emission; fallback attribution gains the four reasons of section 6; a contract cycle is a `check` error (U4), not a fallback reason.
2. A new pass (in `FixpointEmit.hs` or beside `AbstractionCone.hs`): defining terms (E1, E2) and the contract-reference graph (U4).
3. `compiler/src/LLMLL/EvidenceKey.hs`: fold clause callees and E2 bodies.
4. `compiler/src/LLMLL/TrustReport.hs`: the `↳ unfolds` line and the meet.
5. `compiler/src/LLMLL/PBT.hs`: confirm or add evaluation of user calls in clauses.
6. `LLMLL.md`: §5.3.3 (a new row "Contract calls"), §5.3.5 (the clause-position rows), §4.4 (contract semantics: a clause may name an unfoldable function), §3.4.4 (one sentence: W-Catalog still applies to aliases).
7. `docs/getting-started.md`: a section "Name a predicate once" with the E2 idiom, which replaces the restate-in-every-contract advice.
8. `checker_soundness_version`: increase (section 5).

No addition: no new builtin, syntax or capability. The surface is unchanged; a program that parsed before parses the same.

## Risks and open questions

1. **Evidence key misses a callee (soundness).** A missed fold gives a false `verified` on reread (A1). Complicates the patch; the soundness adversary must target it.
2. **Unfolding size (verification ergonomics).** Nested unfolding can grow terms exponentially when a defining term uses a parameter many times. Binding non-trivial arguments to fresh names (section 4) bounds the growth to the size of the definitions. Matters at scale only.
3. **E2 changes what a body edit means (verification ergonomics).** Editing `lt`'s body can now change whether `lt3`'s contract verifies. This is the intended meaning of naming a function, but it is new for agents. The trust report line `↳ unfolds lt (E2, body)` makes it visible.
4. **Run-time contract cycles (scope).** Edge case 4. A contract cycle is a `check` error (user decision 2026-12-08). It rejects programs that run today only because their contracts are stripped. Before release, the engineer counts such programs in the census and names each in the CHANGELOG.
5. **Dependence on B4 (scope).** Many predicates agents write contain `if`. Without B4, U3 refuses them. B12 ships after B4 in the Rev 0a order, so this is a sequencing note, not a blocker.

Rev 0's open question for the user (a contract cycle as a `check` error) was decided on 2026-12-08: it is an error.

## Open questions for the professor

None open. Rev 0 question 1 is answered in review H8: E2 is the Liquid Haskell `inline`, sound under four side conditions (section 2). Rev 0 question 2 is answered in review H8: the meet is the right composition, and `pre(f)` is an obligation, not an assumption (section 4).

## Appendix: review fold (Rev 1)

Source: [`aoc-designs-review.md`](aoc-designs-review.md), professor, 2026-12-08.

| Finding | Disposition | Where in Rev 1 |
|---|---|---|
| H2a two translators for E2 | Accepted | Section 2, "Where the E2 term comes from"; U3 |
| H2b meet on the record; contract edges to four consumers | Accepted | Section 5, first two bullets; attack A9 |
| H8 E2 is `inline`, not reflection; side conditions (i)-(iv) | Accepted | Section 2, "Precedent" and "Side conditions of E2"; section 4 substitution paragraph |
| H8 answer on E1 composition | Accepted; answers Rev 0 question 2 | Section 4, "`pre(f)` is an obligation" |
| B12-1 E2 term from body emission; side conditions | Accepted | Section 2 |
| B12-2 meet on record; four edge consumers; `inc`/`g`/`h` cell | Accepted | Section 5; attack A9 |
| B12-3 cite `inline`, reflection as later route | Accepted | Section 2, "Precedent" |
| B12-4 cycle still called a warning in two places | Accepted | Edge case 4; risk 4; section 6 message list (the cycle message is now a `check` error, not a fallback reason) |

No finding was rejected.
