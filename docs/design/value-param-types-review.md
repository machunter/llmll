---
name: value-param-types-review
title: "Professor review: types that take values (Rev 1)"
status: "Review of value-param-types-proposal.md Rev 1, 2026-12-20. Standalone; not folded."
date: 2026-12-20
author: professor
consumers: [user, language-team, experiment-lead]
---

# Review: types that take values

**Verdict: do not implement Rev 1.** The surface is a sound idea, and it is a known one. Four rules are wrong or incomplete, and two of these let a false value reach an erased type. The experiment does not show that types are the cause of its result. Ship `POST-CALL-XMOD-1` first, measure named predicates as a third arm, and then decide.

D1 is settled, and this review does not reopen it. It asks whether P1 to P6 achieve D1. As written, they do not.

## Restatement

A refinement alias may take first-order index terms. An elaboration step replaces each use at the top level of a signature with its base type and a conjunct of the `pre` or `post`. A whole-program proof condition then permits erasure, and `build` enforces that condition.

## Context located

1. `LLMLL.md` §3.4.4: W-Closed and `Σ_ref`. The catalog has no `match` and no `let`, but `check` does not enforce it (`ALIAS-WF-1`).
2. `LLMLL.md` §3.4.5: Theorem B quantifies over **every** refinement-typed value in a program, not over some types.
3. `compiler/src/LLMLL/FixpointEmit.hs:10265-10277` (`renameVar`): substitution that does not avoid capture.
4. `FixpointEmit.hs:10323-10397`: the existing fold of parameter and return refinements into the effective contract.
5. `compiler/src/LLMLL/EvidenceKey.hs:56-115`: the key covers a function and its callees. It does not cover its callers.
6. `compiler/app/Main.hs:793-895` (`doBuild`): type check, then code generation. It runs no verifier.
7. `docs/design/contract-call-proposal.md` Rev 2, settled: a `pre` or `post` may name a user function.
8. `docs/roadmap/active.md`: `REFINED-PARAM-UNCHECKED-1`, `NOPOST-BODY-VC-1`, `ALIAS-TUPLE-RET-1`, `PRE-FAIL-EXIT-1`.
9. `experiments/value-types-1/`: `PLAN.md` §13, `findings.md`, both guides, `tools/rule.py`, `tools/weaker.py`, and the 40 programs in `strength/`.

**Probes.** All are in `/Volumes/MindExt/tmp/claude/claude-501/s/280633322235/scratchpad/vpreview/`, called `P/` below. They ran on `llmll-real` 0.49.0. Files in `P/p/x/` and `P/q/x/` are outputs of the prototype `vt.py`.

## Gaps and hazards

### H1. The proof rule does not follow callers (soundness; blocks)

P2 covers "every function that calls one", which is one level. A caller can discharge the condition from its own assumption, and then nobody checks that assumption.

`P/q/launder.llmll` is the witness. `cell` takes `(Upto (- n 1))`. `g [b: bytes i: Nat]` tests `i < n` and calls `cell`, so its call is proved from `Nat`. `h` has no `post` and calls `(g b k)` with any `k`.

- v0.49.0 prints `✅ … SAFE`, exit 0, with no warning. `h` can send -5 through `g` to `cell`.
- `cell` satisfies P1 and `g` satisfies P2. `h` calls no function with such a type, so P2 does not name it.
- P3 does not clearly help. It speaks of a contract that is "assumed and not proved", and `g`'s own parameter type is not named there.
- `REFINED-PARAM-UNCHECKED-1` would add a warning about `h`. A warning is not an error, and P5 covers only failures of P1 to P4.

With an ordinary `pre` on `g` (`P/q/launder2.llmll`), the verifier reports `1 call-pre unchecked: h -> g` and exits 0. There the run-time check of `g` remains, because preconditions are never stripped (`LLMLL.md` §5.3.4). With `Nat` there is no run-time check at all. `PRE-FAIL-EXIT-1` weakens even the first case.

**This also decides a part of D5.** An ordinary refined type in the proof chain must satisfy the same rule from the first release.

`--strict-verified-core` refuses `launder.llmll`, because it examines the whole module. The proposal narrows that gate to "the functions that use these types and what their proofs rest on". That narrowing causes the gap.

### H2. The substitution captures names (soundness; blocks until V2 is corrected)

Section 5 says "`P` binds no names, so nothing is captured". V2 does not require that. v0.49.0 accepts a `match` in a `where` predicate and proves with it (`P/p/matchw.llmll`).

Take `(type (OkIs [n: int]) (where [r: Result[int, string]] (match r ((Success v) (= v n)) ((Error e) true))))` and the function `f [v: int r: (OkIs v)]`. Simultaneous substitution gives `(= v v)`. The condition disappears.

- `P/q/cap-naive.llmll` has that text, and the call `(f 0 (ok 7))` gives `✅ SAFE`, exit 0.
- `P/q/cap-right.llmll` renames the binder, and the same call is refuted, exit 1.

`renameVar` descends into `match` arms with no capture check, so an implementer who reuses it gets this defect. The prototype refuses the declaration, so the experiment could not show it. The existing aliases did not give me a live witness: my three attempts fall back (`P/r/live*.llmll`).

A related case is safe today. A parameter with the name of a constructor, such as `Open`, is a `check` error (`P/p/ctor.llmll`).

**Correction:** V2 must refuse every binder in `P` (`let`, `match`, lambda, quantifier). Alternatively, the rule must require capture-avoiding substitution. Refusal is smaller, and it agrees with `Σ_ref`.

### H3. Two statements of scope contradict each other (soundness; blocks)

Section 5 applies the rules to "a module that uses a type with values". It ends with "A module that uses no such type builds as today". P2 says "every function that calls one".

An importer can call such a function and write no such type. `P/q/x/imp.llmll` does this: `(lib.cell 9 k)` from a function with no `post`. `verify` exits 0 with `call-pre unchecked`. Under the second sentence, `build` does not examine the importer, and erasure is unsound.

The unit must be the **program**, which is the whole import closure. P6 must also name each route to generated code: `build`, `build-json`, `run`, `replay`, `--emit-only` and the Haskell package. P4 must name exported functions that handwritten Haskell can call.

### H4. Order does have an effect (soundness of the specification text; complicates)

V5 says that order has no effect, "because the rewrite gives one conjunction". This is false since `CLAUSE-WELLDEF-1`. A conjunct must be defined under the conjuncts before it.

- `P/p/order2.llmll` has `i: (Upto …)` before `b: (Starts i n)`. It verifies.
- `P/p/order3.llmll` exchanges the two parameters. It is `ill-defined`, exit 1: `(bytes-get b i)` comes before the bound on `i`.

The result is a false rejection and not a false proof. It still breaks V5 and the statement that an argument adds no definedness obligation. It also depends on where an authored `pre` is joined (`P/p/order1.llmll`).

**Correction:** for v1, refuse a partial operation in `P`. That covers `bytes-get`, `/`, `mod` and similar operations. Otherwise, specify a dependency order.

### H5. The example `Conn` does not work under the stated rewrite (spec-drift; complicates)

Section 3 says that the rewrite "must keep a named type". Section 5 replaces the return type by the base `B`, and section 4 declares `Conn` over the unnamed `(int, St)`. `P/p/conn.llmll` applies the written rule: the caller `go` falls back, `post-unassumed:app:op`. Under P2 and P5 that is a build error on a correct program. Fix `ALIAS-TUPLE-RET-1` first, or require a named base.

### H6. "For the verifier only" is too narrow (soundness of records; complicates)

The evidence key, trust report, module export, `checkout`, obligation report and `llmll test` all read the contract. Each must read the rewritten one. The rewrite must therefore be one elaboration of the declaration, with a mark on each generated conjunct. Code generation removes only marked conjuncts.

P6 has a related gap. A record is for one function, and H1 is a property of callers. Current records for `cell` and `g` do not show that `h` is proved. `build` must check a record for **each** function in scope, and it must treat a missing record and an unchecked edge as a failure.

### H7. The evidence does not support "the stated rule stays stronger with types" (scope; blocks the claim)

I ran `tools/rule.py` again on the 40 programs. The published counts are correct: closed 0 of 20 against 7 of 20, and closed or tied 1 of 20 against 15 of 20. The tallies of `wrong-distance.json` are also correct. The interpretation has five defects.

**(a) Tied is not stronger than loose in the sense that matters.** `(Size f x)` with `x >= 0` and `size = f + 2 + x` accepts a pair `(f, size)` exactly when `size >= f + 2`. The extra parameter is an existential variable that the caller chooses. `P/project.py` computes the accepted distances for each function:

| R1 programs | Accepted `size - f`, for some values of the other parameters |
|---|---|
| Contracts, 9 of 10 (8 loose, 1 tied) | every value from 2 up |
| Contracts, 1 of 10 (run 6) | every value from 1 up |
| Types, 3 loose | every value from 2 up |
| Types, 5 of the 7 tied | every value from 2 up |
| Types, run 10, tied | every value from **1** up, which is weaker than the loose ones |
| Types, run 8, tied | 2, 3 and 4; the 3 is wrong |

So R1 shows one improved program of 10, and not seven. The closed-or-tied p value does not measure a smaller set of accepted inputs. A tied rule has one real use: it finds a changed distance when the extra value does not change too. That is what `wrong_distance.py` tests.

**(b) The closed result is from one task, and repeated code gave most of it.** All 7 closed programs are H3. `findings.md` records that 5 of them made a second copy of the scan. The purpose is fewer copies. Run 9 of H3 is closed because it redefines a row to include a newline. Its type says "width", and the value is no longer the width.

**(c) The other shared rule became weaker equally often.** In H3, `n = (bytes-length b)` became an upper bound, such as `n <= (bytes-length b)`, in 5 of 10 contracts programs (runs 1, 2, 4, 9, 10). It did so in 5 of 10 types programs (runs 1, 3, 4, 5, 7). `strength/weaker.json` already contains this, and neither document reports it. Many of these changes are probably correct for a part of a buffer. The same can be true of the distance rule.

**(d) The treatment is more than types.** The types arm starts with a name (`Stride`), a comment that defines it, one definition, and a guide that shows a type with two values. The contracts arm starts with an unnamed formula in 12 functions and no such example. The cause can be the name, the single definition, the comment or the pattern. A named predicate has the first three and needs no new type.

**(e) A weaker `pre` is not a weaker function specification.** With the same `post`, a function with a weaker `pre` satisfies a *stronger* specification (Liskov and Wing 1994). The shared scan is correct for every distance from `w + 1` up, and it is proved so. What is lost is the detection of a wrong caller. That loss is real, but "loose" is a design judgement and not a defect. The operator's own H3 solutions are loose in both arms.

**What is supported:** on one task, one model and 10 pairs, the types arm kept bounded distances more often (7 against 0). Seven of 10 contracts programs loosened most or all functions, and no types program did. This is a good reason for a better experiment. It does not justify syntax, a schema change and a new build rule.

The other measures show no benefit: the pass rate and the share of mistakes found were equal, and reviews used 32% more tokens. Section 9 says that step 2 stops for "no benefit to the agents". The strength question was added after that result.

### H8. The comparison with a helper function is not fair (ergonomic; complicates)

Section 2 says that with a helper "each function must still remember to call it". The same is true of a type. A parameter written `stride: int` has no rule, and nothing reports it. Both forms have one definition, and both have one use in each function. The type puts the use beside the parameter and also covers a `post` with less text. That is a smaller advantage than the proposal states.

### H9. The remaining points (ergonomic and scope; they do not block)

- **Generated tests.** V4 refuses a value type on a `for-all` binder. Say how `llmll test` then makes valid samples.
- **A false rule can still be proved.** A cycle in V5 or an empty type can make a `pre` impossible. Under erasure this is safe, but P1 should require the vacuity check to pass.
- **V3 and `bytes`.** State that an argument has the type of its type parameter after aliases are expanded.

### What I attacked and could not break

- **Partial correctness.** A lazy target would make this argument false (Vazou et al., ICFP 2014). LLMLL forces each argument, binding, pair component and payload before use. I examined the generated code for seven positions (`P/r/gen/src/Lib.hs`, `a1` to `a7`). The claim holds for them.
- **The product.** `P/q/grid.llmll` verifies with `(Grid rows cols)`, and the version with exchanged indices is refuted.
- **`check`, `build` and `verify`.** The statement about 50 and a type of 0 to 9 is correct (`P/r/small.llmll`; `build` was run with `--emit-only`).

## Claims in the proposal that are wrong

| Place | Claim | Finding |
|---|---|---|
| §5 | "`P` binds no names, so nothing is captured" | False; `match` is accepted (H2) |
| V5 | "order has no effect" | False; it changes the verdict (H4) |
| V3 | An argument "adds no definedness obligation" | True of the argument alone; its use in `P` can add one (H4) |
| §5 | "P1 to P6 enforce" the condition of Theorem B | False (H1, H3) |
| §5 | A return type becomes `B` | Contradicts §3 and breaks `Conn` (H5) |
| §2 | "The stated rule stays stronger with types" | Not supported in this general form (H7) |
| §2 | A helper must be remembered, unlike a type | Not a difference (H8) |

## Section 16: the check for a weaker contract

The check is useful as a **list of changed rules**, not as an alarm for weakness. Three corrections are necessary.

1. **The two directions are different.** A caller breaks when a `pre` becomes stronger or a `post` becomes weaker. A weaker `pre` breaks no caller. "In the same way" is therefore wrong. Report a weaker `post` first, and a weaker `pre` as "this function now accepts more".
2. **It cannot separate good from bad here.** It reports 19 of the 20 types programs, which include 6 of the 7 closed ones. The task requires a changed rule. Its value is one line for each changed rule, which a reader can compare with the final message. Only 9 of 19 contracts agents disclosed the change.
3. **It must cover the other rules.** In H3 it also finds the change to `n` (H7c). That is a benefit that the proposal does not state.

| Option | One definition | Less text | Finds a changed rule | New trusted parts |
|---|---|---|---|---|
| Nothing | No | No | No | None |
| Named predicate (`POST-CALL-XMOD-1`) | Yes | Yes, for long rules | No; the diff is in one place | Settled already |
| The check | No | No | Yes | None; it is a report |
| Value types | Yes | Yes, most | No; the diff is in one place | Elaboration, whole-program gate, build and solver |

Today a named predicate in a `pre` falls back, `Refused by: app:stride?` (`P/r/b12.llmll`). The experiment could not include it. It is the missing control.

## The unlimited extra value in R1

Two small measures address this. Neither needs a new proof rule.

1. **Use an enum for a variant.** V1 already permits it. With `(type Fmt (| Old) (| New))`, `Size` takes `[f: int k: Fmt]`, and its predicate gives `f + 2` for `Old` and `f + 4` for `New`. No third distance exists. v0.49.0 proves this form and refutes a call with `f + 3` (`P/r/enum.llmll`). The guide should say: *an integer measures a quantity; an enum selects a format*.
2. **Report a new free index.** A free index is an `int` parameter that type arguments use, that the body only passes on, and that has no constant limits. I tested a sketch on the 20 types programs (`P/freeidx.py`). A report of all free indexes is useless, because `n` and `w` also match. A report of those that the change **added** finds 6 of the 7 tied R1 programs, and the tied H3 program. It misses run 8, which accepts 2 to 4. It also reports one closed program (H3 run 4, `s`) and one loose one (H3 run 7, `e`).

Put the first measure in the guide. Add the second to the report of section 16, as a note. Do not make it an error, because `(Upto n)` with a free `n` is normal.

## Literature (section 15)

Checked on the web on 2026-12-20. "Abstract" means that I read an abstract or a summary, and not the paper.

| Work | Status | What it says here |
|---|---|---|
| Xi and Pfenning, *Dependent Types in Practical Programming*, POPL 1999, pp. 214-227 | Citation correct; abstract | Type checking of annotated programs reduces to constraints in an index domain. This is the closest ancestor. |
| Xi, *Dependent ML*, JFP 2007 | Add; record only | The journal account. |
| [Liquid Haskell specifications](https://ucsd-progsys.github.io/liquidhaskell/specifications) | Add; page read | Type aliases take **value parameters**, written in uppercase. `predicate` aliases are deprecated in favour of `inline`. |
| Vazou et al., *Refinement Types for Haskell*, ICFP 2014 | Add to §5; abstract | The usual conditions are unsound under lazy evaluation. LLMLL avoids this by strict evaluation, and §5 should say so. |
| Swamy et al., *Dependent Types and Multi-Monadic Effects in F\**, POPL 2016 | Add; abstract | Refinements `x:t{φ}` with SMT. I did not confirm the statement about earlier arguments in the paper. |
| Liskov and Wing, TOPLAS 16(6), 1994 | Add; summaries | The direction rule for `pre` and `post` (H7e). |
| Godlin and Strichman, *Regression Verification*, DAC 2009, pp. 466-471 | Add; abstract | Equivalence of two close versions. It compares code and not contracts. |
| [Lahiri et al., *Differential Assertion Checking*](https://www.microsoft.com/en-us/research/publication/differential-assertion-checking/), 2013 | Add; abstract | Checks one version relative to another. This is the nearest basis for section 16. |
| [Lam, Dietrich and Pearce, *Putting the Semantics into Semantic Versioning*](https://arxiv.org/abs/2008.07069), 2020 | Add; abstract | Contracts as input to a compatibility calculator. Section 16 is an instance. |
| [Estler et al., *Contracts in Practice*](https://arxiv.org/abs/1211.4775), FM 2014 | Add; abstract | Contracts are "quite stable compared to implementations". Rule changes may be rare in practice. |
| [CLEVER](https://arxiv.org/abs/2505.13938) | Add; search summary | Requires a proof that a generated specification equals a hidden one. A better measure than tied or loose. |
| [Tan, arXiv:2605.30914](https://arxiv.org/abs/2605.30914), 2026 | Add; abstract | Trained models exploit weak Dafny specifications. This is related and not the same effect. |

**The main correction:** the closest *surface* is the Liquid Haskell type alias with value parameters. "Dependent ML" credits the idea to the wrong level, because `(Upto n)` here is an alias and not an indexed type. The proposal says this itself: type equality does not change.

I found no published study of agents that loosen a shared precondition during maintenance.

## Recommendation

**D6: neither now. Use the settled named predicates first, then decide on types with a three-arm test.** In order:

1. Ship `POST-CALL-XMOD-1`. It gives one name and one definition, it is settled, and it adds no solver symbol.
2. Build the section 16 check as a small report, with the corrected directions and the free-index note. It is useful in each outcome. Do not make it a gate.
3. Run R1 and H3 again with a third arm: named predicates, with the same names, comments and an equal guide. Measure the accepted set, as in `P/project.py`, for **each** shared rule. Add one task where the rule must not change. Add one task where a loose `pre` is correct.
4. Build value types if they give a smaller accepted set than named predicates, without more copies. If not, they remain a notation, and the user can still choose them for the shorter text.

If the user wants the types now for their notation, that is a legitimate choice. The design is then correct with these changes, and not before:

- **Scope is the program.** If any function in the import closure has such a type, every function in the closure passes the `--strict-verified-core` conditions. No call is unchecked. A missing record is a failure. This replaces P1 to P3 with one rule, and it closes H1 and H3.
- A narrower scope is possible later. It must include every caller of a function whose proof assumes a `pre` or a refined parameter, repeated until nothing is added.
- `P` has no binder and no partial operation (H2, H4).
- The rewrite is one marked elaboration with a named base type (H5, H6).
- `NOPOST-BODY-VC-1` and `REFINED-PARAM-UNCHECKED-1` ship first. The proposal already requires this.

The cost of the wider scope is real. Every function in such a program must be proved, so programs with lambdas or fallbacks cannot use these types. Measure it on the Advent of Code programs before a commitment.

**D2: yes,** top level only, with the two limits on `P` above.

**D4: yes,** `POST-CALL-XMOD-1` stays first. The reason is stronger than the one in the proposal: it is also the missing control of the experiment.

**D5: split it.** In a program that uses value types, ordinary refined types must satisfy the proof rule **from the first release** (H1). For other programs, make it a separate later change with its own measurement.

## Open questions for the language-team

1. Give the scope rule as an inductive definition over the call graph, and show that `launder`, `launder2` and `imp` are refused.
2. State which operations `P` may apply. If a partial operation stays, give the order of the conjuncts.

## Limits of this review

- I did not run a built program with erased types, because no compiler does that. The H1 and H3 witnesses show accepted verdicts and a missing rule, and not an observed crash.
- I did not repeat the measurements of section 6, the agent runs, the review experiment or the 676 changed programs. I checked the totals of the last from its saved file.
- I took the count of copied scans and the disclosure counts from `findings.md`.
- A seven-function probe (`P/r/lazy.llmll`) made `llmll-real verify` use more than 1 GB and run for more than 90 seconds, and I stopped it. I did not look for the cause. Its type is empty and its function does not end. It may deserve a row.
