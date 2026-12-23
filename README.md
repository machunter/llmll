# LLMLL — v0.52.0

**An experiment in letting AI write the code: the compiler checks each function against its contract, proves it when the body is in the decidable fragment, and refutes a type-correct but wrong body before it merges.**

LLMLL (Large Language Model Logical Language) is a programming language and verification pipeline built for experiments in which AI agents write code under formal contracts. Its primary author is an LLM agent, not a human: contracts state what a function must do, agents fill typed holes, and the compiler checks each body against its contract with Z3 before the patch is applied. A body outside the decidable fragment passes with its postcondition assumed and labelled as such; `patch --require-proof` refuses it. Agents coordinate through those contracts, not through conversation. The goal is that an agent's claim about its code can be checked, and that anything unchecked is visible. An agent can *hallucinate* an implementation and that's fine, as long as it satisfies the contract: verification turns hallucination from a failure mode into a search strategy (generate a candidate, check it against the spec, accept or reject).

> **Current version:** see [`CHANGELOG.md § Latest`](CHANGELOG.md#Latest). Full release notes per version live in CHANGELOG; this README does not duplicate them.

> **Learn more:** [`docs/README.md`](docs/README.md) is the reading guide to the documentation · [`ROADMAP.md`](ROADMAP.md) says what has shipped and what is next · [`experiments/README.md`](experiments/README.md) indexes the experiments and their results.

---

## See it: money that can't be created, proven

`conserve(from, to, amount)` returns **both** post-transfer balances, and its contract ties them together: `(first result) + (second result) = from + to`: the total is conserved, full stop. A deliberately wrong body that credits the destination one unit extra is **type-correct** and looks harmless on inspection, but it breaks conservation, and the SMT solver refutes it:

```text
# body:  (pair (- from amount) (+ to (+ amount 1)))      ← type-correct, creates money
$ llmll verify conserve-bad.llmll
error: body verification of 'conserve-bad' failed —
       implementation does not satisfy postcondition (constraint #0)

# body:  (pair (- from amount) (+ to amount))             ← correct, conserves the sum
$ llmll verify conserve.llmll
✅ conserve.llmll — SAFE (liquid-fixpoint)
```

The proof is over **both** return values at once: a relational invariant, not a bound on one number. The wrong body above is scripted to show the check firing; no agent produced it. Dafny, Liquid Haskell or F\* would refute it too; what LLMLL adds is the loop around the proof, [below](#why-not-have-an-agent-write-dafny-liquid-haskell-or-f).

<p align="center"><img src="docs/assets/refute.gif" width="760" alt="LLMLL refutes money creation before merge"></p>
<p align="center"><sub>The wrong body in this recording is scripted to show the check firing; no agent produced it. Regenerate with <code>make demo-gifs</code>. If an animation on this page shows a still frame, your browser or GitHub's Accessibility setting for animated images may be pausing it; click the image to open the GIF directly.</sub></p>

Full copy-pasteable walkthrough: [`payments-core/DEMO-RUNBOOK.md`](examples/payments-core/DEMO-RUNBOOK.md) — the composed `transfer`/`debit` call-chain beat and the single-constructor `settle` beat live there too. For the interactive **repair-loop protocol** — an agent checks out a typed `?hole`, submits a patch, and the compiler rejects or accepts it before anything merges — see [`withdraw-demo/DEMO-RUNBOOK.md`](examples/withdraw-demo/DEMO-RUNBOOK.md) (narrated: [`DemoPost.md`](examples/withdraw-demo/DemoPost.md)).

---

## Why not have an agent write Dafny, Liquid Haskell or F\*?

Those tools prove the same kind of property, and LLMLL's proof path (liquid-fixpoint over Z3) is the one Liquid Haskell uses. LLMLL does not claim a stronger verifier. It builds the loop around the verifier for the case where an agent writes the code:

- **A hole is a contract.** `llmll checkout` gives an agent a typed `?hole` with its precondition, the postcondition it must meet and the names in scope, and not the answer. `llmll patch` applies the fill only if the program still type-checks and the solver does not refute it.
- **Weak contracts are flagged.** `--weakness-check` reports a contract so weak that a trivial body satisfies it; `--cdp` scores how sharply a contract rules out wrong bodies.
- **Every function carries a trust level.** The trust report marks each function `verified`, `asserted` and so on, and a `verified` claim never silently rests on an unproven callee.
- **Agents edit structure, not text.** Every program also has a JSON-AST form, and a fill is an RFC 6902 JSON-Patch against one locked hole in it, re-verified before it lands. Concurrent fills are serialized by hole locks; there is no AST merge yet.
- **Decomposition is checked.** `llmll refine` fills a hole and spawns contracted sub-holes in one step, and rejects a sub-contract that no body can meet or that says nothing.

**What the experiments show.** In [`experiments/minimal-agent/`](experiments/minimal-agent/SUMMARY.md), three frontier models wrote verified-correct bodies 30 of 30 times on fixtures built to trip them, with 0 wrong fills in 54 attempts. That was measured on v0.14.63 in July 2026, on small hole-filling tasks and with no comparison group; whether the verifier makes agents more correct than they are without it has not been measured. The evidence is for assurance: agent-written code, proved against a contract the agent did not write. The refutation demos in this README and on the blog use scripted wrong versions to show that the check works; the agents in these experiments did not produce them. Every experiment, with its result: [`experiments/README.md`](experiments/README.md).

---

## Prove what the solver can't — kernel-checked

Nonlinear integer arithmetic is undecidable in general, and LLMLL's SMT path stops at a degree limit. `square(n) = n⁸` claims `result ≥ 0`. The SMT verifier proves a product such as `n*n ≥ 0` from a fixed set of facts about multiplication, but `n⁸` has degree 8, over the limit of 6, so it can only mark the postcondition `asserted` (an explicit "not proven"). With **`--leanstral`**, LLMLL states the obligation as a Lean theorem, has Leanstral prove it, and **checks the returned file with the Lean kernel + Mathlib** — recording a `verified-lean` tier with a re-checkable `.lean` certificate. The check does not yet confirm that the file proves the theorem LLMLL emitted ([`LEAN-STMT-BIND-1`](docs/compiler-team-roadmap.md), open).

<p align="center"><img src="docs/assets/leanstral.gif" width="760" alt="LLMLL experimental verified-lean demo"></p>
<p align="center"><sub>Experimental. Recorded live on v0.26.3 against the Leanstral API; regenerate with <code>examples/leanstral-demo/demo.sh</code> (needs an API key and a Lean 4 + Mathlib project).</sub></p>

```text
$ llmll verify examples/leanstral-demo/square.llmll --trust-report
  square:  post: asserted                       # degree 8: over the product limit, not proven

$ LLMLL_LEANSTRAL_API_KEY=… llmll verify examples/leanstral-demo/square.llmll \
    --leanstral --leanstral-lean-project ~/proofcheck --trust-report
  square: Leanstral proof found, Lean kernel + Mathlib CHECKED
  square:  post: verified-lean   (certificate: square.verified.lean)
```

The certificate is a Lean file the kernel accepted, checkable by anyone with Lean without trusting Leanstral. What you still trust is LLMLL's translation of the contract into the Lean theorem statement and, until `LEAN-STMT-BIND-1` closes, that the accepted file proves that statement and uses no axiom beyond Mathlib's: today LLMLL checks neither, and screens axioms by substring only.

> **Experimental.** Opt-in demo; needs a Leanstral API key (`LLMLL_LEANSTRAL_API_KEY`) and a local Lean 4 + Mathlib project. Production Lean verification across all obligation classes is the deferred `LEAN-GA` rebuild. Reproduce: [`examples/leanstral-demo/`](examples/leanstral-demo/) (`demo.sh`) · design: [`docs/archive/shipped-design-specs/leanstral-demo-spec.md`](docs/archive/shipped-design-specs/leanstral-demo-spec.md).


---

## Try it

The full repair loop (hole → rejected bad fills → accepted fix → verified) is the copy-pasteable [`DEMO-RUNBOOK.md`](examples/withdraw-demo/DEMO-RUNBOOK.md).

<p align="center"><img src="docs/assets/protocol.gif" width="760" alt="LLMLL agent protocol: holes, checkout, a rejected patch, an accepted patch, verified"></p>
<p align="center"><sub>The two fills are scripted stand-ins for agents: fixed patch files committed to the repo, not produced by an agent run. Script: <a href="examples/withdraw-demo/demo.sh"><code>examples/withdraw-demo/demo.sh</code></a>.</sub></p>

**Zero-install (Docker).** No Haskell toolchain — the image bundles `llmll`, `z3`, and `liquid-fixpoint`:

```bash
# see the SMT refutation of a conservation-breaking fill (no local files needed):
docker run --rm ghcr.io/machunter/llmll verify /opt/llmll/examples/payments-core/conserve-bad.llmll
# verify your own file (mounts the current directory at /work):
docker run --rm -v "$PWD":/work ghcr.io/machunter/llmll verify myfile.llmll
```

**From source.** Build first:

```bash
cd compiler && stack build
stack exec llmll -- --help
```

Requires GHC ≥ 9.4 + Stack ≥ 2.9. The proof step also needs `z3` + `liquid-fixpoint`.

> **Nothing passes without the solver.** On the from-source path, with `z3`/`liquid-fixpoint` absent, `verify` prints a `SOLVER NOT FOUND -- NOTHING WAS PROVEN` banner and exits `3`, and `patch` / `refine` refuse to apply a contracted patch (`PatchVerifyUnavailable`, exit `3`). Install both to see the refutation. (The Docker image bundles both, so it never hits this.) See [`docs/getting-started.md`](docs/getting-started.md).

---

## What it is

LLMLL treats **verification as the coordination protocol**. A lead agent defines types and contracts (the *what*); specialist agents fill typed holes with the *how*; the compiler verifies each fill against its contract before it lands. Agents trust each other's *contracts*, not each other's *code*. A fill is an RFC 6902 JSON-Patch scoped to one checked-out, locked hole, and every patch is re-verified before it lands. There is no general merge of concurrent edits: the hole lock serializes them, and AST-level merging is designed, not built ([`LLMLL.md §11.3`](LLMLL.md)).

**It does not claim program correctness.** It checks code against its declared specifications and labels how strong each check is: a `verified` contract was proven by the SMT solver; an `asserted` one was not. Trust propagates — no `verified` claim silently rests on an unproven dependency. The weakness checker (`--weakness-check`) even flags a contract so weak that a trivial implementation satisfies it. Its discriminative-power sibling (`--cdp`) scores how sharply a contract rules out wrong bodies. Both checks measure *non-vacuity, not spec fidelity*: a contract that is discriminative yet captures the wrong behavior still passes, and the code still verifies against it.

---

## What's proven vs. not — read this before believing the headline

The **shipped** proof path is SMT (Z3 via liquid-fixpoint) over a **QF-LIA core** (recursion included, see the end of this paragraph) — integer linear arithmetic, let-bindings, conditionals, calls to contracted functions (assume-guarantee), and n-arm matches on admissible (non-recursive) sums (`Result` and user ADTs, nested and sequential) — **extended with three decidable theories**: the array class (`bytes[n]` memory safety, and `map[{int,string},{int,bool,string}]` get-after-put / key-presence / construction / read-modify-write), admissible datatype construction, and string **literals** (equality, distinctness, and code-point length). That covers numeric bounds, conservation invariants, length preservation, array/map bounds-and-presence safety, and string-tag discrimination. A product of two variables, such as a frame size `w*h`, is proved from a fixed set of facts about integer multiplication: sound but not complete, and a false claim is refuted only with a counterexample that native z3 finds and LLMLL checks. Division and `mod` by a variable, such as a row index `(/ i w)`, are proved the same way, from fixed division facts, when the divisor is proved to be at least 1. Everything else — string **structure** (concatenation, substring, regex), recursive-payload ADTs, a product or division the facts cannot prove, IO — **falls back** to contract-only checking, property tests, or runtime assertions, each carrying an explicit trust label (full matrix in [`LLMLL.md §5.3.5`](LLMLL.md)). Recursion is inside the fragment: with a `(decreases e)` measure the solver discharges, the proof is total; without one, it holds only if the recursion terminates, and the `verify` headline drops the `✅` and names the function.

Nonlinear obligations have an **experimental** Lean 4 path: the opt-in `--leanstral` flag shown above, which needs a Leanstral API key and a local Lean 4 + Mathlib project. Production Lean verification across all obligation classes is deferred. `--leanstral-mock` runs the same pipeline against a mock prover, for testing.

[`docs/one-pager.md`](docs/one-pager.md) carries the full **Claim-to-Evidence map** — every claim mapped to a shipped command or an explicit "Planned"/"Not shipped" label. The "Planned"/"Not shipped" labels are deliberate; read it before sharing.

---

## The repository runs on LLMLL

Six of this repository's CI gates are LLMLL programs, in `tools/`: `version-gate` (version banners and schema versions agree), `doc-archive` (each archived design document sits where its status says), `doc-claims` (what the docs say the compiler rejects, checked against the compiler), `doc-path-lint` (path citations in prose; advisory), `refute-crux` (99 frozen `verify` verdicts, so a lost refutation fails CI) and `build-smoke` (builds and runs the other five gates end to end). The [CI workflow](.github/workflows/version-gate.yml) builds and runs them on every push to `main` and every pull request against it. In the same run, each gate's decision core (`adjudicate.llmll`) must pass `llmll verify`, and a deliberately broken copy of that core (`crux-*.llmll`) must be refuted, or the run fails. Only the decision core is proved; the file and process handling around it is built and run, not proved.

The largest LLMLL program in the tree is not a CI gate. [`tools/llmll-driver/`](tools/llmll-driver/README.md) is the RFC-SWARM pipeline driver: 8522 lines across 39 modules, with 55 proved functions and 581 effectful `def-shell` functions that carry no proof by construction ([`docs/design/driver-ll-campaign-close.md`](docs/design/driver-ll-campaign-close.md)). Its README separates what is proved from what is only asserted.

---

## Compiler

The active compiler is a **Haskell stack project** in `compiler/`. It is the only supported backend.

| Command | What it does |
|---------|--------------| 
| `llmll check <file> [--strict]` | Parse + type-check; emit structured diagnostics. With `--strict`: unbound variables, unknown functions, unknown operators, and branch type mismatches are hard errors instead of warnings. Without `--strict`: text mode renders accumulated warnings on success. |
| `llmll holes <file> [--deps] [--deps-out FILE]` | List all `?hole` expressions. With `--deps`: include dependency graph in `--json` output. With `--deps-out`: persist graph to file. |
| `llmll test <file> [--seed N]` | Run property-based tests (`check`/`for-all` blocks via QuickCheck). Each property draws from a deterministic seed derived from its body; `--seed N` overrides it. |
| `llmll build <file> [-o <dir>]` | Generate a Haskell package (`src/Lib.hs` + `package.yaml` + `stack.yaml`) and compile it with `stack build`, or `ghc --make` when Stack is absent. Accepts both `.llmll` S-expression and `.ast.json` JSON-AST sources. With neither `stack` nor `ghc` on PATH it fails (exit 1); `--emit-only` writes the package without compiling it. |
| `llmll build-json <file.ast.json> [-o <dir>]` | Compile a JSON-AST source to a Haskell package: the `build` pipeline reading `.ast.json` input. `--emit-only` writes the Haskell sources but skips the internal stack build; `--contracts MODE` sets the runtime assertion mode (`full` default, `unproven`, `none`). |
| `llmll run <file> [args...]` | Compile the program and run it immediately; requires a `def-main`. The program inherits this process's stdin, stdout and stderr, and `llmll run` exits with the program's own status. Trailing arguments are passed through to the running program, flags included; `--` is needed only before an argument that starts with `-` and must not be read as a flag. |
| `llmll verify <file> [--fq-out FILE] [--leanstral] [--leanstral-lean-project DIR] [--leanstral-mock] [--trust-report] [--weakness-check] [--obligations] [--obligation-report] [--spec-coverage] [--strict-verified-core] [--cdp] [--strict-verify] [--proof-artifact FILE] [--determinacy]` | Emit `.fq` constraint file and run `liquid-fixpoint` (if installed). With `--proof-artifact FILE`, also writes a unified, replayable verification record consolidating the trust/obligation/`.fq`/sidecar surfaces plus the determinism pins. With `--leanstral` (experimental), sends nonlinear obligations to a live Leanstral prover and checks the returned proof with the Lean kernel (see above); `--leanstral-mock` runs the same pipeline against a mock prover. With `--trust-report`, prints per-function trust summary with transitive closure, epistemic drift warnings, and `weakness-ok` suppressions. With `--weakness-check`, detects specs that admit trivial implementations. With `--obligations`, suggests postcondition strengthening when UNSAFE at cross-function boundaries. With `--obligation-report`, emits structured JSON obligation report for every hole, unproven contract, and failed call-site precondition. With `--spec-coverage`, classifies every function and computes effective specification coverage ratio. With `--strict-verified-core`, hard-errors if any function falls back from body-faithful verification, carries overflow-tainted verified evidence, or is refuted (body-faithful but disproved by the solver), transitively over the call graph, or reaches an imported contract that is not proved (fell back, never verified, or changed since). With `--cdp`, computes contract discriminative power per function: emits a paired `discriminative_axis` block in the trust-report JSON alongside the existing evidence axis. With `--strict-verify`, runs `--trust-report --weakness-check --spec-coverage --cdp` together: the recommended serious-verify path. With `--determinacy` (needs `--trust-report` or `--strict-verify`), also checks whether each verified post admits exactly one result per input and reports it as `post_exact`. `--trust-report` and `--spec-coverage` run the solver like the other flags, and no flag turns a failing exit status into a passing one. With `--json`, prints exactly one JSON document: the verdict object (`exit_code`, `solver_verdict`), with each requested report nested under its own key (`trust_report`, `spec_coverage`, ...). |
| `llmll trust-report <file>` | Render the trust report from the saved `.verified.json` without running the solver, the emitter or a prover; writes no sidecar. Exits 1 when the file fails the type check, else 0. Lists records whose evidence key no longer matches the source (`records discarded (key mismatch)`; `discarded_records` under `--json`). |
| `llmll spec-coverage <file>` | Render specification coverage from the saved `.verified.json` without running the solver. Same exit status and discarded-record list as `llmll trust-report`. |
| `llmll replay-artifact <FILE>` | Re-derive and check a recorded proof artifact: recompute the source hash, re-run the stored VC under the pinned solver, and **fail closed** on any source/solver-determinism mismatch or `unknown`/timeout. |
| `llmll typecheck --sketch <file>` | Partial-program type inference. Returns inferred type for every `?hole` plus `holeSensitive`-annotated errors and `invariant_suggestions` from the pattern registry. |
| `llmll serve [--host H] [--port P] [--token T]` | Expose `--sketch` as `POST /sketch` HTTP endpoint for agent swarms. Default: `127.0.0.1:7777`. A request body that imports a user module is refused with `import-needs-file`: it has no file to resolve the import against. |
| `llmll checkout <file.ast.json> <pointer> [--multi N]` | Lock a `?hole` for exclusive agent editing. Returns a checkout token with the hole's contract context (`contract_pre`, `postcondition_goal`, `path_condition`) and typing context (`in_scope`, `type_definitions`). Use `--release` to abandon, `--status` to query TTL. With `--multi N`, opens or joins an R5 divergence session: N concurrent scratch-isolated tokens on one pointer. |
| `llmll diverge-report <file.ast.json> <session>` | R5: collect a divergence session's fills and emit the `divergence_witness` record. The session id is the one returned by `checkout --multi`. A fill the solver could not grade (no solver, or no verdict) is listed under `status_partition.unavailable`, the record carries `solver_available`, and the command exits 3. A fill whose body is outside the decidable fragment is listed under `status_partition.outside_fragment`, not `refuted`, and does not change the exit code. |
| `llmll patch <file.ast.json> <patch.json>` | Apply an RFC 6902 JSON-Patch to a checked-out hole. Re-type-checks and re-verifies (SMT) the patched program before writing it. Exits 1 on a rejection, and 3 (`PatchVerifyUnavailable`, nothing written) when the solver is missing or returns no verdict. A success reports, per patched function, whether its body was proved (`verification[].body_faithful`); `--require-proof` refuses a fill whose postcondition passed only as an assumption (`PatchNotProved`). |
| `llmll refine <file.ast.json> <refine.json>` | Fill a checked-out hole **and** spawn new contracted sub-holes its body calls, atomically (cascading decomposition). Spawned sub-contracts pass a feasibility (no-miracle) gate (a sub-contract no body can discharge is rejected with a witnessing input) and a CDP vacuity gate; in-scope defs whose contracts subsume a spawned sub-contract are surfaced as advisory `reuse_suggestions` (non-blocking `W-REUSE` on an exact contract-equivalent). |
| `llmll hub fetch --from-file <tarball>` | Install a local `.tar.gz` package into the hub cache (`~/.llmll/modules/`). Local tarballs only; there is no registry-by-name fetch. |
| `llmll hub scaffold <template> [--output DIR]` | Generate a project from a `llmll-hub` skeleton template (`~/.llmll/templates/`). |
| `llmll hub query --signature <sig>` | Search hub cache for functions matching a type signature (e.g. `"int -> int -> int"`). |
| `llmll replay <source> <log>` | Rebuild the program, feed it the logged inputs, and report where its output diverges from the log. A divergence check: commands run again for real, and no value is replayed from the log. |
| `llmll spec [--json]` | Emit agent prompt specification from compiler builtins. Text (default) or JSON output. |
| `llmll version` | Print compiler version and exit. Supports `--json` for `{"version":"…"}` output. Also available as `llmll --version`. |
| `llmll repl` | Start an interactive LLMLL REPL |

### Input formats

Both source formats compile to identical AST nodes:

| Format | Extension | Best for |
|--------|-----------|----------|
| S-expressions | `.llmll` | Human editing, concise iteration |
| JSON-AST | `.ast.json` | AI agents — schema-constrained; structurally valid by construction under schema-constrained generation (the compiler does not validate against the schema) |

The JSON-AST schema is at `docs/llmll-ast.schema.json`.

### Build the compiler

Requires GHC ≥ 9.4 + Stack ≥ 2.9.

```bash
cd compiler
stack build
stack exec llmll -- --help
```

→ Full build guide and known-good patterns: [`docs/getting-started.md`](docs/getting-started.md)

---

## Quick start

```bash
cd compiler

# Check the example
stack exec llmll -- check ../examples/hangman_sexp/hangman.llmll

# Build a Haskell package in generated/hangman_sexp
stack exec llmll -- build ../examples/hangman_sexp/hangman.llmll -o ../generated/hangman_sexp

# Build from JSON-AST
stack exec llmll -- build ../examples/hangman_json/hangman.ast.json -o ../generated/hangman_json

# Run the generated game
cd ../generated/hangman_json && stack build && stack exec hangman
```

---

## Verification Boundary

LLMLL provides body-faithful SMT verification for a **QF-LIA core** with **compositional call-chain reasoning** (recursion at partial correctness, total with a discharged `(decreases e)`): integer and `bool` values, linear arithmetic and comparisons, products of two variables (sound, not complete), let-bindings, conditionals, calls to contracted functions (assume-guarantee, same-file or imported), n-arm matches on non-recursive sums, pairs, non-recursive datatype construction, the array class (`bytes[n]`, `bytes` and `map` operations) and string literals. Programs outside that fragment fall back to contract-only verification, property-based testing, or runtime assertions, each with an explicit trust label.

| Construct | SMT body-faithful | Fallback |
|---|---|---|
| `ELit`, `EVar` (`int` / `bool`), linear ops (`+ - = < <= >= > !=`) | ✅ | n/a |
| `ELet` (PVar), `EIf` (≤4096 paths) | ✅ (path-split) | n/a |
| `EApp` (contracted callee, same-file or imported) | ✅ (assume-guarantee) | n/a |
| `EApp` (uncontracted callee) | ❌ | contract-only |
| `EApp` (recursive self / cycle) | ✅ partial; ✅ total with `(decreases e)` | no measure: `termination_unverified`; bad measure: `measure-not-decreasing` |
| `EMatch` on non-recursive sums (`Result` and user ADTs, nested and sequential) | ✅ (n-ary int-tag) | n/a |
| `EPair` / pair returns (`first`, `second`, `pair`) | ✅ (datatype selectors) | n/a |
| Non-recursive datatype construction | ✅ | n/a |
| `bytes[n]`, `bytes` and `map` operations (`bytes-get`/`-set`/`-length`/`-zero`/`-widen`, `map-has`/`-get`/`-put`/`-empty`) | ✅ (array theory; index-in-bounds and key-presence are proof obligations) | non-`{int,string}` keys, direct `(map-empty)` reads, whole-structure `=`, `bytes-widen` in a `pre` or `post`: contract-only |
| `bytes-make`, `bytes-tabulate`, `bytes-slice`, `bytes-concat`, `bytes-concat-many`, `bytes-to-list`, `bytes-from-string` in a body | ✅ partial (a length fact, no content); an UNSAFE answer whose failing check depends on such a result falls back, and the exact length of a slice, concat, make or tabulate counts as known | `bytes-from-list`, `bytes-to-string`, and any of them in a `pre` or `post`: contract-only |
| Bit operations: `bit-shl` / `bit-shr` by a ground `0..4096`, `bit-and` with a mask `2^w - 1` | ✅ (exact: `* 2^c`, `div 2^c`, `mod 2^w`; operands `>= 0` are proof obligations) | `bit-or`, `bit-xor`, any other mask or shift: contract-only |
| Character codes (`string-code-at`, `string-from-code`) in a body | ✅ partial (`strCode` with range `0..1114111`; a result of length 1); an UNSAFE answer resting on one falls back | in a `pre` or `post`: contract-only |
| String literals in `=` / `!=`, `string-length` of a literal | ✅ | string structure (concat, substring, regex): contract-only |
| `EMatch` (recursive-sum payload), `ELambda`, `EDo` | ❌ | contract-only / runtime |
| `letrec` (own body VC) | ❌ | runtime + `:decreases` |
| Product of two variables (`(* w h)`) | ✅ partial (fixed multiplication facts; a false claim is refuted only with a checked native z3 counterexample) | not proved: contract-only, `abstraction:nonlinear:*`; over the degree or size limits: contract-only |
| Division or `mod` by a variable (`(/ i w)`) | ✅ partial (fixed division facts when `d ≥ 1` is proved; a false claim is refuted only with a checked native z3 counterexample) | `d ≥ 1` not proved: `refuted` (`call-pre:/`) or `ill-defined`; not proved: contract-only, `abstraction:nonlinear:/` |
| `/` or `mod` by a ground divisor `≤ 0` | ❌ | runtime + `?proof-required` (experimental `--leanstral`) |
| **Int overflow** | ✅ no gap | `int` is unbounded (`Integer`) in both the verifier and the generated code |

Full verification matrix: [`LLMLL.md §5.3.5`](LLMLL.md).

---

## Examples

Start here: [`examples/README.md`](examples/README.md) is the tiered index to every example.

### Emergent & famous-bug flagships

| Example | What it proves |
|------|----------------|
| [`examples/secure-channel-emergent/`](examples/secure-channel-emergent/) | **Emergent flagship.** A Heartbleed-domain secure channel, 25 functions across 7 import-linked modules, where agents *invented the entire decomposition* via cascading `refine` with no reference solution; the spine composes six modules through cross-module assume-guarantee and declines an unsteered goto-fail bait |
| [`examples/token-revocation-emergent/`](examples/token-revocation-emergent/) | **Emergent data flagship.** An OAuth RFC 7662/7009 introspection/revocation service, 8 functions / 5 modules, where both the contracts (RFC `:source`-tagged) and the agent-invented bodies are machine-auditable; 5 famous-bug refute twins, CI-frozen |
| [`examples/heartbleed/`](examples/heartbleed/) | Heartbleed (CVE-2014-0160) + a full TLS record layer: the buggy heartbeat that echoes an unbounded `claimed` length is `refuted` at `copy-bytes`' bound; scales to a 163-function channel |
| [`examples/gotofail/`](examples/gotofail/) | Apple "goto fail" (CVE-2014-1266) modeled with real sum types: `Verified` only if the signature stage returned `Continue`; the bug (returning `Verified` on the `Abort` arm) is `refuted` |

### Verification demos (`llmll verify`)

| Demo | What it proves |
|------|----------------|
| [`examples/payments-core/`](examples/payments-core/) | **Flagship.** Two-account conservation over a pair return (`conserve`) — "money can't be created"; `transfer` verified over a `debit` call edge (no-overdraw); `settle` is a `Result`-match return |
| [`examples/tcp_rfc793/`](examples/tcp_rfc793/) | RFC 793 connection state machine reaches `verified` on legal-successor safety; `step-bad` is `refuted` |
| [`examples/session-pay/`](examples/session-pay/) | Connected demo: protocol state-safety + verified payment + bounded amount in one `verified` function |
| [`examples/nested-result/`](examples/nested-result/) | A nested `Result`-variable match (under `let`) reaches `verified` |
| [`examples/refined-payload/`](examples/refined-payload/) | A matched `Result[Pos,string]` arm uses its payload's `> 0` (`verified`); a caller forwarding a weaker `Result[int]` is refused |
| [`examples/outcome-totality/`](examples/outcome-totality/) | A payload-carrying `Accepted(n)`/`Rejected(n)` outcome with a verified legal→Accepted / illegal→Rejected totality |
| [`examples/banking_ledger/`](examples/banking_ledger/) | Three-level assume-guarantee chain (`transfer → withdraw → safe-subtract`), all verified; the twin that drops one guard is `refuted` at the call site |
| [`examples/withdraw-demo/`](examples/withdraw-demo/) | The repair loop (hole → rejected bad fills → accepted fix → verified) + the `return-refine` beat |
| [`examples/refine-demo/`](examples/refine-demo/) | Cascading `refine`: one hole decomposed top-down into a contracted sub-hole tree, every intermediate state `verified` via assume-guarantee; two guardrails reject a vacuous or orphan decomposition |
| [`examples/bytes-bounds/`](examples/bytes-bounds/) | `bytes[n]` memory safety: a correct bounds check verifies; the off-by-one (`<=` for `<`) and an out-of-range write are `refuted` at the call site |
| [`examples/total-recursion/`](examples/total-recursion/) | A recursive function with `(decreases n)` verifies **total** (termination discharged); a bad measure fails on the distinct `measure-not-decreasing` channel |
| [`examples/rfc1982_serial/`](examples/rfc1982_serial/) | RFC 1982 serial arithmetic via the spec-from-RFC pipeline: all three functions `verified` with per-clause `:source`; the historical naive-`<` DNS bug refutes |

### Language / runtime examples

| Example | Format | Description |
|---------|--------|-------------|
| `examples/hangman_sexp/` | S-expression | Full Hangman game with ASCII gallows art; uses `def-main :mode console` |
| `examples/hangman_json/` | JSON-AST | Same program, JSON-AST schema-constrained version |
| `examples/tictactoe_sexp/` | S-expression | Two-player Tic-Tac-Toe; demonstrates `:done?` + `:on-done` |
| `examples/life_sexp/` | S-expression | Conway's Game of Life; multi-module (`core`, `world`, `main`) |
| `examples/life_json/` | JSON-AST | Same Life program in JSON-AST format |
| `examples/withdraw.llmll` | S-expression | Simple withdraw with `pre`/`post` contracts; acceptance gate |
| `examples/hangman_json_verifier/` | JSON-AST | Hangman with `apply-guess` contracts (`llmll verify`; asserted, not solver-proven) |
| `examples/tictactoe_json_verifier/` | JSON-AST | Tic-Tac-Toe with `set-cell` contracts (asserted, not solver-proven) |
| `examples/conways_life_json_verifier/` | JSON-AST | Conway's Life — `next-cell`/`count-neighbors` contracts (see its `VERIFICATION_SCOPE.md`) |
| `examples/replay-demo/` | S-expression | The `llmll replay` demo: codegen + event-log divergence check (used by `docs/getting-started.md`) |
| `examples/proof_required_test/` | S-expression | Leanstral proof pipeline validation |
| `examples/erc20_token/` | JSON-AST | ERC-20 benchmark — frozen ground truth with verification-scope matrix |
| `examples/totp_rfc6238/` | JSON-AST | TOTP RFC 6238 benchmark — crypto builtins, RFC `:source` provenance |

---

## Repository layout

```
LLMLL.md                    ← canonical language specification
CHANGELOG.md                ← release notes
compiler/                   ← Haskell compiler (stack project)
  src/LLMLL/
    Parser.hs               ← S-expression parser (Megaparsec)
    Lexer.hs                ← Megaparsec lexer (tokens, whitespace, layout)
    ParserJSON.hs           ← JSON-AST parser
    Syntax.hs               ← AST types (incl. ModulePath, ModuleEnv, ModuleCache, TPair)
    TypeCheck.hs            ← Bidirectional type checker
    HoleAnalysis.hs         ← Hole collector (?hole expressions)
    CodegenHs.hs            ← Haskell code emitter
    AstEmit.hs              ← JSON-AST emitter (--emit round-trip)
    Contracts.hs            ← Runtime contract assertion generator
    PBT.hs                  ← QuickCheck property runner
    Diagnostic.hs           ← Structured error/warning types
    Module.hs               ← Multi-file module resolver, cycle detection, ModuleCache
    Hub.hs                  ← llmll-hub local package cache (tarball install) and scaffold
    Sketch.hs               ← Partial-program type inference (--sketch)
    Serve.hs                ← HTTP endpoint for agent swarms (llmll serve)
    FixpointIR.hs           ← .fq constraint IR + text emitter
    FixpointEmit.hs         ← typed AST → .fq + ConstraintTable builder
    DiagnosticFQ.hs         ← liquid-fixpoint output → [Diagnostic] with JSON Pointers
    Replay.hs               ← JSONL event log parser + replay execution
    LeanTranslate.hs        ← LLMLL contracts → Lean 4 theorem obligations
    MCPClient.hs            ← Leanstral client (Mistral API over HTTPS; mock-first)
    ProofCache.hs           ← per-file .proof-cache.json sidecar (SHA-256)
    TrustReport.hs          ← transitive trust closure analysis (--trust-report)
    VerifiedCache.hs        ← .verified.json sidecar read/write
    WeaknessCheck.hs        ← trivial-body spec weakness detection
    InvariantRegistry.hs    ← pattern-based invariant suggestion database
    ObligationMining.hs     ← downstream postcondition strengthening suggestions
    ObligationAssembly.hs   ← structured obligation report assembly + JSON encoding
    GuardClassifier.hs      ← shared guard classification (verifier + obligations)
    SpecCoverage.hs         ← specification coverage metric + governance guardrails
    JsonPointer.hs          ← RFC 6901 pointer resolution + descendant hole search
    Checkout.hs             ← Hole checkout with per-file lock management (llmll checkout)
    PatchApply.hs           ← RFC 6902 JSON-Patch application with scope validation + re-verification (llmll patch)
    AgentSpec.hs            ← Compiler-emitted agent spec for LLM system prompts (llmll spec)
    HubQuery.hs             ← Query-by-signature: find hub modules matching a type signature (llmll hub query)
    CDP.hs                  ← contract discriminative power evidence axis (--cdp)
    ProofArtifact.hs        ← unified, replayable verification record (--proof-artifact / replay-artifact)
  package.yaml / stack.yaml
examples/
  hangman_sexp/             ← Full Hangman (S-expression)
  hangman_json/             ← Full Hangman (JSON-AST); getting-started.md's worked example
  tictactoe_sexp/           ← Tic-Tac-Toe (S-expression)
  life_sexp/                ← Conway's Life (S-expression, multi-module)
  life_json/                ← Conway's Life (JSON-AST, multi-module)
  withdraw.llmll            ← Contract demo
  hangman_json_verifier/    ← Hangman with contracts (asserted, not solver-proven)
  tictactoe_json_verifier/  ← Tic-Tac-Toe with contracts (asserted, not solver-proven)
  conways_life_json_verifier/ ← Life with contracts (see its VERIFICATION_SCOPE.md)
  erc20_token/              ← ERC-20 benchmark (frozen ground truth)
  totp_rfc6238/             ← TOTP RFC 6238 benchmark
  benchmarks/               ← agent-fill benchmark seeds (B1/B3/B5)
  secure-channel-emergent/  ← emergent flagship: 25 fns / 7 modules, agents invented the decomposition
  token-revocation-emergent/ ← emergent data flagship: RFC 7662/7009, agent-invented bodies, 5 refute twins
  heartbleed/               ← Heartbleed (CVE-2014-0160) + TLS record layer; scales to a 163-fn channel
  gotofail/                 ← Apple "goto fail" (CVE-2014-1266) with real sum types
  payments-core/            ← flagship verified-payments demo: two-account conservation, transfer/debit call chain, settle (see "See it")
  withdraw-demo/            ← repair-loop demo: holes → checkout/patch → two-axis trust + composition + CDP + proof-artifact
  refine-demo/              ← cascading refine: one hole → contracted sub-hole tree, each state verified
  tcp_rfc793/               ← RFC 793 connection state machine, legal-successor safety
  session-pay/              ← Connected demo: protocol state-safety + verified payment + bounded amount in one verified function
  nested-result/            ← Nested Result-variable match under let
  refined-payload/          ← Matched Result payload refinement + weaker-forward refusal
  outcome-totality/         ← Payload-carrying outcome sum, verified legal/illegal totality
  banking_ledger/           ← Three-level assume-guarantee chain (transfer → withdraw → safe-subtract) + refuting twin
  orchestrator_walkthrough/ ← Auth module orchestration exercise
docs/
  UPDATE-PROTOCOL.md        ← Doc canonical-sources + per-change update matrix
  getting-started.md        ← Build guide, known-good patterns, schema versioning
  compiler-team-roadmap.md  ← Engineering backlog and shipped-releases history
  llmll-ast.schema.json     ← JSON-AST schema (use with AI agents)
  orchestrator-walkthrough.md ← End-to-end orchestration walkthrough
  one-pager.md              ← Project overview / pitch document
  design/                   ← Active design proposals (status in design/INDEX.md)
    INDEX.md                ← Reading guide for active design documents
  archive/                  ← Superseded design specs, shipped proposals, professor reviews, wasm investigations
tools/
  llmll-orchestra/          ← Python orchestrator (pip package)
    llmll_orchestra/
      orchestrator.py       ← Fill-mode orchestrator
      lead_agent.py         ← Lead Agent skeleton generation (plan/lead/auto modes)
      quality.py            ← Skeleton quality heuristics
      agent.py              ← LLM agent interface
      compiler.py           ← Compiler CLI wrapper
```

---

## Documentation

| Document | Purpose |
|----------|---------|
| [`LLMLL.md`](LLMLL.md) | Full language specification — types, syntax, FFI, grammar, builtins |
| [`docs/README.md`](docs/README.md) | Reading guide to `docs/`: what to read first, and what is working material |
| [`ROADMAP.md`](ROADMAP.md) | Public roadmap: what has shipped, what is next, deliberate boundaries |
| [`experiments/README.md`](experiments/README.md) | Index of the experiments and their headline results |
| [`docs/agent-reference.md`](docs/agent-reference.md) | Short reference for an agent that writes LLMLL; every example is run in CI |
| [`docs/getting-started.md`](docs/getting-started.md) | Build guide + known-good patterns + schema versioning |
| [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md) | Engineering backlog and shipped-releases history (current version in [CHANGELOG § Latest](CHANGELOG.md#Latest)) |
| [`docs/llmll-ast.schema.json`](docs/llmll-ast.schema.json) | Machine-readable JSON-AST schema |
| [`docs/UPDATE-PROTOCOL.md`](docs/UPDATE-PROTOCOL.md) | Doc canonical-sources table and per-change update matrix |
| [`docs/orchestrator-walkthrough.md`](docs/orchestrator-walkthrough.md) | End-to-end multi-agent orchestration walkthrough with auth module exercise |
| [`docs/one-pager.md`](docs/one-pager.md) | Project overview — problem, approach, status, related work |
| [`docs/design/INDEX.md`](docs/design/INDEX.md) | Reading guide for all active design documents |
| [`CHANGELOG.md`](CHANGELOG.md) | Release notes by version |

---

## License

GPLv3 with LLMLL Runtime Library Exception — see [`LICENSE`](LICENSE).
