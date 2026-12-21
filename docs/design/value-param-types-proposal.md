---
name: value-param-types-proposal
title: "Types that take values: (Upto n), (Buf n), (Grid rows cols), (Conn Open)"
status: "SUPERSEDED 2026-12-20 by indexed-types-proposal.md (user decision X3). Rev 1 was reviewed in value-param-types-review.md and not implemented."
date: 2026-12-19
author: language-team
rows: "None filed. Overlaps research row R1 (indexed types) and takes one small part of it. Touches ALIAS-WF-1, PAIR-REFINE-ENTRY-1 and POST-CALL-XMOD-1. Needs REFINED-PARAM-UNCHECKED-1 and NOPOST-BODY-VC-1 first."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

# Types that take values

> **Rev 1 (2026-12-19).** Rev 0 kept these conditions as run-time checks. The user rejected that: a dependent type is checked at compile time, and that is its purpose. Rev 1 adds the proof rule (P1 to P6), makes `build` enforce it, and erases the types. It also records the second sample, Day 12.

## 1. Summary

Today a refined type is a constant. `(type Ix (where [i: int] (>= i 0)))` can say "not negative". It cannot say "at most `n`", where `n` is another parameter. So each function writes that fact again in its `pre` and `post`.

This proposal lets a refined type take values:

```lisp
(type (Upto [hi: int]) (where [i: int] (and (>= i 0) (<= i hi))))

(def-shell skip2 [buf: (Buf n) n: int lim: (Upto n) i: (Upto lim)] -> (From i lim)
  (decreases (- lim i))
  ...)
```

The verifier reads each such type as its base type and an ordinary `pre` or `post`. The solver does the arithmetic. The author writes no proof terms. **A condition that comes from such a type must be proved, or the program does not build.** The built program then carries no check for it.

**Measured on two programs.** In Day 3 solution C, a favourable case, conditions written by hand fall from 167 to 3. In Day 12 solution B, an unfavourable case, they fall from 151 to 69, and 45 of those 82 need this feature. The facts that are proved do not change.

## 2. Why

The user asked whether dependent types help coding discipline, apart from proof. The 36 Advent of Code 2026 solutions give this evidence. Sizes are counts of names, numbers and operators.

| Measure | Days 1 to 4 | Days 5 to 12 |
|---|---|---|
| Contract size against body size | 1.46 | 0.51 |
| Functions whose contract is longer than the body | 184 of 412 | 540 of 1376 |

There are 2030 separate conditions in a `pre`. An exact copy of 64% of them is already in the same file. 97% are a bound, a length fact or linear arithmetic between parameters. That 97% is a ceiling on what types could carry, and not a forecast.

**The main benefit may be abstraction, and not the count** (user, 2026-12-19). A rule has one name and one definition. On Day 12, `n = (bytes-length b)` is written in 20 functions. On Day 3, one four-part postcondition is written in 8. With a type, a change is made once, and the verifier reports each place that no longer fits. A helper function in a contract (`POST-CALL-XMOD-1`) also gives one definition, but each function must still remember to call it.

**What was measured with agents** (2026-12-19, `experiments/value-types-1/findings.md`). All 12 runs that wrote or changed a program passed, with and without the types, at about the same cost. In 100 reviews, agents found wrong conditions equally often: 36 of 40 with contracts, and 37 of 40 with types. Reviews with types used 32% more output tokens. So these measures show no benefit for agents at this program size. Larger programs and human readers are not tested.

**In one of two tasks, the stated rule stayed stronger with types** (2026-12-19, 40 more runs, plan fixed before them). When one shared rule had to cover a second format, 19 of 20 contracts programs loosened it from "equal" to "at least", and 5 of 20 types programs did. All 40 were proved and passed every hidden test. Only 7 of the 20 types programs allowed just the correct values, and all 7 are from one of the two tasks. The other 8 took a new value with no exact limit, so a caller can still give a wrong one. In the second task, 6 of those 8 accept as many distances as the loose programs. The contracts arm also had no name for the rule, so the cause can be the name and not the type. The limits are in `findings.md`.

## 3. What already works, and what does not

All runs are on a clean build of v0.49.0.

| Probe | Result |
|---|---|
| A refined pair as a result type, such as `0 <= first <= second` | Works. A wrong body is refuted |
| A state in a refined pair: `(type OpenConn (where [c: (int, St)] (= (second c) Open)))` | Works. Reading a closed connection is refuted |
| An accessor for `b[r*cols + c]` with `(= (bytes-length b) (* rows cols))` in the `pre` | Works, and so do two loops over it. Swapping `r` and `c` is refuted |
| A type that names another parameter | Error: `unbound variable 'n'` |
| A bundle that holds `bytes`, such as `(bytes, (int, int))` with an invariant | Falls back: `Refused by: guard:signature` |

So `Conn Open` needs no new feature for one fixed state. The pair type needs a name: with the unnamed return type `(int, St)`, the caller loses the fact (`ALIAS-TUPLE-RET-1`). So the rewriting of section 5 must keep a named type. The missing parts are the last two rows. This proposal takes the first of them. Section 8 covers the bundle.

## 4. Surface

```lisp
(type (Buf    [n: int])            (where [b: bytes] (= n (bytes-length b))))
(type (From   [lo: int hi: int])   (where [i: int] (and (<= lo i) (<= i hi))))
(type (Grid   [rows: int cols: int]) (where [b: bytes] (= (bytes-length b) (* rows cols))))
(type (Vec    [n: int])            (where [xs: list[int]] (= (list-length xs) n)))
(type (Conn   [s: St])             (where [c: (int, St)] (= (second c) s)))
```

A use is `(Name arg ...)` in a type position. A pair type has a comma, so the two do not conflict. In JSON-AST, a declaration gains `params`, and a use is a new type node with a `name` and `args`.

| # | Rule | Reason |
|---|---|---|
| V1 | A type parameter has type `int`, `bool`, or an enum whose constructors have no payload. | These have an exact solver sort. |
| V2 | The body is a `where` type. Its predicate may name only its own binder and its type parameters. Its base may be another refined type. | This widens W-Closed of `LLMLL.md` §3.4.4 by the declared parameters only. |
| V3 | An argument is a literal, an enum constructor, a value parameter of the same function, or a sum, a difference or a product with a literal of these. | An argument is always defined, so it adds no definedness obligation. |
| V4 | A use is allowed only as the whole type of a parameter, or the whole return type, of a `def`, `def-shell` or `letrec`, or as the base in V2. Any other position is a `check` error. | Deeper positions have open rows (`PAIR-REFINE-ENTRY-1`, `LIST-REFINE-ENTRY-1`), and U6 of `contract-call-proposal.md` exists because of them. |
| V5 | An argument may name any value parameter of the function, before or after it. It may not name the parameter that it types, and it may not name `result`. | The rewrite gives one conjunction over all parameters, so order has no effect. |
| V6 | The number and types of the arguments match the declaration. Type declarations do not form a cycle. | The rewrite ends. |

## 5. Meaning

Let `(type (T [p1 .. pk]) (where [x: B] P))`.

- A parameter `v: (T e1 .. ek)` becomes `v: B`, and the function's `pre` gains `P[ei/pi, v/x]`.
- A return type `(T e1 .. ek)` becomes `B`, and the function's `post` gains `P[ei/pi, result/x]`.
- All substitutions are simultaneous. `P` binds no names, so nothing is captured.

The rewrite runs after type checking, for the verifier only. Code generation sees the base type.

**The proof rule (D1).** Today proof is a separate step. `check` and `build` accept a call that passes 50 to a parameter of type 0 to 9, and `verify` refuses it. `verify` can also exit 0 with a function assumed and not proved. A type that is only a comment in those cases does not give discipline. So a module that uses a type with values must satisfy these rules:

| # | Rule | Reason |
|---|---|---|
| P1 | Every function whose signature uses such a type is proved and body-faithful. | Its return type is a promise to every caller. |
| P2 | Every function that calls one is body-faithful, and the condition at each call is proved. A caller for which the verifier builds no body proof is an error. | Otherwise no one checks the argument. |
| P3 | No proof in P1 or P2 rests on a contract that is assumed and not proved, in this module or an import. A `(trust ...)` declaration does not satisfy P1 or P2. | An assumed fact can be false. |
| P4 | Such a function is not used as a value, as a `def-main` slot, or as an FFI entry. Its `pre` is not reached from outside the program. | These callers give no proof. |
| P5 | `verify` reports a failure of P1 to P4 as an error, exit 1, never as a fallback with a warning. | "Not proved" must not look like "proved". |
| P6 | `build` requires P1 to P5. It uses a saved proof whose evidence key and checker version are current, and otherwise it runs the verifier. With no solver, it stops. | This is what makes it a compile-time rule. |

P1 to P3 are close to the existing admission rule of `--strict-verified-core`, applied to the functions that use these types and to what their proofs rest on. A module that uses no such type builds as today.

**The types are erased.** The built program has no check for them. This also removes a cost that the Advent of Code agents reported: a proved loop checks its `pre` and `post` again on every call.

**Data from outside needs one test.** The author writes an ordinary `if`, and the branch gives the fact:

```lisp
(if (and (>= i 0) (< i n)) (cell buf n i) -1)
```

Idris needs a test there too.

**`llmll test` still checks the conditions.** A property calls a function with generated values, and no one proved those calls. The evaluator treats the condition as a callee `pre`, and as a `post` for a return type. Today's refined types are not checked there (`PBT-REFINE-ARG-1`).

**Soundness.** The rewritten program is a program that an author can write today, so each verdict has the same meaning. There is no new axiom, solver sort or assumption. Erasure needs more: each value with such a type must come from a proved place. `LLMLL.md` §3.4.5 (Theorem B) states this as a condition, and today nothing enforces it. P1 to P6 enforce it. Proof here is partial correctness. That is enough, because a call that does not end gives no value. The risks are a condition that the rewrite drops, and a path into a function that P2 and P4 miss. The attack in section 9 must look for both.

**Type equality does not change.** `(Upto n)` is an `int` to the type checker. A row and a column are both `int`, so swapping them is caught only when a bound fails.

**Error messages name the type.** They matter more under P5, because an author must be able to fix each failure. For example: `argument 4 of 'skip2' is not (Upto lim): cannot show i <= lim`. Without this, an author reads a condition that they did not write.

**Holes.** `checkout` shows the type as written and the facts that it gives, in `contract_pre` and `postcondition_goal`. This is the part that supports coding discipline directly.

**One definition in the solver file** (question from the user, 2026-12-19). The rewriting copies the condition to each use. The solver file can hold one definition instead: liquid-fixpoint accepts `define` with `--ple`. On the Day 3 program, one definition replaced 72 copies of `stride = w + 1`. The same 128 constraints were proved, an obligation with exchanged arguments was rejected, and the time did not improve (about 0.29 s against 0.27 s). See `experiments/value-types-1/findings.md`. The definition can be shared, but each use still needs its own proof, because the values differ. Time can be saved by keeping the proof of each function that did not change, which is roadmap row R8. *Recommended for v1: copies, because they add no solver feature to trust.*

## 6. Two measured programs

### Day 3 solution C (favourable)

The sources are the Day 3 solution C functions from `wwalk` to `count-tilted`. A throwaway translator did the rewrite of section 5. No body changed.

Before:

```lisp
(def-shell r2walk [buf: bytes n: int w: int stride: int last: Ix a: Leg t: Tilt aS: Ix tS: Ix off: Ix cnt: Count cap: Count] -> (int, int)
  (pre (and (= n (bytes-length buf)) (and (= stride (+ w 1)) (and (< (+ t a) w) (and (<= (+ last w) n) (and (<= off (+ last stride)) (<= cnt cap)))))))
  (post (and (<= cnt (first result)) (and (<= cap (second result)) (and (<= (first result) (second result)) (<= (- (first result) cnt) (- (second result) cap))))))
```

After:

```lisp
(def-shell r2walk [buf: (Buf n) n: int w: int stride: (Stride w) last: (Row n w) a: Leg t: (Upto (- (- w a) 1)) aS: Ix tS: Ix off: (Upto (+ last stride)) cnt: Count cap: (AtLeast cnt)] -> (Grown cnt cap)
```

| | Before | After |
|---|---|---|
| Conditions written in a `pre` or `post` | 167 | 3 |
| Functions with a written `pre` or `post` | 26 | 3 |
| Size of contracts | 872 | 27 |
| Size of parameter and return types | 222 | 431 |
| Size of the 9 new type declarations | 0 | 158 |
| **All specification text** | **1094** | **616 (44% less)** |
| Size of bodies | 683 | 683 |

Checks:

- z3 shows that the full `pre` and the full `post` of each of the 26 functions are equivalent before and after. The check does report a difference when one type is changed on purpose.
- v0.49.0 proves both versions, with every function body-faithful.
- Eight planted bugs get the same verdict in both versions: seven are refuted, and one passes in both. The one that passes is a wrong corner that stays in bounds.

**About 19 of the 167 conditions could go today** with refined types that take no values (counted by hand).

### Day 12 solution B (chosen in advance as unfavourable)

It uses maps and has few size facts. It has 55 functions. A script drops a condition only when z3 shows that the types imply it, and it checks that no new type asks for more than the original contract. The steps add up from top to bottom.

| | Conditions | Functions with a written clause | All specification text |
|---|---|---|---|
| Original | 151 | 55 | 1208 |
| Remove what the function's own types already say | 130 | 48 | 1137 |
| Add types that work today, such as "a byte or -1" | 114 | 48 | 1100 |
| **Add types that take values** | **69** | **36** | **1025** |

- **The stop rule was: fewer than 30% of the conditions go.** In total, 54% go. The part that needs this feature is 45 of 151, which is 29.8%, or 39% of the 114 that are left after the free steps. The stop rule did not say which to use. On the strict reading, this sample is just under the line.
- **No written `pre` is left.**
- Of the 69 that stay, 55 say what the function computes. A type does not replace those. The other 14 are always true, and many look like filler for `NOPOST-BODY-VC-1`.
- All four versions are proved by v0.49.0, with the same 55 functions body-faithful. Seven planted bugs get the same verdict in the first and last versions: six are refuted, and one passes in both.

**Limits of both.** The types were written after the contracts existed. Text falls by 44% on Day 3 and by 15% on Day 12, of which 7% needs this feature. For agents, see section 2.

## 7. What this does not give

- **No new proofs.** The specification is shorter and not stronger.
- **No impossible cases.** In Idris, `head` on a non-empty `Vect` has no empty case. Here the call on an empty `Vec` is refused, and the body still writes the `Error` arm.
- **No protection against an old handle.** After a close, the earlier `(Conn Open)` value still exists and still has its type. Stopping that needs linear types.
- **No help with large formulas,** such as the order relation of Day 1. That is `POST-CALL-XMOD-1`.
- **No facts about every element** of a table.

## 8. Deferred: a bundle that holds `bytes`

In the example, `buf n w stride last` goes through most functions together. One `Grid` value with its invariant would replace five parameters. This needs `bytes` inside a pair in a contracted signature, which falls back today. It is a separate change to the verifier, and it has its own soundness questions. Measure it separately.

## 9. Order of work

| Step | What | Stop if |
|---|---|---|
| 1 | Second sample. **Done:** Day 12, section 6. | Near the line; the user decides |
| 2 | **Done 2026-12-19, results in section 2.** The agent experiment, planned in `experiments/value-types-1/PLAN.md`: the same tasks with and without these types, for new code and for changes. The translator and `--strict-verified-core` stand in for the compiler change. Measure first-run success, bugs that reach the tests, guards that never run, time lost to conditions that are true and not proved, and rework. | No benefit to the agents |
| 3 | Professor review, then an independent attack on sections 4 and 5. | A false `verified` that the rules cannot exclude |
| 4 | Wait for `REFINED-PARAM-UNCHECKED-1` (in the `aoc-sound1` run) and `NOPOST-BODY-VC-1`. P2 needs both. | |
| 5 | The compiler change: parser, JSON-AST schema, type checker, rewrite, P1 to P6, messages, `checkout`. Test: for each example, the rewritten form and the hand-written form give the same constraints. | |

## 10. Edge cases

1. **Positive witness.** `(skip2 buf n (+ n 1) 0)` from a caller that knows only `n = (bytes-length buf)`. Expected: refuted at the call, and the message names `(Upto n)`. Channel: contract.
2. **A body that breaks its return type.** `-> (Upto n)` with the body `(+ n 1)`. Expected: refuted. Channel: contract.
3. **An empty type.** `(Upto (- n 1))` when `n` is 0. Expected: no caller can make the call. The body is proved without use, as with any `pre` that cannot hold. Today's vacuity checks apply. Channel: contract.
4. **A cycle between parameters.** `c: (From t d)` and `d: (From c w)`. Expected: accepted, because it is one conjunction. Channel: type (V5).
5. **A use below the top level.** `list[(Upto n)]`, or `Result[(Upto n), string]`. Expected: a `check` error that names V4. Channel: type.
6. **A parameter and a type parameter with the same name.** `n: int b: (Buf n)`, where `Buf` also calls its parameter `n`. Expected: correct, because the substitution is simultaneous. `(From hi lo)` with the names swapped is the must-fail test. Channel: type.
7. **The name of a bound differs across an import.** A module exports a function with `(Upto n)`. Expected: the importer sees the rewritten contract, and a change to the type declaration changes the evidence key. Channel: trust.
8. **A product in the type.** `(Grid rows cols)`. Expected: what the same `pre` gives today. When the solver cannot do the product, it is an error (P5). Channel: contract.
9. **A function passed as a value.** Expected: a `check` error that names P4. Channel: type.
10. **A true condition that the solver cannot prove.** Expected: an error, and no build. The author adds an `if` or changes the code. Channel: contract (P5).
11. **A caller with no `post`.** Expected: an error until `NOPOST-BODY-VC-1` ships, and a normal proof after that. Channel: contract (P2).
12. **An edit after a proof.** The body of a callee changes, and `build` runs without `verify`. Expected: the saved proof is not current, so `build` runs the verifier. Must-fail test. Channel: trust (P6).
13. **A proof that rests on an unproved import.** Expected: an error that names the import. Must-fail test. Channel: trust (P3).

## 11. Verification mapping

| Obligation | Channel | Fragment |
|---|---|---|
| V1 to V6 | type | structural, decidable; no solver |
| The rewritten `pre` at a call, and the rewritten `post` of a body | contract | unchanged: `LLMLL.md` §5.3.3 |
| A product of two type parameters | contract | as today for the same `pre`; otherwise an error (P5) |
| P1 to P6 | trust | no solver beyond the proofs themselves |

Nothing goes to Lean.

## 12. Affected surface

`LLMLL.md` §3.4 (surface), §3.4.2 (the non-goals stay true: no type-level computation beyond V3, no dependent match), §3.4.4 (W-Closed) and §3.4.5 (the condition of Theorem B is now enforced for these types); §12 (grammar). `docs/llmll-ast.schema.json`. `Syntax.hs`, `Parser.hs` (`pTypeDef`), `ParserJSON.hs`, `TypeCheck.hs`, a rewrite before `FixpointEmit.hs`, the saved-proof check in `Main.hs` (`build` and `verify`), the `llmll test` evaluator, and `checkout`. `CodegenHs.hs` only drops the type. `GENERIC-TYPES-1` uses type parameters in the same place, so the syntax for both must be chosen together.

## 13. Decisions for the user

- **D1. Decided 2026-12-19:** the conditions are proved at compile time, `build` enforces it, and the types are erased.
- **D2.** Is the scope of v1 the top level of a parameter or return type only (V4)? *Recommended: yes.*
- **D3.** Does the agent experiment come before the compiler change? *It did: step 2 is done.*
- **D4.** Does `POST-CALL-XMOD-1` stay first in the queue? *Recommended: yes.* It is settled, and it removes the largest contracts, which these types do not.

- **D5.** Do today's refined types, such as `Nat`, get the same proof rule later? *Recommended: yes, as a separate change.* It would make existing programs fail to build, so it needs its own measurement.
- **D6.** The types, the check of section 16, both, or neither? *No recommendation until the review.*

## 14. Risks

1. **The benefit may be smaller elsewhere** (scope). Day 3 is a favourable case, and Day 12 is near the stop line.
2. **A condition is harder to see** (ergonomics). A reader must look up `Grown`. Short type names with poor meaning would make code worse. The messages and `checkout` reduce this.
3. **Two kinds of refined type** (ergonomics). A type with values must be proved, and one without is only a warning when it is not proved. D5 removes the difference.
4. **A hard error on a true condition** (ergonomics). The solver can fail on a correct program, and P5 then stops the build. Step 2 measures how often this happens to agents.
5. **Build time** (scope). `build` needs the solver when no current proof is saved.
6. **Larger scope over time** (scope). Requests for type-level arithmetic, `Vect` patterns and linear types will follow. V1 to V6 are the boundary of this proposal.

## 15. Related systems

Dependent ML (Xi and Pfenning, POPL 1999) indexes types by integers and sends the arithmetic to a solver, which is the closest design. Liquid Haskell and F* let a refinement name earlier arguments. This proposal takes that one part and leaves out refinement polymorphism and proof terms. These citations are from memory, and the professor review should check them.

## 16. An alternative: report a contract that became weaker

The strongest result for the types is that a shared rule stays strong when the program changes (section 2). A check without any new type could give part of that. After a change, it compares the old and the new contract of each function. It reports each old `pre` condition that the new `pre` no longer implies, and each `post` condition in the same way. It groups equal conditions. It is a report, and not a proof of a fault.

**Measured on the 40 saved programs** (exploratory, `pre` only, `experiments/value-types-1/tools/weaker.py`):

- It reports a change to the distance rule in all 20 contracts programs. These include the 19 that loosened it.
- With equal conditions grouped, a contracts program has 1 to 3 reports. Without grouping, it has 6 to 34.
- It also reports the programs that changed the rule and kept it exact, with and without the types. The task needs a new rule, so the old one must go. The check can say that a rule changed. It cannot say that the new rule is too weak.
- One types program changed what the width means, and the check reported nothing.

| | Types that take values | The check |
|---|---|---|
| Helps | When the code is written and changed | When a change is read |
| Language change | Yes: syntax, schema, P1 to P6 | No |
| Needs | A solver at build | The old version, and a match of functions and parameters by name |
| Less repeated text | Yes | No |
| Works for existing programs | Only after they are rewritten | Yes |
| Blind spot | A loose type, or an extra value with no limit | New functions, renamed parameters, and a rule that was always loose |

**Not measured:** whether an agent or a person acts on the report. The two can be used together, because the types are rewritten to contracts.
