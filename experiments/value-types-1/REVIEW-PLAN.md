# VALUE-TYPES-1, part 2: do types that take values help a reviewer find a wrong condition?

> **Status:** PLAN, 2026-12-19.
> **Steps 1 and 2 APPROVED** by the user 2026-12-19 (pilot limit $5).
> **Pilot done 2026-12-19:** 10 runs, $0.60. All mistakes found in both arms, no false alarms. See `findings.md`.
> **Second pilot done 2026-12-19:** `claude-haiku-5-5`, 10 runs, $0.11. All mistakes found in both arms.
> **Main runs APPROVED** 2026-12-19: the user allowed up to $20 in total. Written before the main runs: model `claude-haiku-5-5` (the rule in section 6), 100 runs, $0.15 limit for each run, eight at once. The two correct files are the same program (M0 and M9), so they are 10 runs of one correct file in each arm. After the two perfect pilots, a difference in the share found is not expected. Cost and output tokens for each review are then the main information, tested in the same way as section 7.1.
> **Main runs done 2026-12-19:** 100 runs, $1.04. See `findings.md`.
> **Change before any run:** M2 was "the limit may become smaller". z3 showed that the other conditions already forbid it, so it was not a mistake. M2 is now about the count.
> **The user decides what the result means.** The report gives numbers and no verdict.
> **Before this:** `PLAN.md` and `findings.md`. In two pilots, agents changed programs equally well in both arms.

## 1. Question

A program can be fully proved and still state the wrong thing. The verifier cannot find this mistake, because it only compares the code with the conditions. A reader must find it.

The same program has 70 lines of signatures and contracts without the new types, and 33 lines with them. **Does a reviewer find a wrong condition more often, or for less, when the conditions are types?**

Both answers are possible:

- **For types:** there is less to read, and a rule has one definition to check.
- **Against types:** a reader can trust a good name and not read its definition. With contracts, a wrong rule is visible in 8 places and not in one.

## 2. What was checked before this plan

Wrong conditions were planted in the Day 3 program, in both arms (`tools/review_candidates.py`).

| Kind of mistake | Result, the same in both arms |
|---|---|
| In one function only (6 tried) | The verifier found all 6, because another function depends on the condition |
| In all places that share the rule, or in a closed group of functions (12 tried) | 10 pass the proof, and 2 are found |

So a reviewer is needed for the second kind only. Types do not change what the verifier finds here.

## 3. The planted mistakes

Each file has one mistake or none. Each mistake passes the strict proof in both arms, and it has the same meaning in both.

| # | Mistake | Lines, contracts | Lines, types |
|---|---|---|---|
| M1 | The count may grow by more than the limit | 8 | 1 |
| M2 | The count of an outer loop may become smaller | 8 | 1 |
| M3 | The distance between rows may be more than `w + 1` | 12 | 1 |
| M4 | The count for a row pair may become smaller than it was | 4 | 1 |
| M5 | The width scan may return a position before its start | 2 | 2 |
| M6 | The last-row scan may return a row before the known one | 2 | 2 |
| M7 | The limit for a tilted square forgets the tilt | 2 | 2 |
| M8 | The limit grows by `w` for each row pair, and not by `w - k` | 1 | 1 |

M1 to M4 are in a shared rule, so the types arm has one place. M5 to M8 are not. **Results are reported for the two groups separately.**

## 4. The review task

The reviewer gets one text and no tools. The text has:

1. The intended rules in plain English, with numbers. There are 12 rules: 8 that a planted mistake breaks, and 4 that are always correct. The text is the same in both arms.
2. The program. Comments that state a rule are removed in both arms, because they give the answer. The names of functions and types stay.
3. One short page on how to read the language. It is the guide of the arm.
4. The question: "The program is proved. Does each rule hold in what the program states? List each rule that the conditions do not state correctly, and where. The list can be empty."

The reviewer is told that a file can have no mistake. The answer is JSON with rule numbers, so a script can score it.

## 5. Measures

| Measure | Definition |
|---|---|
| **Found** (main) | The answer lists the number of the broken rule |
| **False alarms** | Other rules in the answer, for each file |
| Right place | The answer names a function or type where the mistake is |
| Cost and output tokens | As reported by the tool |

An answer that lists each rule finds everything and has 11 false alarms. So the two first measures are always reported together.

## 6. Runs

| | Files | Runs | Limit for each run | Most it can cost |
|---|---|---|---|---|
| Pilot | M1, M4, M5, M8 and one correct file, both arms, once | 10 | $0.50 | $5 |
| Main | M1 to M8 and two correct files, both arms, 5 times | 100 | $0.50 | $50 |

The model is `claude-sonnet-5-5`. The order is random. Runs have the same isolation as before.

**If the reviewers find all pilot mistakes in both arms,** the main runs use `claude-haiku-5-5`, because a test that everybody passes shows nothing. This rule is fixed now. A second pilot of 10 runs then comes first, at most $5.

**What the main runs can show.** There are 40 reviews of a wrong file in each arm. If types find 90% and contracts 60%, the test shows it about 9 times in 10. A difference of 10 points will probably not be seen. The runs on one mistake are similar to each other, so the real strength is lower.

## 7. Analysis, fixed in advance

1. Compare the share found with a permutation test that keeps runs inside their mistake (two-sided, 5%).
2. Report false alarms beside it, also on the correct files.
3. Report M1 to M4 and M5 to M8 separately, and each mistake alone.
4. Read all misses, and write down what the reviewer said about the broken rule.

No run is added after the results are seen. All runs are reported.

## 8. Reference lines for the decision

Written before the runs. The user decides.

| Result | What it would suggest |
|---|---|
| Types find at least 15 points more, with no more false alarms | Types help the reader. This supports the compiler change |
| About the same share, and at least 25% lower cost | A smaller benefit. The shorter text is the argument |
| About the same share and cost | No measured benefit for agents, in writing, changing or reading. The case is then the user's own preference for the notation |
| Types find fewer | Good names hide wrong definitions. Do not build without a tool that shows the definitions at each use |

## 9. Limits

- **One program, and one author.** The operator wrote the types, the rules and the mistakes.
- **An agent is not a person.** It reads 260 lines without getting tired, so it can miss a benefit that a person has. The user can review some of the same files to check this. This is optional: 4 files, two in each arm, with different mistakes.
- **The rules are given as a list.** In practice the reviewer must often find the rules too. So this test is easier than a real review.

## 10. Order of work

1. Write the rules, the files and the scoring script. Check with the verifier that each file is proved, and with z3 that each mistake means the same in both arms.
2. Pilot, at most $5. Report to the user.
3. Main runs, only after a separate approval.
