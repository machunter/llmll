---
name: reflection-attack-2
title: "Second independent attack on REFLECT, Rev 2, section 4"
status: "Record, 2026-12-19. Folded into Rev 3 of reflection-proposal.md. F1 is also folded into Rev 2 of contract-call-proposal.md (U6)."
date: 2026-12-19
author: fresh agent, no access to the review or the first attack
reviews: docs/design/reflection-proposal.md (Rev 2)
---

> The query files named below were temporary. The operator reran twelve of the queries on z3 4.15.4, and each gave the result stated here. The operator also reran the F1 program on v0.49.0. Today's compiler does not report `verified` for it, and `llmll test` shows that the contract is false.

# Second attack on REFLECT Rev 2, section 4

Files are in `/Volumes/MindExt/tmp/claude/claude-501/s/280633322235/scratchpad/attack2/w/`. `run.py` writes and runs every query. All queries are hand-written from sections 2 to 5 (z3 4.15.4). None is compiler output.

## Answers

**1. Is there a false `verified` or a false `refuted`?**
- Yes for `verified`, two cases: F1, and F2 (a stale record). Neither breaks the main idea, which is equations only from groups strictly below. Both come from what "effective `pre`" and "the key" leave out.
- F1 depends on reading "effective `pre`" as the compiler computes it today. F2 depends on the key text as written.
- F3 and F4 are places where one reading gives a false proof and a stricter reading does not.
- I found no false `refuted` of a `post`. F5 is a related wrong verdict: a false `ill-defined`, or a false "measure disproved", both with exit 1.

**2. The proofs.**
- The Lemma needs a hypothesis that the rules do not give: every refinement the callee's proof assumed about its parameters must be in `pre_f`. Payload refinements are not. F1's `k` is a direct counterexample.
- There are two smaller gaps (F7), with no false proof found from either.
- The other Lemma steps, and Theorem steps 1 to 4 for programs without F1, hold as far as I could check.

**3. Over-rejection.**
- `sorted` and `count` pass.
- `insert` with the section 6 contract is rejected if section 3 is followed literally, because `first-or` is not in reflect mode (F6). An insertion sort built on it falls with it.
- With `first-or` exact, every z3 condition I wrote for `insert` and the insertion sort is proved at depth 1.

## Findings

### F1. A refined payload is assumed by the callee but is not in its effective `pre`
**Severity: false `verified`, and a counterexample to the Lemma.**

```lisp
(type Nat (where [x: int] (>= x 0)))
(def-shell k [r: Result[Nat, string]] -> bool
  (post (= result true))
  (match r ((Success n) (>= n 0)) ((Error e) true)))
(def-shell g [r: Result[int, string]] -> bool
  (post (= result (k r)))
  true)
```

**Failing input:** `r = (ok -5)`. `g` returns true and `(k r)` is false.

**Why the rules admit it**
- `k` is not recursive, has no `pre`, and its `post` is Safe because the emitter assumes `n >= 0` for the payload of its parameter. So `k` is established and `verified`.
- The matching caller duty exists today, but as a separate payload-subtyping obligation at *body* calls (`payload-sub`), not as a `pre`. `augmentContractPre` folds only direct parameter refinements and `bytes` lengths.
- The duty is also missing from the list in G2 item 4, and from the `wd` rule for a clause call, which owes only `pre_k`.
- `k` is unfoldable by E1 (U1 to U5 hold), so `(k r)` in `g`'s `post` becomes `true`. The `wd` goal is trivial, and the evidence meet with `k` is `verified`. The remaining goal is `result = true` with `result = true`.

**Ran**
- `g3.llmll` on v0.49.0: it type-checks, so `Result[int, …]` is accepted where `Result[Nat, …]` is declared. `k` is body-faithful and Safe. `g` falls back today with `app:k`, which is the refusal this design and `contract-call-proposal.md` remove.
- `llmll test` fails `(= (g (ok -5)) (k (ok -5)))`. In `kw.llmll`, `(k (ok -5))` alone is also false.
- `k1.llmll`: the same call in a body is refused today with `payload-sub`. So only the clause route is open.
- z3: `f1_payload.smt2` **proved**. `f1_control.smt2` (`k r` left free) not proved. `f1_truth.smt2` (the real body of `k`) not proved.

**Self-refutation attempt**
- Section 2 says `pre_f` includes "the refinements of its parameter types". If that covers refinements nested in a payload, F1 is blocked. The text does not say so, and the code's "effective pre" does not do it.
- R1 does not help: it limits reflected functions, not unfoldable or established ones.
- The hole is inherited from `contract-call-proposal.md`, so **step 1 (POST-CALL-XMOD-1) ships it without any reflection**.

**Not affected:** list elements. Today the payload of `list-head` on `list[Nat]` gets no fact (`k2.llmll` falls back). R1 admits `list[Nat]`, so this must stay true.

**Reasoned only:** the small search could also report a false `refuted` for such a `k` if it generates `(ok -1)`. Section 5 describes only lists of integers.

**Smallest change:** a function whose parameter type has a refinement below the top level is not unfoldable and not established. The fuller fix is to put payload refinements into effective `pre` at every depth. In both cases, G2 item 4 should say "every obligation the emitter produces", not a closed list.

### F2. A user's stored record survives the loss of an established function
**Severity: false `verified`, from a stale record.**

```lisp
;; base
(def-shell k [x: int] -> int (post (= result 0)) 0)          ; later edited to 1
(def-shell f [x: int] -> int (pre (>= x 0)) (decreases x) (reflect) (k x))
;; app
(def-shell u [n: int] -> int (pre (>= n 0)) (post (= result (f n)))
  (if (> n 100) 0 (u (+ n 1))))
```

**Failing input:** after the edit, `(u 101)` is 0 and `(f 101)` is 1.

**Why the rules admit it**
- Before the edit, `f` is established. Its Reflect fact is `f(n) = 0`, through the E1 term of `k`. `u` is `verified` (partial correctness) and is not established, because it has no measure.
- After the edit, `k` is refuted and `f` is not established. But `u`'s record stays current:
  - Section 5 gives the full transitive key only to "an *established* record", and `u` is not one.
  - Edge case 9 folds "the bodies of *reflected* functions" into a user's key. `k` is not reflected, and its contract did not change.
  - "The user does not meet their evidence" removes the trust meet that catches this today.
- A full `verify` of `app` would notice. A reader of the stored record would not: `--trust-report`, or an importer of `app`.

**Ran**
- z3: `f3_base_before.smt2` and `f3_rec_before.smt2` **proved**. `f3_base_after.smt2` and `f3_base_control.smt2` not proved.
- `f3.llmll` (the edited program) fails the property at run time.
- `f3ok.llmll`: v0.49.0 gives an unmeasured recursion like `u` the level `verified`, so such a record is stored.

**Reasoned:** the key behaviour, from the text and from `EvidenceKey.hs` ("A callee's body is not read").

**Smallest change:** the key of *every* record whose proof used a fact folds the full established closure of each function that supplied one. Alternatively, a reader rechecks that each one is still established.

### F3. The payload of an `Error` arm has no encoding
**Severity: ambiguous rule. One reading gives a false `verified`.**

```lisp
(def-shell a [xs: list[int]] -> string … (match (list-head xs) ((Error e) e) ((Success h) "")))
(def-shell b [xs: list[int]] -> string … (match (list-tail xs) ((Error e) e) ((Success h) "")))
;; user: (post (= (a xs) (b xs)))
```

**Failing input:** `xs = []`. The two messages differ. `err.llmll` fails `(= (a []) (b []))` under `llmll test`.

**Why the rules may admit it:** R1 allows a `string` result and R2 allows "variables". The table in section 3 gives a term for the `Success` payload only. If `⟦body⟧` keeps the arm variable as a free name, `a(nil) = e` and `b(nil) = e`. The name can also meet a parameter `e` of the user.

**Ran:** `f2_errpayload_shared.smt2` **proved**, `f2_control_fresh.smt2` not proved. `f2_capture.smt2` **proved**, `f2_capture_control.smt2` not proved.

**Self-refutation attempt:** "R2: translates exactly", with E2's "no fresh variable", refuses these bodies if the payload counts as a fresh variable. That is the intended reading, I think. But `sorted` also binds `e`, so the rule must separate "bound" from "used".

**Smallest change:** R2 refuses a body that *uses* an `Error` payload.

### F4. The solver name of a reflected symbol is not specified
**Severity: ambiguous rule. The obvious implementation gives a false `verified`.**

**Program:** a user function `listLen [xs: list[int]] -> int` with the body `0`, marked `(reflect)`. v0.49.0 accepts the name (`collide.llmll`), because `listLen` is not a surface builtin.

**Why the rules may admit it:** the emitter uses the raw symbol `listLen` for the length measure. If the reflected symbol is the function's own name, the file holds both `listLen(xs) = 0` and `listLen(xs) = 1 + listLen(tl(xs))`. Any `post` is then proved when `xs` is not empty.

**Ran:** `f7_collide.smt2` **proved** the false goal `5 = 6`. `f7_control.smt2` not proved.

**The current guard does not see it (read in the code, not run).** `fqNameCollisions` reports two *different* raw spellings, a name bound twice, or a *binder* equal to a constant. Here it is one spelling used as two application heads. `cons`, `nil`, `hdE`, `tlE` and two modules with one function name need the same care.

**Smallest change:** state that the symbol is injective in (module, function) and lies in a namespace that no source name or internal name can reach. A `$` prefix would do this.

### F5. The verdict for an unproved `wd`, call `pre`, measure or descent is not settled
**Severity: ambiguous rule, with a false `ill-defined` or false "measure disproved" at exit 1.**

**Program:** `count0` is reflected with no `post`, and `root [n: int]` is reflected with `(pre (>= n 0))`. A user writes `(post (>= (root (count0 k xs)) 0))`. Every run is well defined, because a count is never negative. The `wd` goal `count0(k, xs) >= 0` is true, but no depth proves it (M7).

**Why it is ambiguous**
- Edge case 8 says a failed `wd` is `ill-defined`, exit 1. `LLMLL.md` defines that status as "the program cannot evaluate the clause in a reachable state", which is false here.
- The table in section 5 tests only for "a true `pre` and a false `post`".
- `(decreases (count0 k xs))` has the same problem. Today a failed measure bound prints `REFUTED`, exit 1, even for a function that ends (`mdesc.llmll`).
- Read the other way, the table turns a genuine call-`pre` violation in reflect mode into a fallback with exit 0. That loses an error reported today.

**Ran:** `f6_wd_depth1`, `f6_wd_depth2` and `f6_wd_depth8.smt2`: all not proved. `mdesc.llmll`.

**Smallest change:** add one row per obligation kind. `ill-defined`, a failed measure and a failed call `pre` each need a confirming run. Otherwise they fall back.

### F6. `first-or` is not in reflect mode, so `insert` of section 6 falls back
**Severity: over-rejection of the main example.**

**Why**
- Section 3 puts a function in reflect mode when it is reflected, or when its clauses or body, or the clauses of a function it calls, name a reflected function. `first-or` does none of these. The closure runs from a reflected function to its users, not down to helpers.
- So `first-or` goes to the first file, where the payload of `list-head` is a fresh value. The E2 term is "the term of its own body VC", so it is not exact, and E2 refuses it.
- Section 6 says the payload is `hd(xs)` "in reflect mode", but nothing puts `first-or` there.

**Ran**
- With a fresh payload, `insert_firstor_fresh_empty`, `_le` and `_rec.smt2` are not proved.
- With `hd`, `insert_empty`, `insert_le`, `insert_pre_rec` and `insert_rec.smt2` are all **proved**.
- On v0.49.0 `first-or` is a body fallback (`firstor.llmll`). So it also fails "none fell back" in G2 item 4.

**Smallest change:** a function named in a clause or body of a reflect-mode function is also translated, and its own obligations solved, in the second file.

**Second, smaller over-rejection (strict reading).** Section 3 gives `listLen` only its recursive equation. `listLen(xs) >= 0` does not follow from it at any depth (`f5_lb_depth1`, `f5_lb_depth2` and `f5_lb_depth8.smt2`: not proved). Then `(decreases (list-length xs))` fails its lower bound, and `sorted`, `count` and `insert` are not established. The text should say that the v0.49.0 non-negativity fact stays. Likewise, G3 allows "the laws of *exact* builtins", which literally excludes the length lemma that edge case 10 relies on.

### F7. Two steps of the proof text are not covered by the rules
**Severity: gap in the proof. I found no false proof from either.**

- **G1 covers only groups with a reflected member.** The Consequence says "A clause of a member cannot name a member, by G1". In a group with no reflected member, a clause can name a member through an E1 term when U4 sees no cycle. Example: `f` has the post `(= result e)` and calls `k`, and `k`'s `post` names `(f (+ y 100))`. The inner induction on the measure does not cover that argument, so "a true `post`" of `k` does not follow at that point. It can be repaired: prove the lemma for the *unfolded* clauses first, then replace each E1 term by the call. The simplest fix is to apply G1 to every group.
- **The Theorem assumes only callee `post`s.** An E1 term in a clause rests on the `post` of a function that need not be a callee or established. The evidence meet of `contract-call-proposal.md` section 5 covers it, but the Theorem and section 5 here mention only "every callee whose `post` is assumed". Add E1 sources to both.

## Attacks that failed

**Ran on v0.49.0**
- *Recursion hidden in a let-bound lambda* (`let1.llmll`): `lambda` fallback, so not established.
- *Recursion through a constructor that holds a function* (`omega.llmll`): accepted by `check`, and the graph shows no cycle. The function that applies the payload falls back (`match-payload-sort`), so it is not established. G2 item 2 should still say "in any position of a type", because a later payload feature would open this.
- *Facts from a later or untaken branch reaching the descent goal* (`br1`, `br3`, `br4.llmll`; `br2` with lists): descent is refuted in all four. `collectDescentSites` does gather let definitions from later branches, but binder names are fresh.
- *Parameter named `result`, duplicate parameter names, missing match arm, hole in the body, division by a variable or by 0*: each is an error, a fallback or an unproved call `pre`.

**Reasoned**
- *Cycle of contract and body edges with a reflected member, in one module or across imports*: always in one component, so G1 fires.
- *Assumed callee `post` that names the caller's own symbol*: it puts both in one group, so G1 fires.
- *Nested or sibling recursive calls using each other's `post` for descent*: the obligations follow one linear order, so the Lemma's induction holds. Section 4.7 leaves argument order unspecified, but any fixed emission order works because the language is pure.
- *Equation at an argument outside `pre_f`, payload of `nil`, call on an untaken path, right operand of `and` or `or`*: the guard, or the surrounding `if`, makes the fact true under the Theorem's interpretation.
- *Datatype laws* (acyclicity, injectivity, equality): true of finite strict lists.

## Limits

The second query, the run and the small search were not simulated. Multi-module behaviour, the evidence key and the `established` field were only read and reasoned about. Example conditions were checked in z3, not through liquid-fixpoint.

## Program kept (F1)

```lisp
(type Nat (where [x: int] (>= x 0)))
(def-shell k [r: Result[Nat, string]] -> bool
  (post (= result true))
  (match r ((Success n) (>= n 0)) ((Error e) true)))
(def-shell g [r: Result[int, string]] -> bool
  (post (= result (k r)))
  true)
(check "g-post-at-minus5" (for-all [x: int] (= (g (ok (- 0 5))) (k (ok (- 0 5))))))
```
