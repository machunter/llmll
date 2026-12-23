> Reviewer's report, 2026-12-23, kept as written except that local paths were removed. The decisions are in [`../assessment-2026-12.md`](../assessment-2026-12.md); where the two differ, that page wins.

# Consultant's challenge to the draft priority order

Date: 2026-12-23. Compiler: v0.52.0 (`fd49bbc2`). `A:n` is `docs/roadmap/active.md` line n. `P/` is the reviewer's temporary folder (not kept).

Labels: **[C]** I checked it in this review. **[R]** I took it from one of the three reports or a project record. **[J]** is my judgement. **[M]** is literature from memory; I did not look it up.

## Verdict

- The draft starts well: correct the public claims, then make CI run every solver test.
- **Cancel the 80-run version comparison.** I replayed the recorded agent attempts on both compilers. The verdicts are the same in 62 of 62 attempts, so on these tasks the comparison would very probably show nothing.
- Use the money to test the verifier itself, on and off, on tasks that agents sometimes fail.
- Add one thing against wrong verdicts: a program generator that compares the verifier with execution.
- The goal "one-shot correctness" has no measurement behind it, and the best real-use record points to a different benefit.

## 1. The replay: what I ran [C]

The experiment `experiments/value-types-1` keeps a transcript of each run. The proposed comparison would reuse its tasks. I took the 26 runs of the contracts arm, repeated each recorded edit in a sandbox, and saved the program at each `verify` call. I then verified each saved program on v0.45.2 and v0.52.0.

| Check | Result |
|---|---|
| Final programs identical to the recorded ones | 26 of 26 |
| Failed `verify` calls reproduced | 25 of 25 |
| Saved attempts | 62 (one run, C1, made no call that I could capture; its record shows no failure) |
| Attempts that pass on one version and fail on the other | **0 of 62** |
| Failed attempts with a different error text | 2 of 25 |

Why the 25 attempts failed, on v0.52.0:

| Cause | Attempts |
|---|---|
| Syntax error, wrong argument count or unbound name | 10 |
| A call condition, measure or post that is not proved | 10 |
| A function with no `post`, refused by the strict gate | 3 |
| `abstraction-unsafe` fallback on a call | 2 |

**What this means.** The proposed primary metric is the share of runs with no failed `verify`. Up to its first failure, a run depends on the compiler only through these verdicts and the text of passing output. The verdicts did not differ.

**Limits.** This is one model, seven small tasks and 26 runs. Only H3 and R1 have more than one run. After a first failure, a different message can change what an agent does next, and a replay cannot show that. It shows nothing about AoC-sized programs. There the evidence review found 49 of 85 probe files passing on v0.52.0 against 36 on v0.45.2 [R], in a sample that favours fixes.

## 2. Can the 80-run comparison change a decision?

No, for five reasons.

1. **The expected effect is about zero.** See the replay. With 0 of 26 runs changed, the true share could still be up to about 11%. The test would find a rise from 42% to 55% with a probability of only 17% [C, Fisher exact test, 40 runs for each version].
2. **The guide hides the change.** `guide/common.md` lines 32, 33 and 36 tell agents not to multiply two variables, to bind an `if` with `let` before using it as an argument, and not to use `if` in a condition [C]. v0.48.0 added the last two [C, CHANGELOG]. Both arms would avoid them.
3. **The ceiling.** All 52 runs passed all hidden tests [R]. The project's own pilot already says that the tasks are too easy [C, `findings.md`].
4. **A null result has no clear reading.** The draft rule for "no rise" is to rank rows by measured failure causes. That is right whatever the result, and the replay already allows it.
5. **It does not test the goal.** It compares two versions of LLMLL. It cannot show that verification helps.

**Drift and training data.** If both arms run interleaved on one fixed model ID, drift is controlled. Do not compare with the December 19 numbers. The training-data confound (models know Python far better than LLMLL) does not affect a version comparison. It does affect the proposed Python arm, and it would make a loss there impossible to interpret.

### What would decide something, at similar cost

**Part 1, no model cost: extend the replay.** Save failed attempts from the AoC transcripts, if they allow it. Count causes on v0.52.0. Then each release can report how many real failed attempts it now accepts, and how many wrong ones it still rejects. Keep some transcripts aside, because fixes will be written for the ones that people read.

**Part 2, about 78 runs: verifier on against verifier off, both in LLMLL.**

| Part | Choice |
|---|---|
| Arms | Same language, model, task and tests that the agent can see. One arm has `verify`. The other has `check`, `build` and `test` only |
| Tasks | Six candidates of AoC size, where the visible examples do not cover the hidden cases |
| Stage 1 | 3 runs of each candidate with the verifier off (18 runs). Keep three tasks that fail at least once and do not always fail |
| Stage 2 | 3 tasks, 2 arms, 10 new runs each (60 runs), in mixed order. Do not reuse the stage 1 runs |
| Primary metric | The first submitted program passes all hidden tests |
| Also record | Cost, and each defect that `verify` found before submission |

- 30 runs for each arm find a rise from 50% to 85% with probability 78%, and to 80% with 60% [C]. Only a large effect is visible.
- At the recorded $0.08 to $0.27 for each run, 78 runs cost $6 to $21. Harder tasks will probably cost more, so set a limit. Writing the six tasks is the larger cost, and I have no measured figure for it.

| Result | Decision |
|---|---|
| Verifier on is clearly better | Keep the goal. B3 and B12 lead |
| No clear difference | Do not claim a gain in correctness. Present LLMLL as assurance, and put specification checks ahead of more proof reach |
| No candidate leaves the ceiling | One-shot correctness cannot be measured at this size. Change the goal |

All three results change something.

## 3. Is the order right?

**Do the three leads conflict?** Less than the draft says. The language review's themes 1 and 2 and the engineering review's actions 2 and 3 are mostly the same work: wrong answers first, then calls from functions with no post. They differ on NAME-RESOLVE-1 release 2 and on B12. The evidence review conflicts with both only if everything waits for its experiment.

**Can one step settle it?** Partly. The replay settles the version question for these tasks. The on/off test settles whether proof reach or assurance should lead. Neither can settle how much soundness work is enough. That needs the generator in section 4, because it gives a find rate that does not depend on how hard an adversary looked.

**Objections to single steps**

| Draft step | Objection |
|---|---|
| 0 | Add LEAN-STMT-BIND-1 (A:715): `--leanstral` does not compare the checked theorem with the one it emitted. `docs/one-pager.md:129` calls the result a "kernel-checked `verified-lean` certificate" [C]. Disable the flag or correct the text now |
| 1 | Correct, and first. The v0.52.0 log shows 316 passed and 2832 skipped in the no-compiler job [C]. Limit it to one manifest and a rule against unexpected skips. Do not start a general CI project |
| 2 | Replace it (section 2) |
| 3 | "Ordinary programs" is not shown for most of the list. The records of SCRUT-RESULT-LET-1 and PAYLOAD-FACT-DROP-1 cite adversary passes. GENERIC-UNINST-HEADLINE-1 cites a design review. Only LET-PAT-HANG-1 cites a program build [C]. None of the 25 replayed failures shows one of the five. They are still wrong, and I reproduced SCRUT-RESULT-LET-1 on v0.52.0 [C]. Fix them, but do not call them the main obstacle for agents |
| 3 | Move GENERIC-UNINST-HEADLINE-1 to the B3 step. It is a headline rule, like the exit code |
| 4 | Keep. 3 of the 25 replayed failures are its class. Decide the exit code **before** the build. In the AoC drills, 9 of the 18 late catches appeared only under the strict gate [C, `bug-classes.md`]. I recommend a non-zero exit when a stated post is only assumed |
| 5 | Put B12 behind the on/off test. It adds proof reach, which is what that test judges |
| 6 and 7 | Swap them. A clean SAFE on a program that cannot build [R] affects every author. The pair and list breach gave no false proof [R] |
| Hold and Stop | Agree with both. Add a rule: a row needs a program, a replayed attempt or a generator find, or it goes to the parked list |

### Revised order

0. **Cleanup.** Correct the public claims, triage the roadmap, disable or relabel `--leanstral`.
1. **CI runs every solver cell.**
2. **Extend the replay to the AoC transcripts.** Rank steps 4 to 7 by the counts.
3. **Program generator with an execution check** (section 4), with a fixed time limit.
4. **Wrong answers:** LET-PAT-HANG-1, the `data` crash, SCRUT-RESULT-LET-1, PAYLOAD-FACT-DROP-1, and what step 3 finds.
5. **B3 on one call-edge inventory,** with the exit-code decision and the generic headline.
6. **The on/off test.** Its tasks can be written during steps 3 to 5.
7. **`check` refuses what `build` refuses.** This does not depend on step 6 and can move earlier.
8. **Chosen by step 6:** B12 if proof helps; otherwise input contracts and specification checks.
9. PAIR-REFINE-ENTRY-1 and LIST-REFINE-ENTRY-1.

Step 3 is before B3 because B3 sends more functions to the solver, so each remaining encoding defect reaches more programs [J, and the language review infers the same].

## 4. The defect trend: one recommendation

**Build a random program generator, and compare the verifier with execution.**

**Why this one**

- The project's own audit of 2026-11-28 counted 61 earlier defects. It says that differential execution would have caught about 30, and that it had found none, because nobody ran it [C, an unpublished audit note and `.claude/skills/soundness-adversary/SKILL.md`].
- Since then, an LLM adversary does this by hand on each change. I found random generators for types and solver terms in `compiler/test`, but none for whole programs [C, text search].
- The largest classes suit generation: 22 defects from names and 11 from sum and payload facts, of 55 [R]. I estimate that a generator could reach up to about 33 of the 55. The 8 dropped obligations are headline defects, and mostly need a different check [J].
- Random testing is the established method where a reference answer exists. Csmith (Yang, Chen, Eide and Regehr, PLDI 2011) found many defects in production C compilers. "Testing Dafny" (Irfan and others, ISSTA 2022) applied it to a verifier close to this one [M].

**Size for this project**

| Part | Choice |
|---|---|
| Programs | Small and well-typed: ints, bools, one sum, `Result`, `let`, `if`, `match`, calls, refined parameters |
| Names | A small pool chosen to collide: builtins, solver keywords, constructors, shadowed binders |
| Check 1 | A verified function runs on inputs that satisfy its pre. A broken post is a false proof |
| Check 2 | A refutation's counterexample is run. If the contract holds there, report it for review. It can be a true weakness of a callee's post, so this check needs a filter |
| Check 3 | Renaming the binders must not change the verdict |
| Execution | Use the built program for a sample, because the evaluator shares front-end code and still reads some names as text [R] |
| Speed | One small file takes about 0.3 s to verify [C, one run] |

**Test the tool before trusting it.** Binaries of v0.45.2 to v0.50.0 are on this machine. Many defects were fixed after v0.45.2. Run the generator on v0.45.2 and count how many of those it finds without help. If it finds fewer than three in the time limit, stop and delete it.

**What it replaces.** It replaces the adversary's search for old defects in unrelated areas and its hand-written differential checks. The adversary keeps the diff, the headline and the cache. It also replaces the engineering review's stop condition ("two clean adversary passes") with a find rate for a fixed number of programs.

**What I would not do now**

- **Proof certificates or a verified condition generator.** Parthasarathy, Müller and Summers (CAV 2021) validate a Boogie condition generator in Isabelle [M]. That needs a formal semantics for LLMLL, which does not exist. The cost does not fit one maintainer.
- **Translation validation** (Pnueli, Siegel and Singerman, TACAS 1998 [M]) needs the same semantics.
- **A smaller trusted core** is the right long-term direction. The call-edge inventory in step 5 is the affordable part of it. `FixpointEmit.hs` at 12,046 lines [R] is the trusted core today.

**On the trend itself.** The count follows effort: 35 of the 55 were found by the adversary [R]. So "still not falling" shows that old defects remain. It does not show that the compiler is getting worse. The engineering review says this too.

## 5. Three blind spots

**1. Is one-shot correctness the right goal?** Not as written.

- Small tasks are at the ceiling, and no open roadmap row measures the goal [R].
- In 12 days of AoC, the verifier found no real defect in code that agents wrote. It flagged 66 of 79 planted ones [C, `bug-classes.md`].
- The risks that threatened answers were wrong assumptions about the input. The AoC proposal lists four, and proofs caught none [C, `LLMLL-PROPOSAL-INPUT-CONTRACTS.md`]. No file under `docs/` mentions that proposal [C, text search].
- 19 of 20 contract programs loosened a rule and still proved [C, `findings.md`].

The supported benefit is different: a reader can trust stated properties for all inputs without reading the body. I would state the goal as: *an agent's claim about its code can be checked, and what is not checked is visible.* Its measures would be the share of exact posts, the assumptions listed, and the reader's time.

**2. Who checks the specification?** Agents write the code and the contract from the same reading of the task. The verifier proves that they agree. Almost all current effort goes to that proof, and little goes to whether the contract says what the person meant. The 22% of AoC posts that fix the result [R] is the nearest existing measure, and nobody tracks it by release.

**3. Where does independent evidence come from, and what result would stop work?** Agents write the language, its tests, its attacks, its programs and these reviews. Shared blind spots are therefore likely [J]. The AoC project that the roadmap calls "external" is on the same machine; I do not know who directed it. No document that I read names a result that would make the project narrow its scope. One user who did not build LLMLL, on their own task, would add more than another internal review.

## 6. Not covered

- I did not read every roadmap row, and I did not check the 55-defect table entry by entry.
- I ran no test suite, no live agent and no builds. I did not contact outside services, so each paper marked [M] should be checked before it is quoted.
- The estimate of 33 defects within reach of a generator is judgement.
- I did not check whether the AoC transcripts allow a replay.

## 7. Raw data

- `P/replay.py`, `P/replay2.py`: rebuild the attempts. `P/cmp.py`, `P/cmp2.py`: verify them on both versions.
- `P/snap/RUN.N/`: each saved program, with the output of v0.50.0 (`out050`), v0.45.2 (`out045`) and v0.52.0 (`out052`).
- H1, H2 and H4 need `cmp2.py`. H1 needs its imports verified first. H2 and H4 need the heredoc failure of the original sandbox.
- Local binary `llmll-0.45.1` reports v0.45.2.

No file in the repository was changed.
