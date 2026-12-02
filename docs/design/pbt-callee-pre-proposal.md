---
name: pbt-callee-pre-proposal
title: "PBT-CALLEE-PRE-1: a callee pre that fails inside a function body fails the property"
status: "Rev 0, SETTLED 2026-12-02. The user accepted the blame rule and skipped the professor review: the change adds no solver obligation and can only remove tested evidence. Part B (callee posts) is recommended and open to a scope cut by the engineer's census."
date: 2026-12-02
author: language-team
rows: "PBT-CALLEE-PRE-1 (G1, DECIDE -> PLAN on this settlement). Related: PBT-NOREDUCE-PASS-1 (G1, DECIDE), PBT-VACUITY-1 (DECIDE), PRE-FAIL-EXIT-1 (G2, DECIDE), PBT-EVAL-PARITY-1 (closed v0.31.0), BYTES-SET-PBT-PRE-1 (closed v0.32.0), NOPOST-BODY-VC-1 (G1, DECIDE)."
consumers: [user, compiler-engineer, documentation-lead]
---

# PBT-CALLEE-PRE-1: a callee pre that fails inside a function body fails the property

**Status: Rev 0, SETTLED 2026-12-02.** No professor review: the design adds no SMT obligation, and it can only remove `tested` evidence or turn a pass into a failure. The one literature-adjacent choice, syntactic blame instead of higher-order blame (edge cases 5 and 8), errs toward a discard and never toward false evidence.

## Problem

`llmll test` ignores a user function's `pre`, and it turns a builtin precondition failure anywhere in the call tree into a silent discard. A property can therefore pass, and record `tested`, on inputs where the built program stops with exit 1. Found by an external Advent of Code 2026 report on v0.43.1 (item G1). Witnesses: `scripts/tests/fixtures/aoc2026/verifier/g1b.llmll`, `g1d.llmll`, and the control `g1d_ok.llmll`.

Measured on `562c5c7b`:

- `g1b`, property "direct pre violation": calls `dist` (pre `0..5`) with positions 7 to 12 from the property body. It passes 100 samples and writes a `tested` witness for `dist`'s post.
- `g1b`, property "total in range": `total` calls `(dist (next-pos n) 3)` and `next-pos` returns 7 to 12. It passes, because `dist`'s pre is never evaluated.
- `g1d`: `sum-codes` reads one past the end through `code-at`. Both properties report "did not reduce on any sample", `Skipped 2`, exit 0. `g1d_ok` passes 2 of 2.

## Context

- `LLMLL.md` §4.4.2: under `--contracts=full`, the build default, a violated `pre` stops the built program with exit 1, except inside a regex builtin or an awaited task (`PRE-FAIL-EXIT-1`).
- `LLMLL.md` §4.4.5, "Precondition-guarded samples": a sample that violates a callee precondition is discarded, "exactly as a `==>`-guarded QuickCheck case does". The paragraph names builtin pres only and is silent on user pres.
- `compiler/src/LLMLL/Contracts.hs`: `type FuncEnv = Map Name ([Name], Expr)` holds parameters and body only. `evalC` returns `Maybe Expr`; one `Nothing` stands for a failed builtin pre, an unmodelled builtin, and exhausted fuel.
- `compiler/src/LLMLL/PBT.hs` `runQC`: every `Nothing` becomes `QC.discard`. A discard-saturated run is `PBTSkipped`, exit 0.

**Drift finding.** The `==>` analogy in §4.4.5 holds only at the property boundary. The implementation also discards a builtin pre failure deep inside a user function (`g1d` discards at `string-code-at` inside `code-at`). That is not a guard the property wrote: it is a run the built program stops. The spec text does not say which reading it means, and the code takes the reading that hides bugs.

## Design

### Property frame

The **property frame** of a `check` block is the set of call sites written in its `for-all` body, including the body of any lambda written there. Every other call site lies in the body of an **enclosing function** `g`.

### Evaluator result

```
evalC : … → Value v  |  Stuck  |  Blame g site clause
```

`Stuck` keeps today's meaning of `Nothing`: an unmodelled builtin, exhausted fuel, or a `pre` that did not reduce.

At a call to a user function `f` that has a `pre`, the evaluator evaluates `pre(f)` on the argument values before it unfolds the body:

| `pre(f)` evaluates to | Call site | Result |
|---|---|---|
| `true` | any | unfold, as today |
| does not reduce | any | `Stuck` (a pre is never assumed true) |
| `false` | property frame | discard, counted as a callee-pre discard of `f` |
| `false` | inside `g` | `Blame g site (pre f)` |

A builtin partial operation (`map-get`, `bytes-get`, `bytes-set`, `string-code-at`, `/`, `mod`, `%`, the bit operations, `string-from-code`, `unwrap`) follows the same table with its own precondition. A self-call is a call site inside its own body.

### Outcomes

| Evaluator result | QuickCheck outcome | Evidence |
|---|---|---|
| `Value true` | pass | counts |
| `Value false` | failure | none (§4.4.5 rule 3) |
| `Blame g site clause` | **failure**; the counterexample is the sample, with `g`, the call site and the violated clause | none |
| property-frame pre `false` | discard, counted per callee | none for that sample |
| `Stuck` | discard, counted as not reduced | none for that sample |

### Evidence

A run with any `Blame` is `PBTFailed` and records no `pbt_witnesses`, by the existing rule 3. A run with property-frame discards only keeps today's meaning: `tested` quantifies over the samples inside the domain. The diagnostic reports the discard count per callee (`N samples outside dist's pre`), which `PBT-VACUITY-1` can consume. A run where every sample discards is `PBTSkipped` and earns nothing. Whether a skip exits non-zero is `PBT-NOREDUCE-PASS-1`, not this record.

### Differential check against `verify`

If the sidecar records a call-site pre obligation of `g` as `verified`, PBT can never `Blame` that call. A `Blame` there means the verifier or the evaluator is wrong, and the failure message says "contradicts a verified call-pre obligation".

**Amendment 2026-12-02 (engineer plan, accepted by the user).** The sidecar records `caller_obligations` as `{fn, requires}` with no per-call-site proved status, so `llmll test` cannot read this check from it. The check runs once, in the plan's before/after census: every `Blame` inside a function is cross-checked against that file's `verify` result, and any `Blame` at a discharged call-pre obligation stops the work. A permanent in-test check needs a per-call status in the sidecar and is left to a follow-up row.

### Part B (recommended): callee posts

A callee `post` that fails during the property's evaluation also stops the built program under `--contracts=full`. By the same parity argument it is a failure, blamed on the callee. Same mechanism, one more clause. The engineer may cut it if the census shows the cost is out of proportion; the row does not require it.

## Edge cases

1. **Positive witness, `g1b` "total in range".** `dist`'s call site is inside `total`, so the result is `Blame total`: failure with counterexample `n = 0` and `Precondition of dist violated in total: pos = 7`. Channel: test.
2. **Discard, `g1b` "direct pre violation".** `(dist (+ (mod n 6) 7) 3)` is written in the property body. Every sample discards, QuickCheck gives up, `PBTSkipped`. Today it passes and writes `tested` for `dist`'s post. Channel: trust (evidence removed).
3. **Positive witness, `g1d`.** `sum-codes` calls `(code-at "ab" 2)`, a site inside `sum-codes`: `Blame sum-codes`, failure with counterexample. Today: `Skipped`, exit 0. Channel: test.
4. **Quiet control, `g1d_ok`.** No pre is broken; it passes 2 of 2 as today.
5. **Composition written in the property body.** `(for-all [n] (>= (dist (next-pos n) 3) 1))`: the call site is in the property frame, so the sample discards although `next-pos` made the bad value. Intentional: `next-pos` promises no range, so the composition is the property author's. The per-callee discard count makes it visible. The spec states this case explicitly.
6. **A `pre` that does not reduce.** `Stuck`, counted as not reduced, never treated as satisfied. Closes a silent gap.
7. **A builtin failure inside a function body.** A `map-get` of a missing key inside `g` is a discard today and `Blame g` after. This is a behaviour change; the built program fails on that input (§4.4.2).
8. **Lambdas.** A lambda written in the property body is in the property frame (discard). A lambda written in `g`'s body blames `g`.
9. **Regex callback or awaited task.** The built program catches the error today (`PRE-FAIL-EXIT-1`). The evaluator follows the normative semantics of §4.4.2 ("stops"), so the result is `Blame`, which fails closed until `PRE-FAIL-EXIT-1` aligns the build.

## Verification mapping

No SMT obligation is introduced; all of the change is run-time evaluation on the test channel, so the QF-LIA, nonlinear and Lean classification does not apply. `tested` evidence can only shrink; `verified` evidence is unaffected. A `Blame` at a call whose call-pre obligation is `verified` is a soundness alarm (see "Differential check").

## Affected surface

- `compiler/src/LLMLL/Contracts.hs`: `FuncEnv` carries `pre` (and `post` for Part B); `evalC` returns the three-valued result; the partial-builtin arms decide discard or `Blame` by frame. Every `Nothing` site is touched.
- `compiler/src/LLMLL/PBT.hs`: `runQC` maps `Blame` to a failure with counterexample text; a per-callee discard counter beside `bodyDiscardCount`; `pbtGeneratorTag` moves from `gen4` to `gen5` so witnesses minted under the old rule are not reused.
- `llmll test` text and `--json` output: a failure names `g`, the call site and the clause. Check whether the JSON shape carries a version.
- `LLMLL.md` (documentation-lead, after the change ships): rewrite the §4.4.5 "Precondition-guarded samples" paragraph around the property frame; add `Blame` to the §5.1 outcome table; cross-reference §4.4.2.
- No addition (no builtin, construct or capability), so no separate soundness argument is owed.

## Risks

1. **Existing `tested` evidence flips to failed** (edge case 7). Ergonomics; complicates rollout. Step 0 of the plan is a census: `llmll test` over every tracked `check` block before and after, each flip classified.
2. **Fuel.** Evaluating every `pre` spends `maxFuel` (256); more samples may end `Stuck`. Measured in the same census.
3. **Edge case 5 can hide a bug behind a discard.** Scope; mitigated by the per-callee discard count.
4. **Evaluator and build disagree on regex and await callbacks** until `PRE-FAIL-EXIT-1` lands. Spec drift; only matters at scale.
5. **Skip semantics stay open** in `PBT-NOREDUCE-PASS-1`. Scope: that is the other half of the report's G1.

## Settlement

**Settled 2026-12-02, Rev 0.** The user accepted the blame rule as recommended and chose to skip the professor review. Hand-off: `compiler-engineer`, with the census of Risk 1 as step 0. On settlement the roadmap row `PBT-CALLEE-PRE-1` moves from DECIDE to PLAN (documentation-lead). Amended the same day: the differential check moves from `llmll test` to the census (see "Differential check against `verify`").
