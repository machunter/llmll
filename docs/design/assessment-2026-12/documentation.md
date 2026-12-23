> Reviewer's report, 2026-12-23, kept as written except that local paths were removed. The decisions are in [`../assessment-2026-12.md`](../assessment-2026-12.md); where the two differ, that page wins.

# LLMLL documentation audit

Repo `main` at `fd49bbc2`, binary `llmll 0.52.0`, liquid-fixpoint 0.9.6.3.7, z3 4.15.4. Repo not edited. All runs used a `git archive` copy.
Evidence tags: **[ran]** = I executed it; **[read]** = read or counted from files; **[inferred]** = judgement.

## Verdict

The maintained path (install, commands, agent loop, benchmark gates) is in better condition than its size suggests: nearly every getting-started command I ran gave the documented result. The errors sit in three places:
1. documents no process names (`ROADMAP.md`, `docs/one-pager.md`), unchanged since October;
2. older example blocks in `getting-started.md`, which CI does not run;
3. a few phantom features repeated in `LLMLL.md`.

The larger problem is usability. There is no compact language reference, for people or agents.

## 1. Accuracy

### What works [ran]
- getting-started Part 2: `check`, `--json check`, `holes`, `test`, `test --emit-only`, `build` (full build of replay-demo; `--emit-only` for withdraw and both hangman forms), `hub scaffold`, `hub query`, `verify` (conserve, conserve-bad, erc20, hangman, withdraw), `--fq-out`, `--leanstral-mock`, `--trust-report`, `trust-report`, `--weakness-check`, `--cdp`, `--spec-coverage`, `--obligation-report`, `--proof-artifact`, `replay-artifact`, `typecheck --sketch`, `checkout` (two pointers), `replay` (3/3 events matched), solver-missing banner.
- README quick start: the generated hangman package builds and starts.
- `benchmark-erc20.sh` 11/11 and `benchmark-totp.sh` 14/14.
- `examples/gotofail/demo.sh --auto`: rejection and acceptance match `site/demo.md`. Without `--auto` it waits for Enter. The script header says so; `site/demo.md` gives the command without saying so.
- Orchestrator walkthrough: `holes` and `verify` on both committed modules run, 6 holes and 3 of 3 proved, as documented. No live agent run.

### Code blocks run as written [ran]
Every fenced `lisp` block went through `llmll check` in isolation:

| Source | blocks | pass | fail |
|---|---|---|---|
| `LLMLL.md` | 64 | 34 | 30 |
| `getting-started.md` | 43 | 22 | 21 |
| `site/` | 14 | 14 | 0 |

**A failure is not automatically an error.** Many are fragments, deliberate wrong examples, or lack an import or type declaration. I read most of the failing blocks; the confirmed errors are below. The count does show that a reader cannot paste about half of the blocks.

### Wrong

| # | Where | Statement | What happens |
|---|---|---|---|
| W1 | `ROADMAP.md:23` | no open item has a demonstrated false SAFE; no G2 item open | Already established by others. Independent confirmation [ran]: an uncalled generic with a wrong `post`, beside one proved function, gives `✅ SAFE`, exit 0 (`GENERIC-UNINST-HEADLINE-1`). |
| W2 | `ROADMAP.md:11`, `getting-started.md:290` | `✅` only when every function with a postcondition is proved | False for that same case [ran]. |
| W3 | `ROADMAP.md` "What is next" items 3, 6, 7 | `ALIAS-LOWER-1`, `XMOD-RUN-LOAD-1`, `PBT-QUAL-1`, path normalization, regex capture/case, child environment, entry kinds, byte I/O are future work | The named rows are closed 2026-10-17 to 10-19 in `docs/roadmap/closed-rows.md`; byte I/O shipped v0.40.0 [read]. File last changed 2026-10-15. |
| W4 | `docs/one-pager.md:85` | `*`, `/`, `mod` are not body-faithful | `(+ (* y w) x)` with a two-variable product post, and `(/ i w)`, both verify `✅` [ran]. Shipped v0.39.0 and v0.43.0. File last changed 2026-10-04. |
| W5 | `docs/one-pager.md:114,146` | "Docker is current sandbox" | `LLMLL.md` §7: no sandbox confines a built program; no Docker layer runs it [read]. This is a safety claim. |
| W6 | `getting-started.md:1179` | `letrec countdown` "verified automatically by llmll verify" | `REFUTED`, exit 1: measure may be negative [ran]. |
| W7 | `getting-started.md:1183` | `letrec list-sum` with contracts after `:decreases` | Parse error: contracts must precede `:decreases`. It also calls `list-empty?`, which does not exist [ran]. |
| W8 | `getting-started.md:1508` (§4.18) | `(def id [x: a] x)` is usable at two types | `type mismatch in 'id': expected a, got int`. `def-shell` with `:type-params [a]` works [ran]. |
| W9 | `getting-started.md:1610,1616` (§4.24) | `for-all [l: Ledger, f: Account, …]` | Parse error on the comma; passes without commas [ran, on a reduced program]. |
| W10 | `getting-started.md:346`, `LLMLL.md:1051` | `--weakness-check` on `sort-list` prints a trivial implementation | 0.52.0 prints "could not be validated … satisfaction is unknown" [ran]. An `int` example does print the documented form. |
| W11 | `README.md:228`; `LLMLL.md:16,1150,1174,1293`; `getting-started.md:968,2157` | `rem`, `^`, `**` "fall back" with a run-time check | They are not in the language: `rem` is `call to unknown function` (error under `verify`); `^` and `**` do not parse in S-expressions [ran]. §13.1 lists none. JSON-AST form not tested. |
| W12 | `LLMLL.md:1390` | `?scaffold` is expanded at parse time | `check` accepts it only as a hole of type `unit` with a warning [ran]; the parser returns a hole and codegen emits `error` [read]. |
| W13 | `LLMLL.md:7` | "Every section contains at least one complete, compilable example" | 38 of 75 numbered sections (levels 2 and 3) contain any lisp block at all [read]. |
| W14 | `tools/llmll-driver/README.md:8` vs root `README.md:126` | The first says "What is here is not the driver"; the second calls it the pipeline driver, 39 modules | They contradict. 22 of the 39 files are `crux-*`/`twin-*` test variants [read]. |

### Stale but not misleading in substance
- `getting-started.md:32-75`: `--help` transcript is v0.28.3; it lacks `trust-report`, `spec-coverage`, `--solver-mem-mb`, `--time-limit` [ran].
- `docs/one-pager.md:67`: "non-recursive core", contradicted by its own table.
- `site/demo.md`: scope list dated 0.33, so honest, but lacks products, division and recursion.
- `docs/orchestrator-walkthrough.md`: outputs dated 0.26.9.
- `docs/README.md`: does not list `llmll-verify.schema.json`.

### Hard to read, not wrong
- `README.md:142`: the whole `verify` flag reference in one table cell.
- `LLMLL.md`: 37 lines over 1500 characters, longest 7006. §5.3.3 and §5.3.4 are 5359 and 5752 words. 67 mentions of compiler `.hs` files in a language reference.

## 2. Usability by reader

Token figures are estimates at 3.5 bytes per token, not measured with a tokenizer.

**New human user.** Reads README (about 5400 words), then getting-started (17,800 words). Installation and the first refutation are good. Sticking points:
- No first-program tutorial. Part 2 is a command reference; Part 4 is 35 numbered patterns in the order features shipped.
- The first two-function program fails. A `def` that calls another `def` in the same file is rejected (`callee … has no recorded verification`), and running `verify` first does not help because it fails the same way [ran]. getting-started's grammar table says only "admitted `EApp`"; the rule is at `LLMLL.md:1328`. Its own §4.15 `use-pair` example fails this way once `make-pair` is supplied in the same file [ran].
- `getting-started.md:5` claims precedence over older documents while holding W6 to W9.

**An agent that writes LLMLL.**
- `LLMLL.md` (~134k) + `llmll-ast.schema.json` (~22k) = ~156k tokens; with getting-started ~36k more. The minimal-agent harness instructs agents to use the first two [read].
- Nothing compact exists. `llmll spec` is 8.3 KB and lists builtins, operators and constructors: no syntax, `def` versus `def-shell`, contracts, matches, or verifiable fragment [ran]. getting-started Part 5 is about 30 lines with placeholders, omitting `def-shell`, `match`, types and `decreases`; its `def-main` uses `:step` with no signature.
- Closest thing to a compact reference: the hand-written prompt in `tools/llmll-orchestra/llmll_orchestra/agent.py:59-123`. It is outside the docs and covers hole filling only.
- `one-pager.md:100` says the full spec "fits in a model's context window": true only for large windows, at high cost.

**Contributor.** `CONTRIBUTING.md` (42 lines) is clear on build, tests and verdict gate, then sends them to UPDATE-PROTOCOL (~12k tokens) and a 210-row roadmap. It does not mention the LLMLL gate ports that must stay in step with their scripts, the norm-claim registry, or the many separate CI steps with pinned counts.

## 3. Structure

- **INDEX.md**: 168 rows for 177 files. Its rule is a status label only; 111 rows have a status over 12 words (longest 170). 12 files are absent, including `driver-ll-campaign-close.md`, the record that closes the largest campaign.
- **Status conflicts [read]:**
  - `driver-in-llmll-campaign.md`: header and INDEX:163 say IN FLIGHT; lane closed 2026-09-12.
  - `llmll-tooling-campaign.md`: header Rev 7, porting closed; INDEX:152 Rev 5, IN FLIGHT.
  - `trust-axiom-implementation-plan.md` ("No code written") and `trust-axiom-propagation-proposal.md` ("No compiler work authorized"); INDEX: shipped v0.24.0.
  - `shell-fallback-silent-1-proposal.md` (DRAFT; shipped v0.22.1), `generics-1-engineer-plan.md` (DRAFT; shipped v0.33.0), `env-read-1-implementation-plan.md` (NOT COMMITTED; shipped v0.15.0).
  - `contract-call-proposal.md` is Rev 2; INDEX:49 says Rev 1. `pbt-callee-pre-proposal.md`: INDEX:123 "unreleased"; CHANGELOG has it by v0.44.1.
  - UPDATE-PROTOCOL makes the header canonical but also says not to touch it at ship time, so this drift is built in.
- **Archiving**: 79 rows read as shipped or implemented; 16 of those files (~330 KB) are cited by neither roadmap nor compiler/scripts by filename and are candidates. This is a filename search; check each before moving, `tier-route-1-proposal.md` in particular, since its header is still DRAFT. Ten redirect stubs remain, several past one release cycle.
- **Links**: 3905 relative links checked, 399 broken. Almost all are in `docs/archive/` (wrong depth after the move) and frozen run copies in `experiments/`. The reader-facing documents have none; the single hit in UPDATE-PROTOCOL is a placeholder.
- **Duplication**: the verification matrix is held in README, one-pager and `LLMLL.md` §5.3.5, with prose restatements in `LLMLL.md` §0 and getting-started. UPDATE-PROTOCOL says README should cite it. W4 is the result.
- **Size**: CHANGELOG 1.15 MB, 267 version sections; `closed-rows.md` 615 KB; `docs/design` 4.9 MB. These are records; size harms only if a reader is sent there.

## 4. Process cost

Since 2026-11-01 [read]: 299 non-merge commits, 88 of them documentation only. Lines added: about 21,700 in CHANGELOG, design, roadmap, archive, `LLMLL.md` and getting-started, against 17,800 in `compiler/src`. Of those, 227 went to getting-started and none to ROADMAP.md or one-pager. Effort goes to records, not to what new readers open.

**Is UPDATE-PROTOCOL worth it? The rules yes, the file no.** The canonical-source table and change matrix are about 1,870 of 5,541 words; the archive section is about 3,460 words, mostly a diary of past sweeps. Executable gates work: version banners agreed, and I found no broken links in reader-facing files. The protocol's scope misses what drifted (coverage check below).

Cut without losing correctness:
1. Move sweep diaries and the pre-planned-moves table (almost all DONE) to an archive file.
2. Make INDEX a generated file: title, status, version from frontmatter. One owner for status, set at ship time.
3. Stop hand-copying the matrix; README and one-pager link to §5.3.5.
4. Drop redirect stubs; fix links in the moving commit.
5. Keep CHANGELOG entries to user-visible change; recent entries run 318 to 1,856 words and restate roadmap records.

Keep: version gate, norm-claim registry, doc-claims, schema-in-same-patch rule.

**Coverage check [read]:** a text search of UPDATE-PROTOCOL for `ROADMAP.md`, `one-pager`, `getting-started`, `orchestrator-walkthrough` and `docs/README` returns zero hits each. The change matrix never tells anyone to update these reader-facing documents. (The documentation-lead skill does name getting-started, which is why that file is mostly current.)

## 5. Ranked actions

| # | Action | Size | Reader | If not done |
|---|---|---|---|---|
| 1 | Correct `ROADMAP.md` and `one-pager.md` (W1 to W5) and add both to the release checklist | S | Evaluators, new users | The public pages keep a false soundness statement and a false sandbox claim, and undersell shipped features |
| 2 | Write a compact language reference (target under 10k tokens) from tested examples; consider emitting it from `llmll spec` | M | Agents, then humans | Each agent loads ~156k tokens or guesses syntax |
| 3 | Run doc code blocks in CI: tag each as runnable, fragment, or expected error | M | All | W6 to W10 recur; nothing detects them |
| 4 | Fix the getting-started and LLMLL.md errors W6 to W13, and refresh the help transcript | S | New users, agents | The file that claims precedence teaches code that is rejected |
| 5 | Add a first-program tutorial that covers `def` versus `def-shell` and the same-file `def` call rule | M | New humans | The first two-function program fails without explanation in the guide |
| 6 | Generate INDEX from frontmatter; fix the status conflicts; archive shipped, uncited documents | M | Contributors, agent roles | Agents act on plans marked "awaiting approval" that shipped months ago |
| 7 | Reduce UPDATE-PROTOCOL to its two tables plus gates | S | Contributors, doc role | ~12k tokens per documentation pass, with the rules buried |
| 8 | Hold the verification matrix once (§5.3.5); split §5.3.3/§5.3.4 into rule and rationale | L | Agents, evaluators | Copies diverge again at the next fragment change |

Actions 1 and 4 before anything else: both are small and correct false statements. Whether `rem`/`^`/`**` and `?scaffold` are fixed in the docs or the compiler is a language-team decision.

## Not covered
- Docker image and commands; live Leanstral or orchestrator agent runs; `serve`; `refine`; `hub fetch`; the liquid-fixpoint install recipe; a clean build of the compiler from source.
- `withdraw-demo/demo.sh`, the LLMLL gates in `tools/`, `refute-crux`, hspec, pytest.
- README counts of 99 verdicts, 55 proved and 581 effectful functions; experiment figures.
- JSON blocks: only syntax was checked, not the schema. JSON-AST examples were run only where listed.
- `LLMLL.md` was not read in full; blog prose was not fact-checked. Design documents were compared by header and INDEX row, not body.
- I did not test the documents on an actual new reader or agent; section 2 is from reading and from running their path.
