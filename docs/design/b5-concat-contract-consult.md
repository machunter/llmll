---
name: b5-concat-contract-consult
title: "Professor consult: `string-concat` in a contract clause (AoC batch B5, edge case 6)"
status: "Consult, 2026-12-12. Scoped to one addition. Not a full review of B5."
date: 2026-12-12
author: professor
reviews: "docs/design/container-length-proposal.md Rev 1 (SETTLED), edge case 6; loop-runs/aoc-b5/plan.md D8 and review.md S1"
consumers: [user, compiler-engineer, language-team]
---

# Professor consult: `string-concat` in a contract clause

## Restatement

The user decided on 2026-12-12 that proposal edge case 6 must verify in B5. The witness is
`(def f [a: string b: string] -> string (post (= result (string-concat a b))) (string-concat a b))`.
The proposed encoding makes `string-concat` one uninterpreted function symbol, used in both the body
and the clause translation. Each body call keeps its fresh result `r` and its length lemma. It also
gets a reflection atom `r = cat(a, b)`. The clause translates `(string-concat a b)` to the term
`cat(a, b)`. The post then follows from the reflection by equality alone.

## Context located

1. `compiler/src/LLMLL/FixpointEmit.hs:7291-7300` — `string-code-at` already uses this pattern: a fresh result and a reflection onto the uninterpreted symbol `strCode`.
2. `compiler/src/LLMLL/FixpointEmit.hs:9582` — `measureConstant "strCode"` declares the symbol as a `constant … func(0, …)`.
3. `compiler/src/LLMLL/AbstractionCone.hs:15-40, 250-251` — clause 1 of the cone; `clause1SeedUFs = ["strCode"]`; "a new partial UF is a seed by name".
4. `compiler/src/LLMLL/AbstractionCone.hs:127-170, 225-227` — ABSTRACTION-LEN-EXACT-1; the `bytes-set` row has a reflection and an exact length together.
5. `compiler/src/LLMLL/FixpointEmit.hs:5348-5501` — `exprToPredWD`; there is no `string-concat` arm, so the clause is outside the fragment today.
6. `compiler/src/LLMLL/FixpointEmit.hs:1190, 1459` — string literals are uninterpreted `strlit_*` constants with distinctness and length facts. `Str` is not the SMT string theory.
7. `compiler/src/LLMLL/FixpointEmit.hs:712-720, 8750-8775` — CALL-CONGRUENCE-1 pairs user calls with equal keys. Builtins are not paired.
8. `compiler/src/LLMLL/Parser.hs:1003-1009` — `string-concat` with three or more arguments becomes `string-concat-many`. Only the binary form is affected.
9. `docs/design/contract-call-proposal.md` (B12, POST-CALL-XMOD-1) — unfolds user functions with an equational post into clauses.

> **Correction (2026-12-14, documentation pass for v0.49.0).** Item 6 is wrong on liquid-fixpoint 0.9.6.3.7: its preamble declares `(define-sort Str () String)` and `strLen` as `str.len`, so `Str` is the SMT `String` sort and `strLen` is `str.len`. Source: [`b5-strlit-cone-consult.md`](b5-strlit-cone-consult.md), F4, from the B5 step 6 solver log. F3 and the recommendation still hold: `llmllStrCat` is an opaque declared function, so the string theory does not interpret its content. Why a SAFE answer stays sound under the SMT `String` sort is roadmap row `SMT-STR-SORT-1`. The text of item 6 is left as written.

The literature position is standard. An uninterpreted function with congruence is the Ackermann
abstraction of a pure function (Ackermann 1954; Bryant, German and Velev, "Exploiting positive
equality", TOCL 2001). The abstraction is sound for validity and incomplete for refutation. Liquid
Haskell treats an unreflected Haskell function in a refinement the same way (Vazou et al.,
"Refinement Reflection", POPL 2018, §2: an unreflected function is an uninterpreted symbol).

## Gaps and hazards

**F1. Refutation through `cat` is not a disproof (soundness, false refutation).** Every run
interprets `cat` as Haskell `(++)`. That interpretation satisfies congruence and, after the parity
check, the length lemma. So SAFE through `cat` is sound. The solver may still pick a model where
`cat(a, "") ≠ a` or where `cat` is not associative. Such a model is not a run. Congruence itself is a
true fact. The free interpretation of `cat` is the problem, and that interpretation is content in the
sense of CALL-RESULT-MARK-1. **Bite: blocks unless `cat` is a clause-1 seed.** Add the symbol to
`clause1SeedUFs`, exactly as `strCode` is. An UNSAFE answer whose cone reaches a `cat` atom then
falls back as `abstraction:app:string-concat`. An UNSAFE answer that reads only `strLen(r)` stays a
refutation, through the exact length symbol of ABSTRACTION-LEN-EXACT-1 (condition 2: the length
equation defines `L_r` only, so the reflection does not pull it into D).

**F2. The edge case 6 bug twin cannot be a REFUTED cell (ergonomic, test design).** Under F1 the
twin `(post (= result (string-concat b a)))` falls back. It is not refuted. The plan must state the
twin's expected verdict as "not verified, `abstraction:app:string-concat`, exit 0". A REFUTED
expectation would force the implementer to drop the seed, which is the F1 failure. A length-only
twin, such as `(post (= (string-length result) (+ (string-length a) 1)))`, is the REFUTED cell.

**F3. The symbol name must not be a liquid-fixpoint theory symbol (soundness, measure first).**
Liquid-fixpoint has a table of theory symbols that it can pass to the SMT string theory. If the
chosen name is in that table, the solver may read `cat` as `str.++`. The model of strings then
changes: Z3 strings have a bounded character range, and lone surrogates are legal LLMLL characters.
That would add a third semantics, which the B5 parity check does not cover. **Bite: complicates.**
Choose a name that is clearly LLMLL's own, for example `llmllStrCat`. Declare it as a `constant` with
`measureConstant`, as `strCode` is. The engineer must check in the emitted `.fq` and the solver log on
liquid-fixpoint 0.9.6.3.7 that the symbol stays uninterpreted.

**F4. No length lemma on clause-side `cat` terms (scope).** The body call carries the lemma on `r`.
A clause term `cat(a, b)` with no body call carries no lemma. Then a clause such as
`(>= (string-length (string-concat a b)) 1)` with no matching body call does not prove. That is
incomplete and safe. Edge case 6 does not need a clause-side lemma. **Bite: none for B5.** Do not add a
per-occurrence clause lemma in this batch. It would need the instantiation discipline of
CLAUSE-WELLDEF-1 for each clause position, and no witness asks for it.

**F5. Well-definedness and classification (no change).** `string-concat` is total. Its clause arm
is `wd1` with no new obligation, so CLAUSE-WELLDEF-1 adds nothing. A clause over `strLen` is already
labelled `qf_lia`, although it is QF-UFLIA in fact. A `cat` term has the same status. **Bite: none.**
Keep the existing label. Do not add a new fragment class for one symbol. The documentation lead should
add `string-concat` to the clause column of the `LLMLL.md` §5.3.5 table.

**F6. Trust disclosure (scope).** The reflection `r = cat(a, b)` is not an axiom. It holds for every
function, because `cat` is uninterpreted. Only the length lemma is a trusted axiom, and B5 already
discloses it per function. **Bite: none.** No new trust-report entry is needed for the reflection.

**F7. Redundancy with CALL-CONGRUENCE-1 (simplification).** With a shared symbol, two body calls
with equal arguments are equal through `cat`. CALL-CONGRUENCE-1 pairing is then redundant for
`string-concat`. ABSTRACTION-VERDICT-1 clause 2 (two unrelated calls of one callee) is also covered by
the F1 seed. **Bite: none.** Do not give `string-concat` a `CongKey`.

**F8. B12 interaction (scope, no collision).** POST-CALL-XMOD-1 unfolds a user callee whose post is
`result = e`, with `e` in Σ_ref. After this change `e` may contain `string-concat`, and the unfolded
term is `cat(…)`. The F1 seed still marks a refutation that rests on it. **Bite: none for B5.** The
B12 plan must list `cat` among the unfoldable terms whose refutations fall back. It must use the same
symbol, never a per-call fresh result in the clause.

## Recommendation

Adopt the encoding for `string-concat` only, with these five conditions.

1. Keep the fresh result and the exact length lemma. Add one `"reflection"` part `r = llmllStrCat(a, b)`, on the `string-code-at` pattern.
2. Translate a binary `string-concat` in a clause to `llmllStrCat(x, y)` through `wd1`/`wdSeq`, with no new obligation.
3. Add `llmllStrCat` to `clause1SeedUFs`. Keep `string-concat` in `exactLengthBuiltins`.
4. Test the edge case 6 witness for SAFE. Test its swapped-argument twin for fallback with `abstraction:app:string-concat`. Test a length-only twin for REFUTED. Add a mutation that removes the seed; the swapped twin must then become REFUTED, which shows that the seed kills the mutation.
5. Measure that liquid-fixpoint 0.9.6.3.7 leaves `llmllStrCat` uninterpreted. Record the result in the step notes.

Do not extend the pattern to `string-slice`, `string-upper`, `string-lower` or the list builtins in
B5. They have no consumer, and each one adds a seed symbol to review. The language-team should
record the general rule when a second consumer appears: a pure, total builtin may enter clauses as
an uninterpreted seed symbol, with a reflection at each body call.

## Open questions for the language-team

1. The proposal's edge case 6 also expects a post that reads `(string-char-at result 0)` to fall
   back. Confirm that this half stays as written. `string-char-at` gets no clause arm in B5, so the
   function falls back at the clause (`contract-post-outside-fragment`), not at the cone. The
   expected label in the plan must name that cause.

## Addendum (2026-12-12, user decision): F4 withdrawn

The B5 plan review (review 2, B2) found that test BSL-9 (`compiler/test/Spec.hs`, CLAUSE-WELLDEF-1)
requires a length lemma for every builtin term that a clause translates. The existing injector
(`injectRangeFactsLabeled`) adds `pre ⟹ lemma[r := clause term]` to each constraint that names the
term. F4 assumed that a new instantiation discipline was needed; it is not. The user chose to follow
the settled rule. A clause `string-concat` term gets the lemma `strLen(llmllStrCat(a, b)) = strLen(a)
+ strLen(b)` through that injector, with no BSL-9 exemption. The lemma is the same trusted axiom as
the body lemma, so the trusted base does not grow. The F1 seed rule is unchanged.
