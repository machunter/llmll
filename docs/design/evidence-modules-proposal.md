---
name: evidence-modules-proposal
title: "Evidence modules: proofs written and checked in separate modules"
status: "SETTLED 2026-12-27 as a design (D1 to D19). Both reviews folded; rules tried in a Python prototype. Nothing implemented; compiler code needs the user's approval."
date: 2026-12-27
author: language-team
rows: "EVIDENCE-MODULES-1"
consumers: [user, professor, compiler-engineer, documentation-lead]
---

# Proposal: evidence modules for LLMLL

> **Status: the user said to go ahead, 2026-12-26,** without comparing evidence with contracts first. Filed in the compiler repo as `EVIDENCE-MODULES-1` on 2026-12-27. **Reviewed 2026-12-27** by the language team (LT-n) and for soundness (PR-n); the rules below include both, and decisions D7 to D19. The revised rules were tried in a Python prototype the same day (section 16). **All five rule questions of section 16 are decided (D15 to D19). No compiler code until the user approves it.** The agent trial comes after the first stages (D1). Written by Claude, checked against LLMLL 0.52.0 at `62a6a2c8`. The compiler session has read section 8; sections 4 to 9 were revised after two full reviews.

## 1. Summary

Add a new kind of module in which **types carry evidence, the agent writes the evidence, and the compiler checks it**. Nothing changes in existing modules.

```lisp
;; proposed syntax
(evidence-module withdraw
  (family Withdrawal [balance: int amount: int] [] Type
    (| Done  [enough: (<= amount balance) rest: (such-that [r: int] (= r (- balance amount)))])
    (| Short [why: (not (<= amount balance))]))

  (def withdraw [balance: int amount: int] -> (Withdrawal balance amount)
    (if (<= amount balance) as h
      (Done h (with-evidence (- balance amount) Refl))
      (Short h))))
```

A caller cannot get `Done` without enough money, and cannot get a wrong rest. No solver takes part.

**Main choices**

1. **A separate kind of module,** so that `def`, `def-shell`, contracts and the solver path stay as they are.
2. **Lean checks.** The compiler translates the module to Lean and Lean's kernel accepts or refuses it. LLMLL does not get its own proof checker.
3. **Evidence is erased.** The built Haskell holds only the data.
4. **Types with evidence are opaque outside the module.** Otherwise ordinary code could build a value whose rules were never shown.
5. **A solver may help to write evidence, never to accept a program.**
6. **Types carry as many of the constraints as they can,** and an author who cannot prove one reports it as unproven. It is never removed quietly (section 9).

**The principle (user, 2026-12-26).** Types should encapsulate constraints as much as possible. A language that combines contracts and evidence in one definition is not wanted, so L1 stands. The reason: a constraint in a type is written once and travels with the data, and a contract is repeated on every function. How to apply it (Claude's suggestion, from the trial programs):

| Level | Example | Cost seen | Use |
|---|---|---|---|
| Shape: a bad value cannot be written | A refusal has one of six reasons | Almost none | Wherever it works |
| Behaviour: the type says which answers are allowed | "Over the limit" needs evidence that the limit is exceeded | Often little | By default |
| Rule on a value | The books balance | From one `if` to many lemmas | Always for simple rules; for rules on a whole collection, where breaking them does real harm |

## 2. What this reverses

This is a change of direction, and the project should make it knowingly.

| Where | What it says today | What changes |
|---|---|---|
| `LLMLL.md` §3.4.2, items 2, 4, 5, 6 | No dependent pattern matching, proof terms, sigma types or equality types[^spec] | Stays true for ordinary modules. Evidence modules have all four |
| §3.4.2, item 3 | No type-level computation | Conditions in evidence modules may call the author's own functions |
| §3.4.5, Theorem A | Erasure is safe *because* those features are absent | Evidence modules need their own statement (section 7) |
| `type-driven-development.md`, Q3 | "Agents produce code, not proofs" (2026-05-01) | Reversed for evidence modules |
| Roadmap, "Not planned" | Indexed or dependent types are "a research topic, not a release target" | Becomes an experiment behind a flag |
| `indexed-types-proposal.md` | Sizes in types, rewritten to conditions for the solver | Independent. It serves ordinary modules; this does not replace it |

§3.4.2 asks for a written soundness argument with any addition. Sections 5 to 7 are a first version of it.

## 3. What we know, and what we do not

| Question | Result |
|---|---|
| Can agents write evidence? | Four of four runs, two tasks, Sonnet 5.6. All programs right on every hidden case. Lean proves that each specification allows one answer per input (`experiments/evidence-2/`) |
| Does it need a solver? | The loader needed none. The payments programs called an arithmetic helper 19 times each; Lean checked what it returned |
| What does it cost? | Lemmas were 234 of 383 lines, and 88 of 210, in the payments programs. None in the loader |
| Do programs run after erasure? | All four agent programs do, as Haskell, with every hidden case right (`experiments/evidence-3/`) |
| **Is it better than contracts?** | **Not known.** In the FORMS-1 pilot both stopped every attack, once implementers could not change signatures. In `VALUE-TYPES-1`, types that were rewritten to contracts gave agents no benefit at that size, although stated rules stayed stronger in one of two tasks |
| **Can agents change a program that has evidence?** | **Not tested.** Evidence can break when the code changes |

The case for building it is not that it beats contracts. It is that the two rest on different things: a contract needs a condition the solver can decide, and evidence needs an author who can say why. Whether agents do better with it is what stage 4 measures.

## 4. The language

`experiments/evidence-2/LANGUAGE.md` is the one-page guide that agents used. Version 1 takes those forms with these changes.

| # | Rule | Reason |
|---|---|---|
| L1 | A file is an ordinary module or one evidence module, never both. An evidence module holds only `import`, `open`, `export`, `alias`, `type`, `record`, `family`, `rule` and `def`. Anything else is refused by name. `export` is required (LT-16). | One module, one checker. Nothing is exported by accident |
| L2 | It imports only evidence modules. Capability and `haskell.*` imports are refused. | Otherwise its proofs would rest on something Lean did not check |
| L3 | A `{ }` parameter or field is erased, and may be used **only in types and evidence**. A computed test may not depend on one, directly or through a rule. So `=` is refused on a type with a `{ }` data field, at any depth, and a rule that reads one is not a test (PR-2, LT-6). | It is erased. Lean and Haskell gave different answers |
| L4 | Every function must end. Either every recursive call passes, in one named position, a part of that data argument (or, in a definition that returns evidence, a part of that evidence argument: D16); or the function has `(decreases m)` on an `int`, and each recursive call is written `(f arguments by evidence)`, with evidence of `0 <= m'` and `m' < m` (D9). The compiler names the argument and Lean checks it (`termination_by structural`). Lean never searches for a reason (PR-7). No mutual recursion. | A function that never ends could "prove" anything |
| L5 | `(/ a b)` and `(mod a b)` need a literal divisor of at least 1. Otherwise write `(/ a b h)`, where `h` is evidence of `(<= 1 b)`. Also in types. `h` may not itself be `unproven` (LT-8). | LLMLL already asks this of ordinary code, and it removes the difference with Lean (section 6) |
| L6 | There is no `nat`. `length` gives an `int`. Every number is written to Lean with its type, `(3 : Int)` (PR-6). | In Lean, 3 - 5 is 0 for `nat` |
| L7 | Laws have LLMLL names, from a fixed list in the compiler. Lean names are not visible. | Agents used only nine laws of Lean's library. A change in Lean must not break programs |
| L8 | `(steps [a: P e] [b: Q f] ... body)` states facts in order, without nesting. | One agent program closed 46 brackets in a row, and most failed checks were brackets |
| L9 | Every form also exists in the JSON form of a program. | The project already prefers JSON for agents |
| L10 | A form that exists in LLMLL keeps its spelling and meaning: `((C) ...)` for a pattern without fields, `(ok x)` and `(err e)` to build a `Result`. A bare constructor name in a pattern is an error. `Maybe` is built in and does not cross the border (LT-9). | The same text must not mean two things |
| L11 | A function value in a computed place has the types of its parameters written. A function is called with every argument. (Added by the prototype.) | Erasure must know which arguments are evidence |

**Types in version 1:** `int`, `bool`, `string` (equality only), `list`, `Result`, pairs, sums, records, and the author's own types. **Left out:** `float`, `bytes`, `map`, `Json`, `Command`, `Promise`, type parameters on the author's own types, and mutual recursion. `map` is the most wanted of these. It needs laws for reading and writing keys, and somebody must show that Haskell's map obeys them.

## 5. Checking

The compiler writes the whole Lean file from the parsed program. An author never writes Lean.

| # | A module is accepted only if | Against |
|---|---|---|
| C1 | Lean compiles it, with a fixed Lean version and no Mathlib | |
| C2 | only the axioms `propext`, `Quot.sound` and `Classical.choice` are used, read from Lean's own list and not by searching the text | A hidden assumption |
| C2b | `leanchecker` rechecks the compiled file and agrees (D10) | A forged proof that the axiom list does not show |
| C3 | it has no hole. Evidence marked `unproven` is not a hole, but the module is then **not** `evidence-checked` (section 9) | An unfinished proof |
| C4 | the compiler resolves every name before translation, and an unknown name is an error. Each name is written to Lean and Haskell with a fixed prefix or a counter, so that two names never become one. `autoImplicit` is off (PR-5, LT-19) | A misspelled name that Lean turns into a new, unlimited parameter. A theorem about another variable |
| C5 | without Lean nothing is accepted, and `verify` exits 3. When Lean is stopped at a time or memory limit nothing is accepted, and `verify` exits 5. A refusal (1) wins over 5, and 5 over 3 (LT-13) | "Not checked" that looks like "checked" |
| C6 | every command that emits, runs, evaluates or judges code from an evidence module, or from an importer, has an accepted result. The key of a saved result covers the module, every evidence module it imports, the compiler, the translation and law list, and Lean. Saved results stay in a per-user cache outside the project; one found in a project or a package is ignored (LT-13) | Erased code that nobody checked |

**`LEAN-STMT-BIND-1` does not arise in the same form.** In that open defect, a model returns a Lean file and nothing compares it with what was asked. Here the compiler writes both the statement and the program. The same care still applies: C2 replaces the search for words that the present code uses.

**Kinds.** The compiler works out whether each parameter, field and result is evidence, a type or condition, or data. It compares its answer with the kinds that Lean reports. A difference refuses the module (PR-8).

**Goals at a hole.** `checkout` of an evidence hole gives the expected type and each name in scope as written in the source. A goal with no LLMLL form is given in Lean's notation, marked `notation: "lean"` (LT-14). This is not tested, and is the largest hidden cost.

**Messages** must use LLMLL names and positions. The prototype gives positions, and still shows terms in Lean's notation.

**Cost.** Checking one trial program takes about 4 seconds, examples and audit included. The Lean toolchain takes 3.3 GB on disk, so it should be optional in the Docker image.

## 6. Where Lean and Haskell differ

Lean checks one meaning and Haskell runs another. Each operation must agree, or stay out.

| Operation | Lean | Haskell | Decision |
|---|---|---|---|
| `int` size | Unbounded | Unbounded | Agree[^spec] |
| Divide by 0 | 0 | Stops the program | L5 |
| Divide by a negative number, -7 by -2 | 4 | 3 | L5 |
| Divide by a positive number | Rounds down | Rounds down | Agree (proven, `evidence-3/Division.lean`) |
| `nat` subtraction, 3 - 5 | 0 | -2 | L6 |
| Text literals | Own escapes | Own escapes | LLMLL decodes a literal once, to code points. Both files are written from that. Half a surrogate pair is refused (PR-10) |
| Text from outside | Half a pair cannot exist | Can exist | Equality only. An exported function replaces each half by U+FFFD on entry (LT-24) |
| Order of evaluation | No effect | Arguments are evaluated first | Agree only under E1's `unit` rule (PR-1). Erasure never moves code out of the branch or function that guards it |
| `<`, `<=` | Any ordered type | Any ordered type | `int` only |
| `=` | By structure | By structure | Refused on types with hidden, function or evidence-family parts (L3) |
| `min`, `max`, `+`, `-`, `*`, `append`, `first`, `second`, `for-each`, `exists`, `and`, `or`, `not`, `=>`, `iff` | | | Agree. Each needs a test before release |
| `for-all` | A condition | No test exists | Refused as a test (LT-22) |
| Memory and stack | Not covered | Can run out | Stated as a limit |

**The table is closed.** An operation that is not in it is refused (PR-11).

**A useful check:** Lean can also *run* the module. So `build` can run the author's examples in both and compare. That tests the translation and the erasure on every program, not only on ours. It is a test and never evidence: it cannot find a wrong specification, or a value that no example has (PR-13).

## 7. Erasure

**Commitment, to replace Theorem A for evidence modules:**

> Let `f` be a function that an accepted evidence module exports under rules B1 to B8. For all finite, fully evaluated values that ordinary code can pass to it, in a build with nothing unproven, the built `f` returns the value that the checked `f` has, with its evidence removed.

It rests on four things: the translation to Lean, the erasure, the table in section 6, and enough memory. Like §3.4.3, it is a commitment and not a machine-checked theorem.

| # | Rule |
|---|---|
| E1 | A parameter, field, argument or definition is evidence if the **kind** of its type is a condition (PR-8). It is dropped, with the matching argument at each use. A parameter that is itself a type or a condition is dropped too. **If this leaves a function, a lambda or a function-typed field with no parameter, one `unit` parameter is kept, and each use passes `()`** (PR-1). |
| E2 | A definition that returns evidence is dropped. |
| E3 | `(with-evidence x h)` becomes `x`; `(value s)` becomes `s`; `(rewrite e x)` on data becomes `x`. Inside the module `(such-that [x: T] P)` becomes `T`. A sealed name over it is a Haskell `newtype`, added and removed only in exported functions (LT-1, PR-4). `(Decided P)` is data, and becomes `bool`. |
| E4 | `if ... as h` and `match ... as h` lose the name `h`. A test of a condition becomes an ordinary test. |
| E5 | An indexed type loses its indexes. |
| E6 | `(impossible h)`, and each case left out of a `match`, becomes a stop that names the function (PR-12). It cannot be reached in a checked program with nothing unproven. |
| E7 | Evidence that would be needed for a result is an error, never a guess. |

Lean already refuses a program whose *result* depends on which evidence was given. That is why dropping it is safe.

These rules, in a 130-line script, were enough for five of the six programs. The sixth broke L3, and ran after one change.

## 8. Next to ordinary modules

**This is where a mistake would hurt most.** After erasure, a payments state that "cannot be unbalanced" is a plain record. Any code that can build that record can break the books.

| # | Rule |
|---|---|
| B1 | Each parameter of an exported function is either ordinary, or an opaque type from an evidence module. Ordinary code cannot supply evidence. |
| B2 | A **sealed** type is a named type of an evidence module that is not plain (B3). It is equal only to itself, never to the type it is made from. Ordinary code can hold it, pass it, return it and store it. It cannot build it, match it, change it or convert it (LT-1). Pairs, `list` and `Result` are never sealed; ordinary code opens them and gets the parts (LT-4). |
| B2a | An exported signature names its sealed types. A parameter has no unnamed `(such-that ...)`. The result may be `(such-that [r: T] P)` (D15): `P` is part of the specification, and ordinary code gets a plain `T`. |
| B3 | A type is **plain** if its declaration holds only `int`, `bool`, `string` and plain types, under `list`, `Result` and pairs. Plain types cross freely. |
| B4 | A sealed value comes only from an exported function of its module. In ordinary code, a constructor or pattern of a sealed type is an error; a value of unknown type (`?`) is refused where a sealed type is expected; a `for-all` over one needs a `gen` from the module; and it is refused in a `haskell.*` interface. A **hole** of a sealed type is allowed: it builds no value (LT-15). |
| B5 | The promise rests on LLMLL's type checker. As a second barrier, evidence modules go to a separate Haskell module that exports sealed types without constructors or field names, and derives no instance that builds or changes a value (LT-5, PR-4). |
| B6 | In ordinary code, the solver knows nothing about the result. A caller that needs a fact tests it with `if`. A caller whose check fails for this reason is not `refuted`: it falls back with cause `evidence-result-opaque` (LT-12). |
| B7 | No parameter type of an exported function has an index, at any depth: not another parameter, not a free index, and not a constant. To export such a value, use a type that packs the index with it. |
| B8 | No function types in exported signatures, at any depth, in version 1. |
| B9 | A plain constructor with several fields appears in ordinary code with one payload, nested to the right: `(Pay (pair from (pair to amount)))`. A plain record `R` appears as a sum with the constructor `MkR` (LT-10). |

**Why B7 and B8** (found by the compiler session on 2026-12-26, by reading; nothing was run). An index is erased. So for `(f [n: int v: (Vec n)])`, ordinary code could pass 5 and a `Vec` made for 3, and what was proven about `f` would not hold. `(Vec 3)` has the same problem with a `Vec` made for 5, so a constant is refused too. An ordinary function passed in may stop or never end, and section 7 does not cover that.

**A consequence:** `withdraw` in section 1 returns `(Withdrawal balance amount)`, which ordinary code can neither open nor pass back. The module needs a second function that returns a plain result. The trial programs already do this: `step` takes a `State` without an index and returns a plain `Out` with the new `State`.

The trial programs already have this shape: ordinary code reads a line, `step` handles it, and ordinary code prints the answer. Passing facts to the solver (easing B6) can come later.

**Trust report** (LT-11). `evidence` is a separate status of a function: `checked` (with Lean's version), `unproven`, `open` (has a hole) or `not-checked`. It never counts as `verified`. An ordinary function that reaches one that is not `checked`, through any number of calls, is marked `depends-on-unproven-evidence`; the headline shows it, `all_proved` is false, and `--strict-verified-core` refuses it. `verify` on an evidence module never prints SAFE. The report always says "the program obeys its types; whether the types say enough is not checked", and warns about each exported function whose result holds no constraint (D15).

## 9. The specification must stay fixed

FORMS-1 showed that everything rests on this. When implementers could change the types, 21 of 21 attacks got through. With the types fixed, none did.

The **specification** is every `family`, `type`, `record`, `alias` and `rule`, the signature of every exported function, and, repeatedly, the full text of every `def` that one of these mentions (LT-2). Fixing the types alone is not enough: a type that calls `fee` changes its meaning when `fee` does.

- The specification holds no hole and no `unproven`.
- `checkout` gives it as read-only. `patch` and `refine` refuse a change to it.
- A `patch` replaces its hole and may add helper definitions, under the limits of D11. Nothing else changes.
- `verify` prints a fingerprint of the specification and compares it with the approved one (D12).

**Only the user, or someone the user names, can approve a change to the types.** An agent that cannot find evidence must not loosen a type to get its program accepted (decided 2026-12-26).

**Unproven constraints** (principle decided 2026-12-26; the details are a first design, not tested):

- The author writes `(unproven "reason")` where evidence of a condition is expected, never where data is expected and never in the specification (LT-17). The constraint stays in the type.
- It becomes a named assumption in Lean. Lean's list of axioms (C2) then shows every function that depends on it.
- The report lists each one, with its reason and the functions that depend on it. The promise in section 7 does not cover them.
- If anything in a build is unproven, no evidence function in that build is reported as `evidence-checked` (D7). Each is reported as "checked if these hold", followed by the unproven constraints. This includes every evidence module the entry reaches, also through ordinary code.
- **An unproven constraint may be false,** and false evidence can "prove" anything that depends on it. So the mark spreads to everything that uses it.
- It cannot be written as the evidence for L4 (every function ends) or L5 (the divisor). False evidence can still arrive there inside a value, and D8 and D9 test for that.
- A build made with the flag tests each divisor (at least 1) and each `impossible` case at run time. It stops with a message that says which test failed and lists the build's unproven constraints (D8). A build with nothing unproven has no such tests.
- Only the user can drop the constraint.
- `build` refuses a module that has one, or that depends on one, unless an explicit flag is given (D6).

**Fix first: `patch` does not hold to this today.** A token for one hole can replace the whole function, or another function, with a weaker contract, and gets `PatchSuccess`. Reproduced on 0.51.0 and 0.52.0, with `--require-proof` (`experiments/patch-scope-1/`). The compiler session reproduced it on 0.52.0, and reports that a `remove` of a whole statement also passes. §11.2 of the spec says this is impossible. It matters for contracts now, whatever happens to this proposal.

## 10. Order of work

| Stage | What | Exit |
|---|---|---|
| 0 | `PATCH-SCOPE-1`. Design review | Review done 2026-12-27. The patch fix is in progress for v0.54.0 |
| 0.5 | The revised rules in the Python prototype. No compiler code | **Done 2026-12-27** (section 16) |
| | **The user approves compiler code** | |
| 1 | Parser, JSON, names, kinds, translation, C1 to C5, `unproven`, status report, behind `--experimental-evidence`. An ordinary module that imports an evidence module is refused | Tests 1 (Lean half), 2 to 6, 9, 11, 12, 17 (the refusal and the warning). Stop if a trial program cannot be expressed |
| 2 | Sealed types and B1 to B9 in the type checker, with stub bodies. No erasure | Tests 7, 15, 16 and the attacks of section 16 |
| 3 | Erasure, C6, comparison of runs, then an attack by an agent that did not write them | Tests 1 (Haskell half), 8, 14. Stop if a program gives two answers and no rule explains it |
| 4a | Checkout, patch with helpers, fixed specification | Tests 10, 13, 17 (the fingerprint); an agent rebuilds one trial program through checkout and patch only |
| 4b | An agent trial: evidence against contracts, on writing **and on changing** a program with rules as hard as payments. Plan fixed before the runs. **Needs approval for spending** | Stop if agents cannot repair evidence that broke although the code was still right, or it costs much more than contracts and stops no more errors |
| 5 | Specification text, documentation, a decision on the flag | |

Moving stage 4 ahead of stage 1 was recommended, and the user decided against it (D1). The stages run in the order shown. Until stage 4, whether evidence is better than contracts stays unknown.

## 11. Tests that must pass or fail

1. The four agent programs and both hand-written ones: accepted, and the same answers in Lean and Haskell.
2. The nine planted mistakes in payments and the nine in the loader: refused.
3. A computed value that uses a `{ }` parameter: refused by the compiler, not by GHC.
4. `(/ a b)` without evidence that `b` is at least 1: refused.
5. A function that calls itself on the same argument: refused.
6. Parameters `a-b` and `a_b` in one function: refused, or kept apart.
7. Ordinary code that builds, matches or reads from JSON a state with evidence: refused.
8. A program checked, then changed, then built: checked again.
9. Lean missing: nothing accepted, exit 3.
10. A `patch` at a node above the hole: refused.
11. A correct program that Lean cannot see is correct, such as appending an empty list: refused, with a message that names the law to use.
12. A function with `unproven` evidence, and another that calls it: both reported, neither `evidence-checked`. A third, unrelated function in the same build: also not `evidence-checked` (D7).
13. An agent's change that removes or loosens a constraint: refused without approval.
14. `build` of a module with `unproven` evidence: refused without the flag. With it, built and still reported as unproven.
15. An exported function with a parameter of type `(Vec n)` or `(Vec 3)`, also inside a list or a pair: refused.
16. An exported function with a function type in its signature: refused.
17. An exported function whose result states a promise, changed to ignore its input: refused. The same function with the promise removed: the fingerprint differs. An exported function that never had a promise: a warning (D15).

## 12. Decisions

The user's words were "no, good to go". D1 answers the question that was asked. D2 to D4 are read as accepted as recommended, because no objection was made.

- **D1. Stage 4 first, on the prototype?** **Decided: no.** Recommended was yes, because it may save building the wrong thing.
- **D2. A separate kind of module, or evidence inside ordinary `def`?** *Recommended: separate.* Mixing them would touch the solver path, Theorem A and 5,594 lines of `TypeCheck.hs`.
- **D3. Lean as a dependency?** *Recommended: yes, optional.* The alternative is our own proof checker, which is a new place for false proofs.
- **D4. Is `map` in version 1?** *Recommended: no.* It comes next if stage 4 goes well.
- **D5. Can a type's constraint be left unproven?** **Decided: yes,** if it stays in the type and is reported. Only the user can drop it.
- **D6. Does `build` accept a module with unproven constraints?** **Decided: only with an explicit flag,** so that nobody ships one by accident. The flag's name is not chosen.
- **D7. With one unproven constraint in a build, can any function in it be `evidence-checked`?** **Decided 2026-12-27: no, for the whole build.** An unproven value can enter a function whose own proof is complete and crash it: `(quot 7 (bad))` stops with `divide by zero` (soundness review, PR-3).
  **To revisit later:** downgrade only the functions an unproven value can reach. This must track which types such a value can enter, through ordinary code and other modules too. A mistake there is a false `evidence-checked`. Moving to it later only strengthens labels, so no program breaks. A reason to do it: the build-wide label proves too coarse to be useful in practice.
- **D8. Does a flagged build test divisors and `impossible` cases at run time?** **Decided 2026-12-27: yes, in flagged builds only.** Without the tests, a divisor of 0 stops with a message that does not name the cause, and a negative divisor goes unnoticed. The tests do not catch other false constraints, such as a false balance rule: the program can still give a wrong answer. The D7 label is the warning for those.
  **To add later:** also test an unproven constraint where it is claimed, when a program can compute it (for example, `0 is not at least 1`). The program then stops at the source, not at a later division. It adds to the D8 tests and does not replace them, because some constraints cannot be computed. The report must say which constraints are tested and which are not.
- **D9. May version 1 count on an `int` with `(decreases m)`?** **Decided 2026-12-27: yes.** Each recursive call needs evidence that the new `m` is at least 0 and smaller than the old one. A flagged build also tests both at run time, and stops with a message as in D8, because false evidence could make the function run forever. Refusing such functions in flagged builds was rejected: one unproven constraint would stop every counting program from building. Tried in the prototype (section 16).
- **D10. Is Lean's result rechecked by a separate program?** **Decided 2026-12-27: yes, always,** before anything is `evidence-checked`. Lean's axiom list can miss a forged proof (soundness review, PR-9). The compiler also writes only a fixed list of Lean forms. Measured with `leanchecker` on Lean 4.37.1: 1.1 to 1.6 s for the loader and payment trial programs, about the same as Lean itself; the forged proof is caught in 0.8 s. Large programs are not measured.
  **To add later:** a second checker that was written independently. `leanchecker` uses Lean's own kernel, so it cannot find a bug in that kernel. Neither checker can find a wrong translation from LLMLL.
- **D11. May a patch that fills a hole also add helper definitions?** **Decided 2026-12-27: yes, in evidence modules only.** All four trial programs needed them (27, 7, 3 and 2 added definitions). Each helper has a new name, is not exported, and is not mentioned by the specification. It may contain a hole. Nothing else in the module may change. The module is `evidence-checked` only when no hole is left. The report lists helpers that nothing uses. For ordinary code, the PATCH-SCOPE-1 rule stands: a patch changes only its own hole.
- **D12. Where is the approval of a specification recorded?** **Decided 2026-12-27: as a fingerprint in a protected file, checked in CI.** The fingerprint covers the types, the rules, the signatures of exported functions, and the full text of every function that these mention, repeatedly (language review, LT-2). `verify` fails when it differs from the approved one, and names what changed. The protection must be real: an agent that pushes with the user's full rights can approve its own change. So agents need a separate account or limited rights, and the file needs the user's review before a merge. On the user's own computer the check is only a warning.
  **To add later:** an approval signed with the user's private key. It can be checked without CI. It fails if an agent can use the key.
- **D13. Are the revised rules tried in the Python prototype before compiler code?** **Decided 2026-12-27: yes** (stage 0.5 of the language review). It passes if all six trial programs are accepted with the same answers as before, and every planted mistake and attack is refused. It stops if a program needs something the rules cannot express. This approves no compiler code and no agent trial.
- **D14. May a strict `def` call a function from an evidence module?** **Decided 2026-12-27: no in version 1.** Only a `def-shell` can. The compiler already refuses such a call today (`callee ... is not body-faithful`), and version 1 keeps that refusal.
  **To add later, in this order,** after the border has been attacked: (1) allow the call when the callee is `evidence-checked`; the strict core then also rests on Lean, the translation and the erasure. (2) Also pass the facts that Lean proved to the solver; a translation mistake could then become a false `verified`.
- **D15. How does the approval cover what an exported function promises?** (R4) **Decided 2026-12-27: the exported result may state its promise,** as `(such-that [r: T] P)`. `P` is then in the signature, so it is in the specification and its fingerprint. Ordinary code gets a plain `T`. The report warns about an exported function whose result has no constraint; the warning does not refuse the module. Rejected: a fingerprint of all the code (every harmless edit would need approval), and a warning alone (the gap stays open).
- **D16. May a definition recurse on evidence?** (R1) **Decided 2026-12-27: yes, but only a definition that returns evidence.** It is erased and never runs, and Lean checks that it ends. A definition that computes data may not: the evidence is gone at run time, so nothing is left to choose a branch, and Lean in general refuses to compute data from the case of a `Prop`. Such a definition recurses on data, or counts on an `int` (D9), and may take evidence as a parameter.
  **To add later, if a real program needs it:** recursion of a data definition on evidence that has only one possible case, such as evidence that a process stops (Lean allows it). It then needs an answer for flagged builds, where unproven evidence could make the program run forever.
- **D17. May a `rule` call itself?** (R2) **Decided 2026-12-27: yes, on a part of its argument,** checked as in L4. Such a rule has no run-time test, so it cannot be used in `if`. A program that needs the test writes a `def` that returns `bool` and proves that it agrees with the rule.
  **To add later:** the compiler builds the test of such a rule, with its proof. The prototype has not tried this.
- **D18. May `_` stand for an argument that Lean works out?** (R3) **Decided 2026-12-27: yes, in evidence only.** The specification and computed values are written in full, so that what a person approves and what runs are both visible. Lean must find one definite value and then checks the full proof; if it finds none, the program is refused with a message in LLMLL's words. `_` is not a hole: it does not make a module `open`.
- **D19. How does a proof use a counting function?** (R5) **Decided 2026-12-27: with a new form `(unfold f arguments)`,** evidence that the call equals the body of `f` with those arguments. It opens one call, once, where the author asks. Lean checks it, and it is erased. Rejected: no form (the result type would have to state every fact in advance), and opening calls automatically (it needs a limit, and proofs could become slow or unpredictable).

## 13. Risks

1. **It may not be better than contracts** (value). Stage 4 decides.
2. **The translation or the erasure is wrong** (soundness). Lean then checks a program that is not the one that runs. Comparing both runs reduces this and does not remove it.
3. **A way to build an opaque value from outside** (soundness). Stage 3 attacks it.
4. **Two ways to write a specification** (use). Agents must choose. The guide should say: evidence for states, order and "who may do what"; contracts for arithmetic on numbers and `bytes`.
5. **Evidence that breaks at each change** (cost). Not measured. Breakage where code relied on the old rule is wanted. Only evidence that breaks although the code is still right is a cost.
6. **The project has other work** (scope). Its roadmap puts correct answers on ordinary programs first, and has open defects there.
7. **Too many `unproven` marks** (use). Agents may choose the mark over the work. Stage 4 should count them.

## 14. Prior art

From three quick searches and general knowledge on 2026-12-26. **Not a literature review;** check it before any claim that this is new.

- **The core is not new.** Idris, Agda, Lean and Rocq have types with evidence. F* also combines them with pre/post conditions and a solver (from memory, not checked).
- **Agents that write proofs are not new:** arXiv 2605.26017 (a Rocq case study), 2605.23772 (agentic proving for program verification), 2602.09464 (AlgoVeri, compares Dafny, Verus and Lean). Bend 2 is also near.
- **Not found:** a direct comparison of evidence types and contracts for programs that agents write. Stage 4 would be one.

## 15. Affected surface

`LLMLL.md` §3.4.2, §3.4.5, §4.4.1, §8, §12. `docs/llmll-ast.schema.json`. `Syntax.hs`, `Parser.hs`, `ParserJSON.hs`, a new translator beside `LeanTranslate.hs`, `CodegenHs.hs`, `Module.hs`, `Checkout.hs`, `PatchApply.hs`, the trust report, `build` and `verify`. `TypeCheck.hs` gets sealed types and stricter rules for `?`, and checks the calls that cross the border. `FixpointEmit.hs` or the verdict code changes for B6.

## 16. What the prototype showed (stage 0.5, 2026-12-27)

A new script with the revised rules, about 590 lines, and its tests. It is a throwaway and not compiler code. Every accepted program also passed the axiom audit, `leanchecker` and the comparison of kinds with Lean.

| Check | Result |
|---|---|
| Six trial programs | All accepted. Every hidden case right in Lean and in strict Haskell (600 each for payments, 603 each for the loader) |
| Eighteen planted mistakes | All refused |
| Attacks from both reviews and new ones | 91 of 91 as wanted: refused, or the same answer on both sides, or stopped with a message in a flagged build |
| Sealed state, patch rule, fingerprint | 27 of 27 as wanted, 10 of them attempts from Haskell to forge or change a state |

**The programs were changed to fit.** Most changes were mechanical (spelling, `nat`, names of laws). Two were by hand: `payments-hand` computed with a `{ }` parameter, which L3 forbids, and `payments-1` had a `def` that returned a condition, now a `rule`.

**Not tested:** LLMLL's own type checker at the border (B4, B6, B9), `checkout`, the JSON form, saved results, text from outside, messages, and programs larger than these. The attacks were written by the author of the prototype, so stage 3 still needs another attacker.

**Five rules were missing. The prototype uses the proposed answers, and the user decided all five as proposed on 2026-12-27.**

- **R1. May a lemma recurse on evidence?** **Decided 2026-12-27 as proposed: D16.** `payments-1` does. L4 speaks of data. *Proposed: yes, for definitions that return evidence only.* They are erased and never run, and Lean checks that they end. A computed function that does it is refused.
- **R2. May a `rule` call itself?** **Decided 2026-12-27 as proposed: D17.** `payments-1` needs it for "all names are different". *Proposed: yes, on a part of its argument. Such a rule has no test, so it cannot be used in `if`.*
- **R3. May `_` stand for an argument that Lean works out?** **Decided 2026-12-27 as proposed: D18.** `payments-1` uses it 27 times. *Proposed: yes, in evidence only.*
- **R4. The fingerprint can miss the real promise (serious).** **Decided 2026-12-27 as proposed: D15.** All six programs export a `step` with the plain result `(State, Out)`. The promise that it obeys the rules is on an internal function. RAN: `step` was changed to ignore every line. It was accepted, and **the fingerprint did not change**. *Proposed: an exported result may be `(such-that [r: T] P)`. The promise is then in the specification, and ordinary code gets a plain `T`.* RAN: the same change is then refused. The report should also warn about an exported function whose result has no constraint.
- **R5. How does a proof use a counting function?** **Decided 2026-12-27 as proposed: D19.** Lean does not compute such a function by `Refl`. *Proposed: a form `(unfold f arguments)`, evidence that the call equals the body.*

The prototype script and its tests are not in this repository.

## Related

- [indexed-types-proposal.md](indexed-types-proposal.md): types indexed by values, checked without written proofs.
- [reflection-proposal.md](reflection-proposal.md): the shelved proposal for proofs about recursive predicates through the solver.

[^spec]: [`LLMLL.md`](../../LLMLL.md) at v0.52.0: §3.1 type table (`int`), §3.4.2 non-goals, §3.4.5 Theorem A. The design documents and `active.md` were read in the working copy at `62a6a2c8`, 2026-12-26.
