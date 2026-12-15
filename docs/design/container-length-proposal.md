---
name: container-length-proposal
title: "CONTAINER-LENGTH (batch B5): length facts for the list and string builtins, and map values that pass through calls"
status: "Rev 1, SETTLED 2026-12-09 (user-approved) — professor amendments folded. Batch B5 of docs/design/aoc-batching-proposal.md (Rev 0a, order 2, usability first). Opens the sealed-builtin axiom set of LLMLL.md §13.12 once, for length lemmas only (user-approved 2026-12-08). Review: docs/design/aoc-designs-review.md, folded in the appendix."
date: 2026-12-08
author: language-team
rows: "LIST-TAIL-MATCH-1 (G1, DECIDE), LIST-LEN-AXIOM-1 (G1, DECIDE), LIST-SLICE-1 (G7, PLAN; its length facts only), STRING-RESULT-FRAG-1 (G3, DECIDE), TABULATE-MAP-ARG-1 (G7, DECIDE), MAP-PUT-LET-1 (G1, MEASURE), DECREASES-IF-GUARD-1 (G1, MEASURE; the descent half here, the guard half in docs/design/if-term-proposal.md)."
consumers: [user, professor, compiler-engineer, documentation-lead]
---

> **User decisions 2026-12-08.** Opening the §13.12 builtin axiom set for length facts, under this proposal's admission rule (linear, true in both runtimes, no content, disclosed in the trust report, two parity cells each), is APPROVED. The rest awaits the professor review. Settlement 2026-12-09: Rev 1 SETTLED as written.


# CONTAINER-LENGTH (batch B5): length facts for the list and string builtins, and map values that pass through calls

> **Rev 1 (2026-12-08).** Folds the professor review [`aoc-designs-review.md`](aoc-designs-review.md) (H1, H3, H6, H10.3; recommendations B5-1 to B5-4). Changes from Rev 0: (1) a lemma is **exact** only when it is functional; `list-filter`, `string-trim` and `int-to-string` are **bounds** and do not join `exactLengthBuiltins` (H1); (2) parity is an exhaustive small-scope check over both runtimes, the codegen cached-array path included (H3); (3) both arm lemmas of each `Result` builtin are emitted, each only in its own arm (H6); (4) each function's trust-report line names the lemmas its verdict rests on (B5-4); (5) new drift finding D3 (`string-trim`). The user question of Rev 0 is answered (approved) and the professor question is answered (H6). The full mapping is in the appendix.

## Restatement

A recursion over a list or a string cannot discharge its `(decreases (list-length xs))` or `(decreases (string-length s))`, because no list or string builtin tells the solver the length of its result. A body that builds a string or a list falls back for the same reason. The AoC agents worked around this by turning lists into index maps and strings into `bytes`. This proposal gives each list and string builtin a length lemma on the channel the bytes builtins already use: a fresh result term with an assumed, disclosed length fact and no content fact. It also lets a map value pass through a `let` or a call argument, and lets `bytes-tabulate` take a map argument.

## Context located

1. `LLMLL.md:3553` (§13.12, "The sealed-builtin axiom set"): fourteen operations carry an assumed post. Seven of them (`bytes-make`, `bytes-tabulate`, `bytes-slice`, `bytes-concat`, `bytes-concat-many`, `bytes-to-list`, `bytes-from-string`) carry a length lemma only, on a fresh term. `bytes-to-list` already asserts `listLen(result) = bytesLen(b)`, so `listLen` is already in the trusted vocabulary.
2. `LLMLL.md:3555` (the five ground-fact families): `measure-nonneg` gives `m(t) ≥ 0` for each occurring `strLen`, `listLen` and `bytesLen` term.
3. `LLMLL.md:3559` and the CALL-RESULT-MARK-1 / ABSTRACTION-LEN-EXACT-1 rule (byte-io Amendment Rev 2b): an UNSAFE answer that rests on a fresh term's content falls back as `abstraction:app:<name>`; one that rests only on a length lemma is a refutation.
4. `compiler/src/LLMLL/FixpointEmit.hs:6160-6171`: `string-length`, `list-length` and `bytes-length` on a variable translate to `strLen`, `listLen` and `bytesLen`. `FixpointIR.hs:99`: lists have one opaque sort, `FQList`.
5. `FixpointEmit.hs:6340-6360`: `string-from-code` is the model for a string builtin with a length lemma (a `CallVC` with a `"lemma"` part, `strLen(r) = 1`).
6. `FixpointEmit.hs:6414-6460`: the `bytes-tabulate` arm. `tabulateParamOk` restricts the generator's parameter types, and `translateArg` passes each extra argument as one term, so a map argument (two components) is refused.
7. `FixpointEmit.hs:3893-3960` `expandMapLets` and `mapRetChain`: a pure map `let` is substituted into its body, and a contracted call inside the chain refuses the chain.
8. `LLMLL.md` §13.5 (`:3064`) and §13.6 (`:3101`): the signatures. `list-head`, `list-tail` and `list-nth` return `Result`. `string-slice` clamps both indices into `[0, string-length s]`.
9. `compiler/src/LLMLL/RuntimePure.hs:245` and `CodegenHs.hs:1073`: `string_upper = map LChar.toUpper`, one character for one character. The length lemma for `string-upper` and `string-lower` rests on this.
10. `docs/design/collect-order-1-proposal.md` Rev 0: deferred LIST-LEN-AXIOM-1 because §13.12 called the set closed. No consumer existed then; the Netpbm, Y4M and AoC work are three consumers now.
11. The row records in `docs/roadmap/active.md` and the witnesses `scripts/tests/fixtures/aoc2026/frontend/b5_*`, `verifier/i7_string_build.llmll`, `verifier/i8_int_to_string.llmll`, `verifier/i10_tabulate_map.llmll`.

**Spec drift (finding D1).** §13.12 says the axiom set is closed. LIST-SLICE-1's settled PLAN (2026-11-02) already gives `list-take` and `list-drop` length facts "through the same path as LIST-LEN-AXIOM-1". The two statements cannot both hold. This proposal resolves it by opening the set once, for length lemmas, with a written rule for what may enter.

**Spec drift (finding D2).** §5.3.3 says let-bound put/get pipelines and cross-call map assume-guarantee discharge (MAP-PUT-LET-1). A let-bound `map-put` passed to a map-taking callee falls back (`Refused by: app:map-put`). The engineer measures which half of the sentence ever held (step 0 below) before the spec text changes.

## Design proposal

### The admission rule for a length lemma

A builtin may carry a length lemma when all four conditions hold:

1. The lemma is a QF-LIA formula over `strLen`, `listLen`, `bytesLen`, the builtin's integer arguments, and the lengths of its container arguments.
2. The lemma is true of both runtimes, the `llmll test` evaluator (`RuntimePure.hs`) and the built program (`CodegenHs.hs`), for every input, the boundary inputs included.
3. The lemma says nothing about content. The result stays a fresh term (CALL-RESULT-MARK-1), so a refutation that rests on content falls back.
4. The trust report discloses it as `codegen-determined`, named per builtin, as the existing fourteen are.

**Exact and bound lemmas (Rev 1, H1).** A lemma that meets the rule is either *exact* or a *bound*. A lemma is exact when it is functional: it defines the result length as a function of the argument lengths and the integer arguments. Then every length model of a constraint is realized by concrete containers. A lemma is a bound when the true length also depends on content or on a non-linear function of an argument. Only exact lemmas join `exactLengthBuiltins` (`AbstractionCone.hs`). An UNSAFE answer that rests only on exact lemmas is a refutation. An UNSAFE answer that rests on a bound lemma falls back as `abstraction:app:<name>`, exit 0. A bound still proves: a post that follows from the bound verifies.

Rev 0 said every admitted lemma is exact. That was false. The professor's counterexample is edge case 8: a correct `digits` function would be refuted at `S(r) = 2`.

### The lemma set

`L(x)` is `listLen(x)`, `S(x)` is `strLen(x)`, `r` is the fresh result. `clamp(v) = min(max(v, 0), S(s))`.

| Builtin | Lemma | Kind |
|---|---|---|
| `list-empty`, `[]` | `L(r) = 0` | exact |
| `list-prepend x xs` | `L(r) = L(xs) + 1` | exact |
| `list-append xs x` | `L(r) = L(xs) + 1` | exact |
| `list-reverse xs`, `list-sort xs`, `list-sort-by xs k`, `list-map xs f` | `L(r) = L(xs)` | exact |
| `list-filter xs p` | `0 ≤ L(r) ≤ L(xs)` | **bound** |
| `range a b` | `L(r) = max(0, b − a)` | exact |
| `list-take n xs` (LIST-SLICE-1) | `L(r) = max(0, min(n, L(xs)))` | exact |
| `list-drop n xs` (LIST-SLICE-1) | `L(r) = max(0, L(xs) − max(0, n))` | exact |
| `list-split-at n xs` (LIST-SLICE-1) | the two lemmas above on `first r` and `second r` | exact |
| `list-tail xs` | Success arm, payload `t`: `L(xs) ≥ 1 ∧ L(t) = L(xs) − 1`. Error arm: `L(xs) = 0` | exact as a pair |
| `list-head xs` | Success arm: `L(xs) ≥ 1`. Error arm: `L(xs) = 0` | exact as a pair |
| `list-nth xs i` | Success arm: `0 ≤ i < L(xs)`. Error arm: `¬(0 ≤ i < L(xs))` | exact as a pair |
| `string-concat a b` | `S(r) = S(a) + S(b)` | exact |
| `int-to-string n` | `S(r) ≥ 1` | **bound** |
| `string-slice s a e` | `S(r) = max(0, clamp(e) − clamp(a))` | exact |
| `string-char-at s i` | `S(r) = ite(0 ≤ i < S(s), 1, 0)` | exact |
| `string-lower s`, `string-upper s` | `S(r) = S(s)` | exact |
| `string-trim s` | `0 ≤ S(r) ≤ S(s)` | **bound** |

The exact rows are the membership list of `exactLengthBuiltins` (review B5-1). The three bound rows stay outside it.

The three `Result` rows are **tag-correlated**: each arm assumes its own conjunct under its own tag, as a payload refinement is assumed under its tag (PAYLOAD-REFINE-GUARD-1, `LLMLL.md:1240`). This gives LIST-TAIL-MATCH-1 its descent: in the `Success` arm of `(match (list-tail xs) …)`, `L(t) < L(xs)`.

**Rules for the arm lemmas (Rev 1, H6, B5-3).** The emitter emits both arm lemmas of a `Result` builtin, never one alone. One arm lemma alone is a bound, and a refutation that rests on it would be false (H1). Each arm lemma enters only the constraints of its own arm. The payload content (the element from `list-head` or `list-nth`) stays abstract. With these rules the pair characterizes the tag by lengths in both directions, so a refutation that rests on the pair and on exact lemmas is exact. A refutation that also reads the payload content falls back under the existing cone rule.

**Out of the set, on purpose.** `string-split`, `string-concat-many`, `regex-*`, `map-keys` and `map-entries` get no lemma. Each has no consumer that needs one, or (for `map-keys`) needs a map-size measure that does not exist. `list-fold` and `list-contains` return no container.

### STRING-RESULT-FRAG-1: the decision

Give `string-concat` and `int-to-string` the length lemmas above. Do not exempt generators reached only from `check` blocks from the strict gate: an exemption would let an unproved function into a "verified core". The `no-post` half of the row (a recursive no-post shell rejected by the strict gate) is NOPOST-BODY-VC-1, batch B3.

### LIST-LEN-AXIOM-1 and LIST-TAIL-MATCH-1: the decision

Open the set once, by the admission rule above, for the list rows of the table. List recursion stops being partial. The literal `[]` and `list-empty` stop refusing in a body (`app:list-empty`), because they now translate to a fresh `FQList` term with `L(r) = 0`.

### TABULATE-MAP-ARG-1: the decision

Admit an extra argument at any sort the call channel passes: int, bool, string, a byte array, and an array-encodable map. A map argument passes as its two components (`a$has`, `a$val`), and the generator's `pre` and `post` are substituted by component. This uses the substitution that MAP-RET-CALL uses for a map-returning callee. T2 (the generator's `pre` at each index) stays a call-site obligation, so `call-pre unchecked: mk2 -> g2` stops being printed. §13.12 keeps `T1 … Tk` as written.

### MAP-PUT-LET-1: the decision, after a measurement

**Step 0 (engineer, MEASURE).** Run the §5.3.3 map examples and the `frontend/b5_*` witnesses on main. Record which shapes discharge. If the cross-call sentence never held, the spec sentence is drift D2 and is corrected in the same release.

**Rule.** A pure map term (a `map-put`/`map-empty` chain over call-free operands) is admitted as a call argument, passed as its component pair. A `let` whose right side is a contracted call may stand inside a map-return chain as one step: prove the callee's `pre`, assume its `post` on the binder, continue the chain. A map whose value type is a user sum stays outside the map class: the admitted value classes are `{int, bool, string}` (§13.12), and this proposal does not widen them.

### DECREASES-IF-GUARD-1, descent half

With the `string-slice` lemma and the guard arms of `docs/design/if-term-proposal.md`, the row's witness discharges:

```
(if (string-empty? s) 0 (+ 1 (slen (string-slice s 1 (string-length s)))))
guard ¬(S(s) = 0); r = string-slice s 1 S(s); S(r) = max(0, S(s) − 1) = S(s) − 1 < S(s)
```

The list form discharges through the `list-tail` Success-arm lemma. A recursion that also reads `string-code-at` still discharges, because the descent goal reads only lengths. FALLBACK-ATTRIB-2 owns the separate fact that the current blame names `app:string-code-at`.

### Surface and schema

No surface change, no JSON-AST change. The list builtins of LIST-SLICE-1 are its own PLAN (§13.5 rows, signatures, codegen), not this proposal's. The trust report gains new builtin names in its `codegen-determined` rows.

**Per-function disclosure (Rev 1, B5-4).** The trust-report line of each function names the lemmas its verdict rests on, as `collectBuiltinAxioms` already does for the existing fourteen. A reader must see, for each verified function, which length lemmas it trusts, and whether each is exact or a bound. If `docs/llmll-trust-report.schema.json` enumerates the axiom builtins, the enum grows, and `trust_report_version` increases by a minor version (the release rule: a new enum value raises the schema version).

## Edge cases and degenerate inputs

1. **Positive witness, list descent.** `(def-shell count [xs: list[int]] -> int (post (>= result 0)) (decreases (list-length xs)) (match (list-tail xs) ((Success t) (+ 1 (count t))) ((Error e) 0)))`. Expected: the descent `L(t) < L(xs)` holds in the Success arm; `decreases` discharges; the post verifies. Bug twin `(post (>= result 1))`: refuted at `L(xs) = 0` on the Error arm, and the refutation rests only on a length lemma, so it is a refutation, not a fallback. Channel: contract (descent, post).
2. **`string-slice` at its boundaries.** `(string-slice s 5 2)`, `(string-slice s -3 1)`, `(string-slice s 0 1000)` on a 4-character `s`. Expected lengths 0, 1, 4. The `clamp` form gives the same. Each is a PBT parity cell against both runtimes. Channel: trust (the lemma is an axiom); the parity cell is the check.
3. **A wrong length lemma would give a false `verified`.** If `string-concat` claimed `S(r) = S(a) + S(b) + 1`, a post `(> (string-length result) (string-length a))` with `b = ""` would verify falsely. Expected: the parity cell catches any such error before release, because it compares the lemma with the runtime on `""` inputs. This is the reason condition 2 of the admission rule names both runtimes. Channel: trust.
4. **Non-ASCII and lone surrogates.** `(string-upper "straße")` has length 6 in, 6 out (`ß` stays `ß`, `LLMLL.md` §13.6). A lone surrogate from argv is one `Char`. Expected: `S` counts code points in both runtimes; lemma holds. Channel: trust (parity cell).
5. **`list-nth` with a negative index.** `(list-nth xs -1)`. Expected: the Error arm assumes `¬(0 ≤ −1 < L(xs))`, which is true. A Success-arm body is unreachable and its goals are vacuous only on that arm, which is the run-time truth. Channel: contract.
6. **Content stays abstract.** `(post (= result (string-concat a b)))` on a body `(string-concat a b)`, and a post that reads `(string-char-at result 0)`. Expected: the first verifies through equality of the fresh term with itself (it is the same `CallVC` result). The second falls back with `abstraction:app:string-concat`, exit 0. Channel: contract, then the abstraction fallback (§5.3.4).
7. **TABULATE-MAP-ARG-1 witness.** `(bytes-tabulate n g2 m)` with `g2`'s `pre` `(map-has m i)` and the caller's `pre` `(map-has m 0)` only. Expected: T2 is refuted at `ι = 1` (the generator's `pre` fails for index 1). With a caller `pre` that covers `0 ≤ ι < n`, T2 holds. Channel: contract (call-site obligation).
8. **A bound lemma under a refutation (Rev 1, H1).** `(def-shell digits [n: int] -> int (pre (and (>= n 0) (< n 10))) (post (<= result 1)) (string-length (int-to-string n)))`. The post is true for every `n` in `[0, 9]`. The solver finds a model with `S(r) = 2`, which the bound `S(r) ≥ 1` allows. Expected: `int-to-string` is a bound, so the UNSAFE answer falls back as `abstraction:app:int-to-string`, exit 0. It is not refuted. A post `(>= result 1)` on the same body verifies. Channel: contract, then the abstraction fallback. This is a must-not-refute cell for the soundness adversary.
9. **One arm lemma must not leak (Rev 1, H6).** A `match` on `(list-head xs)` whose Error arm returns `0` and whose Success arm reads `(list-length xs)`. Expected: the Error arm's constraints contain `L(xs) = 0` and not `L(xs) ≥ 1`. A lemma placed in the wrong arm makes one arm vacuous: a post false on that arm would verify. Channel: contract. This is a must-fail cell for the soundness adversary.

## Verification mapping

| Obligation or fact | Channel | Fragment | Cite |
|---|---|---|---|
| Each length lemma | trust (assumed post, disclosed as `codegen-determined`) | QF-LIA over uninterpreted `strLen`/`listLen`; `max`, `min` and the `clamp` are `ite` over linear terms | `LLMLL.md` §13.12 axiom set; §5.3.3 |
| Tag-correlated `Result` lemmas | trust, assumed under the arm's tag | QF-LIA | `LLMLL.md:1240` (payload refinement under its tag) |
| `decreases` over `list-length` / `string-length` | contract (descent) | QF-LIA | §4.2; `LLMLL.md:1290` matrix row for recursive `EApp` |
| `bytes-tabulate` T2 with a map argument | contract (call-site) | QF arrays + LIA | §13.12 T1-T3 |
| Pure map term as a call argument | contract (callee `pre` over components) | QF arrays + LIA | §5.3.3 array class |

Nothing escapes to Lean. The lemmas grow the trusted base: that is the cost, and the disclosure and the parity cells are how it is paid.

**Parity checks (Rev 1, H3, B5-2).** Random property cells sample a lemma; they do not decide it. Each lemma therefore gets an exhaustive small-scope check, in addition to a random property, on both runtimes: the `llmll test` evaluator (`RuntimePure.hs`, including the `_ref` versions) and a built program (`CodegenHs.hs`, including the cached-array path for `string-char-at` and `string-slice`, STR-INDEX-LINEAR-1). The scope:

- every string of length 0 to 3 over an alphabet of one ASCII letter, a space, `ß`, one non-BMP character and one lone surrogate;
- every list of length 0 to 4;
- every integer argument in `[-3, 6]`, which covers negative, zero, in-range and out-of-range indices and a transposed slice pair.

A bound lemma is checked as a bound; an exact lemma as an equation. A lemma that fails one point on one runtime does not ship.

## Affected surface

- `compiler/src/LLMLL/FixpointEmit.hs`: one `bodyToPredM` arm per builtin of the table, on the `string-from-code` pattern; the tag-correlated `Result` arms for `list-head`, `list-tail`, `list-nth`; `sealedAxiomBuiltins` and `collectBuiltinAxioms` (the disclosed set); `tabulateParamOk` and the tabulate `translateArg`; `translateCallArg` (pure map term); `mapRetChain` (a call step).
- `compiler/src/LLMLL/TrustReport.hs`: the new axiom names.
- `docs/llmll-trust-report.schema.json`: the enum, if the axiom names are enumerated (minor version).
- `LLMLL.md` §13.12 ("Fourteen operations" becomes the admission rule plus the list), §13.5 and §13.6 (a "Verification" note per row with a lemma), §5.3.3 (drift D2, after step 0).
- `checker_soundness_version`: increase it. Old sidecars were computed without the lemmas.
- `codegen_semantics_version`: no change. The lemmas describe the current runtime; they do not change it.
- Tests: the PBT parity cells, the AoC witnesses `frontend/b5_*`, `verifier/i7*`, `verifier/i8*`, `verifier/i10*`, and the DECREASES-IF-GUARD-1 witnesses. Each new test file needs its CI pin.

## Risks and open questions

1. **A lemma false on one runtime.** Soundness. Source: admission condition 2; `CodegenHs.hs` and `RuntimePure.hs` implement each builtin separately, and codegen has a second, cached-array path for `string-char-at` and `string-slice` (`CodegenHs.hs:304`). Bite: blocks the release until the exhaustive small-scope check passes on every path. A false lemma gives a false `verified`.
1a. **A bound lemma treated as exact (Rev 1, H1).** Soundness (false refutation). Source: `exactLengthBuiltins` in `AbstractionCone.hs`. Bite: blocks if `list-filter`, `string-trim` or `int-to-string` enters the list. Edge case 8 is the cell that catches it.
2. **The `Result` arm lemmas depend on the match encoding.** Soundness. Source: SCRUT-* rows of AoC batch 4 and v0.45.2, where tag facts in the wrong constraint environment gave false verdicts. Bite: complicates. The arm lemma must sit only in its arm's constraints, like a payload refinement. The soundness-adversary pass must try a lemma that leaks to the other arm.
3. **Census volume.** Verification-ergonomics. List and string bodies that fall back today become faithful, and some become refuted. A refutation on an unchanged file is a new true finding only when its counterexample replays; each must be checked by replay before release.
4. **The trusted base grows by about twenty axioms.** Scope. Source: §13.12's "closed" sentence and COLLECT-ORDER-1's deferral. Bite: a policy cost, accepted by the user on 2026-12-08 under the admission rule.
5. **Drift D3: `string-trim` (Rev 1, H10.3).** Spec drift. `RuntimePure.hs:173` trims with `isSpace`, which also strips `\v`, `\f` and U+00A0. `LLMLL.md:3117` names four characters. The bound lemma `S(r) ≤ S(s)` holds either way, so this does not block B5. It is out of this batch's scope; it should be filed as its own roadmap row (documentation-lead's slot), with the choice between correcting the spec and narrowing the runtime.

## Open questions for the user

None open. Rev 0's question (open §13.12 for length lemmas) was approved on 2026-12-08.

## Open questions for the professor

None open. Rev 0's question (is a refutation on a tag-correlated arm lemma exact?) is answered in review H6: yes, when both arm lemmas are emitted and each stays in its own arm. Edge case 1's bug twin is a refutation.

## Appendix: review fold (Rev 1)

Source: [`aoc-designs-review.md`](aoc-designs-review.md), professor, 2026-12-08.

| Finding | Disposition | Where in Rev 1 |
|---|---|---|
| H1 bound lemmas called exact (false refutation) | Accepted | "Exact and bound lemmas"; Kind column of the lemma table; edge case 8; risk 1a |
| H3 parity cells sample; codegen has a second path | Accepted | "Parity checks"; risk 1 |
| H6 tag-correlated arm lemmas exact on two conditions | Accepted; answers the Rev 0 professor question | "Rules for the arm lemmas"; edge case 9; open questions |
| H10.3 `string-trim` drift | Accepted as a finding; routed out of scope | Risk 5 (drift D3); to be filed as a roadmap row |
| B5-1 membership list of `exactLengthBuiltins` | Accepted | Kind column; sentence under the table |
| B5-2 exhaustive small-scope parity, both runtimes | Accepted, scope as the review states | "Parity checks" |
| B5-3 both arm lemmas, each in its own arm | Accepted | "Rules for the arm lemmas" |
| B5-4 per-function lemma disclosure | Accepted | "Per-function disclosure" |

No finding was rejected.

## Appendix — Professor review log (implementation consults, AoC batch B5)

Three scoped consults were run while the plan was implemented (loop run `aoc-b5`). Each was adopted by an operator amendment or a user decision. The rule set shipped in v0.49.0.

| Consult | Question | Disposition | Where it landed |
|---|---|---|---|
| [`b5-concat-contract-consult.md`](b5-concat-contract-consult.md) (2026-12-12) | Edge case 6: `string-concat` in a clause | Adopted with five conditions: a `reflection` part `r = llmllStrCat(a, b)` on each body call; the clause term `llmllStrCat(x, y)` through `wd1`/`wdSeq`; `llmllStrCat` a clause-1 seed (F1); the swapped twin falls back, a length-only twin is refuted (F2); the symbol stays uninterpreted on liquid-fixpoint 0.9.6.3.7 (F3, measured). F4 (no clause lemma) withdrawn by user decision 5: the clause term gets the lemma through `injectRangeFactsLabeled` (ground-fact family `string-concat-length`). Context item 6 corrected 2026-12-14 (see the strlit consult, F4). | Plan step 6, `d54124c7`; `LLMLL.md` §5.3.5, §13.12 |
| [`b5-result-alias-consult.md`](b5-result-alias-consult.md) (2026-12-13) | A wrong length post over a returned builtin result fell back | Adopted as operator amendment 3: (i) the plain `result = e` equation is a cone definition fact (F3, F4); (ii) an alias `y = x` from the result equation or a counted `let` binder carries `L_y = L_x` under the F5 conditions. `bytes-widen` needs no rule (F6). Closes `ABSTRACTION-RESULT-LEN-1` for variable results (F7); the `ite` result is the residue (open question 1, filed as `ABSTRACTION-RESULT-LEN-1 residue (1)`). | Plan step 3, `fe094a53`; hspec B5-ALIAS |
| [`b5-strlit-cone-consult.md`](b5-strlit-cone-consult.md) (2026-12-13) | The concat reflection pulled a string literal into D, so `rep_bug` fell back | Option (a′) adopted as operator amendment 8: `strLen(strlit_k)` is a length symbol outside D when its injected length fact is present; freezing the literal is unsound (F1, F2). The one-direction reading (b) is deferred to `CONE-DEF-DIRECTION-1` with a single-application condition (F3). F4 corrects the concat consult; F5 is filed as `SMT-STR-SORT-1`. | Plan step 6, `d54124c7`; hspec B5-STRLIT |

The three consults stay in `docs/design/` beside this proposal. No finding was rejected; F4 of the concat consult was withdrawn by the user, not by the consult.
