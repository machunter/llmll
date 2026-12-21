---
name: reflection-proposal
title: "REFLECT: recursive predicates in contracts, by opt-in reflection with bounded unfolding"
status: "Rev 3, DRAFT 2026-12-19, SHELVED (user decision 2026-12-19). Folds the professor review and two independent attacks. D1 to D3 approved. To resume: a real program needs a recursive predicate (D3), and a third independent attack on sections 2 to 5 passes before settlement."
date: 2026-12-19
author: language-team
rows: "None filed. Anticipates Lever C (docs/design/data-scope-extension.md). Extends POST-CALL-XMOD-1 (docs/design/contract-call-proposal.md, Rev 1 SETTLED, not shipped)."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

# REFLECT: recursive predicates in contracts

> **User decisions 2026-12-19.** D1: a Safe answer is `verified`, with a disclosure line. D2: the content laws for five list builtins are approved, in reflect mode only. D3: steps 0 and 1 may start now, and step 2 waits for a real program that needs a recursive predicate.

> **Rev 2 (2026-12-19).** An independent attack ([`reflection-attack-1.md`](reflection-attack-1.md)) found two false proofs that Rev 1 admitted. Rev 2 replaces the order rules O1 to O3 with one rule: functions are *established* strictly bottom-up, over body, clause and measure references together. Facts come only from established functions. As a result, a function's own symbol never occurs in its own proof.

> **Rev 3 (2026-12-19), shelved.** Folds the second attack ([`reflection-attack-2.md`](reflection-attack-2.md), F1 to F7). The attack found no flaw in the bottom-up rule. Rev 3 closes the gaps around it: refinements inside payload types, the key of a user's record, `Error` payloads, solver names, the verdict of each obligation kind, and the mode of helper functions. No one has attacked Rev 3. Do not implement it before the two conditions in the status line hold.

> **Rev 1 (2026-12-19).** Folded [`reflection-review.md`](reflection-review.md) (H1 to H12).

## Summary

A contract cannot use a recursive function today. So a program cannot prove that a list is sorted, or that every element satisfies a bound. This proposal lets the author mark a total recursive function with `(reflect)`. The verifier then gives the solver a fixed number of copies of the function's defining equation. No dependent type enters the surface.

Four measured results shape the design:

1. **The encoding works.** With the right contract, every condition of a sorted-list `insert` is proved after one unfolding, in about 15 ms each.
2. **The obvious contract is not enough.** `(post (sorted result))` alone is not provable for `insert` at any depth. The contract must also state the head of the result. The tool must explain this to the agent, or the feature will not be usable.
3. **A careless order of proofs is unsound.** Two drafts of this document admitted false proofs. Section 4 now uses one order for everything, and an emitter can check it mechanically.
4. **A proof by reflection is not weaker than other proofs.** Only a failure to prove is weaker. So this draft recommends an opt-in *mode* with its own failure cause, not a lower evidence level. The user approved this as D1.

## Restatement

Allow a `pre` or `post` to name a user function that is recursive over a list. Keep every query decidable, keep `Σ_auto` unchanged for all programs that do not opt in, and never report a false `verified` or a false `refuted`.

The measurement set is the sorted-list probe of 2026-12-19. The design-reference set is Liquid Haskell, F\*, Dafny and Verus, which all unfold recursive definitions in the solver. Beating Python or Go is not a meaningful bar here, because they have no such surface.

## Context located

1. `docs/design/contract-call-proposal.md` §2 and §3. Its E1 and E2 sources refuse a recursive body. It names reflection as "the route for a later recursive E2".
2. `docs/design/data-scope-extension.md`, Lever C. It calls for "a new, weaker trust tier" or the Lean route. This proposal *anticipates* Lever C for lists and disagrees on the tier.
3. `LLMLL.md` §5.3.3, "Datatype class". It already cites the decision procedure for quantifier-free recursive datatypes and the combination with linear arithmetic.
4. `LLMLL.md` §3.4.2, non-goals 2 to 6. This proposal keeps all of them.
5. `compiler/src/LLMLL/FixpointIR.hs`, `FQList`. Every list has one opaque sort, `Lst`. The solver knows a length and no element.
6. `compiler/src/LLMLL/ContainerLength.hs`. It holds the v0.49.0 length lemmas.
7. `compiler/src/LLMLL/FixpointEmit.hs`, `admissibleDatatype` and `collectDescentSites`. The first excludes recursive datatypes. The second finds the termination obligations.
8. `compiler/src/LLMLL/ProductRecheck.hs`, `validateModel`. It is the precedent for `refuted` only after a model is checked by exact evaluation.
9. `compiler/src/LLMLL/LeanTranslate.hs`. It refuses lists, `match` and user calls, so the Lean route cannot carry these obligations today.

**Drift D-A.** The comment on `admissibleDatatype` says that a recursive datatype is excluded "so z3's datatype theory stays decidable". `LLMLL.md` §5.3.3 says that the quantifier-free theory of recursive datatypes is decidable. The spec is right. The comment should change.

**Drift D-B.** The "Outside" item of `LLMLL.md` §5.3.3 says that `list-reverse` is uninterpreted and that "a caller falls back (`Refused by: app:<name>`)". On v0.49.0 a body that calls `list-reverse` is body-faithful and proves a length post. The sentence predates the length lemmas.

## Measurements

All results are from 2026-12-19. "v0.49.0" is a clean build of `ee9f1266`. The solver rows use encodings written by hand, not compiler output. z3 is 4.15.4 and liquid-fixpoint is 0.9.6.3.7.

**M1. Today.** `insert` with `(post (sorted result))` falls back with `contract-post-outside-fragment`, `Refused by: app:sorted`. A body that can return an unsorted list gets the same answer. Both exit 0, and both fail `--strict-verified-core`.

**M2. The encoding, by unfolding depth (z3).** `proved` means that the negated goal is unsatisfiable.

| Condition of `insert` | Depth 0 | Depth 1 | Depth 2 | Depth 3 |
|---|---|---|---|---|
| Empty-list arm | not proved | proved | proved | proved |
| `x <= h` arm | not proved | proved | proved | proved |
| `pre` of the recursive call | not proved | proved | proved | proved |
| Recursive arm, post `(sorted result)` only | not proved | **not proved** | **not proved** | **not proved** |
| Recursive arm, with the head fact | not proved | proved | proved | proved |
| Recursive arm, wrong body `(list-prepend x xs)` | not proved | not proved | not proved | not proved |

The weak-post row stays not proved at depths 4, 16 and 64. The depth-64 query takes 79 ms, so cost is not the reason.

**M3. liquid-fixpoint accepts it.** The recursive arm was written as a `.fq` file with a recursive `data` declaration and an uninterpreted `sorted`. With the head fact and depth 1 it is Safe. Without the equations, without the head fact, and with the wrong body it is Unsafe.

**M4. The unsound order.** Take `bad x = 1 + bad x` with `(decreases x)`. Its descent goal is `x < x`. The solver rejects the goal without the equation. It *proves* the goal with the equation, because the equation is a contradiction.

**M5. Depth on concrete lists.** Proving `sorted` of a literal list of 1, 2, 3, 5 and 8 elements needs depth 1, 2, 3, 5 and 8.

**M6. The predicate's own body falls back today.** `sorted` with a trivial post falls back on v0.49.0, so its termination is not proved. The cause is narrow. `(list-head t)`, where `t` is bound by the `Success` arm of `(list-tail xs)`, gives a payload that a comparison refuses. `(list-head xs)` and `(list-head ys)` on parameters compare correctly. The fallback label names `app:list-head` and `app:list-tail`, not the payload.

**M7. Post facts are needed.** For `count k xs`, the goal `count k xs >= 0` is not proved at depth 1, 4 or 16 with equations only. With the verified post `(>= result 0)` at each application, depth 1 proves it.

**M8. Body calls need a link.** For a body `(if (sorted xs) …)`, the fact `sorted(xs)` is not available in the branch. With the link `b = sorted(xs)` it is.

**M9. The unsound order, for a group.** Take `p x = 1 + r x` and `r x = p x`, each with the measure `x`. With both equations present, the false goal `x < x` is proved.

**M10. One file cannot hold two list sorts.** A `.fq` file that declares a field of sort `Lst` and passes it to `sorted` crashes liquid-fixpoint with `Cannot unify LstI with Lst`.

**M11. A second query separates the two failures.** The query forbids every path that reaches an unexpanded application. For the recursive arm with the weak post, and with the wrong body, it has no model at depth 1 and has a model at depths 2 and 3.

**M12. A post fact from a path that is not taken.** Take `f x = if x > 5 then f 3 else 1`, with the false post `(= result 0)`, the `pre` `(>= x 0)` and `(decreases x)`. The program returns 1 for `x = 2`. Its termination is proved. If the post of `f 3` is added without a condition, it contradicts the equation `f 3 = 1`, and the else branch is *proved*. Under the condition `x > 5` it is not. This case came from the Rev 1 revision, and the professor review did not see it.

**M13. A cycle of one call and one contract.** Take `f x = 1 + k x` with the post `(<= result 0)`, and `k x = 0` with the post `(<= (f x) 0)`. Neither recurses. Each post is proved from the other, and `(f 0)` is 1. Rev 1 admitted this.

**M14. A stored `verified` record can rest on an unproved callee.** On v0.49.0, `h` falls back with a false post, and `g` and a recursive `f` use it. The sidecar records of both say `"level": "verified"`, and the record of `f` also says `"termination_verified": true`. Today's importer is safe, because the verify headline and `--strict-verified-core` follow the callee graph. A rule that reads only the two record fields would not be safe.

## Design proposal

### 1. Surface

A `def-shell` may carry one `(reflect)` clause, at the same level as `pre`, `post` and `decreases`.

```lisp
(def-shell sorted [xs: list[int]] -> bool
  (decreases (list-length xs))
  (reflect)
  (match (list-tail xs)
    ((Error e) true)
    ((Success t)
      (match (list-head xs)
        ((Error e1) true)
        ((Success a)
          (match (list-head t)
            ((Error e2) true)
            ((Success b) (and (<= a b) (sorted t)))))))))
```

JSON-AST: the `def-shell` node gains an optional boolean `reflect`, default `false`. The schema version increases by a minor step.

The mark goes on the predicate and not on its users. This is the Liquid Haskell choice (`{-@ reflect f @-}`). The author of the predicate owes the extra obligations of section 2.

`llmll verify` gains `--reflect-depth N`. The default is 2 and the maximum is 8. M2 needs 1, and M11 needs 2 to classify a failure. A proof at any depth is a proof, so the depth is not part of the evidence key. A failure is different: a `reflect-depth` failure is not stored, so a later run with a greater depth tries again.

### 2. Which functions can be reflected

`check` refuses a `(reflect)` mark when R1, R2, R3 or the cycle rule of section 4 fails, and the error names the rule. R4 is decided by `verify`.

| # | Condition | Reason |
|---|---|---|
| R1 | After aliases are expanded, each parameter and the return type is `int`, `bool`, `string`, or a list of one of these. A top-level refinement in an alias joins the effective `pre` or `post`. A refinement on a list element is refused. | The encoding of section 3 covers these sorts only. |
| R2 | The body translates exactly. It uses literals, variables, linear arithmetic, boolean operators, `if`, `match` on `list-head` or `list-tail`, `list-empty`, `list-prepend`, `list-length`, calls to members of its own group, and calls to functions below it that are reflected or unfoldable. It passes no function as a value. It may bind the payload of an `Error` arm of `list-head` or `list-tail`, and it may not use it: section 3 gives that payload no term. | An inexact term is not the value that the function computes. |
| R3 | Each member of the function's recursive group carries `(reflect)` and a `decreases` clause, and all the clauses have the same number of components. | The existing descent check compares measures across the group, and it refuses unequal lengths. |
| R4 | The function is *established* (section 4). | Only then are its equation and its post true. |

**Refinements inside a type.** A callee's proof can assume a refinement that sits below the top level of a parameter type, such as `Result[Nat, string]`. The effective `pre` does not contain it. So a function with such a parameter is neither unfoldable (U6 of `contract-call-proposal.md`) nor established (section 4).

**`pre` always means effective `pre`.** In this document `pre_f` is the `pre` clause of `f` together with the refinements of its parameter types. `post_f` includes the refinement of the return type. This holds for every rule, for the `wd` obligation, for the run and for the small search. An alias refinement that is left out of a guard gives a false proof, and one left out of the search gives a false refutation.

### 3. Encoding

**Lists become a datatype in reflect mode.** For each element sort `E` the file declares:

```
data LstE = nilE | consE { hdE : E, tlE : LstE }
```

| Surface term | Term in reflect mode |
|---|---|
| `list-empty`, `[]` | `nil` |
| `(list-prepend x xs)` | `cons(x, xs)` |
| `(match (list-head xs) …)` | the `Success` arm under `xs ≠ nil` with payload `hd(xs)`; the `Error` arm under `xs = nil` |
| `(match (list-tail xs) …)` | the same, with payload `tl(xs)` |
| `(list-length xs)` | `listLen(xs)`, with the ground equation `listLen(xs) = if xs = nil then 0 else 1 + listLen(tl(xs))`, and with today's fact `listLen(xs) >= 0`, which the equation does not give at any depth |
| every other list builtin | a fresh list with its v0.49.0 length lemma, as today |

These equations are exact for finite strict lists, which are the only lists LLMLL has. They extend the axiom set of `LLMLL.md` §13.12 with *content* facts for five builtins. The B5 admission rule allowed length facts only, so this is an addition and needs approval (D2). Its soundness argument is that each law is the defining equation of the runtime operation. Each law also gets a parity test against `llmll test` and a built program.

**Reflect mode is per function, and it has its own `.fq` file.** A function is in reflect mode when one of these holds:

- it is reflected;
- its clauses or its body name a reflected function;
- the clauses of a function that it calls name a reflected function;
- a function in reflect mode refers to it, in its body, a clause or a measure.

The set closes over these edges. The last item brings in helpers such as `first-or` of section 6, whose `list-head` payload is exact only in this mode. Each function is in exactly one file. An imported helper whose own module has no reflected function is solved again in the importer's second file, and only the importer's record keeps the result.

Datatype declarations belong to a whole `.fq` file, so two list sorts cannot share one (M10). The verifier writes reflect-mode functions to a second file with its own declarations. In that file every list, a list inside a payload included, has the sort `LstE`. The first file is byte-identical to today's file without those functions.

**Unfolding.** Each reflected function `f` is an uninterpreted symbol. The name of the symbol is built from the module and the function, one-to-one, in a namespace that no source name and no emitter name can reach. The same holds for the constructors and selectors of `LstE`. Otherwise a user function called `listLen` would share the symbol of the length measure, and the two equations would contradict each other. The symbol may occur in a constraint only when `f` is established. For each application `f(t̄)` in the constraint, the emitter adds two ground facts:

```
  pre_f[t̄/x̄]  ⟹  f(t̄) = ⟦body_f⟧[t̄/x̄]                         (Reflect)
  pre_f[t̄/x̄]  ⟹  post_f[t̄/x̄, f(t̄)/result]                     (Reflect-Post)
```

Reflect-Post needs no further condition, because an established function has a proved post. Liquid Haskell does the same: reflection strengthens the function's existing refined type.

A third rule links a body call to the symbol. A call to an established `f` with arguments `t̄` and result variable `r` adds:

```
  pre_f[t̄/x̄]  ⟹  r = f(t̄)                                      (Reflect-Call)
```

A new fact can contain new applications, such as `sorted(tl(xs))`. The emitter repeats the step for them until it reaches the depth limit. The last applications get Reflect-Post but no equation. A step whose guard simplifies to a constant, as on a literal list, does not count against the depth. A limit on the number of facts bounds that case.

The result has no quantifier and no axiom that the solver must instantiate. So each query is decidable, and the run always ends apart from resource limits. The combination of theories is covered by `LLMLL.md` §5.3.3 and by Sheng et al., *Politeness for the Theory of Algebraic Datatypes* (IJCAR 2020).

**Contract cycles.** The cycle rule of section 4 replaces U4 of `contract-call-proposal.md` for a cycle that contains a reflected function. So `sorted` may call itself in its body. A `sorted` whose own `pre`, `post` or measure reaches `sorted` is an error.

**Definedness.** A clause that calls `f` owes `pre_f` at the arguments, as a `wd` obligation. This is the existing CLAUSE-WELLDEF-1 rule.

### 4. Soundness

**Dependency.** A function `A` *refers to* `B` when `B` occurs in `A`'s body, `pre`, `post`, measures, or the alias refinements of its signature. An occurrence as a value counts. The edge is a *body edge* when the occurrence is in the body, and a *contract edge* otherwise. One pair can have both. The graph covers the entry module and all imports.

**Group.** A group is a strongly connected component of this graph, with both kinds of edge. A group is *below* another when the other reaches it.

**Cycle rule (G1).** If a group contains a reflected function and a contract edge between two of its members, `check` fails and names the cycle. A self-reference in a contract is such an edge. A group with no reflected function and such an edge is accepted as today, and it is never established.

This refuses little of value. At run time, checking the contract calls a member, and that call can check the contract again. With contract checks on, such a program can run without end.

**Established (G2).** Groups are processed bottom-up. A group is established when all of these hold:

1. Every function that a member refers to, outside the group, is a builtin with an exact translation or is in an established group.
2. No member is an FFI entry, has a `(trust …)` declaration that replaces a proof, or uses a function type in any position of a type. No parameter type of a member has a refinement or a `bytes[n]` length below its top level.
3. No contract edge joins two members. The group is one non-recursive function, or each member has a measure as in R3.
4. Every obligation that the emitter produces for every member is Safe, and none fell back. This includes the `post`, the `pre` of each call, the definedness of each clause, the measure's lower bound, and the descent at each call inside the group.

A function does not need `(reflect)` to be established. A function with no `post` has the `post` `true`. A group that fails any item is not established, and neither is any group above it.

**What a proof may assume (G3).** A constraint of a member of group `G` may contain only these hypotheses:

- the member's `pre`, the path condition, and the binder definitions of the path;
- for a call that comes *earlier in evaluation order on the same path*, the `post` of the callee;
- for the `post` of the member, the `post` of each call on that path;
- the ground facts of section 3 for functions in established groups below `G`, and the laws and length lemmas of builtins, exact or bound.

Today's emitter already keeps call posts to their own path. G3 makes that a rule.

**Consequence.** No symbol of `G` occurs in a constraint of `G`. A clause of a member cannot name a member, by G1 and G2 item 3. A function below `G` cannot name a member, or it would be in `G`. A call to a member is a result variable with a `post`, and not a symbol. So the false proofs M4, M9, M12 and M13 cannot be written down. **The emitter checks this:** for each constraint it verifies that every reflected symbol belongs to an established group strictly below the constraint's owner. A failure is an internal error, and never a verdict.

**Users that are not established.** A function may name established functions and also call a function that is only assumed. Its constraints then contain the assumed `post`, as today, and the evidence meet lowers it, as today. It is not established, so it supplies no facts. A function that names a reflected function which is not established falls back with `app:f (reflected, not established: <reason>)`.

**Lemma (established functions).** Let `G` be established. Then for each member `f` and each argument tuple `v̄` with `pre_f(v̄)`, the evaluation of `f(v̄)` ends, each call that it makes satisfies the callee's `pre`, and its value satisfies `post_f`.

**Proof.** The outer induction is on the order of groups. So the lemma holds for every group below `G`. The inner induction is on the measure of `f(v̄)`, which is well-founded by item 3 and the proved lower bound.

Take `f(v̄)` and follow its evaluation, call by call. Interpret each symbol as in the theorem below, which needs only groups below `G`.

1. At each call, the hypotheses of its `pre` obligation are `pre_f(v̄)`, the true path condition, and the posts of earlier calls on this path. The earlier calls ended with true posts, by the previous steps. So the obligation is a Safe constraint with true hypotheses, and the callee's `pre` is true.
2. If the callee is outside `G`, the outer induction gives an end and a true `post`.
3. If the callee is in `G`, its descent obligation has the same true hypotheses. So the measure is smaller, and the inner induction gives an end and a true `post`.
4. A body has finitely many calls on a path, so the evaluation of `f(v̄)` ends. Then every hypothesis of the `post` constraint is true, and so is `post_f`. ∎

Termination, call `pre` and `post` are proved together. Neither order alone works: a nested call such as `f(f(x - 1))` needs the `post` for its descent.

**Theorem (users).** Let `g` be a function whose constraints are Safe under G3, and let each assumed `post` in them be true on every ending run of its function. An assumed `post` is that of a callee, or that of an E1 source that a clause unfolds. Then each run of `g` that starts with a true `pre` and ends has a true `post`.

**Proof.** Interpret each list sort as the set of finite lists. Interpret the symbol of each established `f` as the function that maps `v̄` to the value of `f(v̄)` when `pre_f(v̄)` holds, and to a fixed value otherwise. The lemma makes this total.

1. *Reflect is true.* Let `pre_f(t̄)` hold. The value of `f(t̄)` is the value of its body. By R2 the term is exact. A call on the path taken satisfies its `pre`, by the lemma, so its symbol has the computed value. A call on another path has some value, and the `if` or the boolean operator around it ignores that value.
2. *Reflect-Post is true* by the lemma. *Reflect-Call is true* by the definition of the symbol.
3. *The list laws are true* of finite lists.
4. The posts of `g`'s own calls, and the equations of unfolded E1 sources, are true by the assumption of the theorem. For a recursive `g` they are true by induction on the length of the run.

So every hypothesis is true on this run, and the Safe constraint makes the `post` true. The depth does not occur in the proof. It affects completeness only. ∎

**Induction.** A recursive function such as `insert` assumes its own `post` at the recursive call, as today. No new induction principle is needed.

### 5. Verdicts

**A Safe answer is `verified`.** The trust report adds `↳ reflects sorted (terminates: verified; depth 2)`. The disclosure names each established function that supplied a fact, and each builtin axiom that those proofs used. The user does not meet their evidence, because an established function has nothing left to prove. The user still meets the evidence of every callee whose `post` is assumed, as today, and of every E1 source that its clauses unfold. `--strict-verified-core` accepts a reflected fact, because only established functions supply one.

**Imported functions.** The exporting module's record gets a new field, `established`. The importer uses facts of an imported function only when that field is true and the record's key is current. The two existing fields, the level and `termination_verified`, are not enough (M14). The key of an established record folds the bodies, clauses and measures of every function below it, transitively. A missing or out-of-date record means not established.

A predicate with no `post`, such as `sorted`, has no termination obligation and no record today. `NOPOST-BODY-VC-1` (batch B3) owns the missing obligation. Step 0b adds the record. Until then the author writes a trivial post, `(post (or result (not result)))`.

**The key of a user's record.** The record of *any* function whose proof used a reflected fact folds the whole established closure of each function that supplied one: bodies, clauses and measures. This holds whether or not the user is established. Otherwise an edit below a reflected function leaves the user's record `verified`, and no evidence meet would lower it.

**An Unsafe answer is not `refuted` by itself.** The depth limit leaves the last applications free, and a callee result is known only by its `post`. The verifier takes these steps:

1. **Second query.** Ask z3 the same question, and forbid every path that reaches an unexpanded application. This is the method of Suter, Köksal and Kuncak, *Satisfiability Modulo Recursive Programs* (SAS 2011). `ProductRecheck.hs` is the local precedent for a native z3 query with limits.
2. **Run.** Run the function in the exact evaluator on the model's inputs, with a step limit.
3. **Small search.** If that run passes, run the function on all short lists of small integers that satisfy its effective `pre`.

| Result | Verdict |
|---|---|
| Some run has a true `pre` and a false `post` | `refuted`, exit 1, with the concrete input |
| No such run, and the second query has a model | fallback, cause `reflect-not-inductive`, exit 0, with the hint below |
| No such run, and the second query has no model | fallback, cause `reflect-depth`, exit 0; the message says to raise `--reflect-depth` |
| A query or a run reaches its limit | fallback, cause `reflect-unproved`, exit 0 |

The table is for a `post`. Each other obligation kind in reflect mode needs its own confirming run:

| Obligation | Confirmed by a run in which | If no run confirms it |
|---|---|---|
| Definedness of a clause | the `pre` is true, and evaluating the clause breaks a callee's `pre` | fallback, not `ill-defined` |
| `pre` of a call in the body | the `pre` is true, and the call breaks the callee's `pre` | fallback, not an error |
| Lower bound of a measure | the `pre` is true, and the measure is negative | fallback, termination not proved |
| Descent | a call in the group has a measure that is not smaller | fallback, termination not proved |

A confirmed failure keeps today's verdict and exit code. The table applies only to a constraint that contains a reflected symbol or an `LstE` term.

A confirmed run is a real counterexample, so `refuted` is sound. The method can miss a wrong program: the model can rest on an impossible callee result, and the search covers small inputs only. A model that contains a `string` gives no run, because the solver knows a string only as an opaque token. The program is then reported as not proved, and never as `verified`.

**The hint names the missing fact.** The weak-post failure of M2 gives a model in which the recursive call returns `[-40650, 0]` while the head of the input is `-40649`. No real run returns that list. So the message should read:

```
insert: the post is not proved. No input was found that breaks it.
  The proof assumed that (insert x t) may return [-40650, 0].
  The post of insert allows that value. State more about result.
  A greater --reflect-depth does not help.
```

Dafny and Liquid Haskell users meet this failure often. An agent needs the assumed value, because it shows which fact to add.

### 6. The first witness, with a contract that proves

```lisp
(def first-or [xs: list[int] d: int] -> int
  (match (list-head xs) ((Success h) h) ((Error e) d)))

(def-shell insert [x: int xs: list[int]] -> list[int]
  (pre (sorted xs))
  (post (and (sorted result)
             (= (first-or result x) (min x (first-or xs x)))))
  (decreases (list-length xs))
  …)
```

`first-or` is not recursive. The settled E2 rule refuses it today, because the payload of `list-head` is a fresh value there. `insert` refers to it, so it is in reflect mode (section 3). There the payload is `hd(xs)`, which is exact, so E2 admits it.

### 7. Element refinements

A bound on every element is a reflected predicate, for example `(all-ge k xs)`. M2's method was also applied to it. Depth 1 proves that `list-prepend` of an `x >= k` keeps the bound, and that the head of such a list is at least `k`. Without `x >= k` the first claim is not proved.

This gives the third option of `LIST-REFINE-ENTRY-1` a static form. It does not close that row: `list[Idx]` still carries no fact until a later design maps the type to such a predicate.

### 8. Considered and not chosen

- **A lower evidence level for reflected proofs** (Lever C's suggestion). The claim of section 4 does not depend on the depth. A lower level would say that a valid proof is doubtful.
- **Automatic reflection of every total recursive function.** It would change the constraints of existing programs, and the user asked for an opt-in.
- **A quantified axiom with solver triggers.** Dafny and F\* use this form with fuel. It puts quantifiers in the query, so an answer can depend on trigger heuristics.
- **The Lean route.** `LeanTranslate.hs` refuses lists, and `LEAN-STMT-BIND-1` is open. Lean remains the route for goals that reflection cannot prove.
- **Indexed types in the surface (R1 on the research track).** `Vect n a` would need the typing, erasure and elimination work that §3.4.2 excludes. It would not prove sortedness without the same solver work.

## Edge cases and degenerate inputs

1. **Positive witness.** The contract of section 6 on the body of `insert`. Expected: `verified` at depth 1. Channel: contract. Cite: M2.
2. **True but not inductive.** The same body with `(post (sorted result))` only. Expected: `reflect-not-inductive`, exit 0, with the assumed value of `(insert x t)`. It must not be `refuted`, because the body is correct. Channel: contract, then fallback.
3. **Wrong body.** `(list-prepend x xs)` in the recursive arm. Expected: `refuted` with a concrete input, after a run confirms it. This holds for this body. Section 5 states why it is not a promise for every wrong body. Channel: contract.
4. **A function that never ends.** `bad` of M4, marked `(reflect)`. Expected: the termination goal is not proved, `bad` is not established, and each user falls back. Must-fail cell: a user with the post `(= 1 2)` must not be `verified`. Channel: contract (termination).
5. **A contract that a wrong program satisfies.** `insert` that drops the tail and returns one element satisfies the contract of section 6, and M2's method proves it. Expected: `verified`. The spec is silent, and this is intentional: the contract does not say that elements are kept. An author adds a count or a length. `--cdp` is the existing channel for a weak contract.
6. **A long literal list.** `(post (sorted result))` on a body that returns an 8-element literal needs eight steps (M5). Each guard is a closed term, so the steps do not count against the depth. Expected: `verified` at the default depth. Channel: contract.
7. **Empty list.** `(sorted [])` is `true` at depth 1. The payload `hd(nil)` occurs only under `xs ≠ nil`, so its value does not matter. Channel: contract.
8. **A reflected function with a `pre`.** `(f t)` in a clause where `pre_f` does not hold. Expected: `ill-defined`, exit 1, when a run confirms it, and a fallback otherwise. The guard of the Reflect rule adds no fact there. Channel: contract (`wd`).
9. **The body of a reflected predicate changes after a proof.** Expected: each user's record is dropped. So is each user's record when a function *below* the predicate changes. The evidence key folds the whole established closure (section 5). Must-fail cell. Channel: trust.
10. **Other list builtins.** `(sorted (list-sort xs))`. Expected: `reflect-not-inductive`, because `list-sort` has a length fact and no order fact. The spec is silent, and this is intentional for the first version.
11. **Mutual recursion that never ends.** `p` and `r` of M9, both marked. Expected: the group is not established, no fact is emitted, and no user is `verified`. Must-fail cell. Channel: contract (termination).
12. **A contradictory post.** `(def-shell bad [x: int] -> int (post (= 1 2)) (decreases x) (reflect) (bad x))`. The `post` constraint is Safe, and the descent is not. Expected: not established. Must-fail cell. Channel: contract (termination).
13. **A post fact from a path that is not taken.** The `f` of M12. Expected: not `verified`, and a run on `x = 2` gives `refuted`. Must-fail cell. Channel: contract.
14. **A predicate that returns an integer.** `(post (>= (count k result) 0))`, where `count` has the verified post `(>= result 0)`. Expected: `verified` at depth 1 (M7). Channel: contract.
15. **A run-time check.** A body `(if (sorted xs) (insert x xs) xs)`. Expected: the `pre` of `insert` is proved in the first branch (M8). The second branch also needs `LIST-PARAM-LEAF-1`. Channel: contract.
16. **A cycle of one call and one contract.** The `f` and `k` of M13. Expected: `check` fails and names `f -> k -> f` (G1). Must-fail cell. Channel: type.
17. **Termination that rests on an unproved callee.** `f` calls `(f (h x))`, where the `post` of `h` gives the descent and `h` fell back. Expected: `h` is not established, so `f` is not, in one module and across modules. Must-fail cell. Channel: contract.
18. **An equation taken from an unproved `post`.** A reflected `p` whose body is `(h x)`, where `h` has the unproved `post` `(= result 0)`. Expected: `p` is not established. Must-fail cell. Channel: contract.
19. **A refined parameter type.** `g [n: Nat]` with the body `(if (< n 0) (+ 1 (g n)) 0)`. Expected: the Reflect fact has the guard `n >= 0`, and a user with the argument `-1` gets no equation. Must-fail cell. Channel: contract.
20. **A user type with a list field.** `(type Box (| MkBox list[int]))` in a module with a reflected function. Expected: no crash, and a function that does not touch the predicate keeps its verdict. Channel: none (an emitter property).

21. **A refinement inside a payload.** The `k` and `g` of attack A10 in `contract-call-proposal.md`. Expected: `k` is neither unfoldable nor established. Must-fail cell. Channel: type.
22. **An `Error` payload that is used.** A reflected function that returns the message of `(list-head xs)`. Expected: `check` refuses the mark (R2). `sorted` binds `e` and does not use it, so it passes. Channel: type.
23. **A name that the emitter uses.** A reflected user function called `listLen` with the body `0`. Expected: no false proof, and the length measure is unaffected. Must-fail cell. Channel: none (an emitter property).
24. **A definedness goal that is true and not proved.** `(post (>= (root (count0 k xs)) 0))`, where `root` has the `pre` `(>= n 0)` and `count0` has no `post`. Expected: a fallback, and not `ill-defined`. Channel: contract, then fallback.

## Verification mapping

| Obligation | Channel | Fragment | Cite |
|---|---|---|---|
| User's `post` after unfolding | contract | Quantifier-free linear arithmetic, uninterpreted functions and recursive datatypes. Decidable for each query. The method is incomplete. | `LLMLL.md` §5.3.3, Datatype class |
| `pre_f` at each call in a clause | contract (`wd`) | Same | CLAUSE-WELLDEF-1 |
| Termination of `f` | contract (descent) | QF-LIA with `listLen`, and facts of established groups below (G3) | `LLMLL.md` §5.3.3, Termination row |
| Conditions R1 to R3, and G1 | type | Structural | Sections 2 and 4 |
| List laws of section 3 | trust | Sealed-builtin axioms, with parity tests | `LLMLL.md` §13.12 |
| User's evidence level | trust | None | `evidenceMeet` in `compiler/src/LLMLL/Syntax.hs` |

`Σ_auto` does not change. Reflected obligations are outside it, because `verified` is not equivalent to validity for them. No obligation goes to Lean.

## Affected surface

1. `compiler/src/LLMLL/Parser.hs`, `ParserJSON.hs`, `Syntax.hs` and `docs/llmll-ast.schema.json`: the `(reflect)` clause.
2. `compiler/src/LLMLL/TypeCheck.hs`: R1 to R3 and G1.
3. `compiler/src/LLMLL/FixpointIR.hs` and `FixpointEmit.hs`: the list datatype, the second `.fq` file, the unfolding pass, the bottom-up runs of G2, and the symbol check of G3.
4. `compiler/src/LLMLL/AbstractionVerdict.hs`: the three failure causes of section 5.
5. `compiler/src/LLMLL/EvidenceKey.hs` and `VerifiedCache.hs`: the `established` field and its transitive key.
6. `compiler/src/LLMLL/TrustReport.hs` and `docs/llmll-trust-report.schema.json`: the `reflects` line. `trust_report_version` increases.
7. The second query, the run and the small search of section 5. `ProductRecheck.hs` is the precedent for the query, and the evaluator is the one that `llmll test` uses.
8. `LLMLL.md` §3.4.2 (a note that non-goal 3 still holds), §4.2, §5.3.3, §5.3.4 and §13.12.
9. `checker_soundness_version` increases.

**Additions that need a soundness argument:** the `(reflect)` clause (section 4) and the content laws for five list builtins (section 3).

### Order of work

| Step | Content | Done when |
|---|---|---|
| 0a | Fix the payload defect of M6. It is a defect today, with or without this proposal. | `sorted` with a trivial post is body-faithful, and its termination is proved. |
| 0b | Give a function with no `post` its termination obligation (`NOPOST-BODY-VC-1`) and a stored termination record. | `sorted` with no post shows proved termination, in its own module and in an importer. |
| 1 | Ship `POST-CALL-XMOD-1` as settled in Rev 2, with U6. | Its own acceptance tests pass. |
| — | **Gate D3, then a third independent attack on this document.** A real program needs a recursive predicate. It should include a predicate that returns an integer, and a run-time check. | The program and the contracts it cannot prove are recorded. |
| 2 | List datatype, second file and reflect mode, with no unfolding. | Edge case 20 passes. Every constraint of a program with no mark is byte-identical. |
| 3 | G1, G2 and G3 with the symbol check, unfolding, and the `established` record. | Edge cases 1, 4, 6, 7, 9, 11 to 19 and 21 to 23 pass. |
| 4 | Second query, run, search and messages. | Edge cases 2, 3, 5, 8, 10 and 24 pass. |

Steps 3 and 4 ship in one release. Step 3 alone could report a false `refuted`.

## Risks and open questions

1. **A fact is used before it is true (soundness).** M4, M9, M12 and M13 show false proofs. It blocks release. G1 to G3 are the defence, and the emitter's symbol check tests them on every constraint. Edge cases 4, 11 to 13 and 16 to 19 are the tests.
2. **Solver cost (verification ergonomics).** The second file, one run for each level of reflected groups, and the second query each add a solver start. Programs with no mark pay nothing. The cost is not measured.
3. **Agents cannot find the missing fact (verification ergonomics).** M2 shows that the natural first contract fails. It decides whether the feature is useful. The hint is the defence, and its value is not measured.
4. **Demand is not measured (scope).** The evidence is one textbook program. Before step 2, a real program should show contracts that need this. Steps 0 and 1 are justified without it.
5. **Unfolding size (verification ergonomics).** A function that calls itself once per step adds one fact per step. A function over a tree calls itself twice, so the number of facts doubles at each depth. It matters only when trees are added.
6. **Trees and other recursive user types (scope).** Rev 1 excludes them. The same method should apply, but `admissibleDatatype` and the collapsed field sorts of `ADT-CARRIER-COLLAPSE-1` need their own design.

### Decisions of the user

- **D1. Evidence level.** `verified`, with the disclosure line of section 5. Approved 2026-12-19.
- **D2. Content laws for five list builtins.** In reflect mode only. Approved 2026-12-19.
- **D3. Gate on demand.** Steps 0a, 0b and 1 may start. Step 2 waits for a real program. Approved 2026-12-19.

## Open questions for the professor

None. The review answered both questions of Rev 0. Mutual recursion is allowed, because a group is established as a whole. The fixed depth stays, because the completeness result for Proof by Logical Evaluation concerns equational proofs and does not supply a missing induction.

## Demand check, 2026-12-19: Advent of Code 2026

This check is for gate D3. The sources are the 36 solutions of Days 1 to 12 (three for each day), their header notes on what is not proved, and the agents' feedback report. The classification is by reading.

**Result: this design, as written, has no user there.** R1 admits lists. No function in the 24 cores of Days 5 to 12 uses a list. The data is in `map[int,int]` and `bytes`.

| What the authors could not state or prove | Where | Would reflection help? |
|---|---|---|
| A non-recursive predicate or helper in a contract | Days 1 and 6; the largest cost on Day 1 | Not needed. `POST-CALL-XMOD-1` covers it |
| A recursive count over a buffer that does not change | Day 3, all three | Yes, if R1 also admits `bytes`. One unfolding proves the loop, and a wrong index or a dropped accumulator is not proved |
| A fact about every slot below an index, in a table that is written: sorted, filled, well formed | Days 8, 9, 10, 11 and 12 | No. See below |
| A count of distinct keys, to show that a queue or a fuel bound holds | Days 5, 6, 7, 9 and 10 | No. It needs an induction lemma |
| A product or a division by a variable | Days 7, 8 and 9 | No. It is nonlinear arithmetic |
| Shortest path, Gauss-Jordan, union-find and similar whole-algorithm claims | Days 6, 7, 9, 10 and 12 | No. They need real proofs |

**Why reflection does not help with a table that is written.** After `(map-put m n v)`, the proof needs that the recursive predicate is unchanged below `n`. That is a lemma by induction, and unfolding does not give it. Measured with z3 4.15.4 on hand-written queries: an append to a sorted table is not proved at depths 1, 4, 16 and 64. The same fact written as `forall i < j < n. m[i] < m[j]` is proved at once, and a version with a wrong bound is rejected. That form is close to the decidable array property fragment. LLMLL has no quantifier in contracts, so this would be a new design with its own soundness argument.

**For the gate.** The check does not open it. If this design resumes, R1 must admit `bytes` and maps that are only read. A design for bounded facts over an index range has more evidence behind it than this one.

## Appendix A2: second attack fold (Rev 3)

Source: [`reflection-attack-2.md`](reflection-attack-2.md), a fresh agent with no access to the review or the first attack, 2026-12-19.

| Finding | Disposition | Where in Rev 3 |
|---|---|---|
| F1 a refinement inside a payload | Accepted | Section 2; G2 items 2 and 4; U6 of `contract-call-proposal.md` Rev 2; edge case 21 |
| F2 a stale user record | Accepted | Section 5, key of a user's record; edge case 9 |
| F3 the `Error` payload | Accepted | R2; edge case 22 |
| F4 the solver name | Accepted | Section 3, unfolding; edge case 23 |
| F5 verdicts of the other obligations | Accepted | Section 5, second table; edge cases 8 and 24 |
| F6 the mode of helpers; `listLen >= 0`; bound lemmas | Accepted | Section 3, reflect mode and table; G3 |
| F7 contract edges in unmarked groups; E1 sources in the theorem | Accepted, with a change: such a group is never established, and `check` still accepts it, so unmarked programs do not change | G1; G2 item 3; theorem |

No finding was rejected.

## Appendix A: attack fold (Rev 2)

Source: [`reflection-attack-1.md`](reflection-attack-1.md), a fresh agent with no access to the review, 2026-12-19.

| Finding | Disposition | Where in Rev 2 |
|---|---|---|
| 1 termination proved from a post that the equation proves | Accepted | G1 refuses the cycle |
| 2 two posts prove each other | Accepted | G1; M13; edge case 16 |
| 3 unproved posts under a termination proof | Accepted | G2 items 1 and 4; `established` record; M14; edge case 17 |
| 4 an E1 equation from an unproved post | Accepted | G2 item 1; edge case 18 |
| 5 `pre` and effective `pre` | Accepted | Section 2; section 5; edge case 19 |
| 6 the wrong induction | Accepted | Section 4, lemma: one joint induction on the measure |

No finding was rejected.

## Appendix B: review fold (Rev 1)

Source: [`reflection-review.md`](reflection-review.md), professor, 2026-12-19. One session wrote the proposal and the review, so their agreement is weak evidence. Appendix A records the first independent check. The "Where" column names Rev 1 rules; G1 to G3 replace O1 to O3.

| Finding | Disposition | Where in Rev 1 |
|---|---|---|
| H1 the order rule must cover the group | Accepted | O1; R3; M9; edge case 11 |
| H2 posts need the same rule; callees must terminate | Accepted | O1; R4; edge case 12 |
| H3 per-file declarations; incomplete membership | Accepted | Section 3, reflect mode; M10; edge case 16 |
| H4 post facts | Accepted | Reflect-Post; M7; edge case 14. The review's form was unsound inside a group, so O3 and M12 correct it |
| H5 link from a body call | Accepted | Reflect-Call; M8; edge case 15 |
| H6 conflict with U4 | Accepted | Section 3, contract cycles |
| H7 `pre` of the recursive call | Accepted | R4 |
| H8 callee posts in the argument | Accepted | Section 4, claim and argument |
| H9 the reason for O2 | Accepted | O2 |
| H10 limits of refutation | Accepted | Section 5 |
| H11 stored failures | Accepted: a depth failure is not stored | Section 1 |
| H12 closed steps | Accepted | Section 3, unfolding; edge case 6 |
| Question 1, imported evidence | Answered | Section 5; new step 0b |

No finding was rejected. H4 was accepted with a correction.
