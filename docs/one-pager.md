# LLMLL — A Verification System for AI Agent Teams

> *Making AI-generated code composable, inspectable, and uncertainty-aware through explicit specifications and formal verification.*

> **Note:** LLMLL.md is the normative semantic specification. This document is a summary for external audiences.

---

## The Problem

Current AI coding tools (Copilot, Cursor, Devin) work by imitating human developers — generate code, run it, read the error, pattern-match on the fix, revise. This approach inherits three fundamental limitations:

**Coordination.** Two AI agents implementing different parts of a system have no guarantee their outputs are compatible. Integration is manual and doesn't scale to many agents.

**Verification.** AI-generated code today is checked by unit tests and acceptance tests — the same tools human developers use. But these are example-based: they verify that specific inputs produce expected outputs. They don't prove that a function satisfies its specification for *all* inputs. And they run *after* implementation, not at the point where code enters the system.

**Hallucination.** When an AI is uncertain, it guesses. There's no mechanism for it to say "I don't know how to implement this part" and hand it off. LLMLL solves this with *typed holes* — an agent emits a placeholder with a precise type signature when it's uncertain. The compiler infers the expected type from surrounding context. A different agent (or the same agent on retry) then fills the hole with full constraint information in hand. The resolution is explicit and traceable.

---

## The Approach

LLMLL is a system — a programming language, compiler, and verification pipeline — where the primary developers are AI agents, not humans. A lead agent architects the program, defining expressive types and contracts that specify *what* each component must do. Specialist agents fill in the *how*. The compiler verifies that every agent's code satisfies its specification before merging it into the program.

> **The key idea:** verification is not a post-hoc filter — it is the **coordination protocol itself**. Agents don't coordinate through conversation or task queues. They coordinate through formal specifications that the compiler enforces.

**An agent can hallucinate its implementation and that's fine** — as long as the implementation satisfies the formal contract. If the type signature says the function takes a positive integer and returns a list, and the contract says the output length equals the input length, then *any* implementation that passes those checks is correct *relative to its specification*. This turns hallucination from a failure mode into a **search strategy**: generate a candidate, verify it against the spec, reject or accept. It's generate-and-check search with a formal filter — and the filter is the compiler. The quality of the result is bounded by the quality of the specification — the system makes specification gaps visible, not impossible.

> **To be precise:** the system does not guarantee program correctness — it guarantees that all code is consistent with its declared specifications, whose strength is explicitly tracked. A "verified" contract has been proven by the SMT solver within its logical model. An "asserted" contract has not been verified yet. Both are visible, and the trust level propagates through dependencies — no "verified" claim rests silently on an unproven assumption.

---

## The Type System

Inspired by refinement types (Liquid Haskell) and type-driven development, types in LLMLL can carry constraints directly — a `PositiveInt` is not just an `int`, it's an `int` with a declared constraint `x > 0`, which the compiler can verify within the shipped QF-LIA arithmetic fragment via `llmll verify`. For behavioral properties, the system's **shipped** verification path is an SMT solver (Z3 via liquid-fixpoint) that handles the decidable quantifier-free linear arithmetic fragment automatically; a property such as "the list is sorted" needs induction and is outside that fragment. Contracts outside this fragment — those requiring induction or non-linear reasoning — are tracked as `asserted` or `tested` and explicitly flagged with `?proof-required` holes. LLMLL does not have dependent elimination, proof terms, or sigma types — its type annotations are refinement-like predicates, not dependent types in the Idris/Lean sense.

> **Verification scope:** The **shipped** verification path is SMT (Z3 via liquid-fixpoint), covering the decidable `Σ_auto` fragment — quantifier-free linear integer arithmetic (`+`, `-`, `=`, `<`, `<=`, `>=`, `>`), `bool`, non-recursive ADTs, closed length/list measures, the **array class** (`bytes[n]` memory safety and `map[{int,string},{int,bool,string}]` get-after-put / key-presence, via the SMT theory of arrays), and **string-literal** (dis)equality and code-point length. It covers numeric bounds, conservation invariants, length preservation, and array/map bounds-and-presence safety. An interactive Lean 4 proof path (via Leanstral) has a **shipped experimental demo slice** — the opt-in `--leanstral` flag translates a faithfully-translatable nonlinear obligation to a Lean theorem, proves it live, has the Lean 4 + Mathlib kernel check the returned file, and records it as `verified-lean`. The compiler does not yet check that the file proves the theorem it asked for (`LEAN-STMT-BIND-1`, open). The full production integration across all obligation classes (including inductive properties) is **deferred** (`LEAN-GA`). Contracts outside the shipped fragment are not silently dropped; they are tracked as `asserted` with explicit verification-level propagation through dependencies.

> Types handle structural guarantees; contracts handle behavioral ones; the SMT solver handles the decidable arithmetic fragment; inductive properties are tracked as open proof obligations.

---

## Key Design Choices

### Types and contracts as the trust interface

Every function carries a typed specification. When Agent B calls Agent A's function, it reads the type signature and contract — never the implementation. The compiler checks compatibility against declared contracts. Agents trust each other's contracts, not each other's code.

*A natural question: can today's AI models actually write good type signatures and contracts?* Current frontier reasoning models can produce Haskell type signatures and Liquid Haskell refinements — they've been trained on this material. Whether they produce contracts that are *meaningful enough* to catch real bugs is an open question. But LLMLL has two feedback mechanisms: stratified verification flags unproven contracts as "asserted" rather than "verified," and the weakness checker (`llmll verify --weakness-check`) actively tests whether a trivial implementation (identity function, constant zero, empty string) satisfies the contract — if so, the spec is flagged as under-specified. The system doesn't assume agents write perfect specs — it makes the quality of specs transparent and *actively detects* when a spec is too weak to be useful.

### Multi-agent orchestration

A lead agent decomposes the program into typed holes and assigns them to specialist agents working in parallel. Each agent checks out its hole exclusively, submits a JSON patch to the program's abstract syntax tree, and the compiler re-verifies before accepting. An HTTP API lets many agents query the compiler concurrently. This opens the door to domain-specific agents — an encryption specialist, a financial compliance agent (regulatory constraints map directly to contracts), a smart contract auditor, a protocol implementation agent (TLS, OAuth) — each trained or prompted for its domain.

### Stratified verification

Not all contracts can be mathematically proven. The compiler tracks four verification levels for each contract: *verified* (SMT solver proof), *contract-checked* (contract self-consistency confirmed), *tested* (property-based testing), or *asserted* (runtime check only). Trust levels propagate: if a function depends on an unproven contract, it inherits the lower trust level — the system makes the full assumption chain visible. Code with weak or missing contracts still compiles, but no downstream conclusion is presented as stronger than its weakest dependency.

### Merging is JSON, not text

Agents don't write source code files that get merged with git-style diffs. They emit structured JSON objects (the program's abstract syntax tree) and submit patches to specific nodes. The compiler validates each patch against the type system before accepting. This eliminates structural merge conflicts (two agents editing the same text region); semantic conflicts are caught by the re-verification step.

---

## Status

LLMLL currently provides body-faithful SMT verification for a **`Σ_auto` core** with **compositional call-chain reasoning**: literals, variables, `bool`, simple let-bindings, conditionals, function calls to contracted functions (assume-guarantee — **same-file or imported**), n-arm sum pattern matching (`Result` and user ADTs, nested and sequential), pair returns, admissible datatype construction, `bytes[n]`/`map` array operations, string-literal (dis)equality and length, linear arithmetic, and products and divisions within fixed limits. A self-recursive `def-shell` with a `(decreases e)` measure verifies as total. Programs outside that fragment fall back to contract-only verification, tests, or runtime assertions with explicit trust labels.

**Verification boundary:**

| Construct | SMT body-faithful | Fallback |
|---|---|---|
| `ELit`, `EVar` (int / `bool`), linear ops | ✅ | — |
| `ELet` (PVar), `EIf` (≤4096 paths) | ✅ | — |
| `EApp` (contracted callee, same-file or imported) | ✅ assume-guarantee | — |
| `EApp` (uncontracted callee) | ❌ | contract-only |
| `EApp` (recursive self / cycle) | ✅ partial; ✅ total w/ `(decreases e)` | no measure → `termination_unverified`; k=1 measure → total + strict-core admissible; bad measure → `measure-not-decreasing` |
| `EMatch` n-arm admissible sums (`Result` + user ADTs, mixed nullary/payload, nested + sequential) | ✅ n-ary int-tag chain | — |
| `EPair` / pair returns (`first` / `second` / `pair`) | ✅ datatype selectors | — |
| Admissible (non-recursive) datatype construction | ✅ | — |
| `EApp` (bytes/map ops: `bytes-get`/`-set`/`-length`/`-zero`, `map-has`/`-get`/`-put`/`-empty`) | ✅ array class (index-in-bounds + key-presence = PROVE obligations) | non-`{int,string}` keys, direct `(map-empty)` reads, whole-structure `=` → contract-only |
| String literals in `=`/`≠`, `string-length` on a literal | ✅ interned `Str` + distinctness + code-point length | string *structure* (concat/substr/regex) → contract-only |
| `EMatch` (recursive-sum payload), `ELambda`, `EDo` | ❌ | contract-only / runtime |
| `letrec` (own body VC) | ❌ | runtime |
| `*`, `/`, `mod` with variable operands | ✅ within limits: a product up to degree 6; a divisor proved to be at least 1 | over the limits, or a ground divisor `≤ 0` → contract-only |
| **Int overflow** | ✅ none | `int` = mathematical `Integer`, both verifier and codegen (LT-INT) |

Every ❌ row maps to a ticket or a recorded decision: `letrec` is the legacy grammar's recursion form, rejected under the default grammar, where recursion goes through `def-shell` (the recursive-self row above); non-linear → **LEAN-GA** production rebuild (parking lot); recursive-sum payloads → Data-Scope **Lever C**; `ELambda` / `EDo` / uncontracted callees → "What's NOT on this Roadmap" (by-design fallbacks). See `docs/compiler-team-roadmap.md`.

**Shipped capabilities:** Haskell code generation, formal contract verification (liquid-fixpoint/Z3), compositional assume-guarantee reasoning across function call chains, **obligation-guided agent coding** (structured JSON obligation reports with type/contract/trust channels, `EMatch` branch obligations, repair suggestions, function lists), multi-agent checkout/patch with context-aware typing context, trust hardening (`--trust-report` with `.verified.json` sidecar), compiler-emitted agent specifications (`llmll spec`), a Lead Agent (`llmll-orchestra --mode plan|lead|auto`) that architects programs end-to-end, specification quality layer (`--spec-coverage` gate, `(weakness-ok)` suppression governance, `:source` clause-level provenance on contracts), frozen ERC-20 and TOTP benchmarks with verification-scope matrices, body-faithful VCs for the QF-LIA fragment, and `--strict-verified-core` mode that hard-errors on fallback functions. More recent additions: a zero-install verify-capable Docker image (`ghcr.io/machunter/llmll`), a unified replayable **proof artifact** (`--proof-artifact` / `replay-artifact`, fail-closed), body-faithful **cross-module assume-guarantee** (a program can split into `import`-linked modules and stay `verified`), a widened body-faithful fragment (n-arm + sequential user-ADT matches (MATCH-WIDEN-2), `bool`, pair returns, non-recursive datatype construction, the `bytes[n]`/`map[{int,string},{int,bool,string}]` array class (Lever A), and string-literal reflection (STRLIT)), and the experimental Leanstral `verified-lean` demo slice.

Early stage — the compiler infrastructure works, validation on increasingly complex sample programs is ongoing. Open source (GPLv3). Solo project, supported by AI tools.

---

## The "No Training Data" Question

LLMLL is a new language — LLMs weren't trained on it. This is a real concern, but the difficulty is not where most people assume.

**What's easy.** Producing syntactically valid LLMLL is straightforward. The agent interface is structured JSON against a schema — models are already strong at schema-constrained generation. The language has ~20 core constructs. The full spec with the JSON schema is large (about 156,000 tokens, estimated), so it fits only a large context window; a compact reference for agents is planned. And LLMLL compiles to Haskell, so Haskell code could in principle be back-translated into LLMLL for fine-tuning; this has not been tried.

**What's hard — and not as hard as it sounds.** The real challenge is not writing code but writing good *specifications*. Our working hypothesis, not yet measured, is that the concern is overstated: constraints ("length preserved," "no duplicates," "result is positive") are local and descriptive, not constructive, so they should be easier for a model to write than a correct algorithm. And agents don't write specs in isolation: typed holes like `?hole : List Int -> SortedList Int` already encode structure and partial invariants. The agent only needs to add *incremental refinements*, not invent specs from scratch. The remaining challenge is not specification correctness but **specification coverage** (what gets specified at all) and **decomposition quality** (choosing the right boundaries).

**What helps.** The compiler gives precise, structured feedback — errors point to exact AST nodes (JSON Pointers, not line numbers), and the verify-on-merge loop lets agents iterate quickly. More importantly, **the system makes specification weakness visible rather than hiding it.** In normal AI code generation, a weak specification is invisible — the code silently does the wrong thing. In LLMLL, weak specs surface in two ways: unproven contracts are tracked as "asserted" rather than "verified" (with trust-level propagation through dependencies), and the weakness checker (`--weakness-check`) actively constructs trivial candidate implementations and tests whether they satisfy the contract — if they do, the spec is flagged as under-specified with the specific trivial body that passed.

**Where specifications come from.** In the target domains — encryption, financial compliance, protocol implementation — specifications already exist as external documents (RFCs, regulatory requirements, algorithm standards). The agent's task is to *translate* existing specifications into LLMLL contracts, not to *invent* them. For novel software, specification quality will depend on model capability and is expected to improve with domain-specific fine-tuning and synthetic training data.

---

## What's Next

| Milestone | Description |
|-----------|-------------|
| **WASM sandboxing** | WASM-WASI capability enforcement for built programs. Today no sandbox confines a built program: capabilities are checked at compile time only. `effectful` compatibility confirmed. |
| **Synthetic training corpus** | Hackage back-translation for fine-tuning LLMs on LLMLL. |

See [research-track.md](archive/research-track.md) for additional research items: differential implementation pressure, contract discriminative power, spec-from-RFC pipeline, call-site strict descent, and indexed/dependent types.

---

## Claim-to-Evidence Map

> **Purpose:** Every major claim in this document maps to a specific shipped command, example, or benchmark with an explicit verification level. This table is the accountability index.

| Claim | Evidence | Verification level | Command / artifact |
|---|---|---|---|
| "Compiler accepts or rejects code against contracts" | All shipped examples type-check, and `verify` reports for each how much it proved | **Verified** (within QF-LIA) | `llmll check`, `llmll verify` |
| "Contracts are verified by SMT solver (Z3)" | liquid-fixpoint integration, full test suite | **Verified** (QF-LIA) | `llmll verify examples/payments-core/conserve.llmll` |
| "Leanstral proves a nonlinear obligation in Lean" | Demo slice: live Lean 4 + Mathlib proof; the Lean kernel accepts the returned file | **Experimental, demo-only; not a guarantee.** The compiler does not yet check that the accepted file proves the theorem it asked for (`LEAN-STMT-BIND-1`, open), so read the file before relying on a `verified-lean` label. Inductive + production rebuild deferred (`LEAN-GA`) | `llmll verify --leanstral` |
| "Trust levels propagate through dependencies" | `--trust-report` emits transitive trust closure, loads `.verified.json` sidecar | **Shipped** | `llmll verify --trust-report` |
| "Weakness checker detects under-specified contracts" | Trivial-implementation construction | **Shipped** | `llmll verify --weakness-check` |
| "Lead Agent architects programs end-to-end" | Skeleton generation from intent | **Shipped** | `llmll-orchestra --mode auto` |
| "Checkout gives an agent the hole's context" | Γ, τ, Σ in checkout response | **Shipped**; its effect on agent errors is not measured | `llmll checkout --json` |
| "Sound unification (Algorithm W)" | Occurs check + let-generalization | **Shipped** | Full test suite, 0 failures |
| "Capability enforcement at compile time" | `wasi.*` calls rejected without matching import | **Shipped** | `llmll check` on `wasi.*` without import → error |
| "Spec coverage is a blocking gate" | `--spec-coverage` classifies functions, computes effective coverage, gates `--mode auto` | **Shipped** | `llmll verify --spec-coverage` |
| "Suppression governance for intentional underspecification" | `(weakness-ok fn "reason")` with mandatory reason, surfaced in trust report | **Shipped** | `llmll verify --spec-coverage`, `--trust-report` |
| "ERC-20 benchmark with external ground truth" | Frozen benchmark with verification-scope matrix, walkthrough, expected results | **Shipped** | `examples/erc20_token/` |
| "Clause-level provenance (`:source`)" | Per-clause `:source` annotation on `pre`/`post` contracts | **Shipped** | `(pre expr :source "RFC §...")` |
| "TOTP benchmark with RFC traceability" | Frozen benchmark, `:source` annotations | **Shipped** | `examples/totp_rfc6238/` |
| "Body-faithful verification" | `bodyToPred` encodes bodies as VCs; body-faithful postconditions can be stripped | **Shipped** | `llmll verify` on QF-LIA functions |
| "Array/map memory safety verified" | `bytes[n]` index-in-bounds + `map[{int,string},{int,bool,string}]` get-after-put / key-presence; off-by-one and dropped-put are `refuted` | **Shipped** | `llmll verify examples/bytes-bounds/`, `examples/token-revocation-emergent/` |
| "String-literal (dis)equality + length verified" | Interned `Str` constants + ground distinctness + code-point length pinning (STRLIT) | **Shipped** | `llmll verify` on string-tag contracts |
| "Compositional call-chain verification" | Assume-guarantee reasoning, call-pre obligations, `EMatch` on Result | **Shipped** | `llmll verify examples/banking_ledger/banking.llmll --strict-verified-core` |
| "Obligation-guided agent coding" | Structured JSON reports with type/contract/trust channels, repair suggestions, function lists, branch obligations | **Shipped** | `llmll verify --obligation-report`, `examples/benchmarks/` |
| "WASM sandboxing" | `effectful` compat spike GO; no sandbox confines a built program today | **Planned** | `docs/archive/wasm-investigations/effectful-wasm-spike.md` |

> [!NOTE]
> Items marked **Planned** are not shipped. They are included in this table to prevent overreading — the distinction between "shipped" and "planned" must remain visible.

---

## Related Work

| Reference | Relevance |
|-----------|-----------|
| Edwin Brady, *Type-Driven Development with Idris* (Manning, 2017) | Foundational text on types-as-specs with compiler-guided hole-filling. LLMLL's typed-hole workflow and obligation-guided agent coding are directly influenced by this. LLMLL aims for the Idris workflow *feel* (goal-directed construction from rich obligations) without the indexed-type architecture; see [research-track.md](archive/research-track.md) §1. |
| Ranjit Jhala & Niki Vazou, *Liquid Haskell* (UCSD) | Refinement types verified by SMT solvers. LLMLL uses the same underlying engine (liquid-fixpoint/Z3). |
| Bertrand Meyer, *Design by Contract* (1986) | Original formulation of pre/post conditions as formal interface specs. |
| LangGraph, CrewAI, AutoGen | Multi-agent AI frameworks. LLMLL differs: coordination through a *compiler*, not conversation. |
| Dafny, F\*, Verus, Liquid Haskell | Verifiers in the same class: each would refute the same wrong bodies. LLMLL does not claim a stronger proof; it adds the agent loop around it (holes as contracts, a checkout that withholds the answer, vacuity checks, per-function trust levels). |
| LLM + verifier work (e.g. Clover for Dafny, AutoVerus for Verus) | Published work pairing language models with verifiers predates LLMLL. LLMLL's contribution is the combination and the loop, not the pairing. |
| Model Context Protocol (MCP) | Emerging standard for agent-tool interop. Not used today: the Leanstral path calls the Mistral API over HTTPS, and an MCP interface is planned. |
| Lean 4 (Microsoft Research) | Interactive theorem prover for inductive proofs beyond SMT solvers. |

---

**GitHub:** [github.com/machunter/llmll](https://github.com/machunter/llmll) · **License:** GPLv3 with runtime exception
