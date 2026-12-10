---
name: if-term-proposal
title: "IF-TERM (batch B4): an `if` is a term in every position where its parts translate"
status: "Rev 1, SETTLED 2026-12-09 (user-approved) — professor amendments folded. Batch B4 of docs/design/aoc-batching-proposal.md (Rev 0a, order 1, usability first). Review: docs/design/aoc-designs-review.md, folded in the appendix."
date: 2026-12-08
author: language-team
rows: "IF-ARG-1 (G1, PLAN), PATH-CAP-TERM-1 (G1, DECIDE), CONTRACT-IF-1 (G7, DECIDE), MAP-IF-1 (G3, DECIDE), DECREASES-IF-GUARD-1 (G1, MEASURE; the guard half here, the descent half in docs/design/container-length-proposal.md)."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

> **User decisions 2026-12-08.** No user decision was asked of this proposal; it awaits the professor review. Settlement 2026-12-09: Rev 1 SETTLED as written. The guarded call-arm join (review H5) is deferred to a later revision, after B4 and B5 ship and the census counts the paths that still reach the cap.


# IF-TERM (batch B4): an `if` is a term in every position where its parts translate

> **Rev 1 (2026-12-08).** Folds the professor review [`aoc-designs-review.md`](aoc-designs-review.md) (H4, H5, H10.2; recommendations B4-1 to B4-5). Changes from Rev 0: (1) one purity predicate, `isPureIfArm`, shared by R2 and its tests (B4-1); (2) R1 is stated against the code: the lifted `if` is normalized with `normTail`, and the lift never crosses an `ELambda` (B4-2); (3) the professor's completeness answer is recorded: R2 loses no completeness, termination included (B4-3); (4) a join for arms that hold a call is deferred, and its correct criterion (guarded facts) replaces Rev 0's "result unused" (B4-4); (5) drift fixes D1 and D2 ship in the same release (B4-5). The Rev 0 professor question is answered. The full mapping is in the appendix.

## Restatement

Today the verifier translates an `if` in two places only: at the tail of a body and as the right side of a `let`. In both places it splits the path. An `if` in any other place makes the whole function fall back: under an operator, as a call argument, in a `pre` or `post`, or as a selector between two maps. The AoC agents hit this on every day of the report. This proposal gives one rule for an `if` in every position. It keeps exact path-splitting where the arms carry obligations. It joins paths with an `ite` term where the arms are pure, so let-bound `if`s stop multiplying paths.

## Context located

1. `compiler/src/LLMLL/FixpointEmit.hs:6554-6567`: `bodyToPredM` on `EIf` builds `BranchVC` (path split). A guard that `guardToPredM` refuses, or an arm that refuses, makes the whole body fall back.
2. `FixpointEmit.hs:6702-6726`: a `let` whose right side is a `BranchVC` grafts the let body at each leaf (`graftLeaves`, MATCH-WIDEN-2). This is why `n` sequential let-bound `if`s give `2^n` paths.
3. `FixpointEmit.hs:2616-2624`: the path cap. More than 4096 paths records `FallbackPathCap` and prints a warning. The function then has no body VC, so no `decreases` discharge either.
4. `FixpointEmit.hs` `aNormalizeBody` (`atomize`, about `:5650-5672`): a call, a variable-divisor `/` or `mod`, and a lowered short-circuit operator in atom position are each bound to a fresh `let`. An `EIf` in atom position is not. AND-GUARD-PRE-1 already uses this hoist for the `if` that a lowered `and`/`or` becomes, so the mechanism exists.
5. `FixpointIR.hs:167`: `FQIte` exists, commented "int-valued". `GuardClassifier.hs:254-281`: `min`, `max`, `abs` and `compare` reflect to `FQIte` (MINMAX-FRAG-1, `docs/design/minmax-frag-1-proposal.md`, shipped v0.26.17 and v0.27.1). `FixpointEmit.hs:8503`: `predSortOf (FQIte _ a _) = predSortOf a`.
6. `ProductNF.hs:357`: the product normal form already reads an `FQIte` atom (`mkIte`). `ProductFacts.hs:84`: DIV-VAR-1's `D0` and `G` facts are implications whose premise is `d ≥ 1`.
7. `FixpointEmit.hs:5053-5060`: `wdSeq`, the CLAUSE-WELLDEF-1 short-circuit fold. Each later operand is walked under the context the earlier operands built.
8. `FixpointEmit.hs:3356-3376` `arrGateActive` and `:3855-3893` `mapRetChain`: the map-return path runs only when the function mentions an array op. Its `EIf` case accepts a parameter map, a pure `map-put`/`map-empty` chain, or a straight-line read chain at each leaf. Mixed tails (a variable leaf beside a call leaf) fall back (`FixpointEmit.hs:2626-2650`, `FallbackMixedMapTail`).
9. `GuardClassifier.hs:160-171`: the `bytes-length` guard arm (BYTES-UNSIZED-1). Its comment says `string-length` and `list-length` guards are excluded on purpose (DECREASES-IF-GUARD-1).
10. `LLMLL.md:1265` (path limit, says contract-only and nothing about termination) and `LLMLL.md:1290-1291` (§5.3.5 `EIf` rows; the "SMT contract" column is ✅).
11. Measured on llmll 0.45.2, 2026-12-08, one `verify` per file in the session scratchpad:
    - `(+ 1 (if (> b 5) b 0))` in a `def`: `body-outside-fragment`, `Refused by: if` (IF-ARG-1).
    - `(post (>= (if (> x 0) x 0) 0))`: `contract-post-outside-fragment`, `Refused by: if` (CONTRACT-IF-1).
    - `(if (>= i (string-length s)) 0 1)`: `Refused by: if` (DECREASES-IF-GUARD-1, guard half).
    - two sequential let-bound `if`s summed: body-faithful.
    - `scripts/tests/fixtures/aoc2026/verifier/i4_if_map.llmll`: `pick` (`(if b m m2)`) falls back, `pick-put` is body-faithful (MAP-IF-1).

**Spec drift (finding D1).** The §5.3.5 `EIf` row marks "SMT contract" ✅. `exprToPred` refuses `EIf` in a clause, as the CONTRACT-IF-1 measurement shows. The code is the side that runs; the row is wrong until this proposal ships.

**Spec drift (finding D2).** `LLMLL.md:1265` says the path cap "maintains soundness" and gives contract-only verification. It does not say that the `decreases` discharge is lost with the body VC. The report found this by measurement (PATH-CAP-TERM-1).

**Cause of MAP-IF-1 (finding D3).** `pick` falls back because `arrGateActive` is false. The function mentions no map op, so the map-return path never runs, and the generic path refuses a map-sorted leaf. The `if` is not the cause; the gate is.

## Design proposal

### Semantics: three translation rules for `if`

Let `⟦e⟧` be the term translation of `e`. Let a *pure term* be a translation that emits no obligation, introduces no binder, and contains no `CallVC`. A pure term holds only variables, literals, linear arithmetic, comparisons, reflected measures (`strLen`, `listLen`, `bytesLen` on a variable) and the existing `FQIte` reflections. Calls, `map-get`, `bytes-get`, `string-code-at` and a variable-divisor `/` or `mod` are never pure: ANF already hoists each of them to a `let`.

**One purity predicate (Rev 1, B4-1).** "Pure" is decided by one function in the emitter. This proposal calls it `isPureIfArm`; the engineer chooses the final name. R2 calls it. The R2 tests call the same function, so a test cannot pass on a wider notion than the emitter uses. Any later change that widens purity changes this one function, and it needs its own soundness-adversary pass (Risk 1).

**R1 (lift, the general rule).** An `if` in atom position is bound to a fresh `let` by `aNormalizeBody`, as a call is today:

```
(f … (if c a b) …)   ⇝   (let [(t (if c a b))] (f … t …))      t fresh
```

**How the lift is built (Rev 1, B4-2).** `atomize` gains an `EIf` case. It normalizes the whole `if` with `normTail`, not with `atomize`, and binds the result to a fresh name. This is the shape of the existing AND-GUARD-PRE-1 case (`lowerValue`, `FixpointEmit.hs:5656-5659`). `normTail` on an `EIf` atomizes the condition and normalizes each arm in tail context. So a call in the condition is hoisted before the `if`, which is correct because the condition is always evaluated. A call in an arm stays inside that arm. If the arms were atomized instead, a call in an arm could move out of the arm, and its `pre` would be owed on the other path too.

**The lift never crosses a lambda.** `atomize` falls to its default case on an `ELambda` and does not descend into it. R1 inherits this. An `if` inside a lambda body is not lifted to the enclosing function's body, where its arms would be evaluated in the wrong scope.

The existing let-graft (Context item 2) then splits the path at `t`. Each arm's obligations stay under the arm's guard. The hoist stays inside the nearest enclosing `if` arm or `match` arm, because `atomize` runs inside `normTail` for each arm. A short-circuit `and`, `or` or `=>` is lowered to nested `if`s before this point (AND-GUARD-PRE-1), so the hoist never moves an operand out of short-circuit scope.

R1 is exact. LLMLL is strict and pure in a `def` body, so `(f … (if c a b) …)` and the lifted form have the same value and the same definedness. The order in which sibling arguments are evaluated does not change whether the expression is defined.

**R2 (join, path-cap relief).** When an `if` stands as the right side of a `let` (written by the user, or made by R1), and `⟦c⟧`, `⟦a⟧` and `⟦b⟧` are pure terms of one sort `s`, it becomes one binding, not a branch:

```
s = int:   t = ite(⟦c⟧, ⟦a⟧, ⟦b⟧)
s = bool:  t ⇔ ((⟦c⟧ ⇒ ⟦a⟧) ∧ (¬⟦c⟧ ⇒ ⟦b⟧))
```

The bool form uses no `ite` at sort bool, so it does not depend on how liquid-fixpoint elaborates a predicate-valued `if`. Other sorts (`string`, pair, sum, `bytes`, map) do not take R2 in this revision. They stay with R1 and the existing path split. `string` joins R2 when the engineer measures that liquid-fixpoint 0.9.6.3.7 accepts `if … then … else …` at sort `Str` (Risk 3).

R2 is exact because pure terms are total and free of binders: `ite(c, a, b)` denotes the value of `(if c a b)` in every model. R2 adds one path, not two. Twelve or thirteen pure let-bound `if`s become one path.

**R2 loses no completeness (Rev 1, B4-3, review H4).** The emitted constraints contain no κ variables (`FixpointEmit.hs:5255`). Each constraint is a closed quantifier-free formula. For a pure `if`, the binding `t = ite(c, a, b)` and the two-path split are equivalid (the passive-form equivalence of Flanagan and Saxe, POPL 2001, and Leino, IPL 2005). Descent obligations stay complete too. A recursive call is never pure, so it never sits in a joined arm. Its descent obligation keeps its own arm guard. A joined sibling adds only a valid equation to its environment. The only cost of the join is localization of a refutation, which is why R3 keeps the tail split.

**A join for arms that hold a call is deferred (Rev 1, B4-4, review H5).** Rev 0 asked whether R2 could also join an `if` whose arm holds a call when the post does not read the call's result. That criterion is wrong. A call adds a `pre` obligation, a descent obligation and the callee's post as a hypothesis. The post hypothesis can make the other arm vacuous even when nothing reads the result. The correct criterion is the guarded encoding:

- each obligation of an arm is emitted with the arm guard in its environment;
- each fact an arm adds reaches the continuation only as `c ⇒ fact`;
- the binding is `t = ite(c, r_a, r_b)`.

Every fact source must then take a guard premise: callee posts, the DIV-VAR-1 `D0` and `G` facts (`ProductFacts.hs:84`), payload tag facts, and the B5 length lemmas. One unguarded source gives the SCRUT-* false-`verified` pattern again. The abstraction-cone rule that a lemma counts only "on this constraint's path" (`AbstractionCone.hs:143-150`) must also be restated for guarded facts. This is a later revision with its own soundness-adversary pass. Rev 1 keeps R2 to pure arms.

**R3 (tail position).** An `if` at the tail of a body keeps today's `BranchVC`. Path-splitting at the tail gives the `body-post-then` / `body-post-else` localization of a refutation. R3 changes nothing for the existing corpus.

### PATH-CAP-TERM-1: the decision

Join with R2, and keep the cap. With R2, the report's thirteen-`if` witness (`scripts/tests/fixtures/aoc2026/verifier/g3_n13_ok.llmll`) has one path. An `if` whose arms carry a call still splits, and enough of them still reach 4096. The cap stays a fallback (`FallbackPathCap`), which `--strict-verified-core` already rejects as an assumed function. Whether `--strict-verify` should also fail on it is STRICT-VERIFY-GATE-1 (batch B3), not this proposal.

Spec text owed (D2), in the same release as the code (Rev 1, B4-5): "A function over the path limit has no body VC. Its post is assumed, and its `(decreases …)` is not discharged (`W-DECREASES-UNDISCHARGED … (path-cap-exceeded)`)."

### CONTRACT-IF-1: an `if` in a `pre` or `post`

`exprToPredWD` gains an `EIf` case, under the short-circuit discipline of `wdSeq`:

```
exprToPredWD C (if g a b):
  (G, O_g) ← exprToPredWD C g
  (A, O_a) ← exprToPredWD (C ++ [G]) a
  (B, O_b) ← exprToPredWD (C ++ [¬G]) b
  result: ite(G, A, B) at int,
          (G ⇒ A) ∧ (¬G ⇒ B) at bool,
          obligations O_g ++ O_a ++ O_b
```

Each arm's well-definedness obligation is proved only under its own branch condition. This is the CLAUSE-WELLDEF-1 rule for `and` and `or`, applied to `if`. A clause `if` whose arm holds a product goes into the product class, because `ProductNF` already reads `FQIte` atoms (Context item 6). The two MUL-VAR-1 witnesses become checks: A5 must verify, and AF3 must be refuted (`scripts/tests/fixtures/mul_var_1/`).

A clause `if` is allowed at int and bool. At any other sort the clause refuses, as today.

### MAP-IF-1: an `if` that selects a map or a byte array

Two changes, both inside the existing map-return discipline. No `ite` at an array sort.

1. **Gate on the return type.** `arrGateActive` is also true when the declared return type or a parameter type is array-encodable (`mapArrEncodableTy`, `isBytesTy`). This admits `pick`.
2. **Pin each tail to its own components.** Each leaf of the tail tree pins `result$has`/`result$val` (or the byte array and `bytesLen`) to that leaf's terms. A leaf may be a map variable in scope (a parameter or a pure let), a pure `map-put`/`map-empty` chain, or a call result (MAP-RET-CALL's pins, `FixpointEmit.hs:2635-2650`). Mixed tails stop being a fallback cause. The recursive table fill of I15 (`(if done b (fill (bytes-set b i 1) (+ i 1)))`) and the recursive `walk` of I27 are this shape.

### DECREASES-IF-GUARD-1, guard half

`classifyGuardM` gains three arms, on the BYTES-UNSIZED-1 pattern (a variable argument at the right sort, otherwise refuse):

```
(string-length x)  ⇝ strLen(x)          x : string
(list-length x)    ⇝ listLen(x)         x : list[a]
(string-empty? x)  ⇝ strLen(x) = 0      x : string
```

These are the terms the clause channel and the body channel already emit (`FixpointEmit.hs:4892-4893`, `:6160-6165`). The guard is exact and adds no trusted item. The row records that 26 guards in 13 tracked files change verdict. That is the expected effect, and the census must show each change as a fallback becoming body-faithful, never the reverse. The descent half (a length fact on the recursive argument) is batch B5.

### Surface and schema

No surface change and no JSON-AST change. `if` already parses in every position, and `check` already accepts it. Only the verifier's fragment grows. No new builtin.

## Edge cases and degenerate inputs

1. **Positive witness for R1, a call in an arm.** `(def f [n: int] -> int (pre (>= n 0)) (post (>= result 0)) (+ 1 (if (> n 0) (g (- n 1)) 0)))` with `g`'s `pre` `(>= x 0)`. Expected: R1 lifts the `if`. The call-pre `n - 1 ≥ 0` is owed only under `n > 0`, so it holds. Without the guard on the path it would be refuted at `n = 0`. Channel: contract (call-pre). Cite: `bodyToPredM` let-graft, `FixpointEmit.hs:6702`.
2. **Positive witness for R2, the path cap.** Thirteen `(let [(dK (if (> xK 0) xK 0))] …)` bindings summed, post `(>= result 0)`. Expected: one path, verified; the wrong twin (`g3_n13_bug.llmll`) is refuted, not capped. Channel: contract. Cite: Context item 3.
3. **A divisor guarded by the `if` (the adversary's first try).** `(let [(q (if (= d 0) 0 (/ x d)))] q)` with post `(>= result 0)` and pre `(>= x 0) (>= d 0)`. Expected: the `/` by a variable is not pure, so R2 does not apply, and R1 splits the path. On the `d = 0` path no `/` is evaluated and no `d ≥ 1` is owed. On the other path, `d ≥ 1` follows from the guard. The DIV-VAR-1 facts are implications with premise `d ≥ 1` (`ProductFacts.hs:84`), so they cannot make the `d = 0` path vacuous. A `D0` fact emitted without its premise would make `d = 0` contradictory and give a false `verified`. The adversary must check the emitted `.fq` for that.
4. **The same shape in a clause.** `(post (= result (if (= d 0) 0 (/ x d))))`. Expected: the wd obligation `d ≥ 1` (CLAUSE-WELLDEF-1) is owed only under `¬(d = 0)`, so the clause is well defined. A wd obligation that drops the branch condition gives a false `ill-defined` report. One that drops the arm entirely gives a false `verified`. Channel: contract (wd). Cite: `wdSeq`, `FixpointEmit.hs:5053`.
5. **A bool `if` in a guard.** `(if (if p (> x 0) (< x 0)) a b)`. Expected: the inner `if` is pure at bool, so it translates to `(p ⇒ x > 0) ∧ (¬p ⇒ x < 0)`. No `ite` at sort bool reaches the solver. Channel: contract.
6. **A non-admitted sort under R2.** `(let [(s (if c "a" "b"))] (string-length s))`. Expected: R2 does not apply (string is not in the R2 sorts this revision), and R1 splits the path. Each path has `s` pinned to one literal. Verdict unchanged from today. Channel: spec is silent (intentional; R2 widens only after the `Str` measurement).
7. **`if` returning a sum or a pair in argument position.** `(f (if c (Some 1) None))`. Expected: R1 lifts it. The let-graft then needs `leafSort` for a datatype leaf. Where `leafSort` decides the sort, the path splits; where it does not, the function falls back as today. No new false verdict, because nothing new is assumed. Channel: spec is silent (gap, flagged as Risk 4).
8. **MAP-IF-1 witness.** `(def-shell pick [b: bool m: map[int,int] m2: map[int,int] k: int] -> map[int,int] (pre (>= k 0)) (post (>= k 0)) (if b m m2))`. Expected: body-faithful. Twin with post `(map-has result k)` and pre `(map-has m k)`: refuted on the `else` path (`m2` lacks `k`). Channel: contract.

## Verification mapping

| Obligation | Channel | Fragment | Cite |
|---|---|---|---|
| R1: arm call-pres, arm wd, arm descent, each under the arm's guard | contract | QF-LIA (unchanged per path) | `LLMLL.md` §5.3.4 per-path context (`:1255`); `FixpointEmit.hs:6702` |
| R2: `t = ite(c, a, b)` (int), `t ⇔ (c ⇒ a) ∧ (¬c ⇒ b)` (bool) | contract (a binding, no new obligation) | QF-LIA: `ite` over linear integer terms is in the quantifier-free linear fragment | §5.3.3; `FixpointIR.hs:167` |
| Clause `if`: arm wd under `G` / `¬G` | contract (CLAUSE-WELLDEF-1 wd) | QF-LIA | `docs/design/clause-welldef-proposal.md`; `FixpointEmit.hs:5053` |
| Clause `if` with a product arm | contract (product class) | nonlinear, handled by `ProductNF` + `ProductFacts` as today | §5.3.3 product class; `ProductNF.hs:357` |
| Length guards | contract (guard of a path) | QF-LIA with uninterpreted `strLen`/`listLen` and the `measure-nonneg` fact | §13.12 ground-fact families |
| MAP-IF-1 per-leaf pins | contract | QF arrays + LIA (existing map-return encoding) | §5.3.3 array class |

Nothing escapes to Lean. Nothing new enters the sealed-builtin axiom set.

**Determinacy (DIV-VAR-1).** An R2 binding is a function of pure terms, so a run's value of `t` is determined by its inputs. R1 adds no binder beyond the existing let-graft. The determinacy VC needs no change. The engineer confirms this with one `--determinacy` run on edge cases 1-3.

**PBT parity.** The run-time code already evaluates `if` in every position, in codegen and in the `llmll test` evaluator (`Contracts.hs`). No evaluator change. Each new witness gets a parity cell: the verdict and `llmll test` agree on the bug twins.

## Affected surface

- `compiler/src/LLMLL/FixpointEmit.hs`: `aNormalizeBody` (`atomize` hoists `EIf`), the `ELet` case of `bodyToPredM` (R2 before the graft), `exprToPredWD` (`EIf` case), `arrGateActive` (return-type gate), the map-return and `MAP-RET-CALL` tail pinning (mixed tails).
- `compiler/src/LLMLL/GuardClassifier.hs`: three guard arms.
- `compiler/src/LLMLL/FixpointIR.hs`: the `FQIte` comment ("int-valued") becomes "int-valued; bool uses implications".
- `LLMLL.md` §5.3.5 (`EIf` rows, drift D1), §5.3.4 (path limit, drift D2; coverage list names R1 and R2), §5.3.3 (fragment sentence for `if`). D1 and D2 are corrected in the same release as the code, not later (Rev 1, B4-5).
- `checker_soundness_version`: increase it. Verdicts move from fallback to verified and refuted, so an old sidecar's `verified` was computed by a different translation.
- Census: every verdict change is fallback → faithful. A faithful → fallback change, or a verified → refuted change on an unchanged file, blocks the release.
- Tests: the AoC witnesses `frontend/f3*`, `frontend/g2*`, `verifier/g3*`, `verifier/i4*`, and the MUL-VAR-1 known divergences A5 and AF3, become cells. Each new test file needs its CI pin.

## Risks and open questions

1. **Vacuity from an unguarded fact inside a joined term.** Soundness. Source: edge cases 3 and 4. R2 admits only pure terms, so no fact can enter through R2. The risk is a later change that widens "pure". Bite: blocks a release if it happens. The purity predicate is one function, `isPureIfArm`, shared by R2 and its tests (Rev 1). The deferred call-arm join (review H5) is the planned widening, and it needs the guarded encoding first.
1a. **A lift that atomizes the arms (Rev 1, review H10.2).** Soundness. If the R1 case used `atomize` on the arms instead of `normTail` on the `if`, a call in one arm would be hoisted before the `if`. Its `pre` would be owed on both paths, which gives a false refutation, and its post would be assumed on both paths, which gives a false `verified`. Bite: blocks. Edge case 1 is the cell that catches it.
2. **Census volume.** Verification-ergonomics. Source: the DECREASES-IF-GUARD-1 measurement (26 guards in 13 files). R2 also changes the `.fq` of every existing let-bound pure `if`. Bite: complicates the release gate (many expected diffs). Each diff must be a verdict-preserving shape change or a fallback that became faithful.
3. **`ite` at sort `Str`.** Decidability / tool support. Source: `FixpointIR.hs:167` says int-valued; liquid-fixpoint elaboration at `Str` is not measured. Bite: only limits R2's sorts. Engineer measures; until then string stays with R1.
4. **R1 on a datatype-sorted `if`.** Scope. Source: `leafSort` at `FixpointEmit.hs:8478`. Lifting an `if` whose arms are constructors may still fall back where `leafSort` cannot decide. Bite: only matters at scale; no false verdict.
5. **R3 keeps tail branches.** Verification-ergonomics. A long tail chain of `if`s still splits paths. Bite: only at scale; the report's cap witnesses are let-bound, not tail.

## Open questions for the professor

None open. Rev 0's question is answered in review H4 (no completeness loss, termination included) and H5 (a call-arm join needs the guarded encoding, deferred). See "R2 loses no completeness" and "A join for arms that hold a call is deferred".

## Open questions for the user

None open. The timing of the guarded call-arm join (review H5) was decided on 2026-12-09: a later revision, after B4 and B5 ship and the census shows how many paths still reach the cap.

## Appendix: review fold (Rev 1)

Source: [`aoc-designs-review.md`](aoc-designs-review.md), professor, 2026-12-08.

| Finding | Disposition | Where in Rev 1 |
|---|---|---|
| H4 mixed join/split completeness | Accepted; answers the Rev 0 professor question | "R2 loses no completeness" |
| H5 call-arm join: guarded criterion, not "result unused" | Accepted; join deferred | "A join for arms that hold a call is deferred"; risk 1; open question for the user (timing) |
| H10.2 lift with `normTail` | Accepted | "How the lift is built"; risk 1a |
| B4-1 one purity predicate | Accepted | "One purity predicate" |
| B4-2 `normTail`, never across `ELambda` | Accepted | "How the lift is built"; "The lift never crosses a lambda" |
| B4-3 record the H4 answer | Accepted | "R2 loses no completeness" |
| B4-4 defer call-arm join, drop "result unused" | Accepted | "A join for arms that hold a call is deferred" |
| B4-5 D1 and D2 in the same release | Accepted | "Spec text owed"; Affected surface |

No finding was rejected.
