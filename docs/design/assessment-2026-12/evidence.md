> Reviewer's report, 2026-12-23, kept as written except that local paths were removed. The decisions are in [`../assessment-2026-12.md`](../assessment-2026-12.md); where the two differ, that page wins.

# Evidence review: does LLMLL help agents write correct code?

Date: 2026-12-23. Compiler under review: v0.52.0 (main `fd49bbc2`), liquid-fixpoint 0.9.6.3.7, z3 4.15.4.
"Measured" means I ran it for this review. "Recorded" means I read it in a project file. "Inferred" is marked.
`S/` below is the reviewer's temporary folder (not kept). `R/` is the repository root.

## Answer

1. The verifier works as a checker on real code. This is supported on v0.52.0.
2. Frontier agents can write LLMLL that proves. This is supported on small tasks, most recently on v0.49.0.
3. No record shows that LLMLL makes agents more correct than another language, or than LLMLL with no verifier.
4. No measurement compares agent success between two compiler versions. There is no evidence that the last 31 releases improved it, or made it worse.
5. "Verified" is often weaker than it sounds. In the Advent of Code (AoC) cores, 308 of 1376 proved functions (22%) have a post that fixes the result.

## 1. Claims table

| # | Claim and source | Evidence | Version, date | Verdict |
|---|---|---|---|---|
| C1 | The compiler proves a body against its contract and refutes a wrong one (`R/README.md:3`) | Measured: 1376/1376 AoC core functions prove; the 121 raster functions keep their recorded class; 6/6 hand-written good and bad fills are graded correctly. Recorded: 308/309 raster mutants refuted (v0.48.0) | v0.52.0, 2026-12-23 | **Supported**, inside the fragment. Outside it, plain `verify` exits 0 on a wrong body (section 3) |
| C2 | "Three frontier models wrote verified-correct bodies 30 of 30 times", 0 wrong fills in 54 (`R/README.md:47`) | `R/experiments/minimal-agent/SUMMARY.md`: 3 models, 5 tries, 2 fixtures, plus 24/24 on two earlier fixtures | v0.14.63, 2026-07-24 | **Stale.** The README gives no version or date. The raw runs for 30/30 and 24/24 are not in the local, gitignored `runs/`. No baseline arm |
| C3 | Verification turns hallucination "into a search strategy" (`R/README.md:5`) | TFTP run: the verifier rejected 6 fills in 4 of 23 functions, and all were then filled. In `value-types-1`, 21 of 52 runs had a failed `verify` and all 52 ended proved | v0.14.65/.67, July; v0.49.0, 2026-12-19 | **Partly supported**: the loop converges. No arm shows that it beats tests |
| C4 | "Context-aware checkout reduces hallucination": "Shipped" (`R/docs/one-pager.md:133`) | The evidence cell names the fields of the checkout response. That is a feature, not a measurement | none | **Unsupported** |
| C5 | A `verified` claim never silently rests on an unproven callee (`R/README.md:43`) | Trust report and tests. The changelog records false-`verified` fixes in many releases, v0.52.0 included | v0.52.0 | **Supported as design**; I did not attack it |
| C6 | No open verdict row has a demonstrated false "SAFE" (`R/ROADMAP.md:22`) | Measured counterexample: open row GENERIC-UNINST-HEADLINE-1. A generic with a wrong post and no caller gives `✅ SAFE`, exit 0, also under `--strict-verified-core` | v0.52.0, 2026-12-23 | **False today** |
| C7 | Agents can build a verified library (`R/site/blog/a-verified-image-library.md`) | Raster re-checked: 40 covered, 45 shape-verified, 35 shell, 1 uncovered, of 121. The post's 22 of 58 describes 2026-12-05 | v0.52.0, 2026-12-23 | **Supported** for feasibility. One project, no baseline |
| C8 | Blind agents choose a decomposition that verifies (site post 4) | One run, 25 functions. The post itself says that it does not show the gates catching an agent | v0.14.x, July | **Supported as an existence proof**, n=1 |
| C9 | Governing criterion: progress toward one-shot correctness (`R/docs/compiler-team-roadmap.md:7`) | No open row measures it (text search of `R/docs/roadmap/active.md`) | v0.52.0 | **Unsupported**: a goal with no instrument |

`R/README.md:108` ("does not claim program correctness") and `R/experiments/README.md` ("weak evidence that the verifier catches agents' bugs") are accurate and should stay.

**Outdated public text.** `R/docs/one-pager.md:85` says that `*`, `/` and `mod` are not supported; products shipped in v0.39.0 and variable division in v0.43.0. `R/ROADMAP.md:24,27` lists ALIAS-LOWER-1, XMOD-RUN-LOAD-1 and PBT-QUAL-1 as future work; they shipped in v0.30.x.

## 2. When was agent success last measured?

| Date | Version | Harness, model | Result |
|---|---|---|---|
| 2026-05-16 to 05-22 | v0.10.6 | repair-loop, Claude Code, up to 5 turns | Target reached: LLMLL 5/18, Go 15/18 (3 are a quota gap), Python 18/18. Minutes per cell: about 48, 5-10, 10-15 |
| 2026-07-24 | v0.14.63 | minimal-agent, 3 frontier models | 69/69 verified-correct on fixtures 007-011 |
| 2026-07-24 to 07-27 | v0.14.65/.67 | rfc-swarm | TFTP 23/23 (19 right first time), ARP 22/22 |
| **2026-12-19** | **v0.49.0** | `value-types-1`, claude-sonnet-5-5 | See below |

The May result is the only cross-language baseline. Its bars differ: LLMLL had to prove, and Python had to pass tests. It is not a clean comparison.

**The latest measurement**, which I totalled from the 52 result files:

- 52/52 proved and 52/52 passed all hidden tests. 49/52 passed every check.
- 31/52 had no failed `verify` run. In the contracts arm (today's language) this was 11/26, with a mean of 0.96 failed runs.
- Total cost was $7.63. The contracts arm cost $0.08-$0.27 per run, mean $0.15.
- It compared two designs of one language. It did not compare versions or languages, and most tasks edit an existing program.

**What changed since.** Between v0.34.1 and v0.52.0 there are 31 tags. They added products, byte I/O, variable division, `if` as a term and length lemmas, and closed many false proofs. The spec, `LLMLL.md`, grew from 221,510 bytes (2026-07-24) to 469,795. minimal-agent gives agents this file, so its cost and results are no longer comparable with July.

**Indirect evidence on expressiveness, not on agent success (measured).** I ran 85 small probe files that the AoC agents left behind, under `--strict-verified-core`:

| Binary | Pass |
|---|---|
| v0.45.2 | 36/85 |
| v0.48.0 | 47/85 |
| v0.52.0 | 49/85 |

No file went from pass to fail. The sample favours fixes, because the same reports drove them. Some probes are meant to fail. So the compiler accepts more of what those agents tried; whether agents finish sooner is unknown.

## 3. Real use

### How much is verified (measured on v0.52.0)

| Code | Proved | Post fixes the result |
|---|---|---|
| AoC Days 5-12, 24 cores | 1376/1376 | 308/1376 (22%) |
| AoC Days 5-12, cores and harness files | 1376/1508 (91%) | same 308 |
| AoC Days 1-4, 12 files | all 12 fail the strict gate; harness code is in the same file | not totalled |
| Raster | 85/121 (70%) | 40/121 (33%) |

`post_exact` is also false when the result is not `int` or `bool`, or when the solver gives no answer. 22% is therefore a lower bound on strong contracts.

### What verification caught (recorded, not re-derived)

- AoC: "On code the agents actually wrote, the verifier caught no real defect in 12 days." It flagged 66 of 79 planted bugs. The Python oracle made the catches that threatened an answer (Days 7, 9, 12).
- TFTP (July): 6 real fills rejected.
- `value-types-1`: 19 of 20 contract programs weakened a rule from "equal" to "at least" and still proved and passed the hidden tests (`R/experiments/value-types-1/findings.md:133`).

### Where time went (recorded; no wall time was logged)

- AoC: inlining predicates into posts, loops that return maps, the 256-call test limit, and misleading blame messages.
- Raster: solver memory and time, splitting functions, and quadratic byte copying. 25 of 29 Y4M holes were filled at the first attempt; the PNG outliers took 5 to about 10.
- `value-types-1` transcripts: 66 failed outputs. The first error line was found in 36. The top causes were an unproved call-site pre (12), a possibly negative measure (7) and a wrong argument count (5).

### Six painful open items, reproduced on v0.52.0 (copies in `S/repro/`)

| Item | Result on v0.52.0 |
|---|---|
| A post that calls a user function (POST-CALL-XMOD-1) | Falls back. **A wrong body also exits 0** under plain `verify`; the strict gate exits 1 |
| A wrong body reported as assumed (ABSTRACTION-CTRL-DEP-1) | Same: plain exit 0, strict exit 1 |
| Call to a `def` in the same file (SAME-FILE-DEF-1) | Error, exit 1 |
| Recursive loop that returns a map (MAP-IF-1, CALLEE-MAP-RET-SORT-1) | Falls back, with an unhelpful cause |
| 256-call test limit (TEST-FUEL-1) | Property skipped, and `test` exits 0 |
| Pair-destructuring `let` (VERIFY-DESTR-LET-HANG-1) | No answer in 60 s |

POST-CALL-XMOD-1 is still marked DECIDE, but its design (`R/docs/design/contract-call-proposal.md`) was settled on 2026-12-19. The marker is wrong; the row is ready to plan.

**Fixed and re-run by me:** list recursion with `list-tail`, uppercase measures, bytes returned through `if`, literal measure components, payload refinement on a call result, and `int-to-string` under a length post.

**Open work.** There are 209 open rows, 91 of them in the soundness and disclosure group. There were 109 rows on 2026-11-05.

## 4. The smallest useful experiment

**Question:** do agents need fewer failed `verify` runs on v0.52.0 than on an older compiler?

| Part | Choice |
|---|---|
| Harness | `R/experiments/value-types-1/`, contracts arm only |
| Conditions | v0.45.2 (the oldest local binary) and v0.52.0; same model, prompts and guide |
| Tasks | N1, H3, H4, R1 (existing), 10 runs each per version, random order: 80 runs |
| Primary metric | Share of runs with no failed `verify` |
| Secondary | Failed `verify` runs, cost, hidden tests, share of exact posts |
| Not useful as primary | Final pass rate: it is already 52/52 on hidden tests |

**What it can detect.** The baseline share is 11/26 (42%). With 40 runs per version, a rise from 40% to 70% is found with 72% probability, and to 75% with 86%. A smaller gain would probably be missed (my calculation, Fisher exact test, 5%).

**Rule, fixed before the run.**
- A significant rise: compiler work helps agents; keep the current mix.
- No rise: rank rows by the measured failure causes, not by filing group.
- A fall: find the cause before the next feature release.

**Weakness.** These tasks were expressible before v0.45.2, so they mostly test regressions and general friction. Two new AoC-shaped tasks (a map-building loop and an `if` in an argument) would test what the releases added. They need to be written, and their cost is unknown.

**Second arm, if approved:** Python with the same hidden tests. It is the only arm that addresses the goal itself. It needs a new Python task variant.

**Cost.** 80 runs at the recorded mean of $0.15 is about $12; the recorded per-run range gives $6-$22. This holds only for the same model and the four existing tasks.

### Do the harnesses still work on v0.52.0? (offline parts only)

| Harness | State |
|---|---|
| `value-types-1` | **Works.** `prepare` ran, the N1 reference proved, built and passed 45/45 hidden tests, and 56/56 past agent files still prove. All five reference programs I tried prove on v0.45.2 and v0.52.0. One file, `tools/llmll-real`, selects the compiler |
| `minimal-agent` | **Grading works.** Three July solutions grade the same. 3 of 55 self-tests error, because they name retired fixtures. Model names and the version pin are old |
| `repair-loop` | Matrix script: 2/2 tests pass. The evaluator and live loop were not tried |

No live agent run was made, so model access and the sandbox are untested.

## 5. Ranked actions

1. **Run the 80-run version comparison.** Decides: whether recent compiler work helps agents, and so whether to keep the current mix of rows.
2. **Correct the public claims.** Date C2 and give its version, remove or relabel C4, fix C6 and the outdated lines. Decides: what the project may claim now.
3. **Decide what plain `verify` returns when a post is only assumed**, and fix GENERIC-UNINST-HEADLINE-1. Decides: whether an agent that trusts exit 0 can ship a wrong body.
4. **Rank open rows by observed demand**, starting with POST-CALL-XMOD-1, map-returning loops and the test limit. Decides: the order of the 209 open rows.
5. **Add a Python-with-tests arm, and record organic catches.** Decides: whether to present LLMLL as a way to find bugs or as assurance only.
6. **Add a small agent run to each minor release, and archive its raw data.** Decides: whether the governing criterion becomes a release check. Do this after action 1 shows that the metric can move.

## 6. Not covered

- No model or agent runs, and no outside services.
- AoC build, example and real-input stages; raster builds, tests and mutants on v0.52.0.
- Leanstral, Docker, replay and capability claims. The verifier was not attacked for new false proofs.
- The AoC catch counts come from write-ups by the agents that did the work. I did not re-derive them.
- The other open soundness rows were not each checked against C6.
- Probe and AoC results come from one machine and one solver version.

## 7. Raw data

- `S/aoc/sweep.tsv`, `S/aoc/logs/` (strict sweep, and `det-*.json` for exact posts), `S/det.py`
- `S/probes/res-0.45.1.tsv` (this binary reports v0.45.2), `res-0.48.0.tsv`, `res-0.52.0.tsv`
- `S/raster/class.txt`, `S/repro/`, `S/vt/recheck.txt`, `S/harness/`

No repository was changed.
