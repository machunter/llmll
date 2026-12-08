---
name: verdict-promise-proposal
title: "What a verdict promises: no-post body VCs, the strict-verify help, check's fragment warning, same-file def calls"
status: "Rev 0, DRAFT 2026-12-08. Batch B3 of aoc-batching-proposal.md (Rev 0a, order 4, usability first). SAME-FILE-DEF-1 reopens the STRICT-SIBLING disposition and asks for professor review. Awaits user settlement."
date: 2026-12-08
author: language-team
rows: "NOPOST-BODY-VC-1 (G1, DECIDE), STRICT-VERIFY-GATE-1 (G1, DECIDE), CHECK-FRAGMENT-1 (G3, DECIDE), SAME-FILE-DEF-1 (G6, DECIDE). Narrows SHELL-CALL-PRE-1 (G1, MEASURE). Reopens STRICT-SIBLING (closed-rows.md, resolved cross-cutting items; archive/shipped-design-specs/strict-sibling-disposition.md)."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

> **User decisions 2026-12-08.** Whether `W-DEF-FALLBACK` becomes an error is DEFERRED until B4 and B5 ship and the census shows how many programs it would reject; it ships as a warning. The rest awaits the professor review.


# What a verdict promises

## Restatement

Every AoC agent read four promises into the tool that the tool does not make. A function with no `post` is not checked at all. `--strict-verify` is called "the recommended serious-verify path" and does not fail on an assumed post. A `def` that passes `check` can still fall back in `verify`. A `def` cannot call another `def` of the same file, and `check` passes or fails by which commands ran before. This proposal makes each promise true or makes the tool stop implying it.

## Context located

1. `docs/roadmap/active.md`: records of the four rows and of SHELL-CALL-PRE-1.
2. `compiler/src/LLMLL/FixpointEmit.hs:2276-2290`: a function with no post is recorded `FallbackNoPost` and gets no body VC.
3. `compiler/src/LLMLL/TypeCheck.hs:1398-1460` (`checkCalleeAdmissibility`): a `def` admits a user callee only on persisted, hash-valid sidecar evidence. The comment at `:1403-1409` states there is no in-pass evidence channel.
4. `compiler/src/LLMLL/TypeCheck.hs:1311-1317` (`withCoreMode`): `check` runs a `def` body in core mode, so `check` reads the sidecar too.
5. `app/Main.hs:355-356`: the `--strict-verify` help text. `app/Main.hs:2330-2410`: the post-solver `--strict-verified-core` gate, which already reads this run's verdicts and fails "assumed functions and their callers".
6. `compiler/src/LLMLL/SpecCoverage.hs:350-354`: `Effective coverage` counts contracted plus suppressed functions over the total; an assumed post counts as covered.
7. `LLMLL.md §4.1:515-545`: the `def` row promises `verified (body-faithful SMT)`; the "When to use" paragraph tells agents to use `def-shell` to "call user-defined functions from the same module".
8. `docs/archive/shipped-design-specs/strict-sibling-disposition.md`: the 2026-07-12 disposition, its four premises, the declined SAME-RUN-ADMIT shape, and its reopening trigger.
9. `docs/design/shell-call-pre-1-proposal.md` Rev 3: Part 2 (parked) proves call-pres of a fallen-back body in a side query; it decided 0 of 16 sites on v0.27.0.
10. AoC witnesses: `scripts/tests/fixtures/aoc2026/frontend/b1/` (SAME-FILE-DEF-1), `verifier/g6*` and `verifier/a7*` (NOPOST-BODY-VC-1), `frontend/f8*`, `frontend/g5*`.

**Measured on llmll 0.45.2 today (scratch copies, sidecars removed):**

- `b1.llmll` (`lt3` calls `lt`, both `def`): `check` exits 1 with three copies of `callee 'lt' is defined in this file and has no recorded verification`. `verify b1.llmll` stops at the same type-check errors, so the file cannot be verified as written. The only way through is to verify a file that holds `lt` alone and then add `lt3`, an edit cycle, not the "two commands" the disposition describes.
- A no-post `helper` that calls `lt` (pre `a ≥ 0`) with an unconstrained argument: `call-pre unchecked: helper -> lt`, no error.
- A no-post `(def-shell down [n: int] -> int (decreases n) (if (<= n 0) 0 (down n)))`: `verify --strict-verify` prints `W-DECREASES-UNDISCHARGED … (no-post), so no descent obligation was emitted`, then `error: decreases-condition of 'down' not verified: the measure may be negative`, exit 1. **Drift finding:** the well-foundedness check now runs for a no-post function while the warning says no descent obligation was emitted, and the non-decrease `(down n)` is not reported. The two lines contradict each other. NOPOST-BODY-VC-1 removes the contradiction (section 1).

## Design proposal

### 1. NOPOST-BODY-VC-1: a function with no post gets a body VC with post `true`

**Rule.** A function with no `post` is emitted as if its post were `true`. The body VC `P ∧ (result = ⟦B⟧) ⟹ true` proves nothing about the result, but the same emission also produces the obligations that ride on a body VC:

- each call-site `pre` of a contracted callee (the PROVE-polarity call obligation);
- each `wd` obligation of a partial operation (CLAUSE-WELLDEF-1);
- each well-foundedness and strict-descent obligation of a `decreases` measure;
- each builtin call-site `pre` (`bytes-get`, `string-code-at`, division).

`FallbackNoPost` stops being a fallback cause. A no-post function whose body does not translate falls back with the real cause (`body-outside-fragment`, `lambda`, `hole`), which is what the strict-core error then names.

**Evidence.** The function gets a **body-checked** record: `erBodyFaithful = True`, the verified hash, and no post clause. The trust report prints `post: none (body checked)`. Spec coverage still counts the function as **unspecified**: a body check is not a specification, and coverage must not rise because a post was left out.

**Strict core.** `--strict-verified-core` admits a no-post function when its body is body-faithful and every obligation above is SAFE. A caller assumes nothing about its result (the post is `true`). The function no longer fails the gate merely for having no post. This changes the gate's meaning from "every function proves a post" to "no function rests on an assumed fact", which is what the gate's error text already says (`fails on assumed functions`).

**Compatibility.** A program that verifies today can now fail: a no-post function that breaks a callee `pre` was silent and is now refuted, exit 1. That is the fix, not a regression. The engineer measures the population over the census before shipping and lists each new refutation in the CHANGELOG.

**What it does to SHELL-CALL-PRE-1.** It narrows the row to bodies that fall back for a cause other than "no post". Part 2 measured 9 of 16 sites as `unproved (context)`, where the argument comes from a helper with no `post`. This proposal does not give those helpers a post, so it does not decide those sites. It does decide every call-pre inside a no-post function whose body translates. The row stays MEASURE; re-measure on the four tool programs after this ships.

### 2. STRICT-VERIFY-GATE-1: `--strict-verify` reports, and says so

**Rule.** `--strict-verify` stays a reporting flag. Its exit status does not change. Three texts change:

1. Help text: `Sugar for --trust-report --weakness-check --spec-coverage --cdp. Reports; does not fail on an assumed post. Use --strict-verified-core to fail.`
2. The spec-coverage summary prints two figures instead of one: `Specified: 100% (1/1)` (today's `Effective coverage`, renamed) and `Proved: 0% (0/1)` (functions whose post is `verified` or `verified-lean`, over contracted functions). An assumed post counts as specified and not as proved.
3. When any post is assumed, the last line of `--strict-verify` output is `Not a gate: N assumed. Run with --strict-verified-core to fail on them.`

**Why not change the exit status.** One gate already exists and its meaning is exact. Two gates with different strictness would leave agents to pick, which is the confusion the row records. Scripts that read the exit of `--strict-verify` keep working. The JSON field `effective_coverage` keeps its name and value; `proved_coverage` is added (additive, `verify_json_version` minor increase).

### 3. CHECK-FRAGMENT-1: `check` warns when a `def` will fall back

**Rule.** `check` runs the fragment classifier (the translation pass without the solver) on each `def`, and on each `def-shell` with a `post`. When the body or a clause does not translate, `check` prints `W-DEF-FALLBACK: '<f>' will not be verified body-faithfully: <cause>. Refused by: <construct>.` and exits 0.

**Why a warning and not an error.** A `def`'s grammar whitelist (`LLMLL.md §4.1`) and the translation fragment are two different sets today, and the gap closes batch by batch (B4, B5). An error would reject programs that build and run, for a reason the next release may remove. The `def` row of §4.1 promises `verified`; this proposal changes that cell to `verified when the body and clauses translate; check warns otherwise`, which is what the code does.

**Determinism.** The classifier reads no sidecar. After SAME-FILE-DEF-1 (section 4), `check`'s answer for a file depends only on the file and its imports, never on earlier commands.

**Shared work.** The `Refused by:` text is the attribution of FALLBACK-ATTRIB-2 (B10). This warning ships with B3 using today's attribution, and improves when B10 ships.

### 4. SAME-FILE-DEF-1: a `def` may call a `def` of the same file

**Rule.** A `def` may call another `def` of the same file. `check` admits the callee by its form: it is a `def`, it is not on a call-graph cycle, and it passed its own core checks. `check` does not read the sidecar for a same-file callee. `verify` emits both functions in one run as it does for `def-shell` callers today. The caller assumes the callee's post (assume-guarantee, `LLMLL.md §5.3.4`). The trust meet sets the caller's level from its own verdict and the callee's level in this run. The post-solver `--strict-verified-core` gate fails a caller whose same-file callee is assumed, refuted or ill-defined, and names the callee.

A cycle among same-file `def`s is a core error (`core-recursion`), with the existing remedy: make them `def-shell` with `decreases`. Imported callees are unchanged: they still need persisted, hash-valid evidence, because the module is the unit of persisted evidence.

**The reopening argument.** The disposition of 2026-07-12 rests on four premises. The trigger for reopening was "promotion-to-def becoming a repair-loop step agents actually execute, or a real corpus where bottom-up staging is operationally painful".

1. *Premise 4, "no agent flow reaches the wall", is false.* Three of three AoC agents reached it while writing new code, not while promoting old code. Each made the caller a `def-shell` to get past it. The trigger's first clause is met.
2. *The staging cost is higher than the disposition measured.* The disposition counted two commands. For one file it is an edit cycle: today `verify b1.llmll` itself stops at the type-check error, so the agent must verify a file without the caller and then add the caller back. The trigger's second clause is met.
3. *`check` now depends on command history.* After `lt` is verified in a file of the same name, the same text that failed `check` passes it. A type-check whose answer depends on earlier commands is a defect on its own, independent of the trigger.
4. *Premise 1, "a different pipeline (verify-then-admit in topological order)", does not apply to this shape.* The declined SAME-RUN-ADMIT reverified in topological order and added a second evidence path into pre-solver admission. This proposal does neither. It removes the pre-solver requirement for same-file callees and uses the two channels that already decide `def-shell` callers in one run: assume-guarantee in the solver and the post-solver gate (`app/Main.hs:2330-2410`). No new evidence path is added.
5. *Premise 2, "the sidecar is the evidence model", is kept.* Persisted evidence still governs imports and admission across modules. Inside one module, every function is verified in the run that reads it, so a sidecar adds no information there; it only adds a dependence on history.

What `def` still means after the change: the core grammar whitelist, no recursion, and callees limited to admitted builtins, verified imports and same-file `def`s. A `def` calling a same-file `def-shell` is still refused; the agent makes the callee a `def` or the caller a `def-shell`.

**Total correctness.** A `def` is non-recursive, and its same-file `def` callees are non-recursive by the cycle rule. An imported recursive callee still needs `erTerminationVerified` through the unchanged import leg. So a verified `def` stays a total-correctness claim, as §4.1 says.

## Edge cases and degenerate inputs

1. **The AoC witness `b1.llmll`.** `lt` and `lt3`, both `def`, one file. Expected: `check` exits 0; `verify` proves both in one run; `--strict-verified-core` passes. Positive witness for section 4. Channel: type (admission) and contract.
2. **Same-file callee falls back.** `lt` with a post outside the fragment, called by `def lt3`. Expected: `check` exits 0 and prints `W-DEF-FALLBACK` for `lt` (section 3); `verify` reports `lt` assumed and `lt3` at most assumed by the meet; `--strict-verified-core` exits 1 naming `lt3 -> lt`. Channel: trust.
3. **Cycle of `def`s.** `(def even? …)` calls `odd?`, which calls `even?`. Expected: `check` exits 1, `core-recursion`, remedy `def-shell` with `decreases`. Channel: type.
4. **No-post function breaks a callee pre (AoC G6).** `(def-shell helper [x: int] -> bool (lt x 3))` with `lt`'s pre `(>= a 0)`. Expected: refuted at the call-pre constraint, exit 1; today it is `call-pre unchecked`, exit 0. Positive witness for section 1. Channel: contract.
5. **No-post recursive function with a measure (AoC A7).** `down` above. Expected: one error, `measure-not-decreasing`, and no `W-DECREASES-UNDISCHARGED` line. With `(pre (>= n 0))` and body `(down (- n 1))`, it verifies total and strict-core admits it. Channel: contract.
6. **No-post function that only builds a string.** `(def-shell fmt [n: int] -> string (string-concat "n=" (int-to-string n)))`. Expected: today `no-post`; after section 1, its cause is whatever the body translation says (the string-result row STRING-RESULT-FRAG-1). Under strict core it still fails until B5 ships; the message names the real cause. Channel: trust (attribution).
7. **All posts assumed under `--strict-verify`.** Expected: exit unchanged; `Specified: 100%`, `Proved: 0%`, and the `Not a gate` line. Channel: none (reporting).
8. **`check` on an imported unverified `def` callee.** Expected: unchanged; the import leg still requires a sidecar, and the message is the existing `verify it first`. Spec is silent (intentional): the module is the persisted-evidence boundary.

## Verification mapping

| Obligation | Channel | Fragment | Cite |
|---|---|---|---|
| Call-site pres, `wd`, builtin pres in a no-post body | contract | QF-LIA / `Σ_auto`, as for a body with a post | `LLMLL.md §5.3.4`; `FixpointEmit.hs:2276-2310` |
| Descent of a no-post measured function | contract | QF-LIA, existing descent emission | `LLMLL.md §5.3.3` Termination row |
| Same-file `def` callee admission | type | structural, decidable (form + acyclicity) | `TypeCheck.hs:1398-1460` |
| Caller level from same-file callee | trust | none | `Syntax.hs:681` (`evidenceMeet`); `app/Main.hs:2330-2410` |
| `check` fragment warning | type | translation only, no SMT | `FixpointEmit.hs:4705` |

No obligation escapes to Lean.

## Affected surface

1. `compiler/src/LLMLL/FixpointEmit.hs`: no-post emission with post `true`; remove `FallbackNoPost` as a cause (keep the constructor for reading old sidecars).
2. `compiler/src/LLMLL/TypeCheck.hs`: `checkCalleeAdmissibility` admits a same-file `def` by form; a `core-recursion` check for `def` cycles; `check` calls the classifier for `W-DEF-FALLBACK`.
3. `app/Main.hs`: help text; the `Not a gate` line; strict-core error names the same-file callee.
4. `compiler/src/LLMLL/SpecCoverage.hs` and the verify JSON: `Specified` / `Proved`, `proved_coverage`.
5. `compiler/src/LLMLL/TrustReport.hs`: `post: none (body checked)`.
6. `LLMLL.md`: §4.1 (the `def` row, the "When to use" paragraph), §5.3.2 (coverage figures), §5.3.4 (no-post VC), and the strict-core closure text.
7. `docs/getting-started.md`: remove the advice to add a trivial post; remove "move it to its own module" for same-file helpers.
8. `docs/archive/shipped-design-specs/strict-sibling-disposition.md`: add a superseded-by note pointing here (doc-lead's slot).
9. `checker_soundness_version`: increase. New body VCs change verdicts, and a no-post record gains the body-checked shape.

No addition: no new builtin, syntax or capability.

## Risks and open questions

1. **New refutations in existing programs (compatibility).** Section 1 turns silent call-pre failures into errors. Complicates the release; measure over the census and the examples before shipping.
2. **Solver time (verification ergonomics).** Every no-post function now emits a body VC. Measure with the census; the gate scaling rule applies.
3. **Second meaning of a strict-core pass (spec drift).** Strict core now admits functions with no post. The spec and the trust report must say "no assumed facts", not "every function proves a post". Complicates the doc pass only.
4. **`check` runs translation (verification ergonomics).** `check` gets slower by the translation pass. It runs no solver; matters at scale only.

Open question for the user: should `W-DEF-FALLBACK` (section 3) become an error once B4 and B5 have shipped, so that `def` means "verified or rejected"?

## Open questions for the professor

1. Section 4 replaces pre-solver admission of a same-file callee with assume-guarantee in one solver run plus a post-solver meet. Is that composition sound for the strict-core total-correctness claim when the callee's own verdict and the caller's verdict come from the same solver run (a circular-assumption risk the separate-run sidecar avoided)?
