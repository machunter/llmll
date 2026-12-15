# B5 consult: a string literal inside the concat reflection (abstraction cone)

Scoped professor consult, 2026-12-13, during AoC batch B5 step 6. Not a full design pass.
Input: the step-6 stop report (`loop-runs/aoc-b5/inbox/20261213-161243-needs-human.md`,
`step-6/attempt-1/report.md`). Earlier B5 consults: `b5-concat-contract-consult.md`,
`b5-result-alias-consult.md`. This file is standalone; nothing else was edited.

## Restatement

Step 6 adds the body reflection fact `r = llmllStrCat(acc, strlit_…)`. The seed `llmllStrCat` is in
D. Cone rule (a) then pulls every symbol of the fact into D, the literal constant included. The length
equation `L_r = strLen(acc) + strLen(strlit_…)` then names a D symbol, so `L_r` joins D. The
refutation of `rep_bug` is withdrawn. A parameter in place of the literal is frozen, so it refutes.

## Context located

1. `compiler/src/LLMLL/FixpointIR.hs:80-95`: `strlitConst` is an injective name for each literal, and `strlitLen` is its code-point length.
2. `compiler/src/LLMLL/FixpointEmit.hs:1277-1292`: each literal gets exactly two kinds of injected fact, a length fact and distinctness facts (`injectStrLitLen`, `injectStrLitDistinct`). These are recorded in `crInjected`.
3. `compiler/src/LLMLL/AbstractionCone.hs` (branch): `coneFrozenHeads`, `lenSymbols`, and the length fixpoint of ABSTRACTION-LEN-EXACT-1.
4. `step-6/attempt-1/report.md:108-112`: the liquid-fixpoint 0.9.6.3.7 preamble declares `(define-sort Str () String)` and `strLen` as `str.len`.
5. `docs/design/b5-concat-contract-consult.md:29, 59-66`: context item 6 says `Str` is not the SMT string theory, and F3 says to keep the concat symbol opaque.
6. `docs/roadmap/active.md:575` (`CONE-DEF-DIRECTION-1`): the open question of reading a definition in one direction.

## Findings

**F1. Option (a), freezing `strlit_*`, is not sound as stated.** Class: soundness.

- The cone may freeze a symbol only when its value in the model can stand for its value in the run. A parameter meets this, because any value is a possible input.
- A literal has one value in the run, but the solver does not fix its content. The only facts on it are its length and its distinctness from other literals (`FixpointEmit.hs:1281-1284`). So the model may give `strlit_000023` the content `"a"`, not `"#"`.
- A renaming of characters could map the model's choice back to the true literal, but only for one literal at a time. With literals `"ab"` and `"ba"`, the model may give one of them `"aa"`. No renaming of characters maps `"aa"` to `"ab"`.
- So a frozen literal can let content that does not occur in the run reach a refutation. Reject plain freezing.

**F2. The length of a literal is exact, and that is all `rep_bug` needs.** Class: soundness. This is option (a′).

- The injected fact `strLen(strlit_k) = n` holds in the run, since `strlitLen` equals the runtime code-point length (`FixpointIR.hs:90-95`).
- So `strLen(strlit_k)` can be a length symbol `L#strlit_k`, separate from the literal's content. This is the ABSTRACTION-LEN-EXACT-1 argument with a literal in place of a call result.
- `L#strlit_k` stays outside D only when its length fact is injected in this constraint (`crInjected`, condition C1 by position). The content `strlit_k` may still join D through rule (a).
- With this rule, `L_r = L#acc + L#strlit` names no D symbol in `rep_bug`. Here `acc` is a parameter, which is frozen. So the refutation is reached again.

**F3. Option (b), reading the reflection in one direction, is sound only with one more condition. Defer it.** Class: soundness and scope.

- A fact `r = f(t1, t2)` with a fresh `r` is a definitional extension only while `f` has a single application in the constraint.
- With two applications, `r1 = f(a, b)` and `r2 = f(c, d)`, congruence gives `(a = c ∧ b = d) ⇒ r1 = r2`. If the abstract part of the model forces `r1 ≠ r2`, the arguments must differ, and those arguments may be outside D. That is the reverse flow `CONE-DEF-DIRECTION-1` describes (Ackermann reduction, Bryant, German and Velev 2001).
- So (b) needs the condition "exactly one application of the seed UF in the scanned predicates of the constraint". It also changes a DECIDE row's answer.
- B5 does not need (b) for its witnesses. Leave it in `CONE-DEF-DIRECTION-1`, and record this condition there.

**F4. The preamble fact corrects a statement in the concat consult, but not its recommendation.** Class: spec-drift.

- Context item 6 of `b5-concat-contract-consult.md` is wrong on liquid-fixpoint 0.9.6.3.7: `Str` is the SMT `String` sort, and `strLen` is `str.len`.
- F3 of that consult still holds. `llmllStrCat` is an opaque declared function, so the theory does not interpret its content. The implementer confirmed this.
- The literal `str.++` check must read only the emitted constraints. liquid-fixpoint's own preamble defines `concatString` with `str.++` for every program, so a check over the whole file always fails.

**F5. The SMT String sort does not break SAFE soundness, but it needs a documented argument.** Class: soundness (low) and spec-drift.

- The SMT-LIB 2.6 string theory has the alphabet `0 … 0x2FFFF`. Code points above `0x2FFFF` are not characters there.
- A SAFE answer needs each run state to have a model with the same lengths and the same equalities. Content reaches the solver only through equality, `str.len` and opaque UFs (`strCode`, `llmllStrCat`).
- So an injective renaming of the characters of one run maps it into the alphabet. One run uses far fewer than 196,608 distinct characters, so such a renaming exists. The UFs take any value at the renamed points.
- This argument fails if an emitted constraint ever uses an interpreted content operation, such as `str.at`, `str.to_code` or `str.++`. File a row that states the argument and adds a check that no emitted constraint uses one. It does not block B5.

## Recommendation

1. **Adopt (a′) in step 6.** A `strLen` term over a `strlit_*` constant reads as a length symbol `L#strlit_k`. That symbol stays outside D when its injected length fact is present in this constraint. The literal's content stays subject to rule (a). Do not freeze `strlit_*`.
2. **Keep `rep_bug` as `_refuted`.** It then needs no exception.
3. **Must-fail tests and mutations:**
   - **T1 (literal content is not trusted):** a function whose refutation needs the content of a literal must not refute. Example: `(string-code-at (string-concat a "#") (string-length a))` with a false post. It stays a fallback, because `strCode` is a seed.
   - **T2 (literal length):** `(string-concat a "#")` with a wrong length post refutes. With a correct post it is SAFE.
   - **T3 (two literals):** `(string-concat "ab" "ba")` with a wrong length post refutes. A post that claims the result equals `"abba"` stays a fallback or is not proved. It never refutes on literal content.
   - **T4 (injected fact required):** a hand-built constraint with no injected length fact for the literal. `L#strlit` must join D.
   - **Mutation m1:** freeze `strlit_*` in place of (a′). T1 or T3 must fail.
   - **Mutation m2:** drop the injected-fact condition. T4 must fail.
4. **Record F3** as the condition for `CONE-DEF-DIRECTION-1`. Record F4 and F5 for the documentation pass, with one new row for F5, for example `SMT-STR-SORT-1`.
5. **The step-6 F3 check:** scope it to the emitted constraints and the declarations LLMLL writes. Exclude the fixed liquid-fixpoint preamble.
