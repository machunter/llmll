---
name: impossible-cases-note
title: "Types that remove impossible cases: what an agent sees in a hole"
status: "Rev 0, NOTE 2026-12-20. Not a proposal yet. Not reviewed. I1 to I3 are for the user."
date: 2026-12-20
author: language-team
rows: "None filed. Takes a small part of research row R1 (indexed types). Reopens a question that type-driven-development.md deferred on 2026-05-01."
consumers: [user, professor, experiment-lead]
---

# Types that remove impossible cases

## 1. Summary

The user asked what dependent types give beyond shorter contracts. One answer is discipline in the way of Idris: an impossible case does not exist, and the type tells the agent what to write. This note tests that idea on three small examples.

**The main finding.** The verifier already proves that the impossible branches cannot run. The type checker does not know this, so the agent must still write them. The hole does not tell the agent either. So there are two routes:

| Route | What it is | Size |
|---|---|---|
| **A. Use the proof we have** | The author may leave out a branch that the verifier proves impossible. The hole says when a branch cannot run. | Small to medium. No new types |
| **B. Indexed types** | The state is part of the type: `(Conn Open)`. The type checker removes the branch. | Large. New types and new checker rules |

Route A gives most of the benefit in these examples. Route B adds one thing that A does not: the fact stays with the value inside a list, a field or a generic function. *Recommended: A first, and B only for a program that needs that.*

## 2. The earlier decision

`type-driven-development.md` deferred indexed types on 2026-05-01. It chose to guide agents with the type, the contract and the trust facts of a hole. It gave cost as the reason. This note agrees with that order. It shows three places where the guidance is not yet what that document promised (section 6).

## 3. Example 1: a connection

All results in sections 3 to 5 are from v0.49.0. The files are in `experiments/value-types-1/impossible-cases/`.

**Today.**

```lisp
(type Conn (| OpenConn int) (| ClosedConn))

(def-shell send [c: Conn n: int] -> Conn
  (pre  (match c      ((OpenConn s) true) ((ClosedConn) false)))
  (post (match result ((OpenConn s) true) ((ClosedConn) false)))
  (match c
    ((OpenConn sock) ?send-it)
    ((ClosedConn)    ?what-here)))
```

**With an indexed type** (a sketch, and not LLMLL syntax today).

```lisp
(type (Conn [s: State])
  (| OpenConn int : (Conn Open))
  (| ClosedConn   : (Conn Closed)))

(def-shell send [c: (Conn Open) n: int] -> (Conn Open)
  (match c
    ((OpenConn sock) ?send-it)))
```

| What the agent sees | Today | Route A | Route B |
|---|---|---|---|
| Holes to fill | 2 | 1 | 1 |
| `?send-it`: what it has | `sock: int`, `c = (OpenConn sock)` | the same | the same |
| `?send-it`: what it must return | No return type is shown. The `post` is shown in the compiler's internal form (section 6) | `Conn`, with a readable `post` | `(Conn Open)` |
| `?what-here` | `c = ClosedConn`. Nothing says that this cannot happen | Absent. If it is written, the hole says "cannot run" | Absent, and an error if it is written |

| Wrong program | Today | Route A | Route B |
|---|---|---|---|
| `send` returns a closed connection | Refused by `verify` | the same | Refused by `check` |
| A caller sends on a closed connection | Refused by `verify` | the same | Refused by `check` |
| The closed branch is left out | **Refused by `check`, although it cannot run** | Accepted | Accepted |

**A simpler design works here too.** Two separate types, `Open` and `Shut`, have no impossible branch today, and `check` refuses the wrong call. A function for both states then needs a third type that wraps them, and that also works today. For two or three states, this can be enough.

## 4. Example 2: a list that is not empty

```lisp
(def-shell top [xs: list[int]] -> int
  (pre (> (list-length xs) 0))
  (match (list-head xs)
    ((Success v) ?use)
    ((Error e)   ?what-here)))
```

- The verifier knows that `Error` cannot happen. With `1` in the first branch, `0` in the second and the `post` `(= result 1)`, the function is proved. Without the `pre`, it is refuted.
- The hole `?what-here` shows the `pre` and the path `Error`. The agent must see for itself that the two conflict.

| | Today | Route A | Route B |
|---|---|---|---|
| The `Error` branch | Must be written | Left out | Left out, but only with a new list type |
| Works for `(> (list-length xs) 5)` and element 3 | Yes, in the same way | Yes | No. It needs numbers in types |

**Route A is stronger here.** The reason is a number, and the solver handles numbers. An index with only a few named values cannot. A new list type would also lose the built-in list functions.

## 5. Example 3: the reply depends on the request

```lisp
(type Req  (| Get int)  (| Put int))
(type Resp (| Data int) (| Ack))

(def-shell serve [r: Req] -> Resp
  (post (match r
    ((Get k) (match result ((Data d) true)  ((Ack) false)))
    ((Put k) (match result ((Data d) false) ((Ack) true)))))
  (match r ((Get k) ?on-get) ((Put k) ?on-put)))

(def-shell fetch [k: int] -> int
  (match (serve (Get k)) ((Data d) d) ((Ack) ?what-here)))
```

With indexed types, the `post` becomes part of the signature: `serve [r: (Req k)] -> (Resp k)`.

| What the agent sees | Today | Route A | Route B |
|---|---|---|---|
| `?on-get`: the goal | The full `post`, for both kinds, in the internal form | The full `post`, readable | `(Resp Read)` |
| `?what-here` in `fetch` | `int`, and nothing about the reason that it cannot run | Absent | Absent |
| `serve` returns `Ack` for a `Get` | Refused by `verify` | the same | Refused by `check` |

The verifier also proves that `Ack` cannot happen in `fetch`, and the control with `(Put k)` is refuted. **Route B is clearest here.** The rule of four lines becomes one letter in the signature, and the goal of each branch is exact.

## 6. Three defects that these examples show

1. **The contract in a hole can be unreadable.** When a `pre` or `post` has a `match`, `checkout` prints it like this: `EMatch (EVar "c") [(PConstructor "OpenConn" [PVar "s"],ELit (LitBool True)), ...]`. `LLMLL.md` §11.2 says that it is an S-expression.
2. **The return type is often missing.** `expected_return_type` is absent for a hole inside an `if`, for a hole after a `let`, and in a `match` whose branches are all holes.

3. **A hole inside an `if` has no context at all.** The type checker and the JSON-AST name the branch differently, so `checkout` finds no scope, functions or types for it.

Filed 2026-12-20 as `HOLE-CONTRACT-RENDER-1`, `HOLE-BRANCH-TYPE-1` and `HOLE-IF-POINTER-1`. They reduce the guidance of holes for every agent today, with or without this note.

## 7. Where only indexed types help

**A fact must travel with the value.** Today a refined type over a sum, such as "an open `Conn`", falls back when a function takes it (`guard:signature`). A list of such values also falls back (`app:list-head`). So an agent cannot keep a list of open connections and use one without a test. With `(Conn Open)` as a type, `list[(Conn Open)]` is an ordinary list type.

Part of this gap can be closed without indexed types, if the verifier learns to handle those two cases. That would be a separate change.

## 8. Route A in more detail

- **Rule.** A `match` may leave out a constructor. The verifier then must prove, at that place, that the value is not that constructor. If it cannot, `verify` reports an error that names the constructor.
- **Safety.** Without the proof, a missing branch is a crash. So `build` must refuse a program in which such a proof is missing or not current. This is the same question as D1 of `value-param-types-proposal.md`. The review of that proposal found that a narrow rule is not safe (its H1 and H3). The scope must be every function that the proof rests on and all their callers.
- **A cheaper first step.** Keep the branch, and let the author write `(impossible)` in it. The meaning is the same, the reader sees the claim, and a hole can suggest it. The generated code stops with a clear message if the branch ever runs. So a missing proof gives a clean stop and not wrong behaviour, and `build` does not have to change. *Recommended.*
- **Precedent.** F* checks with its solver that the cases of a `match` are complete, and a refinement can make a case unnecessary ([tutorial](https://fstar-lang.org/tutorial/book/part1/part1_inductives.html)). Liquid Haskell proves that the call for a missing case is dead code ([totality slides](https://hackage.haskell.org/package/liquidhaskell-0.8.0.3/src/docs/slides/HS2014/Totality.lhs)). These come from search summaries, and the pages were not read in full.

## 9. Route B in more detail

To keep checking automatic, the first version would have these limits:

| # | Limit | Reason |
|---|---|---|
| X1 | An index is an enum with no payload. No numbers. | Comparing two indexes is then comparing names. Numbers stay with the solver |
| X2 | Each constructor states its index. | The checker can then see which constructors are possible |
| X3 | In a branch, the checker uses the constructor's index. `k` becomes `Read` in the `Get` branch. | This gives the exact goal in example 3 |
| X4 | Every function states its full type. | LLMLL functions already state parameter types. With X3, the checker cannot guess |
| X5 | Indexes do not exist in the built program. | No cost when it runs |

**Cost.** X3 is new for the type checker. It also ends non-goal 2 of `LLMLL.md` §3.4.2, "no dependent pattern matching". The JSON-AST schema, holes, generics and code generation also change. A value from outside, such as a parsed message, has an index that is not known. It needs a wrapper type and a `match`.

**Not solved.** After a close, the old `(Conn Open)` value still exists and can be used again. That needs linear types. Both routes and today's contracts have this gap.

## 10. How to test it

The same three tasks and two larger ones. The agent fills the holes. The arms are:

1. Today.
2. Readable holes only (section 6 fixed).
3. Readable holes, and `(impossible)` with the proof.
4. Indexed types.

Measure: wrong code in a branch that cannot run, the number of attempts until `verify` passes, the cost, and whether the stated rule stays exact after a change. Arms 1 to 3 need a small wrapper. Arm 4 needs a prototype checker, so it comes last, and only if arm 3 leaves something to gain.

**What would count against the idea:** agents already write a harmless value in the impossible branch, at no cost. This is likely for small examples. The larger tasks need several functions that share one state.

## 11. Decisions for the user

- **I1. Filed 2026-12-20** at the user's request. The fixes are not started.
- **I2.** Route A with `(impossible)` as the next design? *Recommended: yes.*
- **I3.** Keep route B for a program that needs a fact inside a list or a generic function? *Recommended: yes.* The three examples do not justify it alone.

## 12. Limits of this note

- Three small examples, chosen by the author. No agent run.
- The route A and route B columns are designs, and not measurements.
- The probes ran on v0.49.0. v0.50.0 was released on the same day and was not tested.
