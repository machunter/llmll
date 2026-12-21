---
name: indexed-types-review
title: "Professor review: indexed types (Rev 0)"
status: "Review of indexed-types-proposal.md Rev 0, 2026-12-20. Standalone. Findings folded into Rev 1."
date: 2026-12-20
author: professor
consumers: [user, language-team, compiler-engineer]
---

# Review: indexed types

**Verdict: the direction is workable, and Rev 0 is not ready to implement.** Section 7 is a large improvement, and it needs three corrections. S5 closes fewer paths than the checker has. I2 brings back the capture defect H2. The claim that GHC finds a missing branch is wrong.

**The order should change.** The user's own example is append with a computed size. Rev 0 puts it last, behind the largest change to the type checker and the feature with the least demand. Do sizes first.

The two settled decisions are not reopened: conditions are proved at compile time and then erased, and the direction is indexed types.

## Restatement

Two index mechanisms share one surface. A finite-sort index on a sum type is checked by unification with local refinement, and it lowers to a GADT. An integer index on a refinement alias is elaborated to a `pre` or `post`, with index variables replaced by measures. A least-fixpoint rule over the call graph then permits erasure.

## Context located

1. `compiler/src/LLMLL/TypeCheck.hs:3284-3290` (`checkExpr`): only a hole receives an expected type.
2. `TypeCheck.hs:5055-5180` (`structuralUnify`), `:5201-5240` (`compatibleWith`): where placeholders are accepted.
3. `TypeCheck.hs:4175` (`applySubst`): one step only. It does not follow a chain of variables.
4. `TypeCheck.hs`, `expandAlias` and `checkExhaustive` (`:4039`): a sum is compared by its constructor names; only the outer constructor is examined.
5. `compiler/src/LLMLL/CodegenHs.hs:2855-2882`: the catch-all branch, and no `-Wall` or `-Werror`.
6. `CodegenHs.hs:2427-2457`: `deriving (Eq, Show)` on each sum.
7. `compiler/src/LLMLL/TrustReport.hs:1396-1450`: `uncheckedCallPres` and `implicitParamPre`, the v0.50.0 definition of an implicit precondition.
8. `docs/design/finding-arg-position-false-safe.md`: an earlier false `SAFE` with the same cause as open question 2.
9. `docs/design/contract-call-proposal.md` §4: a settled rule for a call in a clause.
10. `docs/roadmap/active.md`: `NOPOST-BODY-VC-1` (marker DECIDE), `LIST-PARAM-LEAF-1`, `MATCH-PAT-TYPE-1`, `GENERIC-TYPES-1` (parked).

**Probes** are in `/Volumes/MindExt/tmp/claude/claude-501/s/280633322235/scratchpad/ixreview/`, called `X/` below. They ran on v0.49.0. Statements about v0.50.0 come from its source only.

## Gaps and hazards

### J1. The proof rule accepts a wrong program: refined payloads (soundness; blocks stage 4)

`f` "assumes something" if "a parameter has a refined type such as `Nat`". The verifier also assumes the refinement of a *payload*. The text does not say so.

`X/a5_resparam.llmll` is the witness:

```lisp
(def-shell use [n: int r: Result[Nat,string]] -> int
  (post true)
  (match r ((Success i) (if (< i n) (cell n i) 0)) ((Error e) 0)))
(def-shell h [n: int k: int] -> int (use n (ok k)))
```

- The type of `r` is `Result`, which is not a refined type. So `use` has no assumption, and it is not in `Need`.
- The call to `cell` is proved from the payload type. B1 to B4 hold.
- `h` can pass -5 through `use` to `cell`. v0.49.0 prints `✅ SAFE`, exit 0, with no warning.
- A user sum does the same (`X/e1_adt.llmll`), also through a second function (`X/e10_passthru.llmll`).

Payloads inside a list, pair, `Result`, second sum, call result or function result all fall back (`X/e2` to `X/e7`). I found no witness there.

**Correction.** Define "assumes" as the compiler already does in v0.50.0: an explicit `pre`, or a non-empty `implicitParamPre`. Use that function, and do not write a second definition. Apply the same definition to "refined return type" in `Rely`.

### J2. The argument in section 7 has a gap: a post holds only if its own call was correct (soundness of the argument; blocks the text)

"The posts hold by B2" is not sufficient. A proved `post` holds for a call whose `pre` holds. B1 checks only calls to members of `Need`.

In `X/e9_postassume.llmll`, `g [i]` has `(pre (>= i 0))` and `(post (>= result 0))`. `f` calls `(g -5)` and passes the result to `cell`. `g` calls no member of `Need`, so it is in `Rely` only. B1 says nothing about `(g -5)`, B2 holds, and the call to `cell` is proved from a false fact.

Today `verify` refutes `f` for another reason, the `pre` of `g`. So this is a defect of the rule as written, and not a wrong verdict. An implementer who builds the gate from B1 to B4 alone gets the defect.

**Correction.** Replace B1 with this: *in each function whose proof the rule requires, every call is proved, and not only a call to a member of `Need`.* Each caller of a member of `Need` and each member of `Rely` is such a function.

Then use induction on the steps of a finite run, with this invariant: each call to a member of `Need`, and each call whose `post` a required proof uses, satisfied its condition. A member of `Rely` outside `Need` can be called wrongly from elsewhere. Nothing uses that result as a fact.

### J3. Calls outside a function body (soundness; complicates)

B1 says "from any function". Three places are not clearly included.

- **A call in a `pre` or `post`.** It runs as a run-time assertion. In `X/a6_prepos.llmll`, both clauses call `cell` with unchecked arguments. The functions fall back, so B1 refuses them today. But the `call-pre unchecked` list does not name the calls. The settled `contract-call-proposal.md` will make such functions provable, with a `wd` obligation. B1 must name that obligation.
- **The `:init` expression of `def-main`.** `(cell 3 9)` there is listed as `def-main -> cell` (`X/e11_init.llmll`). B3 covers a *slot* that is a member, and not an expression that calls one.
- **A call in a lambda inside a proved function.** `use` in `X/a7_lambda.llmll` is body-faithful, and its call is unchecked. B1 refuses it only if the gate reads call edges and not the body-faithful status.

**Correction.** State B1 over *call edges*, with clauses, measures, lambdas and `def-main` expressions as sources.

### What I attacked in section 7 and could not break

| Attack | Result |
|---|---|
| The three earlier witnesses | Refused by the rule. `h` has no body proof, or its call is refuted when it has one (`X/i1_launder_no`, `X/i1_launder_yes`). `imp` is in the program, and its call is unchecked |
| Mutual recursion with one unproved member (`X/a9_mutual`) | Refused: the unproved function calls a member of `Need` |
| A callee that does not end, with `(post false)` (`X/a8_loop`) | Accepted, and safe. The generated code forces the `let` first, so `cell` is never reached |
| A function parameter that returns `Nat` (`X/a11`) | The verifier does not assume it; refuted |
| A call result with a refined payload (`X/a12`) | Not assumed without a proof; refuted |
| Pair components, map values (`X/a10`) | Not assumed; refuted |
| A Haskell import that returns `Nat` or `bytes[n]` (`X/e12`, `X/e13`) | Refused by `check` |
| Generic functions (`X/g15_concatgen`) | Each instance is proved. `Need` must range over instances |
| `(trust ...)` | Excluded by B2 |

"The first such call" is a valid choice. Runs are finite up to that call, and evaluation is strict. Order the calls by their start.

### J4. S5 closes one placeholder of five (soundness of state types; blocks stage 2)

S5 says that `?` does not satisfy a state type, and it cites the `map[k,bool]` rule. That rule tests `isBareWildcard`, which matches `?` and `?$n` only. These programs also pass a closed connection, or an unknown value, to `send`:

| Placeholder | Witness | `check` |
|---|---|---|
| `TCustom "_"`, an untyped parameter | `X/b1_untyped`: `(def-shell bad [c] -> int (send c))` | OK, no warning |
| The same in a lambda: `(fn [c] (send c))` | `X/b2_lamuntyped` | OK, no warning |
| `TVar "Foo0"`, from a pattern that does not fit its value | `X/b6_patguess` | OK, no warning |
| `TVar "zork"`, an unbound name | `X/b7_unbound` | OK, one warning |
| A builtin's variable that stays after a lost substitution | `h5`, `h10`; `X/b16_ctorpay` into a constructor | OK, no warning |

Other witnesses for paths that S5 does name are `X/b4`, `X/b12`, `X/b13` and `X/b17`. The last group in the table has a specific cause. `unwrap-or` binds `a` to a second variable, and then that variable to `Shut`. `applySubst` follows one step, so the known type `Shut` is lost. A rule that only refuses the placeholder gives a poor message for this program. Apply the complete substitution first.

**Correction.** State S5 as a positive rule: *where the expected type contains a state type, the actual type, after full substitution, contains no placeholder of any kind.* Named holes are the only exception. Apply the rule in both directions, so that a state value does not enter an untyped parameter. `MATCH-PAT-TYPE-1` is a prerequisite.

`(impossible)` also needs care. If it has every type through `?`, S5 refuses it in a function that returns `(Conn Open)`. Give it a separate bottom type, which is the identity where branches join.

### J5. I2 captures names in the author's clauses (soundness; blocks stage 4)

Section 8 answers H2 with "no binder in a predicate". That covers the type's own predicate. I2 also replaces an index variable inside an authored `pre`, `post` or `decreases`, and those may contain `match` binders.

Take `f [a: (Str x) r: Result[string,string]]` with this `pre`: `(match r ((Success a) (= (string-length a) x)) ((Error e) true))`. Replacing `x` by `(string-length a)` puts it under the binder `a`. The condition becomes `len a = len a`.

- `X/f1_cap_naive.llmll` has that text. The call `(f "x" (ok "yz"))` gives `✅ SAFE`.
- `X/f1_cap_right.llmll` renames the binder. The same call is refuted.

`renameVar` in `FixpointEmit.hs` does not avoid capture. **Correction:** require capture-avoiding substitution, or refuse a binder with the name of a parameter that fixes an index. The second is smaller.

### J6. GHC does not report a missing branch (soundness claim; blocks the text of section 3)

Section 3 says that a branch dropped by mistake "is a GHC error in most cases, and not a silent crash". This is false for two reasons.

- GHC reports an incomplete match as a *warning*, and the generated project sets no `-Wall` and no `-Werror`.
- The emitter adds `_ -> error "non-exhaustive match"` to a match on a sum, so no warning could occur.

`X/ghc/G2.hs` has `drop1 :: Conn k -> Integer` with only the open branch. It compiles. `X/ghc/G9.hs` calls it with `ClosedConn` and stops at run time.

GHC does find a *wrong type* (`h4`), and it warns about a written branch that is inaccessible (`G5.hs`). So the second check is real for J4 and absent for S6. To get it for S6, omit the catch-all and compile with `-Werror=incomplete-patterns` for matches on a state type.

### J7. A state index disappears in the current type representation (scope; complicates stage 2)

`expandAlias` replaces a named sum by its constructor list, and `compatibleWith` compares only constructor names. `(Conn Open)` and `(Conn Closed)` have the same list. So S4 fails unless the index is in a new, nominal type form that is not expanded. `TCustom` and `TSumType` occur on about 370 lines in 19 modules, of which 149 are in `TypeCheck.hs`. `TParam` is the right precedent: a new constructor that fails closed.

**S8 is smaller than it looks.** `checkExpr` needs arms for `let`, `if` and `match`. `HOLE-BRANCH-TYPE-1` needs the same path, so do it in stage 0 for holes, with no change to errors.

**S7 is sound and decidable** under S1 and S2. Each equation is *variable = constant* or *constant = constant*, so it is a substitution or a contradiction. No equation between two variables occurs. Rev 0 omits four side conditions:

1. The type of the matched value is fully known before the match.
2. A match with no expected type has the same result type in each branch, and that type does not contain `k`. Edge case: `(let [[x (match r ...)]] ...)`.
3. The substitution covers the expected type, the names in scope and the saved scope of a hole.
4. The regular-recursion rule of §3.5 does not apply to a state index. Otherwise a recursive call at another state is refused.

Conditions 1 and 2 follow GHC's documented rule: the scrutinee, the whole `case`, and the free variables of its branches must have rigid types.

**S6 must be limited to flat matches.** `checkExhaustive` examines only the outer constructor. `X/c1_nested` omits `(Success (ClosedConn))` and `X/c2_pair` omits three pair cases, and `check` accepts both. The verifier falls back on both today. If S6 adds "cannot happen" there, a possible branch becomes a false assumption. So refuse a nested state pattern in v1, or write a complete coverage check.

### J8. GADT output: possible, with changes that section 3 does not list (scope; complicates)

| Point | Result (`X/ghc/`) |
|---|---|
| `deriving (Eq, Show)`, as emitted today | GHC error (`G1.hs`). Standalone deriving works (`G2.hs`) |
| `AnyConn` and other sums that hold a state type | Ordinary deriving works |
| Strict `case ... of { !x -> ... }`, joins, generic calls | Work (`G3`, `G7`, `G8`, `G10`) |
| A function with no signature that matches on `k` | GHC error (`G4.hs`). The emitted function must have a signature |
| A type named `Open` beside the constructor `Open` | Works if the emitter always writes `'Open` |
| `Ord` | Not derived today; not needed |

I did not test the property evaluator, the Show replacement for renamed constructors, or a program of several modules.

### J9. The index language refuses the usual signatures (ergonomic; complicates stage 4)

**(a) `head` and `tail`.** `tail [a: (Vec (+ n 1))] -> (Vec n)` is the standard example in Idris. Under I1, `n` is not fixed, because it does not stand alone. The design gives an error on it. The author must write `[a: (Vec n)]`, a `pre` and `(Vec (- n 1))`.

Allowing it needs care. Solving `n = length - 1` gives `n = -1` for an empty list, and `head` would accept it. So an index variable needs a *natural number* sort, as in Dependent ML, where `nat = {a : int | a ≥ 0}`. The rewrite then adds `(>= (- (list-length a) 1) 0)`. Section 9, item 9 shows the same omission.

**(b) No element type.** `(Vec n)` is fixed to `list[int]`. Each element type needs its own declaration, and a polymorphic append or map cannot use it. `GENERIC-TYPES-1` is parked. Section 11 does not say this. The contract form already works for generic append (`X/g15_concatgen`).

**(c) No unknown size.** `filter` returns a list of *some* smaller size. The author must use a `post`. The DML article says that existential types are "indispensable in practice", and it uses `filter` as the example. Add this to section 11.

### J10. What fails first in real programs with sizes (ergonomic; complicates stage 4)

Computed-size append is covered, in the sense that its rewritten form is proved. Under this design a fallback is a build error, so the fragment decides what is usable.

| Program | v0.49.0 |
|---|---|
| append, replicate, zip with equal sizes, `list-map`, `list-filter` bound, literals | Proved (`d2`, `d4`, `g7`, `g11`, `g12`) |
| A size through a `let` of a call, through `first`, through an `if` argument | Proved (`g1`, `g2`, `g4`) |
| **append that returns `b` unchanged**, the natural text | Falls back (`g14`) |
| **tail that returns `t`** from the match | Falls back (`g13`) |
| **`(let [[c (app p q)]] c)`** | Falls back, `Refused by: let` (`g5`) |
| **`(let [[q p]] (need3 q))`**, a second name for a parameter | Falls back (`g16`) |
| An `if` that returns a parameter | Falls back (`g6`) |
| `split`, which returns a pair of lists | Falls back (`d5`), and Z4 excludes its sizes |
| `list-fold` that builds a list | Falls back (`g10`) |
| A size through `(ok list)` and `match` | **Solver error**: list and int sorts are confused (`g3`) |
| `(let [[(pair l k) ...]] ...)` with a list | No verdict; I stopped it after more than 70 seconds (`g8`) |

`LIST-PARAM-LEAF-1` is named, but it covers only a returned *parameter*. A returned `let` name, a returned payload and a second name are different shapes. **Make "a list name at any leaf or binding" one prerequisite for stage 4**, and file the last two rows.

`NOPOST-BODY-VC-1` is also a hard prerequisite, and its marker is DECIDE. Section 7 says that `part1` "needs no `post`". Today a function with no `post` has no body proof, so B1 refuses it.

### J11. `(impossible)` is sound and useful, and it exists today in a limited form (ergonomic; does not block)

A function `(def-shell absurd-int [] -> int (pre false) (post true) 0)` has the same meaning at one type. In `X/c5_absurdok.llmll`, the `Error` branch calls it and the function is proved. Without the list condition it is refuted (`X/c4_absurd.llmll`). The built program stops at the `pre`.

So the new node adds a result of any type, one name and a clear message. That is sufficient reason for a small stage. Four rules are missing: refuse it in a clause; give it the bottom type (J4); define it in the property evaluator; and say that a function with no `post` needs `NOPOST-BODY-VC-1` first. Say also that its proof can rest on an assumed `pre` that a caller broke, and that the run-time stop covers this.

## Open question 1

**The rule in section 7 is not complete as written.** J1 is a program that B1 to B4 accept and that breaks a condition. With the corrections in J1, J2 and J3, I found no other.

## Open question 2

**No, not silently.** This project has already released this defect. The type checker let a `bytes[32]` pass as `bytes[64]` through `?`, and the verifier asserted the length from the declaration. The result was a false `verified` (`finding-arg-position-false-safe.md`). The final repair was not a better rule for `?`. It was to make the fact *earned* at each position.

A removed branch is the same kind of fact. Under erasure it also becomes an assumption of `Need` that no rule follows. Use this policy:

1. **Where the value is a parameter or a result with a state type,** the index becomes a marked conjunct of the `pre` or `post`: "the constructor is one of these". The solver proves it at each call. The removed branch is then an ordinary obligation.
2. **Where the value comes from a list, a pair or a payload,** no solver fact exists. There the verifier may assume it, under J4 and the flat-match limit of J7. The trust report lists `type-index`. A size condition whose proof uses such an assumption is not accepted until this channel has its own adversary pass.
3. **The generated program keeps a stop with a message** in the removed branch, unless GHC checks coverage as an error.

A cost of item 1: a caller that passes an `if` of two constructors falls back today (`X/i3_statepre.llmll`). With S5 that caller is usually a type error first.

## Claims in the proposal that are wrong or need a limit

| Place | Claim | Finding |
|---|---|---|
| §3, generated code | A missing branch is "a GHC error in most cases" | False (J6) |
| §3, S5 | It closes `h5` and `h10`, and `map[k,bool]` already has such a rule | That rule does not match their placeholder (J4) |
| §7 | "The posts hold by B2" | Only for a call whose `pre` held (J2) |
| §7, costs | `part1` "needs no `post`" | Only after `NOPOST-BODY-VC-1`, which is not decided (J10) |
| §8, H2 | No binder in a predicate, so no capture | I2 substitutes into authored clauses (J5) |
| §8, H1 | `Need` is closed under callers that assume something | Not for a refined payload (J1) |
| §3.4.2 in §2 | Non-goal 1 stays | Correct for states |
| §2 | "12 programs pass a closed connection, or an unknown value" | 12 *try* to; `check` refuses 7 of them. Say so in the table |
| §2 | 6 of 922 `pre` lines name a constructor | I found 3 in a one-line search, all in `netpbm-swarm/lex.llmll`. Those 3 allow every constructor. They limit a payload and not a state |

The last row makes the demand weaker than the proposal says. The strict-gate counts (0 of 36; 24 cores; five programs with unchecked calls) agree with the saved file.

## Does it achieve the user's purpose?

| Purpose | Rev 0 |
|---|---|
| Checked signatures | Yes, for both forms after the corrections |
| Computed sizes | Yes for `int` lists, strings and bytes; not for a generic element type |
| No impossible branches | Yes for states. For sizes the branch stays, as `(impossible)` |
| Holes that guide | Mostly from stage 0. A state adds an exact goal in each branch. A size adds a condition and not a smaller set of constructors |

It will not feel like Idris in one respect: the author cannot define a new indexed family such as `Vect`. X2 accepts this, and the user should know it.

**A smaller design gives most of this.** Stage 0, `(impossible)` and size types give the append example, checked signatures and readable holes. They need no GADT, no new equality of types and no new trusted assumption. State types add facts that stay with a value in a list. No program in the repository needs that today.

## Recommendation

**X1: sizes first.** In this order:

1. **Stage 0:** the three hole rows, with the S8 path for holes only.
2. **Stage 1:** `(impossible)`, after a decision on `NOPOST-BODY-VC-1`.
3. **Stage 2, the agent test with prototypes.** Rev 0 already says that a wrapper and GHC are sufficient. Use four arms: today, named predicates, sizes and states. Include one task that stores states in a list.
4. **Stage 3: size types,** with J1, J2, J3, J5 and the list-leaf prerequisite. Release the whole-program strict gate only as a fallback, because 0 of 36 programs pass it.
5. **Stage 4: state types,** only if their arm shows a benefit that sizes and `(impossible)` do not.

The reasons are these. The user's example is a size. 97% of the conditions are numeric. The demand for states is close to zero. States need the largest change and a new trusted assumption. The argument for states first is that they need no solver rule. J4 and J7 show that the cost moved into the checker.

One caution: programs written without state types cannot show the full demand for them. This is why the test in step 3 includes them, at prototype cost.

**X2: yes.** Excluding a user-written `Vect` keeps equality of types free of arithmetic. Add the limits of J9 to section 11, and add a natural-number sort for index variables before release.

**X3: yes, after Rev 1.** Keep one document. Carry over the parts of the earlier proposal that Rev 0 uses by reference, such as "Meaning: as in the earlier proposal".

## Literature (section 17)

Checked on the web on 2026-12-20. "Page" or "text" means that I read the relevant passage. "Summary" means a search summary or abstract only.

| Work | Status | What it says here |
|---|---|---|
| [Xi, *Dependent ML*, JFP 2007](https://www.cs.bu.edu/~hwxi/atslangweb/MYDATA/DML-jfp07.pdf) | Add; text, in part | `nat` is the subset sort `{a : int \| a ≥ 0}`. Existential types are "indispensable in practice" (J9) |
| Xi and Pfenning, POPL 1999 | Citation correct; summary | Checking an annotated program reduces to constraints in the index domain |
| [GHC User's Guide, GADTs](https://ghc.gitlab.haskell.org/ghc/doc/users_guide/exts/gadt.html) | Add; page | No `deriving` clause for a GADT. The scrutinee, the `case` and the free variables must have rigid types (J7, J8) |
| [Vytiniotis et al., *OutsideIn(X)*, JFP 2011](https://www.microsoft.com/en-us/research/publication/outsideinx-modular-type-inference-with-local-assumptions/) | Add; summary | Local assumptions cause loss of principal types. This supports S8: check against a given type, and do not infer across a refined branch |
| [Peyton Jones et al., *Simple Unification-Based Type Inference for GADTs*, ICFP 2006](https://www.microsoft.com/en-us/research/publication/simple-unification-based-type-inference-for-gadts/) | Add; summary | Annotations keep inference simple, and a refinement never changes a guessed type. S7 needs the same limit |
| [Karachalias et al., *GADTs Meet Their Match*, ICFP 2015](https://www.microsoft.com/en-us/research/?p=272871) | Add; summary | Coverage for GADTs needs a type-aware algorithm. S6 is the flat, one-constructor case |
| [Yorgey et al., *Giving Haskell a Promotion*, TLDI 2012](https://www.microsoft.com/en-us/research/publication/giving-haskell-a-promotion) | Add; summary | The basis of `DataKinds`, which the output uses |
| [Strom and Yemini, *Typestate*, IEEE TSE 1986](https://research.ibm.com/publications/typestate-a-programming-language-concept-for-enhancing-software-reliability) | Add; summary | The permitted operations depend on the state *at a point in the program*. State types here are weaker: the old value keeps its type (section 9, item 13). Do not call them typestate |
| [Siek and Taha, 2006](https://www.schemeworkshop.org/2006/13-siek.pdf) | Add; secondary summary | Consistency with `?` is not transitive, and the translation inserts casts. LLMLL has the first and not the second, which is the cause of J4 |
| [Vazou et al., *Refinement Reflection*, POPL 2018](https://arxiv.org/abs/1711.03842) | Not needed; abstract | It puts a function's definition into its type. Rev 0 does not do this |
| Idris: `x + y` against `y + x` needs a proof | Supported; summary | The `Data.Vect` source rewrites with lemmas such as `plusSuccRightSucc` |
| F* removes a branch that the solver shows is not needed | **Not checked** | Keep it marked as from memory |

"GADTs in GHC: state types are the simplest case" is correct.

## Open questions for the language-team

1. Restate B1 over call edges, and prove the invariant in J2. Show that `a5_resparam` is refused.
2. Give the typing rule for `match` on a state type with its four side conditions (J7), and the rule for `(impossible)` at a join.

## Limits of this review

- No v0.50.0 binary was available. Its stricter report of refined payloads is from `TrustReport.hs` and `CHANGELOG.md`, and `a5` must be run there.
- No compiler erases these types. The witnesses show an accepted rule or verdict, and not an observed bad read.
- I did not repeat the count of 31 of 36, or the 97% figure. I read both from the documents.
- I did not trace the cause of `g3` or `g8`. Other verification work ran on the same machine, so the time of `g8` is approximate.
- A few probe files have syntax errors or wrong builtin use (`a4`, `a13`, `a14`, `a15`, `b3`, `b15`, `b18`, `d3`, `d7`). They support no claim here.
