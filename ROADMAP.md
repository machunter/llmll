# LLMLL roadmap

**Goal:** an agent's claim about its code can be checked, and anything unchecked is visible. That agents write more correct programs this way is a hypothesis; a test of it, with the verifier on against off, is planned below.

This is the public summary. The team's internal work log, with every open item, its evidence and its history, is [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md). Release notes are in [`CHANGELOG.md`](CHANGELOG.md). No release is currently scheduled; the next one is cut from the open work below, and this page makes no date commitments.

## What has shipped

- **SMT proof of function bodies against their contracts** (Z3 via liquid-fixpoint) over linear integer arithmetic, `bool`, conditionals, n-arm matches on non-recursive sums, pairs and datatype construction, `bytes[n]` and `map` operations, and string literals. Calls to contracted functions, in the same file or imported, verify by assume-guarantee. A recursive function with a `(decreases e)` measure verifies as total. ([README: Verification Boundary](README.md#verification-boundary))
- **An agent protocol built on typed holes.** `llmll checkout` hands an agent a hole with its contract and scope; `llmll patch` applies a JSON-Patch fill only if the program still type-checks and the solver does not refute it; `llmll refine` fills a hole and spawns contracted sub-holes in one step.
- **A trust level for every function** (`verified`, `asserted` and others), propagated so that a `verified` claim never rests on an unproven callee, plus checks that flag weak contracts (`--weakness-check`, `--cdp`).
- **A `verify` headline that says how much was proved.** `✅` only when every function with a postcondition is proved and no proof rests on an unproved import or on a recursion without a `(decreases e)` measure; otherwise `⚠️` names the functions that are assumed, proved only if they terminate, or proved on unproved imports. Known exceptions are listed under "What is next", item 1. `--strict-verified-core` fails on assumed functions and on callers of unproved imports.
- **Fail-closed behaviour without a solver.** With `z3` or `liquid-fixpoint` missing, `verify` says nothing was proven and exits 3, and `patch` and `refine` refuse to apply a contracted patch.
- **Replayable proof records.** `--proof-artifact` writes a verification record; `llmll replay-artifact` re-runs it under the pinned solver and fails closed on any mismatch.
- **An experimental Lean path** for nonlinear obligations: `--leanstral` has an AI prover write a Lean file, and the Lean kernel checks it. The compiler does not yet check that the file proves the theorem it asked for (LEAN-STMT-BIND-1), so a `verified-lean` label is a demo result, not a guarantee.
- **Programs that run.** A `def-main` program is a step machine: `:mode console` reads one stdin line per step, and `:mode cli` performs commands with no stdin and exits with a declared status. `llmll replay` re-runs a console program on its recorded stdin and reports how many turns' output matched.
- **A Haskell backend and a Docker image** (`ghcr.io/machunter/llmll`) that bundles the compiler and both solvers.
- **The repository's own CI gates are LLMLL programs** in `tools/`; see [README: The repository runs on LLMLL](README.md#the-repository-runs-on-llmll).

## What is next

The order below was settled on 2026-12-23 after a review of the whole project ([`docs/design/assessment-2026-12.md`](docs/design/assessment-2026-12.md)). Tags in parentheses name the matching item in the internal log.

1. **Correct answers on ordinary programs.** Known wrong or missing answers:
   - A lambda or a function name passed to a user function is not checked, so the program can stop with an error under a `✅` headline (LAMBDA-USER-CALL-1).
   - A call to a generic function from `def-main`, and the body of a generic function that has no contract and that nothing calls, are not checked, and the headline can still be `✅ SAFE` (GENERIC-CALL-UNCHECKED-1).
   - `patch --require-proof` accepts an edit above the checked-out hole, so a fill can weaken the contract it had to meet (PATCH-SCOPE-1).
   - A value that breaks a refinement inside a pair or a list can be passed under a `✅` headline (PAIR-REFINE-ENTRY-1, LIST-REFINE-ENTRY-1).
   - Some correct programs are refuted: a `match` on a `let`-bound `(ok 5)` (SCRUT-RESULT-LET-1), and a `match` on `(first p)` whose arm returns `(first p)` (MATCH-PROJ-REFUTE-1).
   - The solver stops, with no verdict for the whole file, on a boolean map read in an `if` (BOOLMAP-GUARD-1) and a function that returns a refined string (STR-SOLVER-SORT-1).
2. **Evidence that stays true.** Run every solver regression test in CI; today some run only on a developer's machine. Compare verdicts with execution on randomly generated programs.
3. **A compact language reference for agents**, built from tested examples.
4. **Nothing unchecked goes unnoticed.** Check the calls made by a function that has no `post` (NOPOST-BODY-VC-1), and make plain `verify` exit non-zero when a stated `post` is only assumed (VERIFY-ASSUMED-EXIT-1). The second is a breaking change; today only `--strict-verified-core` fails.
5. **Measure whether the verifier helps agents**, by running the same tasks with it on and off. The result decides what comes next: more proof power, or better checking of the specifications themselves.

Also open: three cases where a built program can crash or misreport a failed check (PRE-FAIL-EXIT-1, DELEGATE-RUN-1, RESULT-LIT-ARM-EXHAUST-1), and programs that `check` accepts and the Haskell build rejects (UNKNOWN-FN-1, UNKNOWN-TYPE-1).

On hold until item 5 reports: indexed types, native-code buffers, and decimal numbers.

Unscheduled directions with their own sections in the internal log: per-module code generation, a WASM sandbox target, a wider data fragment, and cascading refinement. Production Lean verification (LEAN-GA), an MCP interface and an HTTP server entry mode (HTTP-SERVE-1) wait on a trigger.

## Deliberate boundaries

- **Consistency with the spec, not program correctness.** A contract that rules out wrong bodies but describes the wrong behaviour still passes. The weakness and CDP checks measure non-vacuity, not fidelity to intent.
- **Outside the SMT fragment, no proof.** String structure, nonlinear arithmetic, recursive payloads, lambdas and effectful code fall back to contract-only checks, property tests or runtime assertions, each with an explicit trust label.
- **Not planned** (from the internal log's "What's NOT on this Roadmap"): a second backend (Haskell is the only target), a Python FFI, a hand-built Lean prover, a UI frontend, IDE plugins before the CLI and HTTP interfaces stabilize, and indexed or dependent types (a research topic, not a release target).
