---
name: indexed-types-proposal
title: "Indexed types: computed sizes first, then states"
status: "Rev 2, DRAFT 2026-12-20. Folds both reviews (indexed-types-review.md of Rev 0, indexed-types-review-2.md of Rev 1). X1 to X6 decided (X5, X6 by the user 2026-12-20). Replaces value-param-types-proposal.md."
date: 2026-12-20
author: language-team
rows: "None filed. Takes research row R1 in a limited form. Prerequisites in section 9."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

# Indexed types

## 1. Summary

A type can say how large a value is, and the size can be computed:

```lisp
(type Vec :type-params [e] [n: int]
  (where [xs: list[e]] (= (list-length xs) n)))

(def-shell app :type-params [e] :index [x: nat y: nat]
  [a: (Vec e x) b: (Vec e y)] -> (Vec e (+ x y))
  ...)

(def-shell tail1 :type-params [e] :index [n: nat]
  [a: (Vec e (+ n 1))] -> (Vec e n)
  ...)
```

A later stage adds states, such as `(Conn Open)`.

The purpose is coding discipline, as the user asked: a rule is defined once, signatures are checked, impossible branches are marked, and holes say what to write. It is not stronger proofs.

**Main choices**

1. **Sizes come first.** The user's example is a size, about 97% of the conditions that we counted are numeric, and sizes need no change to type equality.
2. Size arithmetic goes to the solver. `x + y` and `y + x` are equal, with no proof from the author.
3. `x` is not an argument. The compiler replaces it by `(list-length a)`.
4. A branch that cannot happen is written `(impossible)`, and the verifier must prove it.
5. Conditions are proved when the program is built, and then erased (D1). The proof rule in section 6 follows each assumption back through its callers.
6. States come last, and only if a test with agents shows that they help.

**Changes from Rev 1** (second review)

| Finding | Change |
|---|---|
| K1, K2, K4: the length of a `bytes[n]` escaped the rule. Two programs were accepted and were wrong | "Assumes" and "promises" are now the emitter's own list, shared by all readers (section 6). The same defect exists in v0.50.0 without size types: row `LAMBDA-BYTES-LEN-1` |
| K3, the proof uses an order that the language leaves open | Decision X5 |
| K5, Haskell functions | Item (e) in section 6 |
| K6, `check` blocks and exports | Exact definitions; decision X6 |
| K7, `Checked` is large | Stated in "What it costs" |
| K8, clause order, refined element types, `Buf`, aliases, syntax | Z4, Z7 to Z10 |
| K9, generics, lambdas, vacuity | M1, M2; rows in section 9. B4 is removed from the rule |
| K10, the program record | Section 6, "Enforcement" |
| K11, names | I8, I9, and section 11 |
| K13 | T7, T8 |

**Changes from Rev 0** (first review)

| Finding | Change |
|---|---|
| J1, refined payloads escape the proof rule | "Assumes" is the compiler's own definition (section 6; corrected again in Rev 2) |
| J2, a post holds only if its call was correct | Every call in a checked function must be proved. New argument (section 6) |
| J3, calls outside bodies | The rule is over call edges, with clauses, lambdas and `def-main` expressions |
| J4, more placeholders than `?` | A positive rule, T5 (section 8) |
| J5, name capture in the author's clauses | A clash is an error, I5 (section 4) |
| J6, GHC does not find a missing branch | **The claim was wrong and is removed.** T8 gives a real check |
| J7, state index lost; nested matches | A new nominal type form; flat matches only; four side conditions (section 8) |
| J8, GADT output | The needed changes are listed in T8 |
| J9, `tail`; element types; unknown sizes | I1 accepts `n + c`. `nat` sort. Type parameters on size types. Unknown sizes: section 11 |
| J10, shapes that fall back | Prerequisites, section 9 |
| J11, `(impossible)` | Section 5 |
| Order of work | Sizes first (section 10) |

## 2. Context and measurements

- `docs/design/indexed-types-review.md`: review of Rev 0. `docs/design/value-param-types-review.md`: findings H1 to H9 on the earlier proposal.
- `docs/design/impossible-cases-note.md`: the verifier already proves the impossible branches in three examples.
- `LLMLL.md` §3.4.2: non-goal 3 changes for the arithmetic of section 3. Non-goal 2 changes only with stage 4. Non-goals 1, 4, 5 and 6 stay.
- `LLMLL.md` §3.5: generic `def-shell`. The verifier proves each instance.

**Measured on v0.49.0 and v0.50.0** (`experiments/value-types-1/indexed/`). Each program is the rewritten form that this design would generate. The program verdicts are the same on both versions, except for `a5_resparam`, `e1_adt` and `e10_passthru`: v0.50.0 now reports their unchecked call, still with exit 0.

| Question | Result |
|---|---|
| Append with computed sizes, `int` elements | Proved, also as `y + x`. Dropping an element is refuted, and so is the claim `y + x + 1` |
| Append for any element type (`tail/t2`) | Proved at `string`. A wrong body is refuted |
| `tail` from `n + 1` to `n` (`tail/t1`, `t3`) | Proved, also for any element type. A wrong body is refuted. A caller that can have too few elements is refuted |
| `tail` without the natural-number condition (`tail/t3_nonat`) | Refuted. So the `nat` sort is necessary |
| Does the verifier use a call's post where that call is not proved? (`eager/q1` to `q5`) | No. All five attacks are refuted, and the correct program `q7` is proved |
| Programs that pass a strict gate on the whole program (v0.49.0) | 0 of 36 Advent of Code solutions |
| Programs with no unchecked call reported, imported cores verified first (v0.50.0) | 30 of 36 |
| Main programs that use a lambda | 10 of 36 |
| `pre` lines in `examples/` that name a constructor | 6 of 922. Three limit a payload and allow every state. Three, in the TFTP example, limit an enum value |

These programs use `(list-reverse b)` where the natural text returns `b`. Section 9 explains why.

## 3. Size types

```lisp
(type Vec :type-params [e] [n: int] (where [xs: list[e]] (= (list-length xs) n)))
(type Buf  [n: int]  (where [b: bytes] (= (bytes-length b) n)))
(type Upto [hi: int] (where [i: int] (and (>= i 0) (<= i hi))))
(type Stride [w: int k: Fmt] (where [s: int]
  (and (=> (= k Old) (= s (+ w 1))) (=> (= k New) (= s (+ w 2))))))
```

A use is `(Vec int 3)`, `(Buf n)` or `(Upto (- n 1))`: type arguments first, then values. `(Buf 32)` and the built-in `bytes[32]` do not convert to each other today; section 11 says so.

| # | Rule | Reason |
|---|---|---|
| Z1 | A value parameter is `int`, `bool` or an enum with no payload. | Exact solver sorts. |
| Z2 | The predicate uses only: its own name, its parameters, literals, `+`, `-`, `*`, comparisons, `and`, `or`, `not`, `=>`, and the total measures `list-length`, `string-length` and `bytes-length`. No binder, user function or partial operation. | No capture inside the predicate (H2). Every generated condition is defined (H4). Z8 gives the order against authored clauses. |
| Z3 | A value argument is a literal, an enum constructor, a value parameter, an index variable, or a sum, a difference or a product with a literal of these. It names neither `result` nor the parameter that it types. | Sizes can be computed. |
| Z4 | A use is the whole type of a parameter or the whole return type of a `def-shell`. An alias for a size type, and a size type in a `def-interface` or in a Haskell import, are errors. | The verifier has no place for a fact inside a list. An alias would lose the size silently. |
| Z5 | If the base type is a pair, it is a named type. | `ALIAS-TUPLE-RET-1` loses the fact otherwise (H5). |
| Z6 | `(* rows cols)` is allowed. If the solver cannot decide it, that is an error. | No false promise. |
| Z7 | A type parameter of a size type has no constraint, and the predicate does not use elements. | The type is only an abbreviation. So it does not need `GENERIC-TYPES-1`, which is for new generic types. |
| Z8 | Generated conditions come before the authored clause. | `(= (bytes-get b 0) 1)` is defined only after the length is known. Today the explicit `pre` comes first, and that order is refused. |
| Z9 | A type argument of a size type is not a refined type. `(Vec Nat n)` is an error. | The list does not promise that its elements are `Nat`. A list with -5 would be accepted. |
| Z10 | The parser keeps `(Name a b)` as a use with arguments that can be types or values. Name resolution decides, with the declaration. | The declaration can be in an import. |

**Meaning.** The use is replaced by the base type. The predicate, with the arguments put in, joins the `pre` for a parameter and the `post` for a return. All replacements are made at the same time. Every authored clause stays.

**One elaboration.** This is done once, after type checking. Each generated condition has a mark with its type and position. The verifier, evidence key, trust report, module export, obligation report, `checkout` and `llmll test` all read the rewritten contract (H6). A message uses the mark: `argument 2 of 'app' is not (Vec e y)`.

**Generated tests.** `llmll test` discards a sample that does not satisfy the rewritten `pre`. If all samples are discarded, it reports "not tested" and not "passed" (H9).

## 4. Index variables

`:index [x: nat k: int]` declares names that exist only in types, `pre`, `post` and `decreases`.

| # | Rule | Reason |
|---|---|---|
| I1 | A parameter **fixes** `n` if its type is a size type whose predicate is exactly `(= (m v) p)`, for a total measure `m`, and its argument for `p` is `n`, `n + c` or `n - c`. Here `c` is a literal or a value parameter. | `n` can then be solved. `(Upto hi)` and `(Vec e (* 2 n))` do not fix it. |
| I2 | The first parameter that fixes `n` defines it. `[a: (Vec e (+ n 1))]` gives `n = (list-length a) - 1`. Each use of `n` is replaced by that term. | No hidden argument. Nothing is guessed. |
| I3 | Every other parameter that names `n` gives a condition. `[a: (Vec e n) b: (Vec e n)]` gives `(= (list-length b) (list-length a))`. | |
| I4 | For `n: nat`, the rewrite adds `n >= 0` to the `pre`, after I2. If the term is a bare measure, the condition is always true and is left out. A variable with sort `int` that is fixed by `n + c` or `n - c` gives the warning `index-may-be-negative`. | `tail` of an empty list is refused. Without this, `n` is -1. |
| I5 | A binder in an authored `pre`, `post` or `decreases` cannot have the name of an index variable or of a parameter that the replacement uses. The error is `index-name-captured`. | Otherwise a `match` can hide the parameter and make the condition trivially true (J5). |
| I6 | An index variable in a body is an error that gives the replacement: `write (list-length a)`. | It has no run-time value. |
| I7 | An index variable that no parameter fixes is an error. `(- c n)` does not fix `n`. | |
| I8 | An index variable does not have the name of a parameter, a type parameter or a constructor. | |
| I9 | The compiler joins clauses with its tagged heads (`joinClausePieces`). | An author's binder called `and` must not capture the compiler's `and`. v0.50.0 corrected this defect once. |

`tail1` becomes this, and v0.50.0 proves it:

```lisp
(def-shell tail1 :type-params [e] [a: list[e]] -> list[e]
  (pre  (>= (- (list-length a) 1) 0))
  (post (= (list-length result) (- (list-length a) 1))) ...)
```

**Compared with Idris.** There, `x + y` and `y + x` are not automatically the same, and the author gives a proof. Here the solver decides. In Idris the author can define new families such as `Vect`. Here they cannot (section 11).

## 5. `(impossible)`

```lisp
(match (list-tail a)
  ((Success t) t)
  ((Error x)   (impossible)))
```

| # | Rule |
|---|---|
| M1 | The verifier must prove that the place is never reached. A refutation and a fallback are both errors, with the path in the message. |
| M2 | In a place with no proof it is an error: a function with no body proof, a lambda, and a generic function with no instance. |
| M3 | It has its own bottom type, and not `?`. Where branches join, the result is the type of the other branches. If all branches are `(impossible)`, the declared type is used. |
| M4 | It is an error in a `pre`, `post`, `decreases` or type predicate. |
| M5 | The built program stops there with a message that names the function. `llmll test` reports it as a failure. |

The proof can rest on a `pre` that an unchecked caller broke. M5 covers this, so `(impossible)` is safe without section 6. A function `(def-shell absurd [] -> int (pre false) (post true) 0)` does the same today for one type, so agents can test the idea now.

A hole in a branch that cannot happen is reported in the obligation report. `checkout` does not run the solver.

## 6. The proof rule

### Definitions

All definitions are over the program: the entry module and all that it imports, after the rewrite, with one copy of a generic function for each instance.

- The **assumed facts** of a function are every fact that its body proof takes from its parameters. The **promised facts** are every fact that a caller's proof takes from its result. `FixpointEmit.hs` must export both as one list. The emitter, the trust report and this rule use that list. Today `implicitParamPre` is a second list, and it differs.
- A fact is **free** if it holds for every value of the generated Haskell type: an enum is in its range, a sum has one of its own tags, a `map[k,bool]` value is 0 or 1, a length is not negative, a byte is 0 to 255. Every other fact is **earned**.
- `g` **assumes** something if it has an earned assumed fact: an explicit `pre`, a parameter such as `Nat`, a payload such as `Result[Nat,string]`, or **a `bytes[n]` length**.
- `g` **promises** something if it has an earned promised fact: a `post`, a refined return type, a refined payload in it, or **a `bytes[n]` length**.
- A **call edge** goes from `f` to `g` if `g` is called or named anywhere in `f`: the body, a lambda, or a clause. `def-main` is a source too, with all its expressions. The existing `qualifiedCallGraph` reads bodies only, so the rule needs a new graph.
- `Need` is the smallest set with: (1) each function with a size type (or, in stage 4, a state type) in its signature that assumes something; (2) each function that assumes something and has an edge to a member of `Need`.
- `Checked` is the smallest set with: (1) each member of `Need`; (2) each source of an edge to a member of `Need`; (3) each function with a size type as its return type; (4) each function that promises something and is called by a member of `Checked`.

Item (4) is larger than necessary. It uses the program text, so it needs nothing new from the emitter.

A delivered `Response` fact is checked by the delivery rules of the type checker. The reviewer read this and did not run it, so stage 3a must test it.

### The rule

| # | Condition |
|---|---|
| B1 | Each member of `Checked` has a body proof. `(trust ...)` does not count. |
| B2 | In each member of `Checked`, the assumption of **every** callee is proved at **every** edge, and not only for callees in `Need`. An edge in a clause needs its definedness proof (`contract-call-proposal.md` §4). An edge with no proof is an error. Today this includes every call in a lambda to a function that assumes something. |
| B3 | No member of `Need` is used as a value or is a `def-main` slot. The generator of `bytes-tabulate` is an exception, because the verifier proves its `pre` at every index. `def-main` has no body proof, so an edge from it to a member of `Need` is an error. |
| B4 | Each `(impossible)` in a member of `Checked` is proved. |

### Why it is enough

Call an activation of a function **good** if its assumption held when it started.

**Claim.** In a finite part of a run of the built executable, each activation of a member of `Need` is good.

1. Suppose that this is false. Take the first activation that is not good, by start time, and let `g` be its function and `f` the caller.
2. By B3, `f` is a function in the program text, and the edge from `f` to `g` is visible. So `f` is in `Checked`.
3. The activation of `f` is good. If `f` assumes something, it is in `Need`, and it started earlier. If it assumes nothing, there is nothing to break.
4. **Lemma.** In a good activation of a member of `Checked`, each call made so far is good, and each promise of a completed call is true. The proof is by induction on steps. At a call, the caller's proof uses the caller's assumption, the tests on the path, and the promises of earlier completed calls. These are true. So by B2 the callee's activation is good. If the proof uses the callee's promise later, the callee is in `Checked`, so B1 and this lemma, applied to the callee's shorter run, make the promise true when it returns.
5. So the call from `f` to `g` is good. This is a contradiction.

**What this rests on.** (a) The verifier uses a promise only where the call is already proved and done: five attacks confirm it, and it needs a permanent test. The second review attacked this with eight more programs, where the call is skipped at run time and has no `pre`. All eight are refuted. (b) Evaluation is strict **and from left to right**. The verifier proves `(+ (ensure k) (cell 10 k))` from the promise of `ensure`, and refutes it with the operands exchanged. The generated code did not keep this order under GHC optimisation until `EVAL-ORDER-1` (merged 2026-12-29); this text said before that it did. `LLMLL.md` §4.7 now states the order, as X5 decided. (c) The verifier itself and the solver are correct. (d) The list of assumed and promised facts is complete. It is the emitter's own list, and not a copy. (e) A Haskell function gives equal results for equal arguments. The verifier uses this (`CALL-CONGRUENCE-1`), and only trust supports it. The program record lists each such function.

### Witnesses

| Program | Result of the rule |
|---|---|
| `a5_resparam`, `e1_adt`, `e10_passthru`: a refined payload | `use` assumes its payload fact, so it is in `Need`. `h` must prove `k >= 0` and cannot: error |
| `e9_postassume`: a post from a call that was wrong | `f` is in `Checked`, so `(g -5)` must be proved: error |
| `a6_prepos`, `a7_lambda`, `e11_init`: calls in clauses, lambdas and `:init` | Error by B2 or B3 |
| `launder`, `launder2`, `imp` of the first review | Error, as in Rev 0 |
| `b9_run`: an untyped lambda gives a `bytes[16]` to `mid [b: bytes[32]]` | `mid` assumes the length, so it is in `Need`. The lambda edge has no proof: error |
| `b12_ret`: `mk` returns a `bytes[32]` that has 16 bytes, with no body proof | `mk` promises the length, so it is in `Checked` and needs a body proof: error |

Rev 1 accepted the last two. Both were built and run by the reviewer, and they stopped with `Precondition violated in cell`.

This table applies the rule by hand. No tool implements it yet. Stage 3 starts with a checker for the rule, before any erasure.

### Enforcement

`verify` reports a failure as an error. The check is in the entry point of the code generator, and not in each command. So it covers `build`, `build-json`, `build --wasm`, `run`, `replay`, `test`, `--emit-only` and package output.

**The program record.** A function's evidence key does not cover its callers. So `verify` writes one record for the program. It holds:

- each module of the resolved import closure, with its path and the hash of its bytes, and the expanded text of `?scaffold`;
- the entry file, grammar mode, selected rule, checker version and solver version;
- the evidence keys of the sidecars that were used;
- the Haskell functions of item (e).

A build computes the closure again, because a new local file can replace an installed module. It generates code from the same bytes that it hashed. It does not accept a result from `--leanstral-mock`. Without a matching record, the build runs the verifier. Without a solver, it stops. Nothing protects the generated Haskell after it is written.

**Outside the claim.** `check` blocks: they are not emitted in the executable when they call a member of `Need`. Library packages: see X6.

A flag selects a simpler rule: the whole program passes `--strict-verified-core`. It is the fallback if a defect is found in `Need`.

### What it costs

- A function such as `part1`, which takes text and assumes nothing, ends the chain. Its own callers are not checked. It still needs a body proof, and today a function with no `post` has none. So **`NOPOST-BODY-VC-1` must be decided and built first.** All 36 programs need this.
- A call in a lambda to a function that assumes something is an error. The author writes a recursive function, or a lambda that tests the condition outside. 10 of 36 programs use lambdas. How many would fail is not measured.
- **`Checked` is nearly the whole contracted core.** An approximate script of the reviewer, which counts each function whose `pre` names a length, gives: day 9 b, `Need` 30 and `Checked` 87 of 93 functions; day 12 a, 22 and 63 of 70; `netpbm-swarm`, 7 and 75 of 106; `y4m`, 8 and 18 of 84. So the rule means: the core is proved, and the outer shell is free. The AoC cores are already proved. In a large program, one unproved helper stops the build.

## 7. Answers to the earlier findings

| Finding | Answer |
|---|---|
| H1, callers of callers | `Need`, with the compiler's definition of an assumption |
| H2, capture | Z2 for the type's predicate, I5 for the author's clauses |
| H3, importers | The unit is the program |
| H4, order; H5, pairs; H6, other readers | Z2; Z5; one marked elaboration |
| H7, do types keep rules stronger? | Not claimed. The test in section 10 decides it |
| H8, the author can also forget the type | True, and not claimed as a benefit |
| H9, generated tests | "Not tested" is reported |

## 8. States (stage 4, only if the test supports it)

```lisp
(type State (| Open) (| Closed))
(type Conn [s: State]
  (| OpenConn int : (Conn Open))
  (| ClosedConn   : (Conn Closed)))
```

| # | Rule |
|---|---|
| T1 | An index has an enum type with no payload. Each constructor gives its index as a constant. |
| T2 | `(Conn Open)` and `(Conn Closed)` are different types. They need a **new nominal form** in `Syntax.hs` that `expandAlias` does not open. `TParam` is the precedent. |
| T3 | A branch is left out if its constructor cannot have the known index. If it is written, that is an error. **This holds only for a flat match on one value.** A state pattern inside another pattern is an error. |
| T4 | If the index is a variable `k`, a branch can fix it. Four conditions: the type of the matched value is fully known first; with no expected type, all branches have the same type and it does not name `k`; the replacement covers the expected type, the names in scope and the scope saved for a hole; the regular-recursion rule of §3.5 does not apply to a state index. |
| T5 | **Where the expected type contains a state type, the actual type has no placeholder of any kind,** after all known types are put in. The same holds in the other direction: a state value does not enter an untyped position. A named hole and `(impossible)` are the exceptions. `if` and `match` branches with different states are an error. |
| T6 | The declared return type is passed down through `let`, `if` and `match`. Stage 0 does this for holes. |
| T7 | The verifier does not trust a removed branch silently. For a parameter or result, the index also becomes a marked condition, and the solver proves it at each call. For a value from a list, pair or payload, it is an assumption that the trust report lists as `type-index`. A size condition whose proof uses such an assumption is not accepted. The marked condition is erased too, so a state type starts `Need` as a size type does. |
| T8 | The type is generated as a GADT. This needs standalone deriving and a signature on each function. For a match on a state type, the emitter leaves out the catch-all branch and compiles with `-Werror=incomplete-patterns`. Then GHC refuses a missing branch. **Without these two changes it accepts it.** The option applies to the whole generated file, so it needs a test on existing programs, or a separate module. |
| T9 | State types cannot cross a Haskell import. |

T5 needs `MATCH-PAT-TYPE-1` and a complete replacement of known types (`applySubst` follows one step today).

A value in an unknown state uses an ordinary sum: `(type AnyConn (| IsOpen (Conn Open)) (| IsShut (Conn Closed)))`.

## 9. Prerequisites

Under this design a fallback is an error. So these shapes must be proved first.

| Shape | Today | Row |
|---|---|---|
| A hole in a branch, `if` or `let` gets its type; contracts are readable | Missing | `HOLE-BRANCH-TYPE-1`, `HOLE-IF-POINTER-1`, `HOLE-CONTRACT-RENDER-1` |
| A function with no `post` gets a body proof | None | `NOPOST-BODY-VC-1` (PLAN, decided 2026-12-20) |
| Append that returns `b`; an `if` that returns a list parameter | Falls back | `LIST-PARAM-LEAF-1` |
| `tail` that returns `t` from the match | Falls back | Not filed; extend the row above |
| `(let [[c (app p q)]] c)`, or a second name for a list | Falls back | Not filed; the same |
| A list size through `(ok list)` and `match` | **Solver error** | Not filed |
| `let` that takes a pair with a list apart | No verdict in 70 s | Not filed |
| A call in a clause | Falls back | `POST-CALL-XMOD-1` |
| An untyped lambda parameter at a `bytes[n]` position | **False `SAFE`** | `LAMBDA-BYTES-LEN-1` |
| A generic function with no instance | `SAFE` in the headline, not verified | `GENERIC-UNINST-HEADLINE-1` |
| A record that an imported function with no `post` was proved | None in the sidecar | Part of `NOPOST-BODY-VC-1` |
| A contradictory `pre` | No general vacuity check. `head` of an impossible list gives `SAFE` | Not filed. Not needed for the claim of section 6 |
| A payload refined by `string-length`; an `if` on a `map[k,bool]` read; a function parameter that returns a `Result` | **Solver error** (exit 1, so nothing is accepted) | Not filed; reported by the review |

`split`, which returns two lists, has no answer in this version: Z4 excludes it.

## 10. Order of work

Each stage can be released alone.

| Stage | What | Continue if |
|---|---|---|
| 0 | The three hole rows | |
| 1 | `LAMBDA-BYTES-LEN-1`, `NOPOST-BODY-VC-1` and `(impossible)` | |
| 2 | **Test with agents, on prototypes.** Four arms: today, named predicates, sizes, states. Equal names, comments and guides. One task keeps states in a list. Measure: the accepted set of each rule, wrong code in impossible branches, attempts, cost | The user decides from the numbers |
| 3a | The list shapes of section 9, one shared list of facts, and a checker for the rule of section 6 that only reports. Measure it on all AoC programs and examples | `Checked` is small enough to be usable |
| 3b | Size types, index variables, and the enforced rule | No false acceptance in the adversary pass |
| 4 | States | Stage 2 shows a benefit that sizes and `(impossible)` do not give |

The prototype for sizes exists (`experiments/value-types-1/tools/vt.py`). It needs index variables. The prototype for states can use GHC.

## 11. What this does not give

- **No new indexed families.** The author cannot write `Vect` with `Cons : (Vect (+ n 1))`, or a tree that is balanced by its type. The built-in lists with `Vec` cover sizes.
- **No unknown sizes in a type.** `filter` returns a list of *some* smaller size. The author writes a `post`: `(<= (list-length result) (list-length xs))`.
- **No index variables for a matrix.** `(* r c)` does not fix `r` or `c`. They are ordinary arguments.
- **No conversion** between `(Buf 32)` and `bytes[32]`.
- **No sizes inside a list or pair.** `list[(Vec int 3)]` is an error.
- **No types from general programs,** such as the type of a format string.
- **No proofs by the author.** If the solver cannot decide, the author adds an `if`.
- **No protection against reuse.** After a close, the old open value still has its type. That needs linear types.

## 12. Edge cases

1. **Positive witness, size.** A caller with sizes 2 and 1 uses append as `(Vec int 4)`. Expected: refuted. Contract.
2. **Positive witness, `tail`.** `(tail1 (list-empty))`. Expected: refuted through I4. Contract.
3. **Two `tail` calls on a list of size 1.** Expected: the second is refuted. Contract.
4. **The same size twice.** `[a: (Vec e x) b: (Vec e x)]` with sizes 2 and 3. Expected: refuted at the call. Contract.
5. **A size that nothing fixes.** `:index [n: nat] [i: (Upto n)]`. Expected: error, I7. Type.
6. **A negative result size.** `-> (Vec e (- x 5))` with `x` 3. Expected: the body cannot be proved, unless the `pre` has `x >= 5`. Contract.
7. **Capture.** A `pre` with `(match r ((Success a) ...))`, where `a` also fixes `x`. Expected: `index-name-captured`. Type.
8. **A refined payload.** `a5_resparam`. Expected: refused by section 6. Trust.
9. **`(impossible)` that can be reached.** Expected: error with the path. A built program stops with a message. Contract.
10. **All branches impossible.** `head` of a list known to be both empty and not empty. Expected today: `SAFE`, because no general vacuity check exists (section 9). A gap. Contract.
11. **An index from a value parameter.** `[k: int a: (Vec e (+ n k))]`. Expected: `n` is the length minus `k`, and the caller proves that it is at least 0. Contract.
12. **A hidden state mismatch** (stage 4). `(if c (OpenConn 1) ClosedConn)` passed to `send`. Expected: error, T5. Type.

## 13. Verification mapping

| Obligation | Channel | Fragment |
|---|---|---|
| Z1 to Z5, Z7, I1 to I3, I5 to I7, M3, M4, T1 to T6, T9 | type | Structural. No solver |
| Size conditions and I4 | contract | Linear arithmetic with lengths (`LLMLL.md` §5.3.3) |
| `(* rows cols)` | contract | Nonlinear; an error if not decided |
| `(impossible)` | contract | The same fragment as the path |
| B1 to B4 | trust | No solver beyond the proofs |
| T7 | contract and trust | Enum equality |

Nothing goes to Lean.

## 14. Affected surface

**Stages 1 and 3.** `LLMLL.md` §3.3, §3.4.2, §3.5, §4.7, §5.3.3, §6, §11.2, §12. `docs/llmll-ast.schema.json`: `params` and `type_params` on a type, `args` on a named type, `index` on a function, an `impossible` node. `Syntax.hs`, `Parser.hs`, `ParserJSON.hs`, `AstEmit.hs`, `TypeCheck.hs`, a new elaboration module, `FixpointEmit.hs`, `ObligationAssembly.hs`, `Checkout.hs`, `EvidenceKey.hs`, `TrustReport.hs`, `PBT.hs`, `CodegenHs.hs` (`impossible` only), `Main.hs`.

**Stage 4.** The nominal type form, which affects `TypeCheck.hs` most and 18 other modules, and the GADT output.

Version changes: `checker_soundness_version`, the trust report, the verify JSON, and the JSON-AST schema. Old programs do not use the new forms and keep their verdicts, except where `NOPOST-BODY-VC-1` adds proofs.

## 15. Risks

1. **`Need` and `Checked` are new algorithms** (soundness). A mistake is a false acceptance. The reporting stage, the adversary pass and the simple rule reduce this.
2. **The list of assumptions can become incomplete** (soundness). See section 6, item (d).
3. **The build refuses correct programs** (ergonomics). The solver can fail, and lambdas are not proved. Stage 3a measures how often.
4. **The prerequisites are larger than the feature** (scope). But each one also helps programs without size types.
5. **No benefit for agents** (scope). Our first experiments showed an effect mainly at computed calls. Stage 2 tests it before the large cost.

## 16. Decisions

**The user accepted all four recommendations on 2026-12-20.**

- **X1. Order.** *Recommended: section 10.* It follows the review, and it changes my Rev 0 recommendation.
- **X2. No user-written `Vect` in this version.** *Recommended: accept.*
- **X3. This replaces `value-param-types-proposal.md`.** *Recommended: yes.*
- **X4. `NOPOST-BODY-VC-1`: does a function with no `post` get a body proof with `post true`?** *Recommended: yes.* The calls in it are then checked. It can refute programs that pass today, because a wrong call becomes visible.

**Open, from the second review:**

- **X5. Evaluation order.** DECIDED yes (user, 2026-12-20). Change `LLMLL.md` §4.7 from "unspecified" to left to right, for arguments and `let` bindings. *Recommended: yes.* The verifier already does this. (Corrected 2026-12-29: this said that the generated code did it too, which was wrong under GHC optimisation. `EVAL-ORDER-1` corrected the code and §4.7.) Without it, every member of `Checked` also needs a termination proof.
- **X6. Libraries.** DECIDED yes (user, 2026-12-20). The claim covers the built executable. A library package keeps the run-time checks of the members of `Need` that it exposes. *Recommended: yes.* Otherwise handwritten Haskell can call an erased function with any value.

## 17. Literature

The review checked these on 2026-12-20, some of them only as summaries.

- Xi and Pfenning, *Dependent Types in Practical Programming*, POPL 1999, and Xi, *Dependent ML*, JFP 2007. The closest system: indexes from a limited domain, arithmetic by a solver, and a `nat` sort. Xi calls unknown sizes "indispensable in practice". Section 11 leaves them out of the types.
- GHC User's Guide on GADTs; Vytiniotis et al., *OutsideIn(X)*, JFP 2011; Peyton Jones et al., ICFP 2006. The matched value and the branches need known types. T4 follows this.
- Vazou et al., *Refinement Types for Haskell*, ICFP 2014 (summary only). A promise of a call that does not end is safe only if the call is evaluated first. This is the reason for X5.
- Karachalias et al., *GADTs Meet Their Match*, ICFP 2015. Full coverage checking is hard. T3 allows only the flat case.
- Strom and Yemini, *Typestate*, 1986. There, the state belongs to a point in the program. State types here are weaker, so they are not called typestate.
- Siek and Taha, 2006. Compatibility with an unknown type is not transitive, and their translation adds run-time checks. LLMLL adds none, which is why T5 is strict.
