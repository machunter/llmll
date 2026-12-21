---
name: reflection-attack-1
title: "Independent attack on REFLECT Rev 1, section 4"
status: "Record, 2026-12-19. Findings folded into Rev 2 of reflection-proposal.md."
date: 2026-12-19
author: fresh agent, no access to the professor review
reviews: docs/design/reflection-proposal.md (Rev 1)
---

> The query files named below were temporary. The two that matter most are copied at the end. The operator reran eleven of the queries on z3 4.15.4, and each gave the result stated here.

# Attack on REFLECT section 4

Files named below are in `/Volumes/MindExt/tmp/claude/claude-501/s/280633322235/scratchpad/attack/w/`.
The z3 encodings are written by hand from the rules of sections 2-5; no reflection emitter exists. `unsat` = proved, `sat` = not proved.

## Answer

1. **Yes, there are false `verified` results.** Findings 1 and 2 give a false post on a program that terminates. Every obligation of R1-R4 is proved, O1-O3 are obeyed, every function involved is Safe, and no evidence meet can lower the result.
2. **The Claim is false as stated**, not only under-argued. Findings 1 and 2 satisfy its hypotheses. The Argument needs two unstated hypotheses:
   - **H-A (order).** The relation "the proof of A uses a fact about B" is well-founded outside one measured group. The relation must include body calls, clause references and measures together. Steps 1 and 3 say "true because the source is verified", which is circular without it.
   - **H-B (R4 is conditional).** R4's descent and `pre` proofs assume callee posts, the function's own post included. Those posts must be true. R4 asks only that the obligations be "proved", so step 1's "R4 makes this a total function" does not follow.
3. **A false `refuted` is possible under one reading** (finding 5).

Findings 1 and 2 depend on the contract graph being read as section 3 defines it ("a reflected body adds no edge"). If "reaches" in "a `sorted` whose own `pre` or `post` reaches `sorted` stays an error" is meant to pass through reflected bodies, both are `check` errors. The two sentences then contradict each other.

## Finding 1. R4 proved from a post that is itself proved from R4's equation

**Severity: false verified.** It uses no Reflect-Post fact, so O3 and the "only when the `post` is verified" condition never apply.

```lisp
(def-shell k [x: int] -> int
  (pre (>= x 1))
  (post (and (>= result 0) (and (< result x) (>= (f x) 0))))
  (decreases x) (reflect)
  x)
(def-shell f [x: int] -> int
  (pre (>= x 0)) (post (>= result 0)) (decreases x) (reflect)
  (if (= x 0) 0 (+ 1 (f (k x)))))
```

**Failing input:** `(k 1)` returns 1, and the post needs `1 < 1`. The second conjunct is false, so a short-circuit evaluation never calls `f`. (`f 1` really diverges.)

| Step | Facts and rule | Result |
|---|---|---|
| Contract graph | One edge, `k -> f`. `f`'s body call to `k` adds none (section 3). | No cycle |
| `k` satisfies R4 | No recursion, no call in its body | Passes |
| `f` satisfies R4: `pre` of `(k x)`, `pre` and descent of `(f (k x))` | The ordinary assumed post of `k` at the body call. O1 bans only Reflect, Reflect-Post and Reflect-Call facts of `f`'s own group; this is none of them. | Proved: `a1_f_r4.smt2`, all `unsat` |
| `f`'s own post | Induction hypothesis at the recursive call | Proved, same file |
| `k`'s post | Reflect on `f(x)` (step 1) and on `k(x)` (step 2), allowed by O2 because `f` passed R4. They give `f(x) = 1 + f(k(x)) = 1 + f(x)`. | **Proved:** `a1_k_post.smt2` `unsat` |
| `wd` of `(f x)` in `k`'s post | `x >= 1` gives `x >= 0` | Proved, same file |

**Controls.** Without the equation of `f`, `k`'s post is `sat` (`a1_k_control_no_f_eq.smt2`). Without `k`'s post, the `pre` and descent of `(f (k x))` are `sat` (`a1_f_control_no_k_post.smt2`).

**Evidence.** Both functions are Safe, so every meet gives `verified`. The default depth of 2 is enough. Termination-first processing does not help: `f`'s R4 really does pass before any fact of `f` is emitted.

**Today's compiler.** Without the `f` conjunct, `a1.llmll` fails only on `k`'s post; all of `f`'s obligations pass. The clause naming `f` passes `check` (`a1full.llmll`).

**Smallest rule change.** Make any cycle through the union of body, clause and measure edges that contains a clause or measure edge a `check` error. (Putting such a cycle in one "group" for O1-O3 is not enough by itself: O1 would still allow `k`'s ordinary post.)

## Finding 2. Two posts that prove each other across two groups, with no recursion

**Severity: false verified.** O3 limits Reflect-Post only for the function's own *recursive group*. This cycle runs through one body edge and one clause edge, so the functions are in two groups.

```lisp
(def-shell f [x: int] -> int (post (<= result 0))  (decreases 0) (reflect) (+ 1 (k x)))
(def-shell k [x: int] -> int (post (<= (f x) 0))   (decreases 0) (reflect) 0)
```

**Failing input:** any, for example `(f 0) = 1`. Neither body recurses, so R4 is trivial.

- `f`'s post: Reflect-Call `r = k(x)`, Reflect `f(x) = 1 + k(x)`, and `k`'s post `f(x) <= 0` at the body call. **Proved:** `a2_f_post.smt2` `unsat`. Control without `k`'s post: `sat`.
- `k`'s post: Reflect-Post on `f(x)`. `f` is not in `k`'s group, so O3 does not apply. **Proved:** `a2_k_post.smt2` `unsat`. Control without Reflect-Post: `sat`.

**Dependence on a reading.** "Added only when the `post` of `f` is verified" can mean:
- *Assume it and meet the evidence afterwards.* Section 5 says this ("when a Reflect-Post fact was added, it also meets the post evidence"), and the settled U5 same-run case works this way. Unsound here.
- *`f`'s own constraints were Safe in an earlier run.* Also unsound if `f` runs before `k`.
- *`f` and everything it assumes were already verified.* Sound here, but no rule says so, and "dependency order" does not say which edges it follows. It also does not stop finding 1.

**Smallest rule change:** the same as finding 1. The settled contract-call design does not have this problem: unfolding by E1 turns `k`'s post into a closed term and adds no symbol.

## Finding 3. The user is not charged for the posts that R4 relied on

**Severity: false verified under the literal text of section 5.** Blocked if the user instead meets the full level of every function reachable by clause and body edges, which `contract-call-proposal.md` section 5 can be read to say. The two texts differ: section 5 here says the user meets `f`'s *termination* evidence, and its *post* evidence only when a Reflect-Post fact was added. An unverified post adds no Reflect-Post, so it is never met.

**3a. The function's own false post.**

```lisp
(def-shell f [x: int] -> int
  (pre (>= x 0)) (post (= result 0)) (decreases x) (reflect)
  (if (= x 0) 1 (+ 1 (f (f (- x 1))))))
(def-shell u [] -> int (post (and (= result 1) (>= (f 1) 0))) 0)
```

`u` returns 0, so its post is false at the first conjunct. `f`'s post is false at 0. R4 is still proved, because the inner call's ordinary post gives `r = 0 < x` (`a3_r4.smt2` `unsat`, control `sat`). The equations give `f(1) = 1 + f(f(0)) = 1 + f(1)`, so `u` is proved (`a3_user.smt2` `unsat`, control `sat`).

O1's own explanation says a post must not be a fact in the termination proof, but its rule omits the ordinary callee post, which today's emitter adds to descent goals (`ctxPosts` in `FixpointEmit.hs`). Today's compiler fails only the two post constraints of `f` (`t2.llmll`). It is saved by a whole-file rule: no descent is discharged unless the run is SAFE. O2's separate solver run for R4 removes that protection, unless the design keeps it.

**3b. A callee's false post, with exit 0 everywhere.** `h` counts list elements with post `0 <= result < 12`.

```lisp
(def-shell f [n: int xs: list[int]] -> int
  (pre (>= n 0)) (decreases n) (reflect)
  (if (< n 12) 0 (+ 1 (f (h xs) xs))))
(def-shell u [] -> int (post (and (= result 1) (>= (f 12 L12) 0))) 0)   ; L12: a 12-element literal
```

- `h` is not `refuted`: its first query is `sat`, and its second query at depth 2 is `unsat`. The result is `reflect-depth`, exit 0 (`a3l_h_q1`, `a3l_h_q2_no_unexpanded`). This assumes the short-list search stops below 12 elements.
- `f`'s R4 passes from `h`'s assumed post (`a3l_f_r4` `unsat`, control `sat`).
- `u` is proved (`a3l_user` `unsat`, control `sat`). The literal's steps do not count against the depth.

**Today's record already has this shape.** In `t1.llmll`, `h` falls back with a false post and `f` descends only because of that post. The run is SAFE, exit 0, and `f`'s sidecar record says `"level": "verified"` and `"termination_verified": true`. The trust report's *effective* count correctly lowers `f` to asserted. The importer rule of section 5 reads those two record fields, so it would accept `f`.

**Smallest rule change.** Emit facts of a group only when every post assumed in its R4 proofs is verified, transitively; and make the user always meet the effective level (post and termination) of every function reachable from a reflected one.

## Finding 4. R2 lets an unverified E1 equation into the reflected body

**Severity: false verified under the same literal reading of section 5 as finding 3.** It is also a gap in step 2 ("the Reflect facts are true by R2 and R4").

```lisp
(def-shell h [x: int] -> int (post (= result 0)) <a total body that falls back and returns 13>)
(def-shell p [x: int] -> int (decreases 0) (reflect) (h x))
(def-shell u [x: int] -> int (post (= result (p x))) 0)
```

R2 admits `h` because it is *unfoldable*. U2 (E1) takes `0` from `h`'s post without asking that the post be proved; the contract-call design relies on the evidence meet for that. So the fact is `p(x) = 0`. The real value is 13, and `u`'s post is false on every input. `a4_user.smt2` `unsat`, control `sat`. `p` has no post, so under section 5 `u` meets only `p`'s termination evidence.

**Smallest rule change.** In R2, admit an E1 source only when its post is verified, or fold its post evidence into every user.

## Finding 5. `pre` versus effective `pre`

**Severity: ambiguous rule.** The contract-call design says *effective* `pre` (with parameter refinements). This document says `pre_f` and "its `pre`" throughout. With `(type Nat (where [n: int] (>= n 0)))`:

**5a. False verified, if the guard uses only the `pre` clause.** This also needs R1 to see through the alias, which it does not say.

```lisp
(def-shell g [n: Nat] -> int (decreases n) (reflect) (if (< n 0) (+ 1 (g n)) 0))
(def-shell u [y: int] -> int
  (post (and (= result 0) (or (< y 0) (= (g y) 0))))
  (if (< y 0) 5 0))
```

`u(-1) = 5`, so the post is false. Termination of `g` passes today because the refinement is a hypothesis (`t5.llmll`), but the unguarded equation gives `g(y) = 1 + g(y)` for `y < 0`. `a5_user.smt2` is `unsat`, and the `wd` goal passes. With the guard `y >= 0` it is `sat` (`a5_user_control_guarded.smt2`).

**5b. False refuted, if the small search filters on the `pre` clause only.** Take `g [n: Nat xs: list[int]]` with post `(>= (plus n xs) 0)`, where `plus` recursively adds one per element and has no post. The post is true. The query is `sat` at depth 2 (`a6_q1.smt2`), so the search runs. `n = -2, xs = []` has no false `pre` clause and gives a false post. The design then reports `refuted`, exit 1.

**Smallest rule change.** Write "effective `pre`" in Reflect, Reflect-Post, Reflect-Call, `wd`, the model run and the search.

## Finding 6. Step 4 uses the wrong induction

**Severity: gap in the argument only; no false proof found.** Step 4 uses induction on the length of the run of `g`. The equations also speak of applications that the run never makes, so step 1 needs totality on the whole domain. That comes from the measure, and for nested recursion it needs the post at the same time. The induction that works proves termination, call `pre` and post *together*, on the group's measure. It also shows what O3 needs: the path condition on the Reflect-Post fact must imply the one under which that call's descent was proved. The document should require that they are the same condition.

## Attacks that failed

- **Bypassing O3 through Reflect-Call** (`r = f(3)` plus the ordinary post on `r` gives M12 again). Blocked by today's emission: in the `.fq` file for M12, the call result and its post occur only in the constraint of the taken path. This is a property of the emitter, not a stated rule. It would become a false proof if call facts were ever hoisted.
- **A call in an `or` operand, to lose the path condition.** Today's descent goal for `(or (<= x 5) (f 3))` carries `not (x <= 5)` (`t4.llmll`).
- **One group using its own false post to prove itself** (nested recursion, 3a with no other function). By reasoning: joint induction on the measure holds, because every body-call fact is at a smaller measure. The error escapes only to other functions (finding 3) or through a clause edge (finding 1).
- **Unguarded equations on branches not taken, inside the `pre`.** By reasoning: once the descents are truly valid, the guarded equations have a common solution, so they cannot contradict each other.
- **The same clause/body cycle with only the settled E1/E2 unfolding.** By reasoning: no symbol and no hypothesis is added, so nothing circular is available.
- **List laws.** By reasoning: they are exact for finite strict lists, and `hd(nil)` and `tl(nil)` occur only under a guard. I found no wrong fact. I ran no parity test.
- **Dependence on the depth.** By reasoning: extra unfoldings add only true facts when H-A and H-B hold, so depth affects completeness only, as stated.

## What was run and what was reasoned

- **Run:** all z3 files above; llmll 0.49.0 on `t1`-`t5`, `a1`, `a1full` (`check` only) and `m12`; `llmll test` on `real.llmll`, which confirms that `k`'s first two post conjuncts (finding 1) and `f`'s post (finding 2) are false on real values; a small Python model of the search in 5b.
- **Reasoned:** that the rules admit exactly the listed facts; the evidence-meet results; that `h` in 3b escapes the small search; and that the proposed changes are sufficient. The two changes of findings 1 and 3 together give a well-founded order, but I did not write that proof in full.
- **Not tested:** liquid-fixpoint on these queries (z3 only), imported modules, and sidecar reuse.

## Queries kept

Finding 1, the post of `k` (first answer) and its `wd` goal (second answer). Both are `unsat`.

```smt2
(declare-fun f (Int) Int)(declare-fun k (Int) Int)
(declare-const x Int)(declare-const result Int)
(assert (>= x 1))                 ; pre_k
(assert (= result x))             ; body of k
(assert (=> (>= x 0) (= (f x) (ite (= x 0) 0 (+ 1 (f (k x)))))))      ; Reflect f(x), step 1
(assert (=> (>= x 1) (= (k x) x)))                                     ; Reflect k(x), step 2
(push)(assert (not (and (>= result 0) (< result x) (>= (f x) 0))))(check-sat)(pop) ; post_k
(push)(assert (not (>= x 0)))(check-sat)(pop)  ; wd: pre_f at x
```

Finding 2, the post of `f`, then the post of `k`. Both are `unsat`.

```smt2
(declare-fun f (Int) Int)(declare-fun k (Int) Int)
(declare-const x Int)(declare-const r Int)
(assert (= r (k x)))                  ; Reflect-Call
(assert (= (f x) (+ 1 (k x))))        ; Reflect f(x)
(assert (= (k x) 0))                  ; Reflect k(x)
(assert (<= (f x) 0))                 ; post of k at the body call (ordinary / Reflect-Post)
(assert (not (<= (+ 1 r) 0)))(check-sat)
```

```smt2
(declare-fun f (Int) Int)(declare-fun k (Int) Int)
(declare-const x Int)
(assert (= (f x) (+ 1 (k x))))        ; Reflect f(x)
(assert (= (k x) 0))                  ; Reflect k(x)
(assert (<= (f x) 0))                 ; Reflect-Post f(x)
(assert (not (<= (f x) 0)))(check-sat)
```
