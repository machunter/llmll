# Project assessment at v0.52.0

**Status:** Settled 2026-12-23. Four reviews (documentation, engineering, roadmap and language, evidence) and one independent challenge. All five reviewers were AI agents. Full reports: [documentation](assessment-2026-12/documentation.md), [engineering](assessment-2026-12/engineering.md), [roadmap and language](assessment-2026-12/roadmap-and-language.md), [evidence](assessment-2026-12/evidence.md), [challenge](assessment-2026-12/challenge.md).

## Findings

- **The verifier works on real code.** All 24 Advent of Code 2026 core modules (Days 5 to 12) pass `--strict-verified-core`.
- **Benefit to agents is not measured.** No experiment compares agents with and without the verifier. Over 12 days of Advent of Code it found no real defect in code that agents wrote, and it flagged 66 of 79 planted ones.
- **On small tasks, recent releases changed nothing.** 62 saved agent attempts gave the same pass or fail on v0.45.2 and v0.52.0. On larger leftover programs the strict gate went from 36 to 49 passes of 85.
- **Old wrong-verdict defects are still being found.** By the engineering review's count, 55 were fixed between v0.34.0 and v0.52.0, 35 of them found by adversary passes. The search effort also rose.
- **CI skips many solver regression tests**, including those for fixed false proofs.
- **The backlog grows.** 209 open rows; 316 filed and 154 closed, merged or parked since 2026-10-01.
- **The documentation path works, but public summaries had drifted** and agents have no compact reference.

## Decisions

1. **Goal.** An agent's claim can be checked, and anything unchecked is visible. One-shot correctness is a hypothesis to test.
2. **Exit code.** Plain `verify` will exit non-zero when a stated `post` is only assumed. This is a breaking change and needs its own design.
3. **Order:**
   1. Correct the public claims and the broken examples; park and merge roadmap rows.
   2. Run every solver regression test in CI.
   3. Write a compact agent reference, under 10,000 tokens, from tested examples.
   4. Fix the wrong answers on ordinary programs: SCRUT-RESULT-LET-1, PAYLOAD-FACT-DROP-1, LET-PAT-HANG-1, a parameter named `data`, GENERIC-UNINST-HEADLINE-1.
   5. Build a random program generator that compares verdicts with execution. Drop it if it finds fewer than three known defects in v0.45.2.
   6. NOPOST-BODY-VC-1 and its related rows.
   7. Run the same agent tasks with the verifier on and off, about 78 runs.
   8. Choose by that result: more proof power (POST-CALL-XMOD-1 first), or better checking of specifications.
4. **On hold:** indexed types, NAME-RESOLVE-1 release 2, FFI buffers, DECIMAL-1.
5. **Stop:** filing one roadmap row for each adversary leftover; designing type-system features before a program needs them.

## Roadmap triage

Applied 2026-12-23: 32 rows parked, 19 merged, 3 closed after their witnesses ran on v0.52.0, 6 filed; 209 open rows became 161. Two rows the review proposed to park stay open: SCRUT-RECURSIVE-REMATCH-1 (a false refutation) and IFACE-LAWS-1 (a documented feature that does nothing).

## Limits

No full test suite, Docker image or live agent was run. No outside user took part.
