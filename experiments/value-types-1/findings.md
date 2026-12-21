# VALUE-TYPES-1: findings

## Pilot, 2026-12-19

LLMLL v0.49.0, `claude-sonnet-5-5`, Claude Code 2.1.353, 1 run for each cell (n = 4). Files: `pilot/`. **The pilot is not evidence for or against the types.** It tests the experiment.

| Run | Pass | Hidden tests | Cost | Time | Failed `verify` runs | Lines of the file that changed |
|---|---|---|---|---|---|---|
| Change (C1), contracts | yes | 45 of 45 | $0.106 | 45 s | 0 of 1 | 16 |
| Change (C1), types | yes | 45 of 45 | $0.088 | 39 s | 0 of 1 | 7, two of them comments |
| New code (N1), contracts | yes | 45 of 45 | $0.079 | 58 s | 3 of 4 | |
| New code (N1), types | yes | 45 of 45 | $0.087 | 58 s | 2 of 3 | |

Total: $0.36 of the $20 limit.

### What the pilot shows

1. **The tasks are too easy.** All four runs passed. With results like these, 70 runs cannot show a difference in pass rate.
2. **One text replacement did the whole change in both arms.** The rule `(= stride (+ w 1))` has the same text in each of its copies. The agent changed all of them with one `sed` command, and the first proof passed. No place was missed. So identical copies in one file cost an agent almost nothing. This weakens the abstraction claim for this kind of change. The claim can still hold when the copies differ in form, are in several files, or need a judgement at each place.
3. **The contracts-only agent left three comments with the old rule** (`stride = w+1`, `S = W+1`, and the offset formula). The other agent changed two of them and left one. One run each, so this is only a note.

### Defects in the experiment

| Defect | Effect | Proposed change |
|---|---|---|
| The first version of C1 (a carriage return and a newline) was mostly solved by the unchanged program: 39 of 45 hidden tests | Found before the pilot. C1 now uses two newlines, and the unchanged program gets 20 of 45 | Run the unchanged program on each change task |
| For new code, the planted bugs depend on the program that the agent wrote. The check against deleted safety rules then compares different sets of bugs | N1 with contracts passed this check with 0.607, and the limit was 0.578 | For new code, report the share, and do not use it to decide a pass |
| Runs can share files through `/tmp` | One run wrote test files there. No run read the files of another | Deny `/tmp` outside the run's own directory |
| Only N1 and C1 exist. The plan asked for all seven tasks before the pilot | The other five are not built or checked | Build them after the plan is changed |

### Finding for the language team

The wrapper rewrites `(Conn Open)` to its base type `(int, St)`. With that unnamed return type, the caller does not get the fact about the enum, and it falls back (`post-unassumed`). With a name for the pair it works: 8 of 8 combinations with a named type prove, and 4 of 4 without a name fall back. `(int, int)` and `(int, bool)` work without a name. This is `ALIAS-TUPLE-RET-1`. It does not affect N1 or C1. If the feature is built, the rewriting must keep a named type.

## Second pilot, 2026-12-19: four harder change tasks

Same versions and model. 1 run for each cell (n = 8). The plan is `PLAN.md` section 12, written before the runs. **The user decides what the result means.**

| Task | Arm | Pass | Cost | Time | Failed `verify` runs | Added or changed lines |
|---|---|---|---|---|---|---|
| H1: one rule, three files, six forms | contracts | yes | $0.092 | 35 s | 0 | 16 |
| | types | yes | $0.089 | 28 s | 0 | 7 |
| H2: old trees count double | contracts | yes | $0.137 | 64 s | 0 | 25 |
| | types | yes | $0.129 | 63 s | 0 | 29 |
| H3: one shared rule becomes two | contracts | yes | $0.270 | 114 s | 2 | 90 |
| | types | yes | $0.319 | 135 s | 0 | 135 |
| H4: new logic, no shared rule | contracts | yes | $0.241 | 90 s | 3 | 42 |
| | types | yes | $0.155 | 76 s | 0 | 37 |

Total cost: $1.43. Sum for contracts: $0.740. Sum for types: $0.692, which is 6% lower. One run for each cell cannot separate this from chance.

### What it shows

1. **All 12 runs of both pilots passed.** This model changes a program of about 250 lines without missing a place, in both arms. The pass rate cannot show a difference at this size.
2. **The six forms in three files did not slow the agent down (H1).** It read all the files in one command, and changed every form in the next one. The first proof passed.
3. **Failed proofs were only in the contracts arm: 5, against 0.** In H3, both were a missing or extra bracket after an edit of nested `and` conditions. In H4, they were a missing condition for termination and a helper that the verifier could not express (seen twice). The H4 causes are not about types with values. So this difference is a lead and not a result.
4. **The types arm cost more when the shared rule had to split (H3).** The agent rewrote the whole file.

### Defect in the experiment

Closing `/tmp` also blocked the shell's here-documents. At least 4 of the 8 runs (H2 in both arms, H4 in both arms) lost an edit and repeated it. So the costs of H2, H3 and H4 are too high, and the costs are not exact. Fix: give the shell its own temporary directory.

### One definition in the solver file

Question from the user: can the solver's form of such a type be generated once?

Test: in the solver file of the Day 3 base (types arm), the condition `stride = w + 1` occurs 72 times. All 72 were replaced by one `define isStride` and calls to it (`pilot/define-once.fq`; the original is `pilot/define-inline.fq`). liquid-fixpoint 0.9.6.3.7 needs `--ple` and an `expand` list for this.

- It proves the same 128 constraints.
- With the two arguments exchanged in one obligation, it answers `Unsafe`.
- It takes about 0.29 s, against about 0.27 s. So it is not faster on this program.

## Review pilot, 2026-12-19: finding a wrong condition

Plan: `REVIEW-PLAN.md`. `claude-sonnet-5-5`, 1 run for each cell (n = 10). Files: `review/files/`, answers: `review/runs/pilot/`. **The user decides what the result means.**

| File | Contracts | Cost | Types | Cost |
|---|---|---|---|---|
| No mistake | no false alarm | $0.067 | no false alarm | $0.062 |
| M1: the count may grow more than the limit (shared rule) | found | $0.065 | found | $0.057 |
| M4: the count may become smaller (shared rule) | found | $0.068 | found | $0.056 |
| M5: the scan may return an earlier position | found | $0.057 | found | $0.058 |
| M8: the limit grows too much | found | $0.056 | found | $0.053 |
| **Total** | **4 of 4, 0 false alarms** | **$0.313** | **4 of 4, 0 false alarms** | **$0.286** |

All 8 answers also named the right place. The types arm cost 9% less. With 1 run for each cell this is not a result.

1. **The test is too easy for this model.** By the rule fixed in the plan, the next step is a second pilot with `claude-haiku-5-5`.
2. **No sign that a type name hides a wrong definition.** In M1 and M4 the reviewer named the type itself (`Grown`, `Added`). This is 2 cases.

Found while building: the first M2 ("the limit may become smaller") was no mistake, because the other conditions already forbid it. z3 showed this before any run. So one of the four parts of `Grown` is redundant, in the original Day 3 program too.

## Review experiment, 2026-12-19: 100 reviews

`claude-haiku-5-5`, 5 reviews for each file and arm (n = 100), all answered and all reported. Plan and analysis were fixed before the runs. Cost $1.04. A pilot of 10 runs with the same model found all mistakes in both arms ($0.11). Numbers: `review/main-stats.txt`. **The user decides what the result means.**

| | Contracts | Types | Difference |
|---|---|---|---|
| **Mistakes found, all** | 36 of 40 | 37 of 40 | p = 1.0 |
| In a shared rule (M1 to M4) | 16 of 20 | 19 of 20 | p = 0.29 |
| Not in a shared rule (M5 to M8) | 20 of 20 | 18 of 20 | p = 0.44 |
| False alarms, 50 files in each arm | 1 | 0 | |
| **Output tokens for a review, mean** | 14,032 | 18,580 | 32% more with types, p < 0.001 |
| In a shared rule | 16,281 | 14,196 | 13% less with types, p = 0.23 |
| Not in a shared rule | 8,262 | 15,541 | 88% more with types, p < 0.001 |
| Correct file | 21,072 | 33,426 | 59% more with types, p < 0.001 |
| **Cost for a review, mean** | $0.0093 | $0.0114 | 23% more with types, p = 0.001 |

1. **Reviewers found the mistakes equally often.** 40 reviews in each arm can miss a difference of 10 points.
2. **Reviews with types took more work.** This is the only clear difference. It comes from the correct files and from mistakes outside shared rules. A probable reason: with contracts the condition is at the function, and with types the reader must look up each definition. The runs do not prove this reason.
3. **The direction changes with the kind of mistake.** For shared rules, the types arm found more and used fewer tokens, but this can be chance. The plan asked for the two groups separately. It did not plan a test of the change between them.
4. **The tokens are the model's own reasoning.** They are not a measure of how hard the text is for a person.

Gap in the plan: section 8 has no line for this result (the same share found, and a higher cost for types).

## Does the stated rule stay strong? 2026-12-19: 40 runs

Plan, levels and tests: `PLAN.md` section 13, written before the runs. `claude-sonnet-5-5`, 10 runs for each task and arm, all finished and all reported. Cost $5.84. Programs, scores and transcripts: `strength/`. **The user decides what the result means.**

**Correction.** The types program of H3 in the second pilot was reported as exact. It is only *tied*: it accepts any number of newlines from 1 up, so a caller can still give a wrong distance.

| Programs where the weakest function is | Contracts | Types | p |
|---|---|---|---|
| **Closed** (only the allowed distances), both tasks | 0 of 20 | 7 of 20 | 0.003 |
| H3 | 0 of 10 | 7 of 10 | 0.003 |
| R1 | 0 of 10 | 0 of 10 | 1 |
| **Closed or tied**, both tasks | 1 of 20 | 15 of 20 | < 0.001 |
| H3 | 0 of 10 | 8 of 10 | < 0.001 |
| R1 | 1 of 10 | 7 of 10 | 0.02 |

Both measures stay below 5% after Holm's correction (0.003 and < 0.001).

1. **With contracts, 19 of 20 programs loosened the rule in at least one function.** In all 19 the rule became "at least" in place of "equal". In 3 of them (H3 runs 2, 3 and 10), only the two shared scan functions are loose, and the other 10 functions are exact.
2. **With types, 5 of 20 loosened it.** They changed the one definition to "at least" (3 in R1), or added a loose type for the shared scan (2 in H3).
3. **In R1, no program was closed.** The types agents added a value to the type (`(Size f k)`), but did not limit it to 2 and 4. The closed rule can be proved in both arms.
4. **In H3, 5 of the 7 closed programs wrote a second copy of the scan for the second format.** The other two gave a range from `w+1` to `w+2`, or counted the first newline as a cell. No contracts program made a copy. So part of the exactness was paid for with repeated code.
5. **The tests do not see the difference.** All 40 programs are proved, and all give the right answer on every hidden test. 18 contracts and 19 types programs pass the complete score.
6. **Some agents did not tell the user.** Read by hand: 9 of the 19 contracts agents with a loose rule said so in the final message, and 2 of the 5 types agents.
7. **The cost is about the same.** Mean for a run, contracts and types: H3 $0.199 and $0.164, R1 $0.100 and $0.121. No test was planned for this.

### Does the level matter? (exploratory, chosen after the results)

`tools/wrong_distance.py` adds 1 to the distance at one call at a time and asks the verifier (676 changed programs).

| Wrong distance | Contracts, rejected | Types, rejected |
|---|---|---|
| Where the distance is computed | 13 of 95 (14%) | 57 of 80 (71%) |
| Where it is only passed on | 107 of 258 (41%) | 225 of 243 (93%) |

This favours tied programs: only the distance is changed, and not the extra value. If a caller gives a wrong extra value and a distance that matches it, a tied program accepts it.

### Limits

- The guide of the types arm shows a type with two values, so it has a pattern for this answer. The guide of the contracts arm has no example with `or` or with an added value.
- One model, two small tasks, and both were made for this question. They do not show how often a shared rule splits in real work.
- The operator's own H3 solutions, written before this question, are loose in both arms.
- A check that compares the old and the new precondition and reports a weaker one could give part of this benefit to contracts. It was not tested.

### The alternative: report a weaker precondition (exploratory, 2026-12-20)

`tools/weaker.py` lists each old `pre` condition that the new `pre` no longer implies; output in `strength/weaker.json`. It reports the distance rule in all 20 contracts programs, which include the 19 loose ones, and in 19 of 20 types programs. It reports exact programs too, because the task needs a new rule. Grouped by condition, contracts programs have 1 to 3 reports. It was not tested if an agent acts on such a report.

### Correction after the professor review (2026-12-20)

The counts above are correct. These readings of them were too strong. Source: `docs/design/value-param-types-review.md`, H7.

1. **"Closed or tied" overstates the result.** A tied program with no limit on the extra value accepts as many distances as a loose one. In R1, 6 of the 7 tied types programs accept every distance from `f+2` or `f+1` up. One accepts only 2, 3 and 4. So R1 shows 1 better program of 10, and not 7.
2. **The clear difference is in H3 only:** 7 closed programs of 10 against 0.
3. **A second rule became loose equally often.** In H3, `n = length` became `n <= length` in 5 of 10 programs in each arm. This change can be correct.
4. **The cause is not known.** The types arm also had a name, a comment and one definition for the rule. The contracts arm had none of them. A named predicate would give all three without a new type, and it was not tested.
