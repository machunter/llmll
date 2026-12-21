---
name: reflection-review
title: "Professor review of REFLECT Rev 0"
status: "Review of Rev 0 DRAFT (2026-12-19). Standalone. Not folded."
date: 2026-12-19
author: professor
reviews: docs/design/reflection-proposal.md
---

# Professor review of REFLECT Rev 0

**Verdict: accept the direction, and do not settle Rev 0.** The method is standard and the core argument is correct. Two order rules are too narrow (H1, H2). Rev 0 is protected from the first by R3, and from part of the second by the evidence meet. Both become false proofs under the changes that H4 and question 1 need. One gap crashes the solver (H3). Two gaps make the feature too weak for its own purpose (H4, H5). Each has a small fix. No finding needs a redesign.

**Independence.** The same session wrote the proposal and this review. Treat agreement between them as weak evidence. The findings marked *probed* rest on a solver run and not on judgment.

## Restatement

The proposal marks a total recursive function over lists with `(reflect)`. It encodes lists as a recursive SMT datatype and the function as an uninterpreted symbol. It adds ground copies of the guarded defining equation to a fixed depth. A Safe answer is `verified`. An Unsafe answer is `refuted` only after a concrete run confirms it.

## Context located

1. `docs/design/reflection-proposal.md` Rev 0: the artifact.
2. `docs/design/contract-call-proposal.md` Rev 1, U4 and U5: the contract-cycle rule and same-run termination evidence.
3. `compiler/src/LLMLL/FixpointEmit.hs`, the descent emission after `collectDescentSites`: the hypotheses include `ctxPosts`, the posts of earlier calls.
4. `compiler/src/LLMLL/FixpointEmit.hs`, `fieldSort`, and `FixpointIR.hs`, `FQFile`: datatype declarations belong to the whole file.
5. `compiler/src/LLMLL/ProductRecheck.hs`: a validated model comes from a second, native z3 query, under limits.
6. `LLMLL.md` §5.3.3, Datatype class.
7. Solver probes of 2026-12-19, z3 4.15.4 and liquid-fixpoint 0.9.6.3.7.

## Gaps and hazards

### H1. O1 names one function, and it must name the whole cycle. Soundness. Blocks any change that relaxes R3.

O1 withholds the equation of `f` from the termination proof of `f`. *Probed:* take `p x = 1 + r x` and `r x = p x`, each with the measure `x`. With both equations present, the false goal `x < x` is proved. With only the equation of `r`, it is not.

Rev 0 is safe only because R3 forbids mutual recursion. State O1 for the strongly connected component: **no termination obligation of a component contains an equation of any member.** Then every member is proved total before any member's equation exists.

This also answers professor question 1. See the Recommendation.

### H2. The same trap exists for posts. Soundness. Blocks settlement.

O1 speaks of equations only. A `post` can be false in the same way. Take `(def-shell bad [x: int] -> int (post (= 1 2)) (decreases x) (bad x))`. Its body condition is provable, because partial correctness assumes the post at the recursive call.

Today the termination goal of the first such call has no such hypothesis, so it fails. That protection is lost if a reflected function's `post` is ever added as a fact about the symbol. H4 requires exactly that. So O1 must cover **equations and post facts of every member of the component.**

A second path exists through E1. R2 lets a reflected body call an unfoldable function. An E1 source can be recursive, with a contradictory post that holds only because the function never ends. `ctxPosts` then puts that post into the termination proof of `f`. R4 must therefore require the termination of **every callee, transitively**, before the termination of `f` counts.

### H3. A per-function encoding cannot share a file with per-file declarations. Soundness of the implementation. Blocks step 2.

Section 3 makes reflect mode a property of one function. `FQFile` holds one list of datatype declarations for all functions. `fieldSort` gives a list payload the sort `Lst`. *Probed:* a file that declares `MkBox { unB : Lst }` and applies `sorted` to `unB b` crashes liquid-fixpoint, with `Cannot unify LstI with Lst`.

So one user type with a list field, used beside one reflected function, stops verification for the whole file. The proposal's risk 2 names the concern, but the closure rule does not prevent it.

**Fix.** Emit reflect-mode functions into a separate `.fq` file, with their own declarations. This also gives the byte-identity property of section 3 without an argument. The cost is one more solver start.

The membership rule is also incomplete. A function must be in reflect mode when its *body* calls a reflected function. Each reflected function must itself be in reflect mode. Otherwise its body term comes from the `Lst` encoding, which is not exact, and R2 cannot hold.

### H4. Unfolding alone cannot prove facts that need induction about the predicate. Completeness. Blocks the usefulness claim.

*Probed:* for `count k xs`, the goal `count k xs >= 0` is not proved at depth 1, 4 or 16. The unexpanded application at the end is always free. With the verified post `(>= result 0)` added at each application, depth 1 proves it.

Liquid Haskell does not have this gap. Reflection there *strengthens the existing refined type* of the function, so each application carries both the post and the equation (Vazou et al., POPL 2018). Rev 0 keeps the equation and drops the post.

**Fix.** For each application `f(t̄)` add the second guarded fact below. Add it only when the `post` of `f` is verified and `f` is proved total.

```
  pre_f[t̄/x̄]  ⟹  post_f[t̄/x̄, f(t̄)/result]          (illustrative)
```

Inside the body proof of `f` itself, only the recursive calls get this fact. That is the existing induction hypothesis. The edge to the post evidence of `f` joins the evidence meet. This fact can contradict itself if the post is false, so H2 applies to it.

### H5. A body call to a reflected function is not linked to its symbol. Completeness. Blocks common programs.

A call in a body becomes a fresh result variable, known only by the callee's post. *Probed:* for a body `(if (sorted xs) …)`, the fact `sorted(xs)` is not available in the branch. With the link `b = sorted(xs)` it is.

Every program that checks a predicate at run time and then relies on it has this shape. Add the rule: a call to a reflected `f` with arguments `t̄` and result variable `r` also adds `pre_f[t̄/x̄] ⟹ r = f(t̄)`.

### H6. U4 as settled rejects every reflected function. Specification conflict. Complicates the proposal.

U4 of `contract-call-proposal.md` makes a cycle in the contract-reference graph a `check` error. That graph has an edge from `g` to each function that `g`'s defining term names. The defining term of a reflected `f` names `f`.

**Fix.** Remove from the graph the edges that come from a reflected *body*. Keep every edge that comes from a *clause*. So `sorted` may call itself. A `sorted` whose own `pre` or `post` reaches `sorted` stays an error, because its run-time contract checks do not end.

### H7. R4 omits the `pre` of the recursive call. Correctness of the model argument. Complicates the proposal.

The claim of section 4 interprets `f` as "the function that the program computes on arguments that satisfy `pre_f`". This needs each recursive call to satisfy `pre_f`. If a call does not, the program stops with a contract failure and computes nothing, while the equation still assigns a value. The facts stay consistent, so this is not a contradiction. They no longer describe the program.

Add to R4: the call-site `pre` obligations inside the body of `f` are proved.

### H8. The model argument does not mention callee posts. Argument gap. Complicates the proposal.

Section 4 says that one model satisfies every hypothesis "that the emitter added". The constraint also contains callee posts and, for a recursive function, its own post. Those are not true in every model.

State the claim for one terminating run. Give each program variable its value in that run. Each callee post is true there when the callee is verified. The function's own post at a recursive call is true by induction on the length of the run. The reflected facts are true by the model argument. With this change the claim is the usual partial-correctness theorem, relative to the evidence meet.

### H9. The reason given for O2 is incorrect. Accuracy. Does not block.

O2 says that the evidence meet is not enough, because a contradiction also proves obligations "about unrelated functions". Each constraint belongs to one function. If that function's constraint contains an equation of `f`, the function has an edge to `f`. The meet then lowers it. So the same-run treatment of U5 is already sound, when the edges are complete.

O2 as written also has an unstated cost. It needs the termination result before emission, so it needs two solver rounds. **Keep O2 anyway, and correct the reason.** It is a second defence: one missing edge in the meet would otherwise give a false `verified`. The separate file of H3 makes the second round cheap to arrange.

### H10. The refutation rule is sound, and it will often miss. Ergonomics. Complicates the proposal.

A confirmed run is a real counterexample, so the `refuted` verdict is sound. Four limits are not stated:

1. **Wrong programs can pass the run.** The model can rest on an impossible callee result. The run on those inputs then passes, although the program is wrong on other inputs. Edge case 3 promises `refuted` for one body. No general promise exists.
2. **The run needs a limit.** The function under proof may not terminate.
3. **`string` values have no concrete value.** `Str` is an opaque sort, so a model names a token and not a string. `ProductRecheck.hs` also reads `Str` values as tokens.
4. **liquid-fixpoint does not supply the model.** The precedent asks z3 again, in a second query.

For limit 1, search before giving up. Run the function on all short lists of small integers when the model's run passes. The B5 parity tests already use an exhaustive small scope.

### H11. A depth-limited failure must not be reused at a greater depth. Correctness of caching. Small.

Leaving the depth out of the evidence key is correct for a proof. It is incorrect for a failure: a stored `reflect-unproved` at depth 2 must not answer a request at depth 8. Store the depth with the failure, or do not store the failure.

### H12. Literal lists consume depth without need. Ergonomics. Small.

Edge case 6 fails at the default depth for a literal of three or more elements. The guard of each step there is a closed term, so no solver is needed to decide it. The Dafny encoding of Amin, Leino and Rompf (*Computing with an SMT Solver*, TAP 2014) makes the same distinction: it evaluates "safe" applications and limits the others.

**Fix.** A step whose guard simplifies to a constant does not count against the depth. Proved termination makes this finite. Add a size limit for large literals.

## Adjudication of the claims

**D1, `verified` for a Safe answer: agree.** Depth adds only true facts, so it cannot make a false goal provable. Liquid Haskell, F\* and Dafny do not give such proofs a lower level. Lever C's "weaker tier" confuses the incompleteness of the search with the strength of its result. The approval depends on H1, H2 and H7, and on D2's laws appearing in the trust report as assumed axioms.

**D2, content laws for five builtins: agree.** The constructor and selector laws hold for finite strict lists. Keep `list-reverse`, `list-sort` and `list-map` out.

**D3, wait for demand before step 2: agree.** Steps 0 and 1 stand alone. H4 and H5 also mean that the witness should contain a predicate that returns an integer, and a run-time check. The present witness has neither, so it did not expose them.

**Decidability of each query: agree.** `LLMLL.md` §5.3.3 already cites the decision procedures. Add Sheng et al., *Politeness for the Theory of Algebraic Datatypes* (IJCAR 2020), which proves that inductive datatypes are strongly polite. This covers the combination, including a list of `bool`, whose element sort is finite.

**Drift D-A: agree.** The code comment on `admissibleDatatype` conflicts with the spec, and the spec is right.

## Recommendation

Revise to Rev 1 with these changes, in this order.

1. **R-1.** State O1 for the strongly connected component, and for both equations and post facts (H1, H2).
2. **R-2.** Extend R4: the recursive calls satisfy `pre_f`, and every callee terminates, transitively (H2, H7).
3. **R-3.** Emit reflect-mode functions to a separate `.fq` file. Complete the membership rule (H3).
4. **R-4.** Add the post fact at each application, and the link from a body call to the symbol (H4, H5).
5. **R-5.** Amend U4 so that a reflected body adds no edge (H6).
6. **R-6.** Restate the soundness claim for one terminating run (H8). Correct the reason for O2 (H9).
7. **R-7.** State the limits of refutation. Add the small-scope search, the run limit and the depth rule for failures (H10, H11).
8. **R-8.** Do not count closed steps against the depth (H12).

**Answer to question 1, mutual recursion.** R3 can be relaxed now, at no cost. With O1 stated for the component, every member is proved total with no equation of any member, so adding all the equations afterward is sound. Require a `decreases` clause on every member, with equal arity. The present descent emission already compares tuples across a cycle.

A stronger rule exists: allow the equation at `t̄` under the guard `m(t̄) < m(x̄)`. Well-founded induction justifies it. *Probed:* the guarded form does not prove the false goal for `bad`. F\* uses a related restriction, where a recursive name is available only at smaller arguments. Do not adopt it in Rev 1. The measures over list length do not need it.

**Answer to question 2, unfolding strategy.** Keep the fixed depth, with the change of H12. The completeness result for Proof by Logical Evaluation concerns equational proofs: it finds one if one exists. It does not supply the missing induction of the weak-post example, and no unfolding strategy does. Its guard check needs solver calls during unfolding, which the present emitter does not make.

The closer model is Suter, Köksal and Kuncak, *Satisfiability Modulo Recursive Programs* (SAS 2011). Their procedure unfolds step by step and is sound for proofs and for counterexamples. The useful idea is a second query on an Unsafe answer. It forbids every path that reaches an unexpanded application. A model of that query does not depend on the depth limit.

This separates two failures that Rev 0 reports as one:

| Second query | Meaning | Advice to the agent |
|---|---|---|
| has a model | The contract is not inductive, or the body is wrong. | State more about `result`. Greater depth does not help. |
| has no model | The depth limit may be the cause. | Raise `--reflect-depth`. |

*Probed* on the recursive arm of `insert`. With the weak post, and with the wrong body, the second query has no model at depth 1 and has a model at depths 2 and 3. So at the default depth of 2 it gives the correct advice for both. At depth 1 it asks for more depth, and depth 2 then gives the correct advice.

Rev 0's message tells the agent to do both. An agent cannot choose between them.

## Open questions for the language-team

1. Specify what `--strict-verified-core` does when a user's proof rests on a post fact of H4 whose source is imported. State which sidecar record supplies the post evidence and the termination evidence.
