# B5 consult: the length of a returned result (alias rule for the abstraction cone)

Scoped professor consult, 2026-12-13, during AoC batch B5 step 3. Not a full design pass.
Input: the step-3 stop report (`loop-runs/aoc-b5/inbox/20261213-071905-needs-human.md`) and
proposal (b) from the user. This file is standalone; nothing else was edited.

## Restatement

The proposal: if a body definition `y = x` is on the constraint's path, and `x` is an
`exactLengthBuiltins` call result whose length `L_x` stays outside D, then `L_y` also stays
outside D. The content `y` stays in D. The aim is that a wrong length post over a returned
builtin result reports `refuted`, not `abstraction:app:<builtin>`.

## Context located

1. `compiler/src/LLMLL/AbstractionCone.hs:131-156` (branch): the ABSTRACTION-LEN-EXACT-1 rule and the alias exclusion.
2. `compiler/src/LLMLL/AbstractionCone.hs:284-345`: `coneInput` sorts lhs atoms into facts and path atoms; `coneBit` computes D.
3. `compiler/src/LLMLL/FixpointEmit.hs:3112-3148`: the `result = <body result>` equation goes into `lhsPred`, but `crFacts = postAtoms` does not record it.
4. `loop-runs/aoc-b5/step-3/attempt-1/lr_ret_bug.fq`: the emitted constraint.
5. `docs/design/byte-io-proposal.md:69-72` (Rev 2b item 7): the alias exclusion says "in every other case", with no soundness argument.
6. `docs/roadmap/active.md:575-600`: rows `CONE-DEF-DIRECTION-1` (DECIDE) and `ABSTRACTION-RESULT-LEN-1` (DECIDE). The second row is this exact shape (witness `lumaNbad`).
7. `docs/design/container-length-proposal.md`: no mention of aliases or of a returned result.

## Findings

**F1. The proposal is sound for a body definition.** Class: soundness. The argument extends the ABSTRACTION-LEN-EXACT-1 lemma by one step.

- **In the run:** a body definition `y = x` holds on every run that reaches the constraint. So `len(y_run) = len(x_run)`.
- **In the model M:** `listLen` is a function symbol, so congruence gives `listLen(y) = listLen(x)` from `y = x`.
- **Linking the two:** the existing lemma gives `L_x(M) = L_x(run)` when the right side of the equation for `x` names no D symbol. Therefore `L_y(M) = L_y(run)`.

The goal value then moves from the model to the run, exactly as it does for `L_x`. This holds only when the equation is a definition that is true on every run. It does not hold for an equation the model is free to choose.

**F2. The Rev 2b exclusion was a scope limit, not a soundness finding.** Class: spec-drift. Item 7 lists aliases under "in every other case" (`byte-io-proposal.md:69`) and gives no counterexample. The risk it avoided is direction: which side of a symmetric `=` atom is the definition. That is the `CONE-DEF-DIRECTION-1` question. The risk does not apply when the definition is identified by position, as F4 requires.

**F3. Proposal (b) as written does not make `lr_ret_bug` refute. The result equation is a path atom.** Class: soundness of the analysis; this blocks the proposal as written.

- `FixpointEmit.hs:3144` records only `postAtoms` as facts. The atom `result = _bv_call_list_reverse_0` is therefore a path atom (`coneInput`, `lhsPath`).
- `coneBit` marks the constraint when any path atom names a D symbol (`AbstractionCone.hs:331`). The seed `_bv_call_list_reverse_0` is in D0.
- So the constraint is marked even if `L_result` is outside D. The goal is not the cause; the path atom is.
- `lr_bug` (`lrv`) refutes because its result equation is `result = listLen(r)`. With the length symbol, that equation names `L#r`, not `r`.

The fix therefore has two parts. Both are needed:

- (i) Record the result equation as a definition fact.
- (ii) Add the alias length rule.

**F4. Part (i) is sound when the left side is the fresh `result` binder.** Class: soundness.

- `result` is a fresh binder that only this equation defines.
- A defining equation for a fresh symbol is a conservative extension (Shoenfield, *Mathematical Logic*, 1967, §4.6, definitional extensions).
- Rule (a) of `coneBit` then puts `result` in D whenever the right side names a D symbol. That is the correct content reading.

Keep these as path atoms: the enum domain atom `resultDom`, and the `result$has` / `result$val` pin pair of map-return mode. Neither is needed for B5.

**F5. Side conditions for part (ii).** Class: soundness. An alias `y = x` generates the length equation `L_y = L_x` only under all of these conditions:

- **Source of the equation:** it is the constraint's own result equation (F4), or a let-binder refinement listed in `crLetBinds` and counted by `letFact`.
  - Never a path guard, a pre atom, a callee post, an injected range fact or a contract-side fact.
  - The defined side is the binder (`result` or the let name). It is never inferred from the text of an `=` atom.
- **Right side:** the right side is a variable. It is either a `crLenDefs` key whose lemma counts on this path (C1, C2), or another alias binder that meets these same conditions.
- **Chains:** each link adds one pair `(L#y, {L#x})` to `ciLenEqs`. The existing monotone fixpoint handles chains in any order. `L#y` joins D as soon as `L#x` does.
- **Recognition:** `y` must join `defined` in `lenSymbols`, so that `listLen(y)` reads as `L#y`.

The remaining cases:

- **If and match arms.** Each path has its own constraint, so `result = r` in one arm counts only on that arm's constraint. There the lemma of `r` is on the path.
  - A result that is an `ite` term (B4, `IF-ARG-1`) is not a variable, so it gets no alias. It stays a fallback. That is a completeness gap, not a soundness gap.
- **Result-arm payload binders (step 4, D7a).** A payload binder has no exact `crLenDefs` entry, because its lemma is guarded in `FQOr`. So it never qualifies, and D7a alone governs it.
  - The alias rule must not read a guarded arm lemma as an exact equation.
- **`llmllStrCat` (step 6).** A body call result `r` has the fact `r = llmllStrCat(a, b)`, and `llmllStrCat` is a seed. So `r` is in D through rule (a), and `L_r` stays outside D through the lemma. The alias `result = r` then gives `L_result = L_r`, and `sg` (edge case 3) refutes soundly.
  - A contract-side term such as `strLen(llmllStrCat(a, b))` is a length of a UF term, not of a variable. The rule does not apply, and the seed marks it. The alias rule does not change `e6_cl_len_bug`.
- **Contract or pre equations.** Never an alias source. A pre is a guard (`crGuards`), so its atoms stay path atoms.

**F6. `bytes-widen` needs no separate rule.** Class: scope. P2 reflects `bytes-widen b` as `⟦b⟧` (`byte-io-proposal.md:279`), so no new binder or equation exists. `(let [y (bytes-widen x)] …)` gives the let equation `y = x`, and the alias rule covers it. That is sound, because P2 made the identity exact. Remove `bytes-widen` from the exclusion text, since the exclusion no longer applies.

**F7. The change resolves open rows and changes pinned cells.** Class: scope.

- Parts (i) and (ii) resolve `ABSTRACTION-RESULT-LEN-1` for variable results: witness `lumaNbad` becomes `refuted`.
- They change the cells `M3` and `M4B` of `scripts/tests/test_examples_bytes_1.py` and the expectation in `examples/y4m/tools/mutants.py`. The B5 plan does not list these files; the amendment must list them.
- `examples_check.sh` and the census can show other fallback to refuted changes. Under the user's rule, each new refutation stops for a decision unless the amendment lists it.
- `CONE-DEF-DIRECTION-1` stays open: its let-bound index case is a `Map_select` definition, not an alias.

## Recommendation

1. **Adopt (b) with part (i) added.** Record the plain `result = e` equation as a definition fact for the cone. Add the alias length rule under the F5 conditions. Do it in step 3, because step 5's string twins depend on it.
2. **Keep the step's twins as `_refuted`.** This covers `lr_ret_bug`, `lpr_bug` and the nine step-5 string twins.
3. **Make the amendment list the expected verdict moves:**
   - `M3` and `M4B` of `test_examples_bytes_1.py`, plus the `mutants.py` expectation;
   - the existing `string-from-code` and `bytes-make` returned-result cases, which the implementer measured.

   Any other new refutation stops the step.
4. **The loop must carry these must-fail tests and mutations:**
   - **N1 (path guard is not an alias):** `(if (= ys (list-reverse xs)) …)`, with a wrong length post over `ys` and `ys` a parameter. It must not refute through the guard.
   - **N2 (callee post is not an alias):** a callee with post `(= result xs)`, called on an exact builtin result. The cone must treat the callee result as before.
   - **N3 (chain):** `let y = r`, `let z = y`, return `z`, wrong length post. It refutes. Mutation: drop the chain step, and the cell must fail.
   - **N4 (D right side):** `let n = (string-code-at s 0)` (reflected as `strCode`), `r = (range 0 n)`, return `r`, length post `n + 1`. It must stay a fallback, because `L_r` names `n` in D.
   - **N5 (bound, not exact):** a returned `list-filter` with a wrong length post. It stays a fallback (`_abstr`).
   - **N6 (true post):** returned results with correct length posts stay SAFE and body-faithful.
   - **Mutations:**
     - (m1) Count a pre atom as an alias source. N1 or a pre-variant cell must fail.
     - (m2) Drop part (i). `lr_ret_bug` must fail.
     - (m3) Read an alias in both directions. N1 must fail.
5. **Version change.** `checker_soundness_version` changes once for B5, at step 9, as planned. This rule changes cone classification, so the CHANGELOG entry must name `ABSTRACTION-RESULT-LEN-1` as closed by it.

## Open questions for the language-team

1. Confirm that `ABSTRACTION-RESULT-LEN-1` closes under this rule for variable results, and file the `ite`-result completeness gap (F5) as its residue, or decide that the residue stays in the row.
