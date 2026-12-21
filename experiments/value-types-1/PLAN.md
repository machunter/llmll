# VALUE-TYPES-1: do types that take values help agents write and change LLMLL code?

> **Status:** Steps 1 and 2 APPROVED by the user 2026-12-19 (pilot limit $20, `claude-sonnet-5-5`). The main runs are not approved.
> **The user decides if the result is a success.** The bars in section 2 are reference lines for the report. The operator reports the numbers and gives no verdict.
> **Pilot done 2026-12-19:** 4 of 4 runs passed, $0.36. The tasks are too easy, so the plan must change before the main runs. See `findings.md`.
> **Second pilot done 2026-12-19:** 8 of 8 runs passed, $1.43. See `findings.md`.
> **Next:** `REVIEW-PLAN.md` (part 2, reading in place of changing). The 70 main runs of section 6 are not recommended.
> **Owner:** experiment-lead
> **Consumers:** the user (decides), language-team (`docs/design/value-param-types-proposal.md`, Rev 1, step 2)

## 1. Question

The proposal lets a type carry a value: `i: (Upto n)` in place of a `pre` in each function. It is known that this removes written conditions (Day 3: 167 to 3; Day 12: 151 to 69). It is not known if agents work better with it.

Two claims are tested:

- **Writing.** An agent that writes a new program reaches a correct and proved result more often, or for less.
- **Changing.** When a rule changes, one definition is easier to change than many copies. This is the abstraction claim, and the main one.

## 2. Hypotheses, stated before any run

| | Change tasks | New-code tasks |
|---|---|---|
| **Success** | The cost to reach a pass is at least 25% lower with the new types | The pass rate is not more than 10 points lower |
| **Failure** | The cost is the same or higher | The pass rate is more than 10 points lower |
| **No result** | A lower cost that is under 25%, or a difference that the test in section 7 cannot separate from chance | |

## 3. The two arms

| | Arm A: contracts | Arm B: types with values |
|---|---|---|
| Language | LLMLL v0.49.0 | The same, and the types of the proposal |
| Types that work today (`Nat`, refined pairs) | Yes | Yes |
| Proof gate | `--strict-verified-core` | The same |
| Guide | The common guide, and one section on how to avoid repeated conditions today | The common guide, and one section of similar length on the new types |

Both arms have the same strict gate. So the experiment measures the types, and it does not measure the stricter build rule.

Arm A gets good advice on purpose. A comparison with careless contracts would favour arm B.

**How arm B works without a compiler change.** A wrapper named `llmll` rewrites the new types into a `pre` and a `post`, and then calls the real compiler. It changes the messages so that they name the type. Arm A uses the same wrapper with the rewrite off. The wrapper is a stronger version of the translator that was used for the proposal.

## 4. Tasks

Each task is labelled in advance by how much it should favour the new types. Results are reported for each label, so that the favourable tasks cannot hide the others.

**New code.** The agent gets a problem text, a small example and an empty file.

| Task | What | Label |
|---|---|---|
| N1 | Count a pattern in a grid that is stored in one buffer | favourable |
| N2 | Read records with a length field from a buffer | neutral |
| N3 | Apply scoring rules to a few numbers, with no sizes or indexes | unfavourable |

**Changes.** The agent gets a working, proved program and one change request. The two arms get the same program in two forms. z3 checks that their contracts are equivalent.

| Task | Base | Change | Label |
|---|---|---|---|
| C1 | Day 3 solution C | Each row now ends with two newlines in place of one | favourable |
| C2 | Day 3 solution C | The data starts after a 16-byte header | favourable |
| C3 | Day 12 solution B | The input may use only the first part of the buffer, so `n = length` becomes `n <= length` | favourable |
| C4 | Day 3 solution C | Count only squares whose four edges have no tree between the corners | unfavourable |

Before any agent runs, the operator solves each task once in each arm. A task that cannot be proved in one of the arms is replaced, and the replacement is recorded.

## 5. Measures

**Main measure.** The cost to the first *pass*, in US dollars as reported by the agent tool. A run that never passes counts as the full budget. A *pass* needs all three:

1. The strict proof gate exits 0.
2. The program gives the right answer on hidden tests. A separate Python program makes the answers.
3. The program still states its safety rules. The operator plants the same set of bugs in each result, and the verifier must catch at least 80% of those that it catches in the operator's own solution.

Item 3 is necessary. Without it, an agent could pass by deleting conditions.

**Other measures.**

| Measure | Why |
|---|---|
| Pass rate within the budget | The main measure for new code |
| Number of `verify` runs before the pass | Effort |
| Places missed: functions that still state the old rule, or a weaker one, at the first `verify` | The abstraction claim, seen directly |
| Runs of `verify` that fail while the hidden tests already pass | How often a hard proof rule stops correct code |
| Guards and defaults that never run in the hidden tests | Types may make them unnecessary |
| Specification lines changed | **Reported only.** Arm B wins this by construction, so it is not evidence |

## 6. Runs

- **Pilot:** N1 and C1, both arms, 1 run each: **4 runs**. The pilot checks the wrapper, the hidden tests, the isolation and the real cost. Its results are not used in the analysis.
- **Main:** 7 tasks, 2 arms, 5 runs each: **70 runs**. The order is random.
- **Model:** `claude-sonnet-5-5`, one model. The exact identifier and the tool version are recorded in each run.
- **Limits for each run:** 5 US dollars (`--max-budget-usd`) and 45 minutes.

| | Runs | Most it can cost | Longest time, 3 at once |
|---|---|---|---|
| Pilot | 4 | $20 | 1.5 hours |
| Main | 70 | $350 | 18 hours |

These are limits and not estimates. There is no basis for an estimate before the pilot. After the pilot, the operator reports the real cost, and the user approves the main runs or changes their number.

**What 70 runs can show.** With 35 runs in each arm, a pass rate of 60% against 90% is found about 8 times in 10. A smaller difference will probably not be found. Five runs of one task show nothing alone.

**Isolation.** Each run has its own directory outside this repository. It has no user memory, no hooks, no project instructions, no web access, and no access to other runs or to the proposal. The operator searches each transcript for reads outside the directory, and a run with such a read is repeated and reported.

## 7. Analysis, fixed in advance

1. Compare the main measure on the four change tasks with a permutation test that keeps runs inside their task (two-sided, 5%). Report the median saving for each task.
2. Compare the pass rate on the three new-code tasks in the same way.
3. Report each task, each label and each run. Report failed and excluded runs with the reason.
4. Read every transcript of a failed run, and 10 others chosen at random, for the reason.

No run is added after the results are seen.

## 8. What each result would suggest

The user decides. This table is advice, written before the runs.

| Result | Next step |
|---|---|
| Success in both columns of section 2 | Professor review, the independent attack, and then the compiler change |
| Changes cost less, and new code is worse | The types stay optional. The guide says when to use them. The user decides |
| No result | Do not build. Keep the proposal, and improve the guide on repeated conditions |
| Failure | Close the proposal, and record why |

## 9. Limits

- **One model, seven small tasks.** The result may not hold for other models or larger programs.
- **The model has not seen these types before,** and it has seen few LLMLL programs. This can hide a benefit.
- **The base programs for the changes come from the two programs in the proposal.** The tasks that favour the types are four of seven, and this is why each label is reported separately.
- **The operator also wrote the proposal.** The hypotheses, the tasks and the analysis are fixed before the runs to limit that effect. The bug set and the hidden tests are written before any agent result is seen.
- **This does not compare LLMLL with Idris.** Agents know Idris better, so the comparison would measure that.

## 10. Order of work

| Step | What | Approval |
|---|---|---|
| 1 | Build the wrapper, the tasks, the hidden tests, the bug set and the operator's solutions. No agent runs | This plan |
| 2 | Pilot, 4 runs, at most $20 | This plan |
| 3 | Report the pilot: real cost, defects found, changes to the plan | |
| 4 | Main runs | A separate approval after step 3 |
| 5 | Write `findings.md` with every run | |

## 11. Decisions for the user

- **E1.** Approve steps 1 and 2, with a limit of $20 for the pilot?
- **E2.** Is `claude-sonnet-5-5` the right model? A stronger model may pass everything in both arms, and then nothing can be seen. *Recommended: yes, and check this in the pilot.*
- **E3.** Is a 25% lower cost the right bar? *Recommended: yes.* The compiler change is large, so a small benefit does not pay for it.

## 12. Amendment 1: second pilot (written 2026-12-19, before its runs)

Approved by the user 2026-12-19: four harder change tasks, 1 run in each arm, 8 runs, at most $20 in total ($2.50 for each run). The first pilot showed that one text replacement solves C1.

| Task | Change | Label |
|---|---|---|
| H1 | Each row ends with two newlines. The program is in three files. With contracts, the rule about the row distance is written in six different forms. With types, it is one type in one file | favourable |
| H2 | A new kind of tree makes a square count double. The limit on the count is in several functions and in different forms | favourable |
| H3 | Two grids in one file, with different row formats. One shared rule must become two | unfavourable |
| H4 | A square counts only if its sides are clear. New logic, and no shared rule | unfavourable |

**The operator wrote the six forms of H1.** This copies what happens when several authors work on a program, but it was made on purpose. So H1 can show that the effect is possible. It cannot show how often it occurs.

Operator's solution, changed lines (contracts, types): H2 18 and 15, H3 52 and 34, H4 20 and 17. The unchanged programs fail all four tasks.

Changes to the scoring: the planted bugs are only in functions that exist in the start program. `/tmp` is closed to the runs. Everything else is as before.

**What this pilot can show:** if the tasks are hard enough, what a run costs, and where each arm loses time. With 1 run for each cell it cannot show which arm is better.

## 13. Amendment 2: does the stated rule stay strong? (written 2026-12-19, before its runs)

Approved by the user 2026-12-19: 40 runs, at most $18 in total.

**Question.** When a shared rule must cover a second case, does the final program still state the rule exactly, or does the agent loosen it until the proof passes?

**Why.** In the second pilot, the contracts agent of H3 changed "the row distance is `w + 1`" to "at least `w + 1`" in all places. The types agent wrote `(Stride w g)`, the distance is `w + g`. This was seen after the runs, in one pair.

**Correction, found while this plan was written.** The types agent allowed every `g` from 1 up. So its program also accepts a wrong distance such as `w + 5`, if the caller passes a wrong `g`. It was reported to the user as exact, and that was too strong. The scoring below separates the two.

| Level | Meaning |
|---|---|
| closed | Only the distances that the formats allow are accepted |
| tied | Not closed, but the other parameters fix the distance to one value |
| loose | Neither |

A program has the level of its weakest function with a distance parameter. `tools/rule.py` finds the level with z3 from the full precondition, types included.

**Tasks.** H3, and the new task R1: a table of records of `f + 2` characters, and a second table with records of `f + 4` characters. All functions with the rule are shared in R1. 10 runs for each task and arm. The order is random. Model, isolation and *pass* are as before. The closed rule was proved in both arms of both tasks before the runs.

**Measures, two, both reported:**
1. The share of programs that are closed.
2. The share of programs that are closed or tied.

Test: a permutation test inside each task, two-sided, 5%, with Holm's correction for the two measures. Each task is also reported alone. A run whose final program does not prove counts as not closed and not tied, and is also listed alone.

**By hand, with these rules:** a function that takes the extra part `g` and adds it itself is closed if `g` has only the allowed values, and tied if not. If the parameter has another name, the name is given to the scorer. Each such case is listed.

Also reported, with no test: pass, cost, thinking, and if the final message of the agent says that the rule became weaker.

**Limits, known now.** Arm B sees a guide with types that take values, so it has an example of a rule with parameters. The operator's own H3 solutions are loose in both arms. 20 runs in each arm find a difference of 30% against 75% about 8 times in 10, and can miss a smaller one.

**Change to the runs.** The shell gets its own temporary directory, which corrects the here-document defect of the second pilot. No run starts if the money spent, plus $1 for each run under way and for the new one, is more than $18.
