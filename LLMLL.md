# LLMLL: Large Language Model Logical Language (v0.57.0)

**`llmll`** is a programming language designed specifically for AI-to-AI implementation under human direction. It prioritizes contract clarity, token efficiency, and ambiguity resolution over human readability.

> **Current version: v0.57.0.** See [`CHANGELOG.md`](CHANGELOG.md) for release notes and [`ROADMAP.md`](ROADMAP.md) for the roadmap.

> **For AI code generators:** Many sections contain a complete example; others show fragments. When generating LLMLL code, you must use only the constructs defined in this document. If a required construct is missing, emit a named `?hole` and document the gap — do not invent syntax.

---

## 0. What Is Proved and What Is Not

A `verified` verdict means the solver decided a verification condition built from the function body, and that decision is complete only inside the signature `Σ_auto`: linear integer arithmetic with constant multipliers and positive constant divisors, the `bool` sort, string-literal equality and length, the `string-length` and `list-length` measures, acyclic datatypes, and `bytes`/`map` arrays (definition of record: [§5.3.3](#533-verification-scope)).
Inside `Σ_auto`, `llmll verify` returns SAFE or UNSAFE on a fixed condition, unless a resource limit stops the run or a known emitter defect crashes the solver (§5.3.3), and an UNSAFE body is reported as `refuted`, with a JSON pointer to the failing body and the violated constraint; no counterexample input is printed. An UNSAFE answer that needs two calls to one callee to return different values is not reported `refuted`: the function falls back with cause `abstraction-unsafe` ([§5.3.4](#534-body-faithful-verification)). Nor is an UNSAFE answer whose failing check depends on the result of a builtin the verifier reflects only in part, such as `bytes-slice` or `string-code-at`: the function falls back with the same cause. Nor is an UNSAFE answer that may need a fact from a callee `post` the verifier did not assume at the call: the function falls back with cause `callee-post-unassumed`. A clause whose `map-get`, `bytes-get`, `bytes-set`, or `/` or `mod` by a variable divisor is not proved defined where the program evaluates it is not `verified`: the function is `ill-defined` (exit 1), or falls back with cause `clause-welldef-unproved` when the failure rests on a callee fact the verifier did not assume ([§5.3.4](#534-body-faithful-verification)).
A product of two non-constant `int` terms is outside `Σ_auto` and is still proved where a fixed set of ground facts suffices; that class is sound and not complete. A false claim with a product is `refuted` only when native z3 gives a counterexample that exact evaluation confirms, and `verify` prints that counterexample of the verification condition; otherwise the function falls back with cause `abstraction-unsafe` ([§5.3.3](#533-verification-scope), [§5.3.4](#534-body-faithful-verification)). Division and `mod` by a non-constant divisor are treated the same way, from a fixed set of division facts, and each one also owes a proof that its divisor is at least 1 (`DIV-VAR-1`).
Outside these no completeness is claimed: other nonlinear arithmetic (a division whose divisor is not proved to be at least 1, and a product or division over the limits) and the five `regex-*` builtins are not auto-discharged, and the cryptographic builtins are opaque stubs whose callers are capped at `asserted` ([§13.11](#1311-cryptographic-operations)).
The verification matrix ([§5.3.5](#535-verification-matrix)) states, construct by construct, what reaches the solver and what each construct falls back to.
The soundness statement of record ([§3.4.3](#343-soundness-statement-of-record-tier-aware-path-a)) needs every obligation discharged body-faithfully, faithful codegen for the constructs involved, and no opaque primitive; values from `?delegate`, `?delegate-async` and `?scaffold` holes are outside it, and it is a written commitment, not a mechanized theorem.
The refinement surface deliberately has no refinement subtyping, dependent pattern matching, type-level computation, proof terms, sigma types or propositional equality ([§3.4.2](#342-non-goals-exhaustive)).

## 0.1 Semantic Foundation

LLMLL is call-by-value, and §4.7 states its evaluation order and the only forms that are not strict.<a id="nc-001"></a> The compiler is the reference implementation of that semantics: generated Haskell that evaluates differently from §4.7 is a defect in code generation, not a definition of the language.<a id="nc-002"></a> There is no separate formal semantics document; §4.7 is prose.<a id="nc-003"></a> Verification conditions emitted by `llmll verify` are sound with respect to the call-by-value semantics of §4.7 under mathematical-integer (unbounded) semantics: a verified contract holds for all well-typed inputs, and there is no overflow gap on `int`, because `int` is unbounded on both sides (§5.3.5).<a id="nc-004"></a> Compositional reasoning: when function `f` calls contracted function `g`, the verifier proves that `f` satisfies `g`'s precondition (obligation) and assumes `g`'s postcondition (hypothesis).<a id="nc-005"></a> This assume-guarantee composition is sound when both functions are independently verified.<a id="nc-006"></a> Functions in recursive call cycles are verified compositionally by the **mutual-recursion assume-guarantee rule** — each cycle member's body-VC assumes its callees' postconditions and proves its own body — which is sound at **partial** correctness (Hoare 1971; Apt, *Ten Years of Hoare's Logic*, TOPLAS 1981): a non-terminating recursion vacuously satisfies its postcondition.<a id="nc-007"></a> Termination is discharged only by a `(decreases …)` clause (§4.2, §5.3.3), which upgrades the cycle to total correctness; without one the verdict is partial.<a id="nc-008"></a> The trust report marks every member of an undischarged cycle `termination_unverified` (§4.4.4).<a id="nc-034"></a> The soundness statement above rests on components this specification does not itself verify, and they are named here so a reader can see the boundary.<a id="nc-036"></a> GHC compiles the generated program, so its code generation is taken as faithful to the Haskell the compiler emits.<a id="nc-037"></a> `CodegenHs` and the codegen preamble produce that program, so the verification conditions describe what they emit rather than the source text a reader sees, up to dictionary elaboration: a function polymorphic in a type parameter (§3.5), or a polymorphic preamble function, runs with GHC's dictionary for the instantiating type, and each type has exactly one instance, the derived one, whose behaviour this specification defines; under that condition the dictionary-passing program is equivalent to the specialized program that the verifier checks (Wadler and Blott, *How to Make Ad-hoc Polymorphism Less Ad Hoc*, POPL 1989; Jones, *Coherence for Qualified Types*, Yale RR-989, 1993).<a id="nc-038"></a> The VC emitter, liquid-fixpoint and Z3 decide every obligation, so a defect in any of them is a defect in the verdict.<a id="nc-039"></a> The `.verified.json` sidecar carries evidence between runs, so the hash that gates a persisted tier belongs to this base rather than sitting outside it (§4.4.1).<a id="nc-040"></a>

## 0.2 Normative Sentence Markers

Every sentence in §0.1 and §1 ends with an empty anchor of the form `<a id="nc-011"></a>`, which renders as nothing and makes the sentence linkable as `#nc-011`. The identifier `NC-011` names a row in the norm-claim registry, [`scripts/norm-claims/registry.json`](scripts/norm-claims/registry.json), which records what stands under the sentence: a fixture under `scripts/doc-claims/`, a refute-crux suite, an open roadmap row, an explicit assumption, or the note that the sentence is informative. A CI gate, [`scripts/norm_claims_gate.py`](scripts/norm_claims_gate.py), checks the spec and the registry against each other; an identifier is assigned once and is never renumbered or reused. The registry's README gives the sentence rule and the five dispositions.

---

## 1. Core Philosophy

1. **Strict Immutability:** There are no variables, only constants.<a id="nc-009"></a> State is transformed, never mutated.<a id="nc-010"></a> Re-binding the same name in the same scope is a compile error.<a id="nc-011"></a> Shadowing in nested scopes (e.g., a `let` binding that reuses a parameter name) is permitted but discouraged — the verifier alpha-renames shadowed bindings internally.<a id="nc-012"></a>

   Builtin names (§13) are bound in every program's top-level scope.<a id="nc-041"></a> A top-level declaration that reuses one re-binds a name in that scope and is rejected with `builtin-redefinition`; a parameter, `let`, `match` or lambda binder that holds a plain value may shadow a builtin as a nested scope.<a id="nc-042"></a> A binder that is function-typed, or that is applied, may not take a builtin's name and is rejected with `builtin-redefinition` (§8.5).<a id="nc-048"></a> Names are otherwise not constrained by the target language: where an LLMLL name collides with a name in the generated Haskell, the compiler renames it, and the renaming is not observable in the program's behaviour.<a id="nc-043"></a>

2. **Hole-Driven Development:** Ambiguity is a first-class citizen represented by Holes (`?`).<a id="nc-013"></a> A program with holes can be analyzed and type-checked.<a id="nc-014"></a> `build` accepts it, and a hole that execution reaches aborts the program with `hole: <name>` (`emitHole`), so the program does no useful work until the holes are filled.<a id="nc-035"></a> Always prefer a typed hole over a hallucinated implementation.<a id="nc-015"></a>
3. **Typed Logic:** Every expression has a type.<a id="nc-016"></a> The type system prevents null pointer dereferences, type mismatches, and unguarded IO.<a id="nc-017"></a> Some mismatches still reach GHC before `check` reports them: a constructor pattern whose type differs from the scrutinee's (`MATCH-PAT-TYPE-1`), an unknown type name (`UNKNOWN-TYPE-1`), and a position typed through the `?` wildcard (§3.4.6).<a id="nc-045"></a>
4. **Design by Contract with Stratified Verification:** Logic functions declare `pre` and `post` conditions as formal specifications.<a id="nc-018"></a> These contracts are the trust interface between agents.<a id="nc-019"></a> Verification is stratified: contracts in the decidable arithmetic fragment (QF-LIA) are verified at compile time via liquid-fixpoint / Z3; a function whose contract or body leaves that fragment is reported as `body-fallback` with a recorded `fallback_reason`, its contracts are enforced as runtime assertions, and an author may route the obligation to Lean with a `?proof-required` hole (§5.3.3).<a id="nc-020"></a> An interactive proof path (Lean 4 via Leanstral, `--leanstral`) ships as an experimental, opt-in demo that records `verified-lean`; the production Lean tier is designed and deferred (see §5.3.3).<a id="nc-021"></a> The demo does not yet check that the Lean file it accepts proves the theorem LLMLL emitted, and it screens axioms by substring only, so `verified-lean` records that a Lean file type-checked, not that this obligation was proved (`LEAN-STMT-BIND-1`).<a id="nc-046"></a> Each contract clause carries a *display level* — `verified`, `tested`, or `asserted` — so a caller can inspect trust without reading the implementation.<a id="nc-022"></a>
5. **Transitive Trust Propagation:** Trust levels propagate through call chains: no `verified` conclusion rests silently on an `asserted` assumption.<a id="nc-023"></a> A `verified-lean` callee counts as a peer of `verified` in this propagation, so until `LEAN-STMT-BIND-1` closes a `verified` caller can rest on an unbound Lean result.<a id="nc-047"></a> A function's effective display level is the meet, in the preorder chain of §4.4.1, of its own `post` level and the `post` levels of all transitively reachable callees; a callee's `pre` level does not lower it (§4.4.4, TRUST-PRE).<a id="nc-024"></a>
6. **Compositional Verification:** Verification extends beyond isolated functions.<a id="nc-025"></a> When a function calls a contracted callee, the verifier proves the caller satisfies the callee's precondition and assumes the callee's postcondition holds (assume-guarantee reasoning).<a id="nc-026"></a> This enables body-faithful verification across multi-function call chains without inlining.<a id="nc-027"></a> Recursive cycles are verified compositionally via the mutual-recursion assume-guarantee rule, not contract-only: at **partial** correctness by default, and at total correctness with a discharging `(decreases …)` clause (§4.2).<a id="nc-028"></a>
7. **Declared Effect Namespaces:** A module reaches no part of the system it has not imported, and the compiler rejects a `wasi.*` call whose namespace the calling module did not declare.<a id="nc-029"></a> Imports are non-transitive, so every module states its own reach.<a id="nc-030"></a> The `capability` clause on an import records the intended verb and target but is **not yet enforced** (§7); the checked property is namespace declaration, not least authority.<a id="nc-031"></a> Every side effect is modeled as a `Command` value returned from pure logic, never performed directly, and what performing it produced comes back as a `Response` (§9.7).<a id="nc-032"></a> See §7 for the enforcement gap; no sandbox confines a built program (`SAFE-HASKELL-CLAIM-1`).<a id="nc-033"></a>

---

## 2. Syntax (S-Expressions)

`llmll` uses Lisp-style S-expressions to represent the Abstract Syntax Tree (AST) directly. This is token-efficient and eliminates parsing ambiguity.

### 2.1 Basic Tokens

- **Keywords:** `module`, `import`, `def`, `def-shell`, `def-interface`, `type`, `let`, `if`, `match`, `check`, `pre`, `post`, `for-all`, `gen`, `pair`, `fn`, `where`, `await`, `do`. Under `--grammar=legacy` only: `letrec`.
- **Reserved identifiers:** `result` (see §4.2), `unit`, `true`, `false`. A constructor may not be named `result`: `llmll check` reports `binder-names-constructor`.
- **Binder names:** a value binder (parameter, `let` or destructuring binder, match payload or catch-all arm binder, lambda, `for-all`, `do` or `where` binder) may not take the name of a constructor of a user sum in scope, imported sums included; `llmll check` reports `binder-names-constructor`. A catch-all arm named after a constructor of the scrutinee's own type (also through a refinement or alias) reports the MATCH-NULLARY-1 error instead (write `((C) …)`). An uppercase binder that names no constructor is legal and is an ordinary variable in contracts, measures and bodies (`UPPER-BINDER-VERIFY-1`).
- **`%` in names:** no name may hold `%`, in either front end (`invalid-name`); the verifier reserves it for names it makes.
- **Primitive types:** `int`, `float`, `string`, `bool`, `unit`.
- **Holes:** Always start with `?` (e.g., `?logic_name`, `?choose(option1, option2)`).
- **Comments:** `;; text` — from `;;` to end of line. Ignored by the compiler.
- **Source encoding:** Source files are **UTF-8** and are decoded as UTF-8 **regardless of the host locale**. A byte sequence that is not valid UTF-8 is a parse error naming the offending byte and its line and column; a leading byte-order mark is rejected rather than skipped. **Identifiers must be ASCII** (letters, digits, `-`, `_`, and `?` in terminal position only, e.g. `done?`, `string-empty?`, `is-game-over?`). A leading `?` denotes a hole (§6) and is lexed separately. A curated set of Unicode mathematical symbols are accepted as **aliases** for specific keywords and operators, see §2.4. **In token position, all other non-ASCII characters are a lexer error**; comments and string literals may carry any UTF-8 text.
- **S-expression string escapes:** `\n`, `\t`, `\r`, `\\`, `\"`, and `\uXXXX`. Standard Haskell-style character escapes.
- **JSON-AST string values** follow RFC 8259 — non-ASCII and control characters must be encoded as `\uXXXX` (e.g. `\u001b` for ESC). The C-style `\xNN` form is not valid JSON.

### 2.2 Qualified Identifiers

Capability-namespaced names use dot notation and are called **qualified identifiers** (`QualIdent`):

```
wasi.io.stdout
wasi.http.response
wasi.fs.write
```

A `QualIdent` is one or more plain identifiers joined by `.`. They are valid in function-call position (`app` expressions) and in `import` forms. Plain identifiers (`IDENT`) may not contain dots.

**A binder name is a plain identifier.** The name of a function (`def`, `def-shell`, `letrec`, `def-invariant`), parameter (a function-type parameter and a `where` binder included), `let`, `match` or `do` binder, interface, interface method, type, constructor or type parameter that holds a `.` is a parse error with kind `invalid-name`, in S-expression and JSON-AST input alike (`AST-NAME-DOT-1`). A module name and a qualified reference keep their dots. A dot separates a module path from a name, so a local `(def-shell cq.cq …)` had the same text as the reference `cq.cq` to module `cq`'s function, and a call could resolve to the wrong one. The error reads:

```
invalid-name: function name 'cq.cq' holds '.', which separates a module path from a name; a dot is legal only in a module name and in a qualified reference. Rename it (for example 'cq-cq')
```

The role in the text is `function`, `parameter`, `binder`, `interface`, `interface method`, `type`, `constructor` or `type parameter`.

**A binder name may not spell an internal verifier name.** The verifier names its own binders `_bv_<base>_<n>`, and the `.fq` printer maps `-`, `?` and `.` to `_`. So a binder name that starts with `_bv` followed by `_`, `-`, `?` or `.` is a parse error with kind `invalid-name`, at every site of the dot rule above, in S-expression and JSON-AST input alike (`BV-NAME-RESERVE-1`). Such a parameter could share a verifier binder's facts, and a false program could verify. `_bv`, `_bvx` and `bv_y_0` are legal. The error reads:

```
invalid-name: parameter name '_bv_y_0' spells an internal verifier name (_bv_…); rename it (for example 'bv_y_0')
```

### 2.3 The Arrow Token

Both `->` (ASCII) and `→` (U+2192) are accepted and produce the same ARROW token. The lexer uses **maximal munch**: `->` is always tokenized as a single ARROW, never as subtraction followed by greater-than. There is no position ambiguity: ARROW only appears in type position (after a parameter list in `fn-type` or `def-interface`), while `-` (subtraction) and `>` (comparison) only appear in expression position.

### 2.4 Unicode Symbol Aliases

A curated set of Unicode mathematical symbols are accepted everywhere their ASCII equivalents are valid. Both forms compile to **identical AST nodes**. The compiler's canonical output and error messages always use the ASCII form. LLMs may use whichever form they prefer in generated code.

| ASCII | Unicode | U+ | Meaning |
|-------|---------|----|---------|
| `->` | `→` | U+2192 | Function / return arrow |
| `>=` | `≥` | U+2265 | Greater-or-equal |
| `<=` | `≤` | U+2264 | Less-or-equal |
| `!=` | `≠` | U+2260 | Not-equal |
| `and` | `∧` | U+2227 | Logical conjunction |
| `or` | `∨` | U+2228 | Logical disjunction |
| `not` | `¬` | U+00AC | Logical negation |
| `=>` | `⇒` | U+21D2 | Logical implication — sugar for `(or (not p) q)` |
| `<=>` | `⇔` | U+21D4 | Biconditional — sugar for `(and (=> p q) (=> q p))` |
| `for-all` | `∀` | U+2200 | Universal quantifier |
| `fn` | `λ` | U+03BB | Lambda / anonymous function |

**Implication sugar.** `=>` and `<=>` are binary `bool → bool → bool` operators, desugared at
verification-condition emission to the `or`/`not` forms above — the emitted `.fq` is byte-identical,
so nothing in the decidable fragment (§5.3.3) changes. Both are first-class in the S-expr surface and
the JSON-AST (op values `"=>"` / `"<=>"`, retained through round-trip); the schema op enum was
extended additively, with `schemaVersion` unchanged.

**What is NOT allowed:** Unicode-encoded variable names, function names, type names, or module names. Identifiers must be ASCII. This restriction prevents homoglyph and invisible-character attacks on identifiers in agent-written code and patches, where a reviewer or a second agent compares names that look alike (Boucher–Anderson, *Trojan Source*, USENIX Security 2023; Unicode TR39). See `docs/archive/older_discussions_and_plans/unicode_decision.md` for the full rationale.

**Mixed-form example** — both lines are semantically identical:

```lisp
;; ASCII form
(def-interface AuthSystem
  [hash-password (fn [raw: string] -> bytes[64])]
  [verify-token  (fn [token: string] -> bool)])

;; Unicode form
(def-interface AuthSystem
  [hash-password (λ [raw: string] → bytes[64])]
  [verify-token  (λ [token: string] → bool)])
```

### 2.5 Naming Conventions

LLMLL's identifier character class (§2.1) permits both `-` and `_`. The shipping language uses **kebab-case** as its canonical form. Agents emitting LLMLL should follow these conventions to remain idiomatic:

| Construct | Convention | Example |
|---|---|---|
| Function / variable / parameter names | **kebab-case** | `safe-subtract`, `account-id`, `from-balance` |
| Type names | **PascalCase** | `Ledger`, `Balance`, `PositiveInt` |
| Constructor / variant names | **PascalCase** | `Pending`, `Errored`, `Ok` |
| Boolean predicates | **kebab-case + trailing `?`** | `empty?`, `string-empty?`, `is-game-over?` |
| Built-in keywords and builtins | **kebab-case** (no underscore) | `def`, `def-shell`, `for-all`, `string-length`, `list-empty` |
| Reserved identifiers | **lowercase** | `result`, `unit`, `true`, `false` |

**Cross-language API spec translation.** When a language-neutral problem statement uses snake_case (`create_ledger`, `total_balance`) or camelCase (`createLedger`), the LLMLL solution must transliterate to kebab-case: `create-ledger`, `total-balance`. The grammar **accepts** snake_case and camelCase identifiers, but the canonical examples and built-in surface use only kebab-case; emitting non-kebab identifiers produces parseable but non-idiomatic LLMLL.

**Note on `_` vs `-` in the grammar.** Both characters are accepted in the identifier character class per §2.1. The choice is stylistic, not syntactic. The convention exists for consistency with shipping examples and built-ins, not because the grammar forbids alternative forms.

---

## 3. The Type System

### 3.1 Primitive Types

| Type | Description | Example values |
|------|-------------|---------------|
| `int` | Mathematical integer (unbounded; lowers to Haskell `Integer` at codegen) | `0`, `-1`, `9999` |
| `float` | 64-bit IEEE 754 double. Literals (§12 `FLOAT`) and `=` only, until `FLOAT-OPS-1`; there is no arithmetic, ordering or conversion. A literal is rounded to the nearest double, ties to even; every zero literal, `-0.0` included, is `+0.0` | `3.14`, `-0.5`, `1.25e-3`, `1E+3` |
| `string` | Immutable sequence of Unicode code points, written as UTF-8 at the IO boundary | `"hello"`, `""` |
| `bool` | Boolean | `true`, `false` |
| `unit` | No-value type (result of pure IO commands) | `()` |

> [!NOTE]
> **`int` arithmetic and the verifier.** The verifier reasons over Z3 mathematical integers (unbounded), and `int` lowers to Haskell `Integer` (also unbounded) at codegen — both sides of the verifier/runtime boundary are mathematical integers, and there is no `Int64` overflow gap on `int`. The `overflow_tainted` machinery — `erOverflowTainted` field on `EvidenceRecord`, `overflow_tainted` JSON projection, `--strict-verified-core` refusal — is preserved across the trust-report / sidecar / obligation surface; the trigger set is empty on `int` values (the body-VC emitter does not call the walker for `int` arithmetic). A future `machine-int` opt-in under QF-BV re-arms the trigger with type-awareness. See §5.3.5 for the verification-matrix row. The `int` row above describes the unbounded codegen lowering; the verifier-side semantics are at §0.1 (semantic foundation) and §5.3.5 (verification matrix + closure note).

### 3.2 Compound Types

| Type | Description | Example |
|------|-------------|---------|
| `bytes[n]` | Fixed-length byte array of exactly `n` bytes. `n` must lie in `0..9223372036854775807`; a length outside it is the parse-phase error `bytes-length-range` in both source surfaces | `bytes[64]` |
| `bytes` | Byte sequence of any length, written as the bare word. Lowers to strict `Data.ByteString.ByteString`. **Not compatible with `bytes[n]` in either direction**: `(bytes-widen b)` turns a `bytes[n]` into a `bytes`, and nothing narrows back. `=` is defined on it; it is not ordered (`order-undefined`) and is not a map key (`map-key-undefined`). `(type bytes …)` is the error `reserved-type-name`. JSON-AST kind `bytes-unsized`; `{"kind":"named","name":"bytes"}` also reads as this type. Refused at the Tier 1 `haskell.*` boundary until `FFI-BYTES-1` | `bytes` |
| `list[t]` | Homogeneous ordered list | `list[int]`, `list[string]` |
| `map[k,v]` | Key-value dictionary | `map[string,int]` |
| `Result[t,e]` | Success (`t`) or Error (`e`) | `Result[int,string]` |
| `Promise[t]` | Pending async value | `Promise[ImageBytes]` |
| `(a, b)` | 2-tuple (product type) | `(int, string)` |
| `Command` | An IO effect (see §9) | _(constructed via capability constructors only)_ |
| `Response` | What performing a `Command` produced (see §9.7) | `(match r ((RText t) …))` |
| `Json` | An opaque JSON value (see §13.13) | _(produced by the §13.13 operations: `json-parse`, the `json-of-*` injections, `json-object`, `json-set`)_ |
| `ProcSpec` | How to run one child process (see §13.9) | _(produced by `proc-spec` and the `proc-*` builders)_ |

> `Command` is opaque: it is only produced by the standard command constructors (§13.9), and is currently emitted as Haskell `IO ()`. Calling any `wasi.*` constructor requires that the module declare that namespace (§7).

> `Response` is a builtin sum type with six arms (`RNone`, `RText string`, `RCode int`, `RErr string`, `RList list[string]`, `RBytes bytes`). Unlike `Command` it is transparent: a program matches on it to consume an effect's result. It is supplied by the console harness as the third argument to `:step` and is never constructed by user code.

> `Json` is **sealed and opaque**: no program-visible structure, no constructors, no `match` form. It is produced only by the §13.13 operations: `json-parse`, the `json-of-*` injections, the empty object `json-object` and the functional update `json-set` build one, and `json-get` and `json-array` extract one from another. A program may not redefine the name. Its eighteen operations are `def-shell`-only, and equality is not defined on it (§13.2).

> `ProcSpec` is **sealed and opaque** in the same way: no program-visible structure, no constructors, no `match` form, and a program may not redefine the name. It is produced only by `proc-spec` and changed only by the six `proc-*` builders (§13.9), all `def-shell`-only, and `wasi.proc.exec` is its one consumer.

> `bytes[n]`, `bytes` and `map[k,v]` have a builtin operation family — indexing, update, presence, construction — catalogued in §13.12.


### 3.3 Algebraic Sum Types (Custom Variants)

User-defined tagged unions (also called ADTs or discriminated unions) are declared with the `type` keyword using `(| ConstructorName PayloadType)` arms:

```lisp
;; A sum type with two constructors
(type GameInput
  (| Start  Word)    ;; carries a Word value
  (| Guess  Letter)) ;; carries a Letter value

;; A sum type with nullary constructors (no payload)
(type Color
  (| Red)
  (| Green)
  (| Blue))

;; A sum type with multiple fields (use pair encoding)
(type Shape
  (| Circle  float)           ;; radius
  (| Rect    (float, float))) ;; width, height
```

**Construction:** A nullary constructor (`(| Variant)`) is written as a bareword identifier. A payload-bearing constructor is written as a function call with the payload:

```lisp
(let [[c Red]]                  ;; c : Color (nullary, bareword)
  ...)

(let [[ev (Start "hangman")]]   ;; ev : GameInput (payload-bearing, call form)
  ...)
```

For unit-payload constructors (discouraged for new code; see "Idiomatic guidance" below), the unit literal `()` is the payload — not the bareword `unit`, which parses only as a type:

```lisp
(let [[s (Idle ())]]            ;; s : Status, where Status is declared (| Idle unit)
  ...)
```

**Destruction:** Use `match` (see §3.4). Every `match` on a sum type must be exhaustive.

**Reserved constructor names.** `Success` and `Error` are the constructors of `Result[t,e]` (§13.8), and `True` and `False` are the constructors of `bool`. A sum type may not declare a constructor with any of these four names; `check` rejects it with `reserved-constructor-name`. LLMLL has no qualified constructor names, so a user `Error` would make the pattern `(Error e)` ambiguous, and a user `True` would do the same to `(True)`. Rename the constructor, for example to `Errored` or `Succeeded`. `(True)` and `(False)` are the patterns of `bool` in `match`, and `check` checks a `match` on a `bool` for exhaustiveness as it does for any sum type. In expression position an unbound `True` or `False` is the error `constructor-as-value`, in plain and strict `check`: the values are `true` and `false`. A parameter or `let` binding named `True` is not affected.

```
error: constructor 'True' is reserved: True and False are the constructors of bool; rename it
error: non-exhaustive match in 'f': type 'Bool' has unmatched constructors: False (covered: True)
error: 'True' is a constructor of bool, usable only as a match pattern (True); the value is `true`.
```

An interface method may not take a builtin's name either: `interface 'Q' method 'string-length' has the name of a builtin; rename it.` (`builtin-redefinition`). A constructor may not take a builtin's name either (§13). The `Response` constructors `RNone`, `RText`, `RCode`, `RErr`, `RList` and `RBytes` are builtins, so a sum type that declares one is rejected with `builtin-redefinition`:

```
error: 'RErr' is a builtin and cannot be used as a constructor name; rename it.
```

Every other constructor name is available. A name such as `Left`, `Just` or `Maybe` collides with a name in the generated Haskell, and the compiler renames it there (§1).

**Pattern arity.** Each constructor pattern's sub-pattern count must equal the declared arity of the constructor at its declaration site. A constructor declared `(| Red)` has arity 0 and matches with zero sub-patterns. A constructor declared `(| Red unit)` has arity 1 and matches with one sub-pattern (conventionally `_`). A constructor declared `(| Circle float)` has arity 1 and matches with one sub-pattern bound to the payload. Mismatch produces a typechecker warning.

**A constructor pattern is always parenthesized.** A nullary constructor matches as `((Red) …)`, never as `(Red …)`. A bare identifier in pattern position is a **binder**, so `(Red "stop")` would bind a fresh variable named `Red` and match everything, turning the arm into a catch-all and making every later arm dead. Because that reading is almost never what the author meant, and because it would let the verifier reason about a different program than the one codegen emits, the typechecker **rejects** a bare pattern variable whose name is a constructor of the scrutinee's type — user sum types and `Result` alike — and names the correct form in the diagnostic. A catch-all binder whose name is *not* a constructor of the scrutinee type (`(other …)`, `(_ …)`) is unaffected.

```lisp
(match light
  ((Red)    "stop")
  ((Green)  "go")
  ((Blue)   "wait"))

(match event
  ((Start word)      ...)           ;; payload bound to `word`
  ((Guess letter)    ...))
```

**Idiomatic guidance.** For Boolean-style enums where no constructor carries a payload, declare each variant in the **nullary form** `(| Variant)`. The unit-payload form `(| Variant unit)` is accepted by the parser and produces a distinct AST shape — the generated Haskell encodes it as `Variant ()`, not `Variant` (per `CodegenHs.hs`) — but is **discouraged** for new declarations. The unit-payload form is preserved for backward compatibility and for the narrow case of Haskell-codegen interop where a downstream consumer destructures the `Variant ()` shape directly.

**Note on `unit`.** The type `unit` is a singleton, with sole inhabitant `()`. A wildcard match `((Variant _) body)` against a unit-payload variant is information-free at the value level, but the AST and the generated Haskell preserve the unit-payload slot regardless. The arity-1 requirement is what keeps the surface consistent with the AST and the codegen target.



### 3.4 Refinement Type Aliases (Logic-Constrained)

Any base type can be constrained by a predicate using `(where [binding: base] predicate)`. These are **refinement-like annotations** — the predicates are checked by the verification layer (`llmll verify`) within the QF-LIA fragment, or enforced as runtime assertions depending on trust level. They are not dependent types in the Idris/Lean sense: LLMLL has no dependent elimination, proof terms, or sigma types.

```lisp
(type PositiveInt  (where [x: int]    (> x 0)))
(type Word         (where [s: string] (> (string-length s) 0)))
(type Letter       (where [s: string] (= (string-length s) 1)))
(type GuessCount   (where [n: int]    (>= n 0)))
(type BlockID      (where [s: string] (regex-match "^[a-f0-9]{64}$" s)))
```

Refinement type alias constraints are **checked at compile time**: the constraint expression is type-checked with the binding variable in scope. The type checker expands type aliases structurally at call sites — passing a `string` literal where a `Word` (defined as `where [s: string] ...`) is expected works correctly. Compile-time SMT verification of constraint *values* is performed by `llmll verify`. See §5.3.5 for a precise matrix of which constructs are verified at each level.

> [!NOTE]
> **Obligation-guided agent coding.** LLMLL provides the Idris workflow *feel* — goal-directed construction from rich obligations — through structured obligation reports that expose type, contract, and trust obligations to agents. `llmll verify --obligation-report` emits a JSON report with three channels per obligation, repair suggestions, and function lists. See [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md).

#### 3.4.1 Checking-mode inference rule

For a refinement-aliased type `A ≜ (where [x: τ] p)` (where `A` is the alias name, `τ` the underlying base type, and `p` the refinement predicate), the **checking-mode rule** is:

```
Γ ⊢ e : τ ⇝ O
Γ ⊢ p[e/x] obligation
─────────────────────────
Γ ⊢ e ⇐ A ⇝ O ∪ { p[e/x] }
```

**Introduction.** When checking `e` against `A`, the type checker confirms `e` synthesizes the underlying base type `τ` (structural compatibility via `expandAlias` and `unify`, both in `TypeCheck.hs`), and the refinement predicate `p[e/x]` joins the obligation set.

**Elimination** is the dual: when `Γ` binds `x : A`, uses of `x` add `p` as a hypothesis to the typing context for downstream obligations within `x`'s scope:

```
Γ, x : A ⊢ e' : τ' ⇝ O'
─────────────────────────────────────
Γ, x : τ, p ⊢ e' : τ' ⇝ O'   (elim)
```

Introduction emits an obligation; elimination introduces a hypothesis. The pair makes refinement aliases *checked invariants* without exposing a user-visible subtyping relation.

**Two-phase implementation.** [`TypeCheck.hs`](compiler/src/LLMLL/TypeCheck.hs) handles structural compatibility via `inferExpr` / `checkExpr` / `unify`; [`Contracts.hs`](compiler/src/LLMLL/Contracts.hs) and [`FixpointEmit.hs`](compiler/src/LLMLL/FixpointEmit.hs) emit the refinement-predicate obligation at introduction sites and add the hypothesis at elimination sites. The unified spec-level judgment is the conjunction of both phases; no single-pass refactor is implied.

**Hypothesis lexical scoping.** The refinement hypothesis introduced at a binding site is *lexically scoped* — available within the binding's body but not propagated outside or across function boundaries. LLMLL has no flow-sensitive refinement reasoning; a variable's refinement hypothesis is determined by its declared type at the binding site (consequence of non-goal §3.4.2 #1).

#### 3.4.2 Non-goals (exhaustive)

The following features are **deliberately absent** from LLMLL's refinement surface. The list is closed; a proposed addition is adjudicated per [What's NOT on this Roadmap](docs/compiler-team-roadmap.md#whats-not-on-this-roadmap-and-why) and lands with a written soundness argument as part of its design record.

1. **No general refinement subtyping (`<:`).** LLMLL has no user-visible subtyping relation between refinement-aliased types. Refinement aliases interact only via the checking-mode rule (§3.4.1), which generates obligations at concrete introduction sites. This is operationally equivalent to Liquid Haskell's subtyping formulation at introduction sites (both produce the same obligation `p[e/x]`) — see Vazou et al. *Refinement Types for Haskell*, ICFP 2014 — but the narrower surface pre-empts the closure of abstract, parametric, and bounded refinements that the broader subtyping framing invites.

2. **No dependent pattern matching.** Pattern matching on a refinement-aliased value binds the underlying base type. A `match` arm on a `Letter` value (where `Letter ≜ (where [s: string] (= (string-length s) 1))`) binds `s : string`. The refinement hypothesis is available within the arm's lexical scope via the elimination rule (§3.4.1) but does not refine the bound variable's declared type.

3. **No type-level computation.** Refinement predicates are first-order propositions in the QF-LIA fragment (or escape to `?proof-required`); they are not types. `(where [n: int] (> (factorial n) 0))` is not legal — the predicate must be a first-order proposition over base-typed bindings. See §3.4.4 (W-Catalog): the exclusion is formally a `Σ_ref` membership failure.

4. **No proof terms.** Users do not author proof terms in LLMLL surface. Proof obligations are discharged by the verifier (QF-LIA fragment via liquid-fixpoint, §5.3.3) or routed to `?proof-required` for offline discharge (Leanstral pipeline).

5. **No sigma types.** LLMLL has no dependent pair `Σ x : τ. p[x]`. A refinement-aliased type `A ≜ (where [x: τ] p)` is not a pair — no first projection extracting `x`, no second projection extracting a proof of `p[x]`.

6. **No boolean-expression-as-type-equality.** LLMLL has no propositional equality type `e₁ ≡ e₂`. A refinement predicate may use an equality expression (`(= x 0)`), but no type-level proposition `e₁ ≡ e₂` exists.

> Refinement-polymorphic functions (abstract refinements, Vazou–Rondon–Jhala, ESOP 2013) and termination-via-refinement (Vazou et al., ICFP 2014) are absent as consequences of non-goals #1 and #3 respectively; deferred to the predicate well-formedness rule (§3.4.4) for explicit treatment of refinement-variable binding shapes.

#### 3.4.3 Soundness statement of record (tier-aware, Path A)

> If `Γ ⊢ e : τ ⇝ O`, all obligations in `O` are discharged at solver-backed evidence level, codegen is faithful for the involved constructs, and no trusted FFI/opaque primitive is used, then the erased generated program preserves the declared refinement predicates at checked introduction and elimination sites.

All four preconditions are necessary — dropping any one breaks the claim:

1. **Obligations discharged at solver-backed evidence level.** The function's evidence record (§4.4) is `verified` with body-faithful discharge — not `tested`, not `asserted`, not `verified` with body-fallback (the body-fallback path in `FixpointEmit.hs`).
2. **Codegen is faithful.** Per §5.3.5: `Σ_auto` with compositional call-chain reasoning, recursive cycles included at partial correctness (§0.1). Constructs outside that set lower into runtime assertions or fall back to contract-only verification; the soundness claim does not extend to them under the same tier.
3. **No trusted FFI or opaque primitive.** Functions reaching crypto stubs (§13.11) or other `asserted`-tier dependencies do not satisfy the precondition.
4. **`erBodyFallback` and `erOverflowTainted` are not set, and the body VC is not refuted.** The overflow-taint mechanism (`Syntax.hs`) marks overflow-tainted verified evidence; a body-faithful function whose VC the solver reports UNSAFE is *refuted* (§4.4) and assigns no `verified` evidence. `--strict-verified-core` refuses all three.

**Operational enforcement.** `--strict-verified-core` is the operational embodiment of this statement. The strict-tier admissibility set is the *closure under composition*: a function fails admission if any callee in its transitive call graph has `erBodyFallback = True`, `erOverflowTainted = True`, a **refuted** body VC (solver UNSAFE), or an `asserted`-tier dependency. The solver-verdict conjunct is a *side condition*, not a quantifier over solver runs, precisely because body-faithful VCs are confined to `Σ_auto` — QF-LIA, the measure class (a decidable local theory extension, §5.3.3), the **array class** (`bytes` and `map`, the quantifier-free theory of arrays, §5.3.3), the **acyclic datatype theory** (decidable per Barrett–Shikanian–Tinelli; combined with QF-LIA by polite-theory combination), and the **Bool sort** (a native `bool` value — parameter, result, refinement atom, or `if`-condition — for which `QF-LIA + Bool` is decidable; `float`/`string`/`unit` stay outside as *carrier* sorts, `float` rejected inside int predicates and `string` measure-only for structure — though **string-literal (dis)equality and length** reflect into `Σ_auto` via content-interned `Str` constants + ground pairwise-distinctness + per-literal code-point length pinning (QF_EUF + QF-LIA), so a `(= s "lit")` contract and its `(string-length s)` consequences discharge) — each of which is decidable, so "SAFE" is a decidable predicate on the fixed VC. The clean formulation degrades to run-dependence only if a VC outside `Σ_auto` (e.g. a recursive datatype, were the `admissibleDatatype` firewall bypassed) were admitted to the body-faithful tier. The formal derivation of the compositional closure is the erasure theorem (§3.4.5, Theorem B); its standing hypothesis is the discharged-VC-set ("all body VCs SAFE") in the VCgen/Hoare sense.

**Out-of-process-agent carve-out.** Values introduced by `?delegate` / `?delegate-async` / `?scaffold` holes are not checked-introduction sites — they arrive from out-of-process agents and fall under the trust tier per §4.4. The soundness statement does not extend to them.

**Path B declined.** A mechanized soundness theorem against an independently-defined operational semantics remains declined per [`docs/design/verification-debate.md`](docs/design/verification-debate.md). This statement is a precise *commitment*, not a mechanized *theorem*.

#### 3.4.4 Predicate well-formedness rule

A refinement alias `A ≜ (where [x: τ] p)` is **well-formed** under the admitted refinement-symbol signature `Σ_ref` when four conditions hold:

```
  x : τ ⊢ p : bool                                          (W-Sort)
  FV(p) ⊆ {x}                                               (W-Closed)
  symbols(p) ⊆ Σ_ref                                        (W-Catalog)
  every application in p saturated; no λ, no partial         (W-FirstOrder)
    application, no refinement variable
  ──────────────────────────────────────────────
  Σ_ref ⊢ (where [x: τ] p) wf
```

- **W-Sort.** `p` is `bool`-sorted under the single binding (the `p ∈ Bool` side condition; Vazou et al., *Refinement Types for Haskell*, ICFP 2014). Enforced structurally by the type checker, as for the `?proof-required` predicate check.
- **W-Closed.** `FV(p) ⊆ {x}`: no free term variable other than the bound `x`. After substitution at a checked-introduction site, `p[e/x]` mentions only symbols in the ambient context.
- **W-Catalog.** Every applied function symbol is drawn from `Σ_ref` (below). User-defined functions — recursive ones especially — are excluded; this is the formalization of non-goal #3 (§3.4.2): `(where [n: int] (> (factorial n) 0))` is ill-formed because `factorial ∉ Σ_ref`, not because of a fragment failure.
- **W-FirstOrder.** `p` is first-order: no refinement variables (closing refinement-polymorphism, *Abstract Refinement Types*, ESOP 2013 — the consequence non-goal #1 names).

The judgment is **decidable**, belongs to the type channel, and is not an SMT obligation. **`check` does not yet run W-Catalog** (`ALIAS-WF-1`): an alias whose predicate applies a user function, such as the `factorial` example above, is accepted. Soundness does not depend on the check, because such a predicate does not translate and the carrying function falls back (§3.4.5, soundness firewall).

**The admitted signature `Σ_ref`** partitions into three classes with divergent discharge trajectories:

| Class | Symbols | Discharge |
|---|---|---|
| QF-LIA core | `+ - = ≠ < ≤ > ≥ and or not`, int/bool literals, `x` | QF-LIA auto |
| Measure class | `string-length`, `list-length` (`τ → int`) | **QF-LIA auto** (measure axiomatization is shipped) |
| String-literal (dis)equality + length | string literals in `=`/`≠` (interned nullary `Str` constants), and `string-length` on a literal | **QF_EUF + QF-LIA auto** (content-interned constants + ground pairwise-distinctness `injectStrLitDistinct`, plus each literal's code-point length pinned `strLen(strlit_s) = |s|` via `injectStrLitLen`; string *structure* stays out) |
| Boolean-builtin class | `regex-match` (+ builtins with a declared `bool` refinement signature; `regex-find`, `regex-find-all` and `regex-spans` are outside `Σ_auto` on the same ground) | runtime / `?proof-required`; never auto (needs an SMT string/regex theory — word equations with length is open) |

A `Word`/`Letter` refinement (measure class) reaches `verified`; a `BlockID` refinement (`regex-match`) stays `asserted` until the deferred string theory. The measure catalog is **closed** at `{string-length, list-length}`; extension requires team consensus with a totality+range argument.

**Measure-axiomatization discipline.** A measure `m : τ → int` is admissible only if it is **(M1)** total; **(M2)** reflected as an *uninterpreted* integer-valued function carrying only its range axiom (`string-length s ≥ 0`), defining equations not unfolded; **(M3)** applied to a well-formed base term over `{x}`; **(M4)** emitted as a single function-sorted symbol per measure, so the solver's congruence closure relates repeated occurrences — not abstracted to an independent fresh integer per site. Under M2+M4 the range axiom plus EUF congruence suffices for the bounded-length predicate class the catalog admits; the excluded inter-term structural relations (e.g. `len(concat s t) = len s + len t`) are exactly the predicates `Σ_ref` excludes. Auto-discharge of the measure class emits measure terms as single function-sorted UF applications with per-term ground range facts (the M4 emission discipline), placing the obligation in QF-LIA+EUF.

**Erasability.** All refinement-alias predicates erase at codegen with no computational content (§3.4.5). Erasability is governed by *proof-irrelevance* — the predicate is never eliminated into a computationally-relevant position (non-goals #2, #4, #5, #6) — not by the measure-unfolding discipline. Declining to unfold measure equations (M2) is a *co-property* governing verification decidability (QF-LIA+EUF), logic-only with no runtime projection (the reflection boundary of *Refinement Reflection*, POPL 2018, is orthogonal to erasure — refinement-reflecting systems erase all refinement content too). The full statement and its construction-side discipline are the erasure theorem (§3.4.5).

**Well-formedness versus discharge.** Well-formedness — legality, decidable, the type channel — is orthogonal to fragment classification (which well-formed predicates auto-discharge; see §5.3.3 / §5.3.5). A predicate may be well-formed yet route to a runtime assertion (`regex-match`). The rule partitions the predicates reaching the obligation channels; it introduces no new obligation.

**Stacked aliases.** A refinement over a refinement-aliased binding — `(type NonEmptyWord (where [s: Word] (> (string-length s) 1)))` with `Word ≜ (where [s: string] (> (string-length s) 0))` — is well-formed: the base expands structurally to `string`, and both predicates' obligations are incurred at the introduction site over a single common witness (`p_Word[e/s] ∧ p_NonEmptyWord[e/s]`), per the checking-mode rule (§3.4.1). This is definitional unfolding, not subtyping entailment (non-goal #1).

#### 3.4.5 Erasure theorem

Codegen lowers a refinement-aliased type `A ≜ (where [x: τ] p)` to its base type `τ`, discarding `p` (in `CodegenHs.hs`) — structurally, totally, and predicate-blind. Refinement-alias predicates carry **no runtime residue** at any introduction site: the predicate is folded into the effective VC precondition (`augmentContractPre`, in `FixpointEmit.hs`) and — for a refinement-aliased **return** — into the effective VC postcondition (`augmentContractPost`); both are verifier-local and never reach codegen. The codegen runtime assertions (in `CodegenHs.hs`) fire only for user-authored `pre`/`post`. LLMLL refinement aliases are therefore **verify-or-trust** — there is no dynamic safety net. The erasure theorem states when the predicate-blind drop is sound; like §3.4.3 it is a precise *commitment* (Path A), not a mechanized theorem (Path B declined).

**Theorem A — type-level erasure (phase distinction).**

> Let `A ≜ (where [x: τ] p)` be well-formed (§3.4.4) and lie in the **proof-irrelevance fragment** — non-goals #2, #4, #5, #6 (no dependent pattern matching, no proof terms, no sigma types, no boolean-expression-as-type-equality). Then `p` is never eliminated into a computationally-relevant position, and codegen's type-level drop `A ⟿ τ` is observation-preserving: the erased program is observationally equivalent to the predicate-carrying program.

Non-goal #2 removes runtime control flow on `p`; non-goal #4 removes any term-level inhabitant of `p` (the operative guard); non-goals #5/#6 close the sigma-projection and equality-transport erasure-breakers — currently vacuous (no surface form exists for either) but conjoined to keep the precondition robust against future surface expansion. This is a phase distinction (Harper–Mitchell–Moggi, *Higher-Order Modules and the Phase Distinction*, POPL 1990), structurally a total erasure bisimulation (Mishra-Linger & Sheard, *Erasure and Polymorphism in Pure Type Systems*, FoSSaCS 2008); the design precedent is Ou–Tan–Mandelbaum–Walker, *Dynamic Typing with Dependent Types* (IFIP TCS 2004), and the modern comparator is Quantitative Type Theory / Idris 2 (Atkey, LICS 2018), where these refinements are multiplicity-0 ghosts.

**Theorem B — construction-side discipline (compositional closure).**

> For a program in which every refinement-typed value originates at a checked introduction site whose obligation `p[e/x]` is discharged at `verified` evidence (W-Closed ensuring the obligation is well-scoped), and whose `--strict-verified-core` admissibility set is closed under composition (§5.3.4), the erased program preserves every declared refinement invariant at runtime. Standing hypothesis: the discharged-VC-set "all body VCs SAFE" (the VCgen/Hoare reading of §3.4.3).

This is the formal derivation the soundness statement (§3.4.3) names. Because Theorem A erased the type and no runtime check exists, Theorem B carries the entire soundness load: the invariant holds at runtime only because it was discharged statically at construction and composes by the assume-guarantee discipline of §5.3.4. **W-Closed** is a Theorem-B condition (well-scopedness of the obligation), not a phase-distinction one.

**Soundness firewall.** Because there is no dynamic safety net, an *undischarged* refinement must force the carrying function off `verified`. This is enforced by the existing body-faithful-VC fallback policy, not by new machinery: a predicate outside `Σ_auto` (§5.3.3) is non-emittable (`exprToPred → Nothing`), forcing `erBodyFallback` at the definition site and at any call site (the soundness-critical three-way pre distinction in `FixpointEmit.hs`), excluding the function from `verified` and from `--strict-verified-core` (§5.3.4). No call-pre obligation is silently dropped: a caller whose own body VC is not built emits none, and `verify` names each such call on its `call-pre unchecked` line (§5.3.4).

**Scope boundary.** Theorem B's `verified`-tier precondition is co-extensive with `Σ_auto`-membership of the refinement predicate (§5.3.3). A predicate in `Σ_auto` (§5.3.3; for an alias predicate, the QF-LIA core, the measure class and string-literal equality) discharges, and erasure is sound with a `verified` guarantee (`Word`, `Letter`, `PositiveInt`). A predicate outside `Σ_auto` (`regex-match`, nonlinear, user functions) still erases, but the carrying function falls to `erBodyFallback` and the theorem makes no claim — a carve-out, as for the out-of-process-agent and FFI cases of §3.4.3.

**Measure abstraction is a co-property, not the hinge.** Declining to unfold measure equations (M2, §3.4.4) governs verification decidability, not erasure; it is logic-only (range axioms and EUF congruence have no runtime projection). Erasability is governed by proof-irrelevance (Theorem A), independently.

**Channel distinction.** The erasure theorem governs the refinement-alias channel (this section), distinct from the contract channel (`pre`/`post` clauses), which *does* emit runtime assertions and where `--contracts=unproven` strips `verified`-and-body-faithful postcondition assertions (§5.3.4) — the analogue of hybrid-type-checking cast-elimination. Alias predicates have no runtime residue; contract clauses do.

#### 3.4.6 Type-assignment judgment with hole-directed checking

LLMLL's type checker is **local type inference** (Pierce–Turner, *Local Type Inference*, TOPLAS 2000) over a monomorphic first-order core with explicit type parameters on `def-shell` (§3.5) and no let-generalization, so the principal-type property of Damas–Milner is not claimed: a single type-assignment (synthesis) judgment with per-call-site instantiation, no global unification, no subtyping (non-goal #1, §3.4.2). It carries a checking judgment, but type information enters from only two sources — **surface annotations** (parameter types, return types, annotated `let`) and **holes**. This judgment generalizes the checking-mode rule (§3.4.1) to the full surface; it is the type-assignment phase between predicate well-formedness (§3.4.4, upstream) and erasure (§3.4.5, downstream).

**Two judgments.** `Γ ⊢ e ⇒ τ` (synthesis / type assignment — the primary judgment) and `Γ ⊢ e ⇐ τ` (checking).

**Non-hole checking is definitional (Check-by-Synth).**

> ```
> Γ ⊢ e ⇒ τ'      τ ≡ τ'        (e not a hole)
> ─────────────────────────────────────────────
>                 Γ ⊢ e ⇐ τ
> ```

`τ ≡ τ'` is decidable type compatibility: expand aliases, strip the refinement to its base, unify. It is an equivalence only on types free of the `?` wildcard; with `?` it is reflexive and symmetric but not transitive (below). This is *not* a subsumption rule: by Dunfield–Krishnaswami (*Bidirectional Typing*, CSUR 2021 §3.1), a checking judgment whose only non-hole rule is "synthesize then compare" recovers undirected type assignment. LLMLL has no subtyping and nothing for subsumption to do that `≡` does not; the type-level duality is **instantiation**, not subsumption.

**The one genuine bidirectional rule (Check-Hole).**

> ```
> ───────────────────────────────────────
> Γ ⊢ ?n ⇐ τ    ⇝ record goal τ for ?n
> ```

The sole rule where the expected `τ` flows into the term without synthesizing it — the goal-directed-construction mechanism of the sketch flow (§11.2). This is LLMLL's only bidirectional element.

**Refinement-alias instances (the §3.4.1 embedding).** At a surface-annotated position (parameter / return / annotated `let`) whose annotation is a refinement alias `A ≜ (where [x: τ_b] p)`, introduction reduces to Check-by-Synth on the base plus the contract-channel obligation:

> ```
> ⊢ A wf (§3.4.4)    Γ ⊢ e ⇒ τ'    expandAlias(A) ≡ τ'
> ─────────────────────────────────────────────────────  (⇐-Refine)
>          Γ ⊢ e ⇐ A   ⇝   { p[e/x] }
> ```

Elimination synthesizes the base type and adds the refinement as a lexically-scoped hypothesis (non-goal #2 keeps the eliminand at the base type):

> ```
> Γ(x) = A ≜ (where [y: τ_b] p)
> ─────────────────────────────────────────────
> Γ ⊢ x ⇒ τ_b      [hypothesis p[x/y] added to Γ]
> ```

The type channel checks `≡` on the base; the contract channel emits `p[e/x]` (the §3.4.1 two-phase split).

**Mode assignment.** All forms synthesize (⇒) — literals, variables, application/operator elimination, `match`, pairs, lambdas, `let` bodies. Expected types are supplied at parameter / return / annotated-`let` positions (checked via Check-by-Synth; `⇐-Refine` when the annotation is a refinement alias) and at holes (Check-Hole). The intro-checks/elim-synthesizes discipline of textbook bidirectional typing is *not* asserted: the checker is synthesis-primary. `if` reconciles its branches by one of three routes, selected by which branches are holes. With **exactly one hole**, the concrete branch is synthesized, the hole is *checked* against it (Check-by-Synth), and the concrete branch's type is the result. With **both branches concrete**, both are synthesized and compared for compatibility: an incompatible pair is diagnosed, and a compatible pair yields the then-branch's type, except that a branch synthesizing the `?` wildcard yields to a concrete sibling when that wildcard arose from a self-recursive call. With **both branches holes**, each is synthesized independently and the result is `?`.

**The `?` wildcard.** `TVar "?"` denotes *inference produced no usable type at this position*, not *any type*. It is compatible with every type, which makes the compatibility relation reflexive and symmetric but **not** transitive. Because LLMLL erases and inserts no casts (§3.4.5), that compatibility is an **unchecked** admission rather than a deferred check: a program admitted through `?` carries no runtime guard and no verification obligation recording the gap. Consumers must treat a result derived through `?` as unproven rather than as trusted.

**The wildcard restriction.** A bare `?` does **not** satisfy a position whose type contributes a fact to a verification-condition antecedent that no obligation discharges. That class is exactly `map[k,bool]`, whose declared value type is asserted as the ground fact `0 ≤ select(m$val,k) ≤ 1` per binder (§5.3.3, array class), and it is the one arm of the restriction that carries a soundness claim. **The `bytes[n]` arm is retained in whole as a diagnostic, not as a soundness claim.** The length is earned at every bytes position: parameter into the effective pre, `(bytes-zero)` construction by the constructor axiom, return into the effective post (§5.3.3), so no `bytes[n]` position is in the class stated above. One place earns no length: a call inside a lambda body or through a function value emits no call-site obligation, so there the length is an implicit `pre` that `verify` discloses as `call-pre unchecked` (§5.3.5, `LAMBDA-BYTES-LEN-1`). A bare `?` there is refused anyway, because it would otherwise surface as a refuted obligation or an unlocalized fallback instead of a type error naming the remedy, which is a worse message and not an unsound one; the rejection reads *a length the verifier must prove at this position*. The arm covers the byte type of any length, `bytes`, too, so the two byte types are refused alike; `bytes` declares no length, and its rejection says it is a policy for that reason (*no length: none is declared or asserted*). The `map[k,bool]` rejection reads *a per-key value range that the verifier asserts from the declaration*. **Two predicates back the restriction, and they answer different questions.** `admits` is the soundness set, exactly what the emitter injects unearned, `map[k,bool]` alone, and it is what the over-approximation invariant is stated about (`admits` must hold wherever any emitter site injects an unearned fact); `wildAssumeRejects` is the diagnostic set, `admits` disjoined with the bytes arm, and it is what the two checker seams read. Containment holds by construction rather than as an asserted property, since the second is defined from the first. The `map[k,bool]` arm stays in the class permanently (§5.3.3 gives the reason). That arm is a measured member of the same class with no reaching-SAFE witness: both the argument and return shapes crash on a sort mismatch before a verdict, so it closes a class member rather than refuting a demonstrated exploit. The restriction is **directional**: it applies where `?` is the *synthesized* type meeting such a declaration, at argument, return, and annotated-`let` positions alike. A `?` in the *expected* position is unaffected, because the absence of a declaration asserts nothing there is to falsify. Named holes are unaffected, so hole-directed checking (Check-Hole, above) and sketch mode are preserved; so are the polymorphic type variables of §13 builtins, whose absorption is how a calling context determines their components. Without the restriction, a value of one length satisfies a parameter of another and the parameter's asserted length discharges an obligation that does not hold — a `verified` verdict for an out-of-bounds index. Refinement aliases are deliberately outside the class: their type-level predicate is an *obligation on the producer* (§3.4.1), not an assumption, so a mismatched alias is refuted rather than believed. That exclusion covers the *predicate a refinement carries*, not the base type it wraps: membership is decided on the base, so a `where`-wrapped `bytes[n]` or `map[k,bool]` is inside the class exactly as its bare form is, and the wrapper does not exempt it.

**Verification.** The judgment introduces no new proof obligation and no new channel: the only refinement obligation it routes is the existing §3.4.1 `p[e/x]`, classified per §5.3.3 (QF-LIA core / measure-class auto / non-`Σ_auto` → `erBodyFallback`, §3.4.5).

**Return position is surface-expressible.** This judgment supplies an expected type at the **return** position. The optional `-> RetType` annotation (§4.1, §12) makes the def-body return position an instance of this judgment. A bare-hole body under a declared return is the Check-Hole rule above — it records `HoleTyped RetType` (the `expected_return_type` value path, §11.2); a concrete body is Check-by-Synth against `RetType`; a refinement-aliased return is the `⇐-Refine` instance, joining the §3.4.1 introduction obligation and **discharging** it: the predicate folds into the effective post (`augmentContractPost`), so the body-VC proves it and it is exported as a caller-assumable guarantee (§3.4.5, §5.3.5).

**Generic calls (§3.5).** At a call `(f e1 … en)` to a generic `def-shell`, the type arguments are found by local type inference with the colored refinement for lambda results (Pierce and Turner, TOPLAS 2000; Odersky, Zenger and Zenger, POPL 2001), in this order. (1) Every argument that is not a lambda is synthesized; a named function passed as a value is synthesized like a variable. (2) These types are matched one way against `f`'s parameter types, which fixes some type parameters; matching never binds a variable of the caller. (3) Each lambda whose parameter types are all known (annotated, fixed by step 2, or fixed by an earlier lambda) is **checked** against them: this is the one position where an expected type is pushed into a lambda, and it fixes a type parameter that occurs only in a function's result, such as `k` in `key: (fn [a] -> k)`. The step repeats until no lambda changes anything. (4) A lambda whose parameter type is still unfixed and unannotated is `type-param-not-determined` at the call. (5) Each declared constraint is tested on its type argument (§3.5). (6) A type parameter that stays unfixed with no lambda depending on it, as from `(list-empty)`, is legal and unobservable (AMBIG-TVAR-1); the verifier specializes it at `int` (§5.3.3). A lambda at a call to a builtin or to a non-generic function is checked the same way when its expected parameter types are known after the earlier arguments (`LAMBDA-BYTES-LEN-1`): in `(list-map xs (fn [x] …))` with `xs: list[bytes[16]]`, `x` is a `bytes[16]`, so `(mid x)` with `mid [b: bytes[32]]` is a type mismatch. A lambda whose expected parameter types still contain a type variable is synthesized, as above.

**Untyped parameters (`LAMBDA-BYTES-LEN-1`).** A parameter with no annotation that is not given a type by the rule above has the untyped type `_`. A value of type `_` does not satisfy a `bytes[n]` or `map[k,bool]` position, at an argument or at a return: `type mismatch in 'mid': expected bytes[32], got a value with no declared type (an unannotated parameter). … annotate the parameter, for example [x: bytes[32]].` A lambda parameter that its body does not use, or whose body already has a type error, takes any argument: `(let [(f (fn [x] 0))] (list-map xs f))` checks. A lambda parameter that its body uses keeps `_`: its body was typed with `x` unknown and is not checked again against the argument type, so it must be annotated where a sized value reaches it.

### 3.5 Type Parameters on `def-shell`

A `def-shell` can declare type parameters in a `:type-params` clause, between its name and its parameter list (`GENERICS-1`; design: [`docs/design/generics-proposal.md`](docs/design/generics-proposal.md) Rev 1). The clause is allowed **only on `def-shell`**: on `def`, `letrec`, `def-interface` or `type` it is the parse error `type-params-not-supported` (generic `def` is `GENERICS-2`, generic `type` declarations are `GENERIC-TYPES-1`).

```lisp
(def-shell pick-min :type-params [(a ord)] [x: a y: a] -> a
  (post (and (<= (compare result x) 0) (<= (compare result y) 0)))
  (if (<= (compare x y) 0) x y))
```

An entry is a bare lowercase name or `(name constraint)`. The constraints form the closed lattice `key ⇒ ord ⇒ eq`; there are no user instances:

| Constraint | The type argument must be | Haskell context |
|---|---|---|
| (none) | any type; the body may only pass, store and return the value | none |
| `eq` | a type with `=` (§13.2) | `Eq` |
| `ord` | an ordered type (§13.5): `int`, `string`, `bool`, or a pair of ordered types | `Ord` |
| `key` | in the map-key class of §13.12, whatever that class is (today `int` and `string`) | `(Ord, Show)` |

**Rigid checking.** Inside the definition a type parameter is rigid: it unifies only with itself, never with `int` or with another parameter. The body and the `pre`, `post` and `decreases` clauses are checked once, at the declaration. An operation that needs a class the declared constraint does not give is `constraint-missing`, reported on the clause where it occurs: under `--contracts=full` a `post` is a run-time assertion, so `(post (= result x))` at a bare `a` needs `(a eq)`. `(+ x 1)` with `x: a` is an ordinary type mismatch ("expected int, got a").

**Rules.**

1. **Determined.** Every type parameter occurs in a value-parameter type (`type-param-not-determined`). There is no syntax for explicit instantiation.
2. **Regular recursion.** In each strongly connected component of the call graph, a call from a generic member to a member passes bare type parameters of the caller (`polymorphic-recursion`). This bounds the set of instantiations.
3. **`for-all`.** A `for-all` binder cannot have a type parameter's type (`for-all-type-param`); a property tests a generic at a concrete type.
4. **FFI.** A type parameter cannot cross a Tier 1 import boundary (`ffi-type-param`).
5. **Typed parameters.** Every value parameter of a generic `def-shell` carries a type (`untyped-param-in-generic`), and no argument at a generic call may have an unknown type: an untyped parameter's wildcard, or the inferred type of an unannotated return (`untyped-arg-to-generic`).

A type-parameter name cannot be a primitive or a user type name (`type-param-shadow`). A strict `def` cannot call a generic `def-shell` (`generic-callee-in-def`); per-instance admission is `GENERICS-2`. A generic used as a value without being applied is not instantiated, and the use is a type mismatch.

**At a call** the type arguments are found by local inference (§3.4.6), and each declared constraint is tested on its argument with the existing walks: `order-undefined`, `equality-undefined` or `map-key-undefined`, naming the instantiation. A rigid parameter of an enclosing generic satisfies a constraint that its own constraint entails.

**Verification** specializes each instantiation and verifies the copy (§5.3.3). **Codegen** keeps the definition polymorphic, with the context of the table above, so `pick-min` is emitted as `pick_min :: Ord tp_a => tp_a -> tp_a -> tp_a` (§0, `nc-038`).

---

## 4. Logic Structures & Design by Contract

### 4.1 Function Declarations (`def` and `def-shell`)

All LLMLL functions are **stateless**: they take inputs and return a value. They cannot mutate state or perform IO directly (IO-capable functions route their effects through `Command` values and the `def-main` shell — see §9).

Two declaration forms are available under the default grammar (`GrammarCoreInversion`):

| Keyword | AST node | Body restriction | Verification tier reachable |
|---------|----------|-----------------|----------------------------|
| `def` | `SDef` | Strict-core whitelist (QF-LIA arithmetic, `ELet`, `EIf`, n-arm sum `EMatch` [`Result` / admissible user ADT of any arity: single-payload or nullary arms, nested and sequential], scrutinee-constructor posts, admissible-sum constructor application, `EApp` to admitted callees — see §5.3.5) | `verified` (body-faithful SMT) |
| `def-shell` | `SDefShell` | None | `verified` (body-faithful, when the body stays in the fragment), otherwise `tested`, `asserted` |

**Syntax (both forms are identical):**

```lisp
(def function-name [param1: Type1 param2: Type2]
  (pre  boolean-expression)   ;; optional precondition
  (post boolean-expression)   ;; optional postcondition
  body-expression)             ;; the return value
```

```lisp
(def-shell function-name [param1: Type1 param2: Type2]
  (pre  boolean-expression)   ;; optional
  (post boolean-expression)   ;; optional
  body-expression)
```

**Optional return-type annotation.** Both forms accept an optional `-> RetType` immediately after the parameter brackets, before the contract clauses:

```lisp
(def withdraw [balance: int amount: PositiveInt] -> int
  (pre  (>= balance amount))
  (post (= result (- balance amount)))
  ?body_impl)
```

The annotation is **optional and checking-mode**, consistent with the synthesis-primary checker (§3.4.6): omit it and the return type is fully inferred (`mRet = Nothing`); declare it and the body is checked against `RetType`. A bare-hole body under a declared return records `HoleTyped RetType`, so a function-body hole reports its type in the checkout brief / obligation report (the `expected_return_type` field, §11.2). A concrete (non-hole) body is synthesized and unified against `RetType`, with a mismatch attributed to the function. A refinement-aliased return (`-> PositiveInt`) additionally joins the §3.4.1 introduction obligation `p[body/result]` to the body-VC set and discharges it: the predicate folds into the effective post via `augmentContractPost` (the guarantee-side dual of `augmentContractPre`), so the body-VC proves it (`verified` / `refuted` / `erBodyFallback` per §5.3.3) and it is exported as a caller-assumable guarantee (assume-guarantee; tier rides the §5.3.4 meet); see §3.4.5 and §5.3.5. See [`docs/archive/shipped-design-specs/def-return-annotation-proposal.md`](docs/archive/shipped-design-specs/def-return-annotation-proposal.md) for the design rationale. When the body discharging a refinement-aliased return is itself a two-arm `match` on a `Result`-typed parameter, the predicate discharges **per arm** — each arm re-establishes `p[result/x]` on its own result (clean → `verified`; a violating arm → `refuted`, localized to that arm) — at any nesting depth (under `let`/`if`), and this extends to a two-arm *user* ADT scrutinee with QF-LIA-scalar payloads, not only when the body *is* the match. A matched arm additionally **consumes its payload's own declared refinement**, made sound by a declaration-driven call-site payload-subtyping obligation that obligates callers to honor it. Payload-carrying construction over an admissible sum discharges as well: a constructed `(Ctor e)` reflects into the native datatype term and a construction/totality post discharges by constructor equality (§5.3.3 datatype class, §5.3.5); nullary-variant construction `(Empty)` types as its sum. A *recursive* (non-acyclic) sum is firewalled — its constructors are rejected at the strict-core gate (`def-shell` required) — and a constructor-dependent post over a non-admissible type stays a deliberate fallback.

**When to use `def` vs `def-shell`.** Use `def` when the function body is composed exclusively of linear arithmetic, `let` bindings, conditionals, pair operations, `Result` 2-arm matching, and calls to builtins or body-faithfully verified functions. The typechecker enforces this at compile time and emits `core-grammar-violation`, `core-membership-violation`, or `core-excluded-builtin` on non-admitted constructs. The last covers builtins that are `def-shell`-only by construction: every `wasi.*` effect, every `json-*` operation (§13.13) and every `ProcSpec` builder (§13.9). Its remedy is always to move the caller to `def-shell`, never to verify the callee, since a sealed builtin has no LLMLL body to verify. Use `def-shell` for everything else: functions that use lambdas (`fn`), call user-defined functions from the same module, perform IO via `wasi.*`, contain `?proof-required` holes, or are self-recursive.

**Complete `def` example:**

```lisp
(def withdraw [balance: int amount: PositiveInt]
  (pre  (>= balance amount))
  (post (= result (- balance amount)))
  (- balance amount))
```

**Complete `def-shell` example:**

```lisp
(def-shell format-greeting [name: string count: int]
  (string-concat "Hello " (string-concat name (string-concat " x" (int-to-string count)))))
```

> **Legacy grammar.** `def-logic` is **removed** — it is rejected under **all** grammar modes (including `--grammar=legacy`) with a `removed-construct` diagnostic and no auto-rewrite. Use `def` for strict-core functions and `def-shell` for permissive functions. `--grammar=legacy` is retained only for `letrec` (the explicit-recursion form); `def` and `def-shell` are not available under `--grammar=legacy`. See [`docs/getting-started.md §4.25`](docs/getting-started.md) for the grammar-mode table and `LLMLL.md §12` for the EBNF.

### 4.2 Recursive Functions (`def-shell`)

Self-recursive functions are declared with `def-shell`. The self-call is a user-defined callee and fails the `def` callee-admissibility predicate (in `TypeCheck.hs`), so an *undischarged* recursion is outside the strict-core fragment. The test is whole-program: a `def` may not call, or pass as a value, any function that is proved only if a recursion terminates, whether that function recurses itself, reaches such a recursion through other calls, or lives in an imported module. It reads the module-qualified call graph the `verify` headline uses (§5.3), minus descent-discharged functions, and the refusal names the recursion reached: `def 'use2': callee 'mid' is proved only if 'loop.spin' terminates`. An optional `(decreases e₁ … eₖ)` termination-measure clause on `def-shell` (int-typed expressions over the parameters — `result` is not in scope, as in `pre`) supplies a termination measure. For a **single measure (k = 1)** the verifier discharges termination: it emits **well-foundedness** (`pre ⟹ e ≥ 0`) and, at each intra-cycle call site, **strict descent** (`pre ∧ path ⟹ e[args'] < e`) — QF-LIA, over the well-founded order `<` on ℕ. When every member of a recursive cycle (SCC) declares a discharging k = 1 measure and is body-faithful, the whole SCC is **descent-discharged**: its `termination_unverified` flag clears, its evidence upgrades from partial to **total** correctness, and it becomes **strict-core admissible** (a `def` may call it). A declared measure that does **not** strictly decrease is a hard verification failure, `measure-not-decreasing` — a verdict distinct from `refuted` (the *declared measure* is refuted, not the function's postcondition). On the CLI the failing constraints print as `decreases-condition … not verified` (well-foundedness) and `descent-condition … not verified` (strict descent); the name `measure-not-decreasing` appears as the trust-report drift stamp. Different measures on distinct cycle members are permitted (they share the ℕ order); the discharge is per-edge, so a terminating cycle whose decrease is distributed across edges rather than holding on each edge is conservatively rejected. A **lexicographic (k > 1)** clause discharges via the lexicographic order on ℕᵏ: the per-call-site descent is the QF-LIA disjunction `⋁ᵢ (e₁'=e₁ ∧ … ∧ e_{i-1}'=e_{i-1} ∧ eᵢ'<eᵢ)`, each component floored `eⱼ≥0` (so ℕᵏ is well-founded). Self-recursion and **equal-arity** mutual recursion discharge; a mutual SCC whose members declare tuples of **different lengths** is conservatively **refused** (stays partial) — the discharge gate requires uniform tuple arity across the whole SCC, because a mismatched-arity edge emits no descent constraint and must not be stamped total vacuously. A nonlinear or opaque-carrier measure component is untranslatable and leaves the SCC partial (never silently total). A `list-length` or `string-length` component over a parameter is translated and checked like an `int` one: a component that does not strictly decrease is refuted (`descent-condition … not verified`, pointer `/statements/<i>/decreases`). A descent obligation is emitted only for a body-faithful function. When a measured function's body falls back (§5.3.3), for example an `if` or a `match` over `list-tail` whose argument leaves the fragment, no descent obligation is emitted, the SCC stays partial, and `verify` warns `W-DECREASES-UNDISCHARGED` at the `decreases` pointer. The measure is part of the total-correctness evidence: editing it invalidates the cached verdict.

```lisp
(def-shell countdown [n: int]
  (if (= n 0) 0 (countdown (- n 1))))
```

**Partial-correctness caveat.** Without a discharging measure, the verifier proves postconditions under the assumption the function terminates (see [`docs/design/verification-debate.md`](docs/design/verification-debate.md) Q4 "Where is totality enforced?"). A recursive `def-shell` with no `decreases` clause verifies body-faithful and can reach a `verified` post (assume-guarantee over the cycle, §0.1), but that verdict is partial-correctness only, and every member of the cycle carries an automatic `termination_unverified` flag (a per-entry marker plus a top-level `partial_fns` list, §4.4.4). The flag does **not** lower the postcondition tier — it is an orthogonal marker beside the display level (the `refuted` / `overflow_tainted` precedent) — so a consumer reads both "post: verified" and "termination unverified" and can gate accordingly. A discharging `(decreases …)` measure — single (k = 1) or lexicographic (k > 1, equal-arity across the SCC) — clears the flag and upgrades the cycle to total correctness (see the `def-shell` measure paragraph above); distributed-decrease, mixed-arity mutual, and non-QF-LIA measures remain partial.

**Mutual recursion** follows the same rule: all mutually recursive functions are `def-shell`.

> **Legacy grammar (`--grammar=legacy`).** The `letrec` form is available and provides an explicit `:decreases` termination measure that is checked for well-foundedness (`measure ≥ 0`) by `llmll verify`. Strict recursive descent is **not** encoded on the `letrec` path — the shipped `(decreases …)` discharge above is `def-shell`-only. The trust report flags `letrec`-derived `verified` claims as partial-correctness when the descent obligation is unfulfilled. A `letrec` emits no body VC, so it is a body fallback, and `--strict-verified-core` fails it (§5.3.4). Under the default `GrammarCoreInversion`, `letrec` is rejected with a `core-grammar-violation` diagnostic.

`pre`/`post` contracts on recursive `def-shell` functions behave identically to non-recursive ones (see §4.3–4.4).

### 4.3 The `result` Keyword in `post` Clauses

Inside a `post` clause, the identifier `result` is **automatically bound to the return value of the function body**. It is a compile error to use `result` anywhere else (including `pre` clauses, `let` bindings, or as a parameter name).

```lisp
(def double [x: int]
  (post (= result (* x 2)))  ;; `result` = the value returned by the body
  (+ x x))                   ;; (* x 2) is also admitted: one operand is a constant (§5.3.3)

;; ILLEGAL — result in pre:
(def bad [x: int]
  (pre (> result 0))   ;; COMPILE ERROR: result not in scope here
  x)
```

### 4.4 Contract Semantics

| Context | What happens on violation |
|---------|--------------------------|
| `pre` violation | The program stops with `Precondition violated in <name>` before the body executes. The caller is buggy. Inside a regex builtin or an awaited task the failure currently becomes a value instead (`PRE-FAIL-EXIT-1`). |
| `post` violation | The program stops with `Postcondition violated in <name>` before the result is returned. The implementation is buggy. |
| Both satisfied | Result is returned normally. |

#### 4.4.1 Display Levels

Every `pre` and `post` clause carries a **display level** — a structured evidence record describing how the contract has been checked. Display levels form a **preorder chain**, not a total order and not a partial order: `verified` and `verified-lean` are **peer tops** that cover each other without being equal (`evidenceCovers` in `Syntax.hs`), so antisymmetry fails and the meet is a greatest lower bound only up to that peer equivalence. The compiler has always behaved this way and says so at the definition; this sentence read "partial-order" until the discrepancy was measured:

```
   verified  ≡  verified-lean     (peer tops)
              |
        tested / tested-joint
              |
          asserted
```

The order is a chain up to the peer equivalence of its tops; its meet is a lattice meet on the quotient by that equivalence. It has no element for *`verify` ran and the emitter refused this body*; that state is reported by the orthogonal `body_fallback` marker (§4.4.4).

| Level | Meaning | When assigned |
|-------|---------|---------------|
| `verified` | Body-faithful SMT proof: the solver proved the function body satisfies the contract for all well-typed inputs on which it terminates, assuming its callees' contracts and the builtin axioms of §13. The guarantee is total only when the function reaches no undischarged recursive cycle (no `termination_unverified` mark, §4.4.4). | `llmll verify` reports SAFE and the function's body VC was emitted |
| `verified-lean` | Peer of `verified`: a Lean proof accepted by the kernel (`--leanstral`, experimental). The accepted file is not yet bound to the emitted obligation (`LEAN-STMT-BIND-1`). | `verify --leanstral` on an obligation the SMT path left `asserted` (§5.3.3) |
| `tested` | Not formally proven, but not falsified by property-based testing. Trust is proportional to sample coverage. | `llmll test` reports `pass` and the property body resolves to a singleton head-position contracted callee under the PBT-Lift rule in §4.4.5 (a unique `def` or `def-shell` reachable as an `EApp` operator inside `propBody` whose contract has a `post` clause). Multi-subject properties produce a diagnostic and no lift. A `(trust f :level tested)` declaration assigns no evidence (§4.4.3). |
| `tested-joint` | Below `tested`: the function was tested only jointly with others, by a property that names several subjects (`:subjects [f g]`), so no single function is credited in full. | `llmll test` passes a multi-subject property |
| `asserted` | Enforced as a runtime assertion only. No static or dynamic evidence of correctness beyond the assertion itself. | Default for any contract not yet run through `verify` or `test` |

Every pair is comparable, so no meet drops to `asserted` except through `asserted` itself. `verified` covers `tested` (`evidenceCovers (DLVerified _) _ = True`).

> **`contract-checked` is not a level.** The name denotes no tier, on two independent grounds. First, no producer can match its definition: the sentence "pre ⇒ post is valid, holds for all models of the contract pair" admits two readings, and one is false for any contract that constrains `result` while the other is vacuous. Second, `mkFnRecord` in `ProofArtifact.hs`, the LCF kernel of §5.4, **rejects** a positive tier carrying a `fallback_reason`, and a solver-checked-but-not-body-checked tier would be positive, so no acquisition path can mint such evidence.
>
> **What reads the name.** Two persisted formats accept it on the READ side only, because a fail-closed reader would break existing files: a `.verified.json` sidecar carrying it reads as `asserted` and prints one warning (the surrounding evidence record is kept), and a `proof-artifact.json` record carrying it reads as the non-positive `asserted` tier so it still replays. Nothing writes it. The `(trust f :level contract-checked)` surface is **rejected** at parse time. Design of record: [`docs/design/trust-cc-1-proposal.md`](docs/design/trust-cc-1-proposal.md).

> **A persisted record cannot claim a tier it carries no evidence for.** A `.verified.json` clause whose `display_level` is `verified` or `verified-lean` while its `body_faithful` flag is absent or false is **downgraded to `asserted` on read**, and the downgrade is unconditional: the `verified_hash` attests that nothing the proof read has changed since the record was written (the next note), never that a proof happened, so a hash cannot supply the missing evidence. A record carrying the flag keeps the three staleness cases (absent hash, hash drift, no live definition). The rule holds on both channels a record reaches: the entry file's own sidecar, and an imported module's sidecar, where an unbacked tier could otherwise lift a caller through the callee meet (§4.4.3). A downgrade is not a verification failure; the run continues on the demoted value and re-proves.

> **What a record's key covers.** A record's `verified_hash` covers the function's body; its effective `pre` and `post` (after the compiler adds the facts it derives from the signature: refinement aliases and `bytes[n]` lengths) and its measures; the declarations of the types in its signature; for each contracted function its body calls or passes as a value, that callee's resolved name, parameter types, effective `pre` and `post`, effective return type, measures and type declarations; and any control-tag fact seeded into it (§9.7). A callee's body enters its callers' keys only through its effective return type, when it declares none. A record that claims termination is keyed, in addition, on its recursion group (the members and their measures), so a change to the group demotes the whole record. A specialized copy `f@[T…]` of a generic definition (§5.3.3) is keyed, in addition, on its expanded type arguments; a definition that is not a copy carries no such fragment, so its key is the same as before generics. A change to any of these changes the key, and the record is downgraded on read and re-proved. An imported module's records are checked against that module's own imports and inferred return types, the view they were written with.
>
> **What the checker epoch covers.** Every sidecar carries `checker_soundness_version`, and a binary discards, whole, any sidecar whose stamp is absent or differs from its own. A release must increase the stamp when a recorded verdict may no longer hold and no key moves: a translation corrected because it was unsound, a fact or axiom withdrawn, or a builtin's meaning changed. A release whose only effect is that clauses which did not translate now translate, while every clause that translated before emits the same term, keeps the stamp, and shows that condition with a byte-identical `.fq` sweep over the corpus, or, where only the printing moved, with identical solver SMT logs (`scripts/fq_print_parity.py`; `FQ-ARITH-FLAT-1`). `PAYLOAD-REFINE-GUARD-1` raised the stamp from 12 to 13: a sidecar written before it can record a `verified` that rested on an unguarded payload refinement. `BV-NAME-RESERVE-1` raised it from 13 to 14: a sidecar written before it can record a `verified` that rested on a parameter spelled as an internal verifier binder (§2.2). AoC batch B2a raised it from 14 to 15: a sidecar written before it can record a `verified` for a function over a datatype whose constructor or field names print as one solver symbol (`FQ-CTOR-SYM-COLLIDE-1`), and can lack verdicts that now prove (a call in a dead match arm, a sum parameter matched twice, a match inside one branch). AoC batch B2b raised it from 15 to 16: a sidecar written before it can record a `verified` that rested on an uppercase binder read as a constructor, a catch-all arm binder read as the outer name it shadows, a constructor named `result`, a user sum named like a solver sort, or an unobliged payload of a sum with three or more arms. AoC batch B2c raised it from 16 to 17: a sidecar written before it can record a `verified` for a function that returns a constructor whose payload breaks its declared refinement (`PAYLOAD-RETURN-CHECK-1`). AoC batch B4 raised it from 17 to 18: the `if` translation changed (an `if` in argument position, a `let`-bound `if` of pure parts, an `if` in a `pre` or `post`, a map or bytes parameter as a return leaf, and `string-length`, `list-length` and `string-empty?` guards), so a sidecar written before it records verdicts computed by another translation, among them a fallback where the function is now refuted. AoC batch B5 raised it from 18 to 19: the container length lemmas of §13.12 are a new assumed axiom set, the cone reads a returned result's length (`ABSTRACTION-RESULT-LEN-1`), and a constructor `match` whose arms neither name every constructor nor hold a catch-all no longer verifies, so a sidecar written before it can record a `verified` that rested on an incomplete match (`ENUM-MATCH-EXHAUST-1`), and a fallback where the function is now verified or refuted. AoC soundness batch S1 raised it from 19 to 20: a sidecar written before it can record a `verified` that rested on a local binder, or a JSON `op` node, read as the builtin of that spelling, and can lack the caller obligations that a refined parameter or payload type now adds (`REFINED-PARAM-UNCHECKED-1`). `LAMBDA-BYTES-LEN-1` raised it from 20 to 22: a sidecar written before it can record a `verified` that rested on an untyped lambda parameter carrying a `bytes[n]` of the wrong length into a proved call. `NAME-RESOLVE-1` release 1 raised it from 22 to 23: the verifier reads resolved names instead of spellings, and a sidecar written before it can record a `verified` that rested on a payload refinement compared as text across two functions whose free names are different values (`PAYLOAD-REFL-DEPENDENT`), or on an evidence key shared by two programs whose names differ only in punctuation (`KEY-NAME-QUOTE`). `VERDICT-FIXES-1` raised it from 23 to 24: a sidecar written before it can record a `verified` that rested on a map term moved under a later binder of a name the term reads (`MAP-LET-CAPTURE-1`), or on a parameter named `app` read as the solver's own function (`FQ-RESERVED-NAME-1`). `SOUNDNESS-2` raised it from 24 to 25: a sidecar written before it can record a `verified` for a caller that passes a lambda or a builtin that can stop the program to a user function (`LAMBDA-USER-CALL-1`).
>
> **A failed run keeps no positive record it contradicted.** When `verify` ends in anything but SAFE, the sidecar is rewritten so that no function the run refuted keeps `verified`; when the failure cannot be attributed to functions, no function in the module keeps a positive tier. A refuted verdict is still not persisted as such. When the sidecar cannot be written, the message `sidecar-not-written` names each function whose old positive record is still in the file (§5.3).

> [!NOTE]
> **Epistemic status distinction.** `verified` provides **logical evidence** over the function body: the solver proved the body satisfies the contract for all well-typed inputs, so no counterexample exists within the modelled semantics. `tested` provides **statistical evidence** over a random sample of size N (default 100): the property was not falsified, but may fail on the N+1th input. These are categorically different kinds of evidence and should not be treated as interchangeable trust signals.

> [!NOTE]
> **Design divergence from Liquid Haskell.** LLMLL admits a statistical evidence channel (`tested`) into the trust-report preorder chain. Liquid Haskell (Vazou et al., *Refinement Types for Haskell*, ICFP 2014) has no graded evidence display: its verdict is binary (safe or unsafe), with `assume` as an unchecked escape. The rationale is that AI-agent-emitted code is often outside the QF-LIA fragment that admits liquid-fixpoint discharge, and an empirical channel — explicitly statistical, per the epistemic-status note above — gives the trust report something to surface for that majority. The chain keeps `tested` strictly below the proving tops, so a reader never mistakes statistical evidence for logical evidence: a function whose only evidence is `tested` never displays `verified`, and a `verified` caller is floored to `tested` by the meet over its transitive callees (§4.4.4, `NC-024`).

The display level is recorded per-clause in an `EvidenceRecord` that also carries a `body-faithful` flag and an optional `:source` provenance annotation. Display levels are stored per-function in the module's exported metadata (see §8 — `ModuleEnv` extensions).

> The `verified` level carries a prover tag (e.g., `verified (liquid-fixpoint)`). This tag appears in `.verified.json` sidecars and `--trust-report` output but does not affect the surface grammar. The `(trust ...)` declaration accepts three keywords: `verified`, `tested`, `asserted`. The keyword `contract-checked` is **rejected** at parse time (see above). Body-faithfulness is what a `verified` post rests on; a function whose body the emitter refused stays `asserted` and carries the `body_fallback` marker (§4.4.4).

> **`refuted` — an orthogonal trust status.** A body-faithful function whose body VC the solver reports UNSAFE is reported as `refuted`, distinct from `asserted`: the VC is not valid, which is a counterexample to the VC under the assumed callee contracts and not necessarily to the program. The disproof is **modular**: the postcondition does not follow from the body and the callee contracts the verifier assumes, which are not the callee bodies. A correct program can be `refuted` when a callee's `post` is weaker than its body. A function is reported `refuted` only when every hypothesis that a failing check depends on is the authored one. The cited site may follow an earlier failing check on the same input: the counterexample then shows a real defect, and a run meets the earlier one first. A failing check of a refuted function that depends on a value the verifier knows only in part (§5.3.4) is not cited: `verify` prints it as a warning, `… may fail: the counterexample uses a value the verifier knows only in part (<construct>), so no run may reach it`, with the diagnostic kind `lh-may-fail` (`CALL-RESULT-MARK-1`). An UNSAFE answer whose every failing constraint holds two or more call results of one callee is not `refuted`; the function falls back with cause `abstraction-unsafe` (§5.3.4). When a failing constraint holds the result of a call whose callee `post` the verifier did not assume in full, the function falls back with cause `callee-post-unassumed` (§5.3.4). `refuted` is **not** a `DisplayLevel` element. The chain (`DLVerified ≡ DLVerifiedLean > DLTested > DLTestedJoint > DLAsserted`) ranks *strength of positive evidence*; refutation is *negative* evidence (a counterexample to the VC), off that axis — modelling it as a ⊥ below `DLAsserted` would conflate the evidence-strength axis with the polarity axis and force changes to `evidenceMeet` / `evidenceCovers`. It is instead an orthogonal marker beside the display level, following the `erBodyFaithful` / `erOverflowTainted` precedent, leaving the chain and the meet untouched. `refuted` is a **verify-time status, not persisted evidence**: a refuted function writes no `.verified.json` entry, so a `llmll trust-report` render shows the function as `asserted` (an explicit "not verified"), with the stronger refuted information available only when the solver runs. It surfaces in `--trust-report` as a per-entry `refuted` flag and a top-level `refuted_fns` list, and in the obligation report as a `refuted` obligation carrying the solver counterexample's JSON pointer. A caller of a refuted callee is flagged `depends-on-refuted` via the epistemic-drift channel (§5.3.5) at the strongest severity — its assume-guarantee proof rests on a postcondition not established.

> **`ill-defined` — a second orthogonal status.** A function whose `pre` or `post` holds a `map-get`, `bytes-get`, `bytes-set`, or `/` or `mod` by a variable divisor that the solver cannot prove defined where the program evaluates it, with only authored hypotheses, is reported `ill-defined` (§5.3.4). `refuted` means the clause is false in a reachable state; `ill-defined` means the program cannot evaluate the clause in a reachable state. Like `refuted`, it is not a `DisplayLevel` element and is not persisted: the function writes no `verified` record and shows as `asserted`. It surfaces in `--trust-report` as a per-entry `ill_defined` flag, in `verify --json` as the `ill_defined` list, and as the diagnostic kind `clause-ill-defined`. A caller assumes an `ill-defined` post as it assumes an `asserted` one, and the post is never stripped.

#### 4.4.2 Runtime Assertion Modes

The `--contracts` flag controls which runtime assertions are compiled into the output. It applies to every module in the build's import closure: an imported function's contracts are asserted by the same rule as the entry module's, with one exception today: `unproven` strips verified posts in imported modules only, and the entry module keeps its `post` checks (`CONTRACTS-ENTRY-STRIP-1`).

| Mode | Assertions included | Default for |
|------|---------------------|-------------|
| `--contracts=full` | All contracts (verified + tested + asserted) | `llmll build`, `llmll build-json`; `llmll run` always uses it |
| `--contracts=unproven` | Only non-verified contracts; `verified` body-faithful postconditions of imported modules are stripped (entry module: `CONTRACTS-ENTRY-STRIP-1`) | Opt-in only; requires explicit flag |
| `--contracts=none` | No `post` assertions; every `pre` check is still emitted (`CONTRACTS-NONE-1`) | Opt-in only; requires explicit flag |

`llmll build` defaults to `--contracts=full` whether or not a cached verify result exists. A violated assertion stops the built program with exit code 1, except inside a regex builtin or an awaited task (`PRE-FAIL-EXIT-1`); a violated `post` prints `Postcondition violated in <name>`, naming the function, imported or not. A partial operation that a `pre` or `post` check evaluates outside its precondition (`map-get`, `bytes-get`, `bytes-set`, `unwrap`, `/`, `mod`, `%`, the five bit operations, `string-code-at`, `string-from-code`) is a violation of that clause: the program stops with `Precondition of <name> is undefined: <op> <reason>` or `Postcondition of <name> is undefined: <op> <reason>`, exit 1, and not with the builtin's own error or a `divide by zero` exception. A call to a user function inside the clause is not rewritten; the callee's own `pre` check names the callee. Bodies are unchanged. The `--contracts` flag applies to Haskell code generation regardless of `--emit-only`.

> [!IMPORTANT]
> **Invariant:** Stripping a `verified` contract must not change observable behavior for any well-typed program. This invariant depends on `.fq` emitter faithfulness — see the [faithfulness invariant in FixpointEmit.hs](compiler/src/LLMLL/FixpointEmit.hs) and the [design spec for this invariant](docs/archive/shipped-design-specs/body-vc-0-spec.md).

#### 4.4.3 Trust-Level Propagation

When module B imports module A and calls a function whose contract is `tested` or `asserted`, the compiler emits a **downstream trust warning**:

```
Function foo.bar.withdraw has an unproven contract (level: asserted). Your module inherits this trust gap. Silence with: (trust foo.bar.withdraw :level asserted)
```

The downstream module can acknowledge the gap explicitly:

<!-- ci:roundtrip -->
```lisp
(trust foo.bar.withdraw :level asserted)
(trust auth.verify-token :level tested)
```

This silences the warning while the function's checked evidence is at least the declared level, and makes the trust decision visible in source. The declared level states the evidence the caller accepted, so it is a floor: stronger evidence than declared is silent, and evidence that falls below it (a `tested` record demoted to `asserted` after the function's body changed, §4.4.4) re-warns and names both levels, `Your (trust foo.bar.withdraw :level tested) declares tested, which this evidence no longer meets.` `:level verified` is rejected: a solver-backed clause has no trust gap, so the declaration would acknowledge nothing. `tested-joint` evidence has no surface level; accepting it means declaring `asserted`. A declaration never assigns evidence; it changes no tier on the trust report (`TRUST-LEVEL-FLOOR-1`). An agent auditing module B can enumerate all `(trust ...)` declarations to see which unproven contracts it depends on.

`(trust ...)` declarations are per-function, allow multiple declarations per module, and are collected regardless of position (the parser enforces no ordering relative to `def`/`def-shell` — the same as `import`). Duplicate declarations for the same function are idempotent (not an error).

When the sidecar `.verified.json` file is missing for an imported module, all contracts default to `asserted`.

#### 4.4.4 Trust Report (`--trust-report`)

`llmll verify --trust-report` prints a per-function trust summary after verification. For each function with contracts, the report shows:

- The function's own verification level (verified/tested/asserted) for pre and post clauses
- Which cross-module functions it calls and their verification levels
- **Epistemic drift warnings:** when a `verified` conclusion depends transitively on an `asserted` or `tested` assumption upstream

`--trust-report` runs the emitter and the solver as plain `verify` does, so the report marks `refuted` functions and the exit status follows the exit law below.

**The `verify` exit law.** A flag never turns a failing run into a passing one. If plain `llmll verify` exits non-zero on a file, the same run with any flag exits with the same code. If plain `verify` exits 0, the flagged run may add only these codes:

| Flags | May add |
|---|---|
| Reporting: `--trust-report`, `--spec-coverage`, `--cdp`, `--weakness-check`, `--obligations`, `--obligation-report`, `--proof-artifact`, `--fq-out`, `--strict-verify`, `--determinacy` | exit 4 |
| Prover: `--leanstral`, `--leanstral-mock`, `--leanstral-cmd`, `--leanstral-timeout`, `--leanstral-model`, `--leanstral-lean-project` | exit 4 |
| Gate: `--strict-verified-core` | exit 1 or exit 4 |

Exit 4 refuses a report because a saved `.verified.json` record contradicts this run; the refusal goes to stderr. Plain `verify` exits 3 when the solver is absent, so a flagged run exits 3 as well. Plain `verify` exits 5 when the solver was stopped at a resource limit, and a flagged run exits 5 as well.

**What the solver reads.** Each solve that yields a verdict (`verify`, `--weakness-check`, `--cdp`, `patch`, `replay-artifact`) writes its constraints to a private temporary file, and liquid-fixpoint reads only that file. A Safe or Unsafe answer counts only when the solver reports checking exactly the number of constraints that were emitted; otherwise the run has no verdict ("liquid-fixpoint checked N of M emitted constraints; no verdict"), exit 1, `solver_verdict: "error"`. `--fq-out <path>`, and the default `$TMPDIR/llmll-<base>-<tag>.fq` without it (`/tmp` when `TMPDIR` is unset or empty; `llmll run` builds under `$TMPDIR/llmll-run-<base>-<tag>` by the same rule), receive a copy in the solver's qualifier form that nothing reads back. A copy that cannot be written prints `⚠️  .fq not written to <path>: <error>` (on stderr under `--json`) and does not change the exit code.

**Solver limits.** Every solver run has a memory limit and a time limit. `llmll` starts liquid-fixpoint in its own process group and measures the memory of the whole group, z3 included, about twice a second. When the group uses more than `--solver-mem-mb` megabytes (default 2048), or runs longer than `--time-limit` seconds (default 120), `llmll` stops the whole group. A value of 0 turns that limit off. The two flags are global, so they go before the command: `llmll --solver-mem-mb 4096 verify program.llmll`. A stopped run has no verdict: nothing is proved and nothing is refuted. `verify` exits 5, prints `STOPPED AT RESOURCE LIMIT -- NOTHING WAS PROVEN` with the limit and the peak memory, and does not write or change `.verified.json`: an existing sidecar stays as it was. `--cdp`, `--weakness-check`, `diverge-report`, `patch` and the `refine` reuse check read a stopped run as no answer: a mutant is not validated, no weakness is reported, a fill is `unavailable`, a patch is not applied, and no reuse is suggested. One solver run covers a whole file, so a stop applies to every function in it. A proof artifact records the limits under `resource_limits`, and `replay-artifact` runs under the recorded limits. `llmll` also stops every live solver group when it gets SIGINT or SIGTERM, so no solver outlives an interrupted run.

**`--json`: one document.** Under `--json`, `llmll verify` prints exactly one JSON document on stdout for every combination of flags, once the file type-checks; a file that fails to parse or type-check gets the diagnostics output instead. The document is the verdict object, and its first four keys state the outcome and the versions it composes:

- `verify_json_version`: the version of the document's own shape (`1.7.0`). `1.1.0` added the optional keys `ill_defined` and `welldef_unproved` (§5.3.4). `1.2.0` added no key: `abstraction_fallback` may map to `abstraction:nonlinear:*`, and `welldef_unproved` to `welldef:abstraction:nonlinear:*` (§5.3.4). `1.3.0` added no key: a `diagnostics` item may carry the kind `lh-may-fail`, a warning for a failing check of a refuted function that depends on a value the verifier knows only in part (§4.4.1). `1.4.0` added `call_pre_unchecked` to a SAFE verdict, and `all_proved` is false when it is non-empty (§5.3). `1.5.0` added `generic_unverified` to a SAFE verdict, with the same effect on `all_proved` (§5.3), the `strict_errors` cause `generic_uninstantiated`, and the `abstraction_fallback` value `payload-fact:<name>` (§5.3.4). `1.6.0` added the optional count `spec_coverage.summary.generic_unverified` (§5.3.2), and widened `generic_unverified` and the cause `generic_uninstantiated` to every generic that owes a check and is not read at every type it is used at (§5.3). `1.7.0` added no key: a `diagnostics` item may carry the kind `sidecar-not-written`, an error. The `.verified.json` file could not be written, so an import or a later report reads the earlier file, or none. `verify` prints its verdict first and exits 1, also when the proof succeeded; with `--json`, `solver_verdict` and `all_proved` keep the verdict and `success` is false. `llmll test` prints its results and the same message, and exits 1.
- `exit_code`: the status the process returns.
- `solver_verdict`: `safe`, `refuted`, `error`, `resource-limit`, or `not-run`. `not-run` marks the two exits that come before the solver: the pre-solver `--strict-verified-core` refusal, and solver absent (exit 3). `resource-limit` marks a solver run stopped at a limit (exit 5). The value is the effective verdict after the abstraction rule (§5.3.4): a run whose only UNSAFE constraints are reclassified reports `safe`. A run whose only hard marker is `ill-defined` reports `refuted`; the `ill_defined` key names the functions.
- `composed`: `trust_report_version`, `schema_version`, and `obligation_report_schema_version` when the obligation report is present, each computed from the emitter.

The verdict keys follow. Each requested report nests under a fixed key, present only when the report was computed: `trust_report`, `spec_coverage`, `weakness`, `obligation_suggestions`, `obligation_report`, `strict_errors` (the `--strict-verified-core` refusal). `abstraction_fallback` maps each function the abstraction rule moved to the fallback outcome to `abstraction:app:<callee>`, to `abstraction:nonlinear:*` for the product rule, or to `payload-fact:<name>` for a payload refinement that is not assumed (§5.3.4); it is present only when non-empty. `resource_limit` is present only when `solver_verdict` is `resource-limit`: `kind` (`memory` or `time`), `limit_mb` and `limit_s` (null for a limit that is off), `peak_mb`, and `elapsed_s`. The shape is published as [`docs/llmll-verify.schema.json`](docs/llmll-verify.schema.json); the nested `trust_report` refers to [`docs/llmll-trust-report.schema.json`](docs/llmll-trust-report.schema.json).

**`llmll trust-report <file>`: the saved evidence without the solver.** It renders the trust report from `.verified.json` through the evidence-key checks that every sidecar read applies (the persisted-record note in §4.4.1; for `tested` records, the `pbt_witnesses` paragraph below). It runs no emitter, no solver and no prover, writes no sidecar, and exits 1 when the file fails the type check and 0 otherwise. It cannot show `refuted`, and its text output ends with a note that the report is sidecar-only. It lists the records the evidence-key checks discarded, as `records discarded (key mismatch): N (names)` in text and as `discarded_records` in JSON (present only when non-empty), so a reader can tell "no record" from "a record that no longer matches the source". `llmll spec-coverage <file>` is the same render for the coverage report (§5.3.2).

```bash
stack exec llmll -- verify program.llmll --trust-report
# Trust Report
# ────────────────────────────────────────────────────────────
#   withdraw:
#     pre: asserted  |  post: verified (liquid-fixpoint)
#     ↳ calls safe-subtract (pre: asserted, post: verified (liquid-fixpoint))
```

Use `--trust-report --json` for machine-readable JSON output suitable for CI or downstream tooling. The report nests under `.trust_report` in the `verify` document; `llmll trust-report --json` prints the report alone, unwrapped. The report carries a `trust_report_version` field plus a fixed-arity `tier_profile` aggregate `{verified, proved, contract_checked, tested, tested_joint, asserted, no_contract}` over per-function effective tier classifications, intended for downstream tooling that needs a fixed-arity summary without scalarizing the chain. `contract_checked` is a **structural zero**, since no level produces it: the key stays because it is listed in the schema's `required` array for both `TrustSummary` and `TierProfile`, so removing it would make every emitted report fail the published schema. The human-readable summary does not print it; see [`docs/llmll-trust-report.schema.json`](docs/llmll-trust-report.schema.json) for the full shape. A function entry may also carry an additive `assumed_facts` array, one row per control-tag fact its verdict rests on (`tag`, `builtin`, `arm`, `predicate`, `category`, `premise`; §9.7), absent outside a requesting module; the text render prints each row as an `≈ assumes` line.

**`termination_unverified` — the partiality marker.** Every function in a recursive call-graph cycle (a cyclic SCC over the whole-program call graph, entry plus cached modules) carries a per-entry `termination_unverified: true` flag, and the report gains a top-level `partial_fns` list of these names. The graph is module-qualified, the same one `termination_assumed_fns` reads: a cached member is named `m.f`, two modules' same-named functions are two nodes, and a function used as a value (`(list-fold xs acc g)`) is an edge unless a binder in scope shadows its name, and a call whose head is a parameter or local binder is not an edge. **The same scoping holds in the verifier, the test evaluator and strict-core admission, as it does in codegen:** in a body, a call head resolves to the innermost parameter, `let`, `match`, lambda or `do` binder of that name, and to a top-level or opened function only when no such binder is in scope. A call through a binder is therefore never verified against, evaluated as, or admitted on the evidence of a top-level function of the same name; a `def` that calls a parameter is a `core-membership-violation` that names the binder (§5.3.3). Like `refuted` / `overflow_tainted`, it is an **orthogonal informational marker**, not a `DisplayLevel` element: it is **derived at report-build time** from the call graph — never persisted to the sidecar — so it is present even on a `llmll trust-report` render (unlike `refuted_fns`, which is verify-time only). It does not feed `evidenceMeet`, the effective level, `refutedClosure`, or strict-core admission; a recursive `def-shell` keeps whatever tier its body VC earned (typically `verified` post at partial correctness) and simply carries the flag. It marks that termination is unverified for the cycle, per the §4.2 partial-correctness caveat; strict descent under a discharging `(decreases …)` clause (§4.2) discharges it, unless a `bytes-tabulate` generator closes the cycle (§13.12). An imported member's discharge is read from its module's sidecar after the staleness gate, as `termination_assumed_fns` reads it: a member whose record has a positive post level and `termination_verified` is not listed, and one whose module was never verified, or changed after its sidecar was written, is. `termination_unverified` arrived at `trust_report_version` `1.5.0`; the module-qualified graph and the function-value edge arrived at `1.8.0`.

**`termination_assumed`: the callers of an undischarged cycle.** `partial_fns` lists cycle members only, and a function that calls a cycle is proved at partial correctness too. The report therefore also carries a top-level `termination_assumed_fns` list of `{name, via}` objects and a per-entry `termination_assumed: true` flag (only-on-true): every contracted function that reaches an undischarged cycle over the whole-program call graph (entry plus cached modules, names module-qualified), including the cycle members (each its own `via`) and callers in other modules. The text report lists the callers under "Proved only if a called function terminates". Like `termination_unverified` it is an informational marker and does not feed `evidenceMeet`, the effective level, or strict-core admission. It is the same set the `verify` headline names (§5.3). `termination_assumed_fns` arrived at `trust_report_version` `1.7.0`.

**`unbounded_entry_loop`: the `cli` harness loop.** A program whose `def-main` is `:mode cli` runs until `:done?` holds, and nothing checks that it does (§9.5). Its report carries the top-level `unbounded_entry_loop: true` (only-on-true), and the text report prints `Entry loop: :mode cli runs until :done? holds; its termination is not checked (unbounded_entry_loop).` under its heading. It is not a `partial_fns` entry: that list names call-graph cycle members and `termination_assumed_fns` derives its callers from it, while the `cli` loop lives in the harness. Like `termination_unverified` it is derived at report-build time, never persisted, and does not feed `evidenceMeet`, the effective level or strict-core admission. The same report lists the three EFFECT-RESP harness assumptions under `harness_assumptions` with the prefix `cli harness`, because the `cli` harness delivers responses as the console harness does. `unbounded_entry_loop` arrived at `trust_report_version` `1.9.0`.

**`ffi_assumptions`: Hackage functions a verdict rests on.** An entry whose function calls a `haskell.*` interface entry, directly or through callees in any module, lists `{origin, package, export}` rows under `ffi_assumptions` (omitted when empty); the text report prints each as `≈ assumes` or `≈ inherits … via <origin>`. It does not change the trust level. §7 states the rule.

**`post_exact`: whether a verified post fixes its result.** `verify --trust-report --determinacy` (or `--strict-verify --determinacy`) also checks, for each function of the verified module that is body-faithful, not refuted and `verified` at its effective level, the determinacy VC `pre ∧ post[r1] ∧ post[r2] ⟹ r1 = r2`, with the same product and division facts as its body VC. The VCs are solved in a second `.fq`, apart from the main one, and only when the main run answered over every constraint. Each such entry carries `post_exact`: `true` iff the VC is proved, `false` when it is not, when the run gave no answer, or when the result is not `int` or `bool`. An entry whose effective level is below `verified` has no key. The text report ends with `determinacy: N of M verified posts exact`. Nothing checks that the `pre` is satisfiable, so a function whose `pre` admits no input reads `true`. Like `body_fallback` it is informational: it feeds no tier, exit code, sidecar or proof artifact, and it is never persisted. Without `--trust-report` the flag is a usage error (`ERROR: --determinacy needs --trust-report`, exit 2). `post_exact` arrived at `trust_report_version` `1.13.0` (`IMAGE-LIB-1`); the image library [llmll-raster](https://github.com/machunter/llmll-raster) uses it to classify a function as `covered`.

**`body_fallback` — the body-refusal marker.** A function whose body the emitter refused carries a per-entry `body_fallback` object with two fields: `cause`, one value of the closed `fallback_reason` vocabulary, and `constructs`, a closed label set naming what refused the body. In the text report it sits on the post line, as `post: asserted   [body_fallback: body-outside-fragment; match-wildcard-payload]`. It exists because `asserted` alone merges two different states: *`verify` ran and the emitter refused this body* and *nothing ever examined this function*. The chain has no element for the first state, so the marker reports it.

Like `refuted` / `termination_unverified` it is an **orthogonal informational marker**, not a `DisplayLevel` element: it never feeds `evidenceMeet`, the effective level, `refutedClosure` or strict-core admission, and it is never persisted to the sidecar. Two properties need stating because they are easy to assume wrongly.

- **It is LOCAL, not transitive.** A caller of a fallback function does not carry it. That caller is already floored through the tier by the meet over its transitive callees (`NC-024`), so the marker owes it nothing; and body-faithfulness is a property of *one body*, unlike termination, which is a property of a whole cycle and is therefore marked on every member (`NC-034`).
- **It appears only where the emitter ran in the same invocation.** `llmll verify --trust-report`, `--strict-verify` and `--proof-artifact` show it; `llmll trust-report` runs no emitter and shows **no** marker. Its absence is therefore never a claim of proof. It is also **suppressed** for the causes `no-post` and `unfilled-hole`, because neither lost a proof goal: one has no postcondition to prove, the other has a scaffold body with nothing written to prove. The `llmll trust-report` render states this in its own output: it prints that the report is sidecar-only and was not validated against a run of the VC emitter.

`body_fallback` arrived at `trust_report_version` `1.6.0` as an additive key.

**`open_spec_rows` — what is specified and not enforced.** The report carries a top-level `open_spec_rows` array naming the open `[SPEC]` roadmap rows whose surface *this program writes*, each with the row tag, the surface, and what is not enforced. In the text report it prints as a `Specified but not enforced` section. Today one row qualifies: a program that writes a `capability` clause on an import is told that the clause records the intended verb and target and is **not** enforced (`CAP-1-REAL`, `NC-031`), so the checked property is namespace declaration rather than least authority.

The mapping source is the `row`-disposition claims in `scripts/norm-claims/registry.json`, which is already where the project records "this normative sentence is answered by an open roadmap row rather than by a fixture". Like `termination_unverified` it is **derived from the live source**, so it is present on every report path including `llmll trust-report`, and one line is emitted per row rather than per occurrence of the surface. It is disclosure only: it changes no tier, feeds no meet and gates no admission. Additive key at `trust_report_version` `1.6.0`.

**`unvouched_cdp_meet` — the decomposition-trust meet.** Under `--cdp`, each function's `discriminative_axis` carries `unvouched_cdp_meet`: the meet (weakest) of contract-discriminative-power scores over the function's *unvouched* transitive-callee subtree (subtree contracts with a present `pre`/`post` clause lacking a `:source` anchor), scoring the quality of an invented `refine` decomposition — a cascade with one hollow invented sub-contract reads weak even when every node is `verified`. It is two-axis: a `quality_meet` (`hollow ⊏ scored ⊏ strong`, `null` when no member is measured, kept distinct from hollow) plus a `coverage` object exposing the measured/unmeasured split and the `:source`-anchored members excluded from the meet (`excluded_fns`, so a forged `:source` exclusion of a hollow spawn is visible). A contract-only cyclic-SCC member sets `floored_by_cycle` without collapsing the quality meet. Like `refuted` / `termination_unverified` it is an **orthogonal report-only marker**: it does not feed `evidenceMeet`, the effective level, or strict-core admission. A cooperative-author diagnostic — adversarial `:source`-forgery is caught by differential-implementation checking, not by this signal. `unvouched_cdp_meet` is an additive `discriminative_axis` field: it grew within the `trust_report_version` 1.x major without a bump, and first emits under `1.5.0`.

**Tier-profile pre/post split.** The trust-report JSON carries two top-level fields parallel to `tier_profile`: `tier_profile_pre` and `tier_profile_post`. Each classifies functions by their per-clause effective level (the clause's own evidence record meeting the transitive-callee effective level), rather than by the per-function meet of pre and post. A function with `pre = asserted` and `post = tested n` increments `tier_profile_pre.asserted` and `tier_profile_post.tested`, where the scalar `tier_profile.asserted` collapses both clauses via the meet at §4.4.1. Downstream tooling that needs the post-side empirical signal (the repair-loop harness's `Cred(R)` predicate is the canonical consumer) reads `tier_profile_post`.

**Sidecar invariant change.** The `.verified.json` sidecar for a source file `S` may carry entries keyed by **qualified imported names** (e.g., `lib.f`) when a `(check ...)` block in `S` lifted the contract of an imported function `f` from module `lib`. This extends the prior invariant that sidecars were keyed by locally-defined names only. Downstream consumers must accept qualified keys; the trust-report's `collectAllContractStatus` build path already merges by qualified name across the module cache (in `TrustReport.hs`), so the change is read-side compatible. The sidecar-write target for a PBT-lifted entry is the source file's sidecar (where the `(check)` lives), not the imported module's sidecar.

**`pbt_witnesses` provenance and staleness.** Each PBT-derived `tested` evidence record in `.verified.json` carries a `pbt_witnesses` list of `[{hash, description}]` entries, where `hash` is `sha256:` + 64 hex chars over a canonical s-expression serialization of `propBody`. On read, `buildTrustReport` validates each record's witnesses against the set of live property-body hashes (entry module + every cached imported module); records whose witness list is non-empty and disjoint from the live set are downgraded to `asserted` with a per-clause diagnostic in `--trust-report`. A record read through an import is checked against the properties of the module that owns it alone, by every command that reads it: a copy of the property in the importer does not keep it, and the diagnostic names the record as `module.function` (`XMOD-PBT-STALE-1`). The hash also folds the generator's identity, which also names the test evaluator's semantics (`gen6` since `NAME-RESOLVE-1`, which prints the types and holes in a hash with the canonical printer, so every hash that prints a type moved once; `gen5` was `PBT-CALLEE-PRE-1`'s, which decides a callee `pre` at each user call; `gen4` was `BYTES-UNSIZED-1`'s, which draws exactly `n` bytes for a `bytes[n]` binding and evaluates the byte operations of §13.12, and which also changes each property's default seed; `gen3` was `INT-INDEX-WRAP-1`'s, which changed how an index outside `Int64` evaluates; `gen2` was `PBT-GEN-NEG-1`'s signed, refinement-respecting generator), so a record earned under an earlier generator is downgraded once to `asserted` until `llmll test` runs again; `verified` records are unaffected. Editing a property body invalidates the cached `tested` evidence (next `llmll test` re-lifts with fresh hashes); deleting the property removes the lift entirely. The hash covers the property's body only: a change to the type of a `for-all` binder, to a refinement that the type names, to a helper that the property calls or to `:subject` does not invalidate the record, and neither does a later `llmll test` in which the property fails (open: `PBT-WITNESS-SCOPE-1`). Each witness also carries `subject_key`, the evidence key of the tested function when `llmll test` ran. A `tested` or `tested-joint` record is valid only when a witness is live **and** its `subject_key` equals the tested function's live evidence key; an imported subject such as `lib.f` is checked against the key in its defining module. Editing the tested function's body therefore demotes the record to `asserted`, and the record is listed in `discarded_records`. A record with no `subject_key`, as every record written before `checker_soundness_version` `3` is, fails the check and renders `asserted` until `llmll test` runs again. A SAFE `verify` keeps each valid `tested` record in the `.verified.json` it writes; this run's solver records take precedence where both exist. This composes with the existing `ctVerifiedHash` staleness guard for imported-sidecar drift.

The report walks the full module cache (entry-point module plus all imported modules) and computes the transitive trust closure. An agent auditing a module can use the trust report to identify all points where the formal verification chain breaks down.

#### 4.4.5 PBT-Derived Trust Evidence

The `tested` display level is assigned to a function's post clause by a passing `(check ...)` block under the lift rule below. A `(trust f :level tested)` declaration does not assign it (§4.4.3). The lift rule, formalised:

```
              (SCheck p) ∈ Σ
              status(p) = PBTPassed
              evaluatedSamples(p) = n
              HEAD-contracted(propBody p, Σ) = {f}     (singleton)
              f ∈ contractedNames(Σ ∪ importedExposed(Σ))
              contractPost(f) = Just _
              body(f) ∉ { EHole(HDelegate _), EHole(HDelegateAsync _) }
              hash(propBody p) = h
            ─────────────────────────────────────────────────────       (PBT-Lift)
            csPost(f) ⊑  DLTested n   with  pbt_witnesses ∋ {h, desc(p)}
```

where `contractedNames(Σ)` is the set of names bound by any contracted statement form in `Σ`: `SDefLogic`, `SLetrec`, `SDef`, and `SDefShell`. This matches the `contractByName` union in `PBT.hs`. `⊑` denotes order-respecting monotonic upgrade: the lift applies only when `csPost.erDisplayLevel` is currently `DLAsserted`. Pre-existing `DLTested`, `DLTestedJoint`, `DLVerified` or `DLVerifiedLean` entries are preserved by the `evidenceCovers` rule at §4.4.1.

**Side conditions.**

1. **Subject scoping.** `f` may be a name local to the source file, a name imported via `(open path …)`, or a name the file writes qualified (`lib.f`) through `(import lib)`, resolved through the assembled test statement list (`compiler/src/LLMLL/PBT.hs` `assembleTestStatements`). The unexported helpers an imported definition calls are evaluated with it. Imported subjects are keyed in the local sidecar under their qualified name `lib.f` per the sidecar invariant at §4.4.4.
2. **Multi-subject suppression (default path).** Properties whose head-position set contains two or more contracted callees, *without* explicit `:subject` / `:subjects` metadata, do not lift any of them; the property is reported as an informational diagnostic from `llmll test` ("property covers multiple contracted callees; no trust evidence recorded"). The explicit-attribution route is `:subject` / `:subjects` metadata; see the **Annotated-subject branch** below.
3. **Skip and fail suppress the lift.** `PBTSkipped` (static-evaluator bottoms, QuickCheck-discard saturation) contributes zero evidence per §5.1's outcome table. A property that reaches a Tier 1 FFI call is always skipped, because the test evaluator cannot run Haskell code; the skip names the export (§5.1, §7). `PBTFailed` runs are surfaced as user-facing diagnostics but record no `pbt_witnesses` and do not retract any prior `DLTested` evidence.
4. **`PBTError` is treated as `PBTSkipped` for write-back.** Exceptions during QuickCheck propagate as user-facing diagnostics; the trust-report channel ignores them.
5. **Interface laws do not lift contracted-callee posts.** Properties extracted from `def-interface :laws` are parametric over implementations, not concrete evidence for contracted callees (`def` or `def-shell` form) invoked in the law body; they live on a distinct trust channel.
6. **Lift targets `csPost` only.** Preconditions are caller-side obligations whose evidence channel is the call-site VC at §5.3.4. Lifting `csPre` from PBT would conflate two evidence channels and produce false trust; the lift rule above is therefore strictly asymmetric.
7. **Delegation-body suppression.** When `body(f) ∈ { EHole(HDelegate _), EHole(HDelegateAsync _) }`, the lift is suppressed unconditionally regardless of whether the pre clause is evaluable by the static evaluator. `processRun` in `PBT.hs` returns `(Map.empty, [d])` with an informational diagnostic; `csPost(f)` remains at its current display level (typically `DLAsserted`). The rationale: `evalExprStaticWith` on `EHole(HDelegate _)` cannot execute the function body — it observes only the `on-failure` fallback path if present, or bottoms otherwise. Any `PBTPassed` result on an evaluable pre clause reflects the property's pre-condition exercise only; it carries no evidence about the actual postcondition. The grammar distinction (`def` vs. `def-shell`) is irrelevant pre-resolution. In PBT-Lift-Annotated, suppression is per-subject: `fᵢ` with a delegation body is excluded from the conclusion range; other subjects in the `:subjects` list still lift. See `delegateBodies` in `PBT.hs`; §5.3.5.

**Precondition-guarded samples.** A precondition is decided on the argument values at each call: the `pre` of a user function, and the precondition of a partial builtin (`map-get`, `bytes-get`, `bytes-set`, `bytes-make`, `bytes-tabulate`, `bytes-slice`, `string-code-at`, `string-from-code`, `/`, `mod`, the `bit-*` operations, `unwrap` on `Error`; §13.12). The *property frame* of a `check` block is the set of calls written in its `for-all` body, including the body of a lambda written there. A precondition that is false at a call in the property frame *discards* the sample, exactly as a `==>`-guarded QuickCheck case does: the sample counts toward neither the pass count nor a falsification, and the skip reason names the callee. A precondition that is false at a call inside the body of a function `g` *fails* the property, blamed on `g` with the sample as counterexample, because the built program stops there (§4.4.2). A precondition that does not reduce, or that halts while it is evaluated, discards the sample and is never assumed true; so does a `bytes-set` or `bytes-get` whose base length the evaluator cannot determine. `and`, `or` and `=>` short-circuit, so a call that a guard excludes is not evaluated. `tested` evidence therefore quantifies over the samples inside every property-frame precondition, consistent with the epistemic-status note at §4.4.4.

**Multi-property accumulation.** When multiple `(check ...)` blocks lift the same `f` (each singleton on `f`, each `PBTPassed`):

```
n_total(f)       = max  { evaluatedSamples(p) | p covers f, status(p) = PBTPassed }
pbt_witnesses(f) =   ⋃  {     hash(p), desc(p) | p covers f, status(p) = PBTPassed }
```

`max` is the **within-channel join**: independent passing properties each constitute a witness; the strongest single witness dominates. This is distinct from `evidenceMeet` at §4.4.1, which uses `min` on `(DLTested, DLTested)` pairs by design — that operation is the GLB across pre/post of a single function, not the join across independent properties on the same clause.

The compiler implementation, including the within-channel join and the sidecar staleness mechanic, lives at `compiler/src/LLMLL/PBT.hs` (`pbtTrustWriteback`, `mergePbtWriteback`, `canonicalPropBodyHash`).

**Annotated-subject branch.** When a `(check ...)` block carries explicit subject metadata — sexp `(check "d" :subject f (for-all …))` (singleton sugar) or `(check "d" :subjects [f₁ … fₖ] (for-all …))` (joint form), JSON-AST `CheckDecl.subjects: [...]` — the head-position scan is bypassed entirely and the lift rule fires per declared subject:

```
              (SCheck p) ∈ Σ
              status(p) = PBTPassed
              evaluatedSamples(p) = n
              subjects(p) = [f₁ … fₖ]                  (non-empty)
              fᵢ ∈ contractedNames(Σ ∪ importedExposed(Σ))              for each i
              contractPost(fᵢ) = Just _                                  for each i in lifted
              body(fᵢ) ∉ { EHole(HDelegate _), EHole(HDelegateAsync _) } for each i in lifted
              hash(propBody p) = h
            ──────────────────────────────────────────────────────  (PBT-Lift-Annotated)
            csPost(fᵢ) ⊑  DLTested n     with shared pbt_witnesses ∋ {h, desc(p)}
                          for each fᵢ with contractPost(fᵢ) = Just _
                              and body(fᵢ) ∉ { EHole(HDelegate _), EHole(HDelegateAsync _) }
```

Subjects declared in `:subjects` but lacking a `post` clause are skipped with an informational diagnostic (the S3 case from `processRun`); the remaining annotated subjects still lift. Duplicate names are deduped (`:subjects [f f]` produces one record per `f`). Empty `:subjects []` is rejected at parse time (S6). The shared `pbt_witnesses` hash across all per-subject records of one property is the canonical-body-hash invariant from the PBT-Lift rule above; consumers can detect joint provenance by inspection of the shared hash. Cross-module subjects key under their qualified path via the existing `qualMap` (the S8 case), preserving the §4.4.4 sidecar invariant.

The annotated branch is the language's explicit-attribution route for **metamorphic-relation properties** (Hughes 2020 *How to Specify It! A Guide to Specifying Properties*, §3 — a single property over a structural relation across multiple callees, where joint evidence is the agent's intent). LLMLL does not adopt `eqc_statem`-style command sequences ("state-machine properties" in the QuickCheck literature); `:subjects` is per-property explicit attribution at a single point, not a state machine.

**Pacheco-Lahiri-Ernst overallocation discipline.** The unannotated multi-callee diagnostic at side-condition 2 above continues to refuse implicit lift; the `:subjects` metadata is the agent's explicit consent to joint-evidence allocation across the declared callees. The schema-cost trade was deliberate: the additive optional `subjects: [Name]` AST field is a minor bump (`schemaVersion 0.4.0 → 0.5.0`); a conjoint-record alternative (`DLJointTested [Name] n` or a `subjects: [Name]` field on `DLTested`) would have required `trust_report_version 1.2.0`, coupling downstream tooling (notably the repair-loop harness's `Cred(R)` consumer) to a trust-report schema change.

#### 4.4.6 Contract Discriminative Power (CDP)

The evidence chain at §4.4.1 answers one question: *do we know this implementation satisfies the specification?* A second, orthogonal question — *does the specification rule out enough wrong implementations?* — is the **contract-discriminative-power (CDP)** axis. A function can simultaneously be `verified` (high evidence) and `0.18` DP (weak spec, admits most observable behaviors); the pair makes this visible without collapsing to a scalar.

**Score.** Shannon-normalized over a closed observation set `Ω`,

```
DP_Ω(S) = 1 − log(|⟦S⟧_Ω|) / log(|B_{T,U,Ω}|)
```

where `B_{T,U,Ω}` is the finite set of observable behaviors of functions `T → U` over candidate set `Ω`, and `⟦S⟧_Ω = { b ∈ B | b satisfies contract S }`. `DP = 0` when the contract admits every observable behavior; `DP = 1` when it admits exactly one. A zero-satisfying result (`|⟦S⟧_Ω| = 0`) is not reported as score 0 — it splits into two typed states, since `Ω` cannot itself distinguish a genuinely vacuous contract from one that is merely tight for this candidate set: `spec-too-tight-for-omega` when the post carries independent verification evidence (a strong-spec signal), or `spec-inconsistent-or-unproven` otherwise — an epistemic, not semantic, label, since no solver-UNSAT-on-`pre ∧ post` check independent of `Ω` exists in this DP score — though the `refine` feasibility gate (`LLMLL.Feasibility`, §11 refine op) does realize an `Ω`-independent semantic infeasibility check, `∃input. pre ∧ ∀result. ¬post`, for spawned sub-contracts (cf. the vacuity/coverage distinction in Chockler, Kupferman & Vardi, *Coverage Metrics for Formal Verification*, FMSD 2006, alongside DeMillo, Lipton & Sayward's original mutation-adequacy framing, *Hints on Test Data Selection*, IEEE Computer 1978). A candidate whose own trivial body falls outside the body-VC-translatable fragment (§5.3.3) is excluded from measurement entirely — `body-unfaithful-candidates-excluded` — rather than counted either way.

**Observational, not semantic.** The score is meaningful relative to `Ω` only — two implementations that disagree semantically but agree on every input in `Ω` collapse to one observed behavior. Cross-function and cross-version score comparison requires same-`Ω` discipline; the `basis` field in the trust-report `discriminative_axis` block records `Ω`'s identity for auditability. Consumers setting CI gates on CDP scores must respect this distinction or risk gating on the wrong reading. See [`docs/archive/shipped-design-specs/contract-discriminative-power-proposal.md`](docs/archive/shipped-design-specs/contract-discriminative-power-proposal.md) §1 Rev 2.

**`(spec-entropy …)` annotation.** Three values per contracted `def` / `def-shell` function (under `--grammar=core-inversion`); `def-shell` functions receive `WarnDefShellOutOfScope` under `--cdp` and are not scored:

> **Illustrative, not runnable.** LLMLL has no two-state postconditions: `old` and `balance-of` are not defined, so this example shows the annotation's position only.

```lisp
;; Requires --grammar=core-inversion. def-shell functions are out of CDP scope under --cdp (only def is scored).
(def transfer [from: AccountId to: AccountId amount: PositiveInt]
  (pre  (>= (balance-of from) amount))
  (post (and (= (balance-of from) (- (old (balance-of from)) amount))
             (= (balance-of to)   (+ (old (balance-of to))   amount))))
  ;; (spec-entropy :strict)  — default; can be elided
  ...)

(def cache-lookup [k: Key]
  (post (or (is-ok result) (not (is-ok result))))
  (spec-entropy :intentional)
  ...)
```

- **`:strict`** (default; can be elided) — low DP raises a diagnostic via `--cdp` / `--weakness-check`.
- **`:intentional`** — low DP is the design (caches admit any eviction; schedulers admit any ready thread; hash-map iteration order is unspecified). The annotation is the agent's explicit declaration; CDP is still computed and reported, but the diagnostic is suppressed. Self-attestation discipline: agents may over-annotate to silence warnings, so the trust report surfaces the annotation in `spec_entropy_annotation` and a module-level `over-annotation-warning` fires when the ratio of `:intentional` contracts exceeds 30% (configurable later). This ratio is an *abuse-rate* check, not a *per-instance* one: a single `:intentional` annotation in a module of four or more contracted functions stays below the threshold and raises no automated warning by design, because `:intentional` is a self-attestation channel with no independent oracle — per-instance justification is a human-review concern (as with Liquid Haskell's `{-@ assume @-}` and Rust's `#[allow(...)]`, both audited by rate, not per site). Under `--trust-report --json`, the top-level `over_annotation` object (`ratio`, `threshold`, `warning`) is populated whenever a trust report is built, independent of which flag (`--cdp`, `--weakness-check`, `--strict-verify`) requested it; together with each function's own `discriminative_axis` score and `spec_entropy_annotation`, it lets an external policy gate per instance — not only per module ratio — more strictly than the built-in threshold.
- **`:unknown`** — CDP is computed and reported but does not raise. For spec-development workflows where the contract is in flux.

**CLI.** `llmll verify <file> --cdp` runs the closed candidate-set sweep per §4.3.1 of the proposal after the SAFE result and emits one `discriminative_axis` block per contracted function. Combined with `--trust-report --json`, the score is paired with the evidence-chain level in the trust-report JSON (the `discriminative_axis` block arrived at `trust_report_version` `1.2.0`, additive; existing consumers ignore it).

**Scope.** `--cdp` scores only `def`-form (`SDef`) functions regardless of grammar mode. `def-shell` functions appear in the trust-report `discriminative_axis` block with `"score": null` and `"warnings": ["def-shell-out-of-scope"]`; the result map is uniform — every contracted function has an entry. `CDPScopeAllDefLogic` is available in the compiler for testing contexts but is not exposed via a CLI flag. See [`docs/archive/shipped-design-specs/contract-discriminative-power-proposal.md §2`](docs/archive/shipped-design-specs/contract-discriminative-power-proposal.md) for the scope-selection rationale.

### 4.5 Suppression Governance (`weakness-ok`)

When a function is intentionally left without contracts (e.g., pure rendering logic, FFI wrappers, or configuration constants), the `weakness-ok` declaration acknowledges the gap and prevents the spec coverage gate from flagging it as unspecified:

```lisp
(weakness-ok render-board "pure string rendering — no meaningful postcondition")
(weakness-ok cache-evict "eviction policy is unspecified by design")
```

**Syntax:** `(weakness-ok fn-name "reason")`. Both arguments are required — the parser rejects bare `weakness-ok` without a reason string.

**Governance rules:**

| Code | Behavior |
|------|----------|
| `W601` | `weakness-ok` target doesn't match any function in the module → warning |
| `W602` | Function has contracts AND `weakness-ok` → contracts take priority; `weakness-ok` is redundant (warning) |
| `W603` | More than 50% of functions are suppressed → warning (bulk suppression guardrail) |

`weakness-ok` functions count toward `effective_coverage` (see §5.3.2) but are visually distinguished with a `⊘` marker in `--spec-coverage` output.

JSON-AST equivalent: `{"kind": "weakness-ok", "name": "render-board", "reason": "pure string rendering"}`.

### 4.6 Clause-Level Provenance (`:source`)

In LLMLL's target domains (financial compliance, protocol implementation, cryptographic standards), auditors require per-clause traceability to the originating standard. The `:source` annotation provides free-form provenance metadata on `pre` and `post` clauses. The example below is **illustrative, not runnable**: `total-supply` and `state` are not defined.

```lisp
(def-shell transfer [from: string to: string amount: int]
  (pre (>= amount 0)
    :source "ERC-20 §transfer — amount must be non-negative")
  (post (= (total-supply result) (total-supply state))
    :source "ERC-20 §transfer — conservation invariant")
  ?transfer-impl)
```

**Semantics:** Pure metadata — no effect on type checking, verification, or codegen. The `:source` string is stored per-clause (`contractPreSource` / `contractPostSource`) and threaded through `--trust-report` output and `.verified.json` sidecars.

**Backward compatible:** Omitting `:source` yields `Nothing` — all existing programs parse and compile unchanged.

**Multiple clauses:** A contract side may be authored as several `(pre ...)` or `(post ...)` clauses, each carrying its own `:source`. The effective predicate is the left `and`-fold of the clauses in author order; every clause keeps its citation (`contractPreClauses` / `contractPostClauses`). The trust report surfaces them as `pre_sources` / `post_sources` arrays (author order); `.verified.json` evidence records carry them as `sources`. For the decomposition-trust vouched predicate (§4.4), a multi-clause side is vouched only when **every** clause carries `:source`.

JSON-AST fields: `"pre_source"` / `"post_source"` (optional string, single-clause shape) or `"pre_clauses"` / `"post_clauses"` (arrays of `{"expr", "source"?}` for 2+ clauses; mutually exclusive with the scalar shape; a one-element array normalizes to it; `schemaVersion` 0.9.0).


### 4.7 Evaluation Strategy

LLMLL is call-by-value.

- **Values.** A value is an integer, float, boolean, unit, string, or bytes; a constructor, pair,
  `Result`, list or map whose components are values; or an opaque value: a function closure, a
  `Command` or a `Promise`. Constructors and the builtin containers are strict: they are built only
  from values.
- **Application.** `(f e₁ … eₙ)` evaluates each `eᵢ` to a value, from left to right, then applies `f`.
  `eᵢ₊₁` is not evaluated until `eᵢ` is a value. Builtins follow the same rule, except the non-strict
  forms below.
- **`let`.** The bindings are evaluated to values in the order written, then the body. A binding can see
  only the bindings before it.
- **Failure.** An evaluation fails when it reaches a failed `pre`, a hole, a runtime error, or does not
  terminate. Evaluation stops at the first sub-expression that fails, in this order, and that failure is
  the one observed. One case is unspecified: when a builtin applies its function argument more than once
  and more than one application would fail, any of those failures may be the one observed. `bytes-tabulate`
  is the exception: it goes from index 0.
- **Non-strict forms, and only these.** `if` evaluates its condition, then exactly one branch. `match`
  evaluates its scrutinee, then exactly one arm, also when the first arm is a name or `_`. `and`, `or`
  and `=>` evaluate their right operand only when the left operand does not decide the result (§13.3);
  `<=>` evaluates both operands. A `fn` body is evaluated only when the function is applied.
- **`do` blocks.** A `do` block (§9.6) evaluates as the `let` chain it compiles to. Every step is
  evaluated to a value before the block's result, including an anonymous step, whose state is
  discarded, and a `:discard` step, whose command is discarded.
- **Zero-parameter definitions.** A definition with no parameters is a function of no arguments. A call
  `(k)` evaluates the body of `k` at that call; no definition is evaluated at program start, and a call
  that is not reached evaluates nothing. A bare reference `k` is a function value and evaluates
  nothing. Because the body is pure, an implementation may reuse the value of an earlier call to `k`;
  a call that fails fails at every call that reaches it.
- **Opaque values.** Evaluating a `Command` builds the action and does not run it. Effects happen only
  when the `def-main` harness runs a `Command` (§9.4), in the order the harness runs them.
- **Contracts.** A `pre` is evaluated when the function is entered, after its arguments. The verifier
  translates no user function in a contract (`exprToPred` reflects none), so a verification condition
  never contains a term that can diverge. That, and not a `check` rule, is what keeps partial
  correctness sound: `check` accepts a clause that calls a user function, the clause does not
  translate, and the function falls back.

- **Types that nothing fixes.** A program can leave a type unfixed. Examples are the element type of a `(list-empty)` that is only compared or sorted, and the key type of a `(map-empty)` that is only compared. Such a type is not observable: no value of it can exist (containers are built only from values, and no builtin makes a value of an unfixed type). The program is well typed and its value is defined. `check` accepts it, and `build` instantiates the type at `unit`. `(= (list-empty) (list-empty))` is `true`, and `(list-length (list-sort (list-empty)))` is `0`. Design record: [`docs/design/ambig-tvar-1-proposal.md`](docs/design/ambig-tvar-1-proposal.md).

Design record: [`docs/design/eval-strict-1-proposal.md`](docs/design/eval-strict-1-proposal.md).


---

## 5. Native Testing & Verification

### 5.1 Property-Based Testing (`check`)

`check` blocks declare universal properties. The test runner generates randomized edge-case inputs and attempts to falsify the property. A `check` block must contain exactly one `(for-all ...)` — bare boolean expressions are not valid.

```lisp
(check "Addition is commutative"
  (for-all [a: int b: int]
    (= (+ a b) (+ b a))))

(check "Withdraw never produces negative balance"
  (for-all [b: int a: PositiveInt]
    (if (>= b a)
        (>= (withdraw b a) 0)
        true)))
```

The test runner generates at least 100 random samples per `check`. An `int` draw mixes the boundary values `0`, `1`, `-1`, `2³¹ − 1`, `−2³¹`, `2³²`, `2⁶³ − 1` and `−2⁶³` with small, size-scaled and large signed values, including magnitudes past `Int64`. `""` and `[]` are reachable string and list draws but are not forced. A `bytes[n]` binding draws exactly `n` bytes; a `bytes` binding draws 0 to 32 bytes, and a failing one is shrunk toward length 0. A sample on which a byte operation's precondition fails (§13.12) is discarded, not counted. A binding of a refinement type is drawn by rejection sampling (§5.2).

**Seeds.** Each property draws its samples from a deterministic seed derived from its body, so a run is reproducible. `llmll test --seed N` draws every property's samples from `N` instead. A failing `int` counterexample is shrunk toward `0` and printed with the seed that found it, `x = -1 (seed 780609065608821682)`; `--json test` carries the seed as an additive `seed` key on each result.

**Property outcomes.** Each `check` block reports one of three statuses:

| Status | When | Trust contribution |
|--------|------|--------------------|
| `pass` | All samples evaluated to `true` | `tested` evidence on the singleton head-position contracted callee's post clause per the PBT-Lift rule in §4.4.5 (multi-subject properties produce a diagnostic and no lift). Persisted in `.verified.json` with a `pbt_witnesses` hash for staleness invalidation. |
| `fail` | At least one sample evaluated to `false`, or a precondition failed at a call inside a function body (§4.4.5); counterexample reported | None — verification gate fails |
| `skip` | Property body reduced to a literal Bool on no sample (e.g., body calls `?delegate` without `on-failure`, calls runtime-only operations like `wasi.io.stdout`, or calls a Tier 1 FFI export), or a refinement-typed binding could not be generated (§5.2) | None — does not contribute trust evidence |

A `skip` is **not** a `pass`. Property bodies that reach unevaluable terms (`?delegate` without fallback, `?proof-required` postcondition references, command constructors, `await`, a call to a Tier 1 `haskell.*` export) on every sample are reported `skip` and contribute zero trust evidence. When only some samples reduce, the others are discarded and the property can pass, and record `tested`, on the reducing subset (`PBT-NOREDUCE-PASS-1`). The pure builtins evaluate with the definitions the generated program uses: both come from [`compiler/src/LLMLL/RuntimePure.hs`](compiler/src/LLMLL/RuntimePure.hs). The skip message, and the additive `skip_reason` key of `--json test`, names what was reached, for example `calls Tier 1 FFI export keys (haskell.containers, Data.Map.Strict.keys) via ks; the test evaluator cannot run Haskell code`. `--json test` prints exactly one JSON document on stdout. Static-evaluator coverage is documented at `compiler/src/LLMLL/Contracts.hs` `evalExprStaticWith` and `compiler/src/LLMLL/PBT.hs` `runPropertyWith`.

#### 5.1.1 `evaluatedSamples` Semantics

`DLTested n` records that `n` property-body evaluations reduced to `True`, with no evaluation reducing to `False`. This is a **lower bound on assertions of the postcondition**: under an implication-shape property `(if pre then post else true)`, samples for which `pre` fails count as `True` evaluations vacuously. A coverage-instrumented count distinguishing genuine postcondition witnesses from vacuous evaluations is a possible follow-on; `n` counts evaluations, not genuine exercises of the postcondition. The static-evaluator path always reports `n = 100`; the QuickCheck fallback path reports the non-discarded evaluation count from `Result.Success.numTests`.

### 5.2 Generators for Refinement Types (`gen`)

When a `for-all` binds a variable of a refinement type (e.g., `Letter`), the test engine must generate values that satisfy the type's `where` predicate. The default strategy is **rejection sampling**: generate a value of the base type, check the predicate, discard and retry if it fails. This terminates when 100 valid samples are accumulated, or reports a generation failure after 10,000 attempts. The budget is per property, and a generation failure is reported `skip` with no evidence.

For types where rejection sampling is inefficient (e.g., a 64-hex-digit string), register a custom **generator** with `gen`:

```lisp
;; Custom generator: produce random 1-character ASCII strings
(gen Letter
  (string-char-at "abcdefghijklmnopqrstuvwxyz"
                  (mod (random-int) 26)))

;; Custom generator: produce valid block IDs
(gen BlockID
  (hex-encode (random-bytes 32)))
```

A `gen` declaration applies to all `for-all` blocks in the same module that use the named type. If no `gen` is declared for a refinement type, rejection sampling is used automatically.

> **Illustrative, not currently runnable.** `string-char-at` is a real, codegen-backed builtin, but `random-int`, `hex-encode`, and `random-bytes` are not: none of the three exists anywhere in the compiler. A call to `random-int` is rejected as an unknown function. These examples show the intended `gen` declaration syntax and are reserved names for future random-generation builtins, not code you can build today.

### 5.3 Verification

**`llmll verify`** is the compile-time verification command. It:

1. Walks the typed AST and emits a `.fq` constraint file for `liquid-fixpoint`.
2. Runs `fixpoint` (+ Z3) as a standalone binary — no GHC plugin required.
3. Reports SAFE or constraint-violation diagnostics with RFC 6901 JSON Pointers back to the original `pre`/`post` clause.

**Coverage:** Quantifier-free linear integer arithmetic (`+`, `-`, `=`, `<`, `<=`, `>=`, `>`), and products of two non-constant terms through the product facts (§5.3.3). Other non-linear predicates and complex `letrec` termination measures are skipped (see `?proof-required` in §6).

**Qualifier strategy:** Qualifiers are auto-synthesized from `pre`/`post` predicates and seeded with the built-in set `{True, GEZ, GTZ, EqZ, Eq, GE, GT}`. No manual qualifier declarations are needed. Body VCs are fully path-enumerated and no emitted constraint holds a κ-variable, so no invariant inference takes place and the qualifiers do not affect a verdict.

```bash
stack exec llmll -- verify ../examples/withdraw.llmll
# ✅ ../examples/withdraw.llmll — SAFE (liquid-fixpoint)
```

**Reading the headline.** `SAFE (liquid-fixpoint)` is the solver's verdict on the emitted constraint set, and a function that fell back from body-faithful verification contributes its postcondition as an assumption. The mark says how much was proved. `✅` means every function carrying a postcondition was proved body-faithfully, no such proof reaches a recursive cycle without a discharging `(decreases …)` measure, none uses an imported contract that is not proved, no call-pre is unchecked (§5.3.4, "A caller with no body VC"), and no generic of the file is named as not verified (below). Otherwise the line starts `⚠️` and reports `partial: k of n contracted functions proved; m assumed, not proved: <names>` (a fallback body, a non-linear skip, or a `?hole` under a postcondition), `nothing proved: no function carries a postcondition`, or `k of n contracted functions proved`, followed by any of four clauses. `j proved only if they terminate: <names>` names every proved function that reaches an undischarged recursive cycle in any module, including a non-recursive caller: its proof is partial correctness, since a call that never returns meets any postcondition. `i proved on unproved imported contracts: <names>` names every other proved function that reaches an imported contract whose level is below `verified` (the import fell back, was never verified, or changed since its sidecar was written). Each name carries `(via <function>)`, the cycle member or import it reaches; imported names are module-qualified, as in `use (via loop.spin)`. `h call-pre unchecked: <caller> -> <callee>, …` names each unchecked call, and a hint line follows the headline. `g generic not verified (no call gives it a type): <names>` names each generic `def-shell` of the file that owes a check and that no call gives a type, or that is also used where its type is not known, such as a use by name over a list of unknown element type (`GENERIC-UNINST-HEADLINE-1`, `GENERIC-CALL-UNCHECKED-1`). It owes a check when it has a contract (a `pre`, a `post` or a refined return type), a `decreases` or a hole, or when its body uses a function with a `pre` or a partial builtin such as `/` or `unwrap`. These are not counted in `n`. Known defect: a generic with no contract that only reaches a function with a `post` is not named (`GENERIC-REACH-1`). The exit code is 0 in every case; `--strict-verified-core` is the mode that fails on assumed functions, on callers of unproved imports, on unchecked call-pres and on such generics. With `--json`, a SAFE result carries `all_proved`, `proved_count`, `contracted_count`, `assumed_fns`, `termination_assumed_fns`, `import_assumed_fns` (the last two are lists of `{name, via}`), `call_pre_unchecked` (a list of `{caller, callee}`, empty when none) and `generic_unverified` (a list of names, empty when none); `all_proved` is true exactly when the text headline starts with `✅`, so it is false when any of the five lists is non-empty. A text-mode run that is not SAFE also ends with one headline, none of which contains `SAFE`: `❌ <file> — REFUTED (liquid-fixpoint): <names>`, `❌ <file> — SOLVER ERROR (liquid-fixpoint): nothing was proved or refuted`, `❌ <file> — NO VERDICT (liquid-fixpoint): nothing was proved or refuted`, or, at a resource limit, `❌ <file> — NO VERDICT (liquid-fixpoint): stopped at a resource limit; nothing was proved or refuted`.


#### 5.3.1 Spec Weakness Detection

`llmll verify --weakness-check` is an advisory pass that runs **after** a SAFE verification result. For each contracted function, the compiler constructs trivial candidate bodies (identity, constant-zero, empty-string, `true`, empty-list) and checks whether they also satisfy the contract. If any trivial body passes, a `spec-weakness` diagnostic is emitted:

```
⚠ 1 spec weakness(es) detected:
warning: Spec weakness detected for `clamp`:
  Your contract: (>= result 0)
  Trivial valid implementation: (lambda [...] 0)
```

This diagnostic is **non-blocking**: the function remains SAFE. It is an *advisory* signal that the specification may not distinguish correct implementations from trivial ones. The structured JSON diagnostic includes `trivial_implementation` and `suggested_postcondition` fields.

Weakness checking does not modify `FixpointEmit.hs` — it constructs synthetic single-statement programs and calls the existing `emitFixpoint` pipeline.

**CDP extends the trivial-body enumeration to a counted divergence metric.** Where legacy `--weakness-check` reports a binary "any trivial body passes?" diagnostic over the five-enumerator catalog, `llmll verify --cdp` extends the same per-candidate `emitFixpoint` + solver loop to count: `|{candidates that satisfy S}| / |{type-compatible candidates}|`, normalized as `DP_Ω(S) = 1 − log|⟦S⟧_Ω| / log|B_{T,U,Ω}|`. The candidate set is closed at [`docs/archive/shipped-design-specs/contract-discriminative-power-proposal.md`](docs/archive/shipped-design-specs/contract-discriminative-power-proposal.md) §4.3.1 (identity over each param + small ints `{0, 1, -1, 42}` + both bools + `{"", "a"}` + list-empty / list-singleton + `Success`-default / `Error "default"` + pair-of-defaults); the score is reported with provenance in the trust-report `discriminative_axis` block. Legacy `--weakness-check` keeps the 5-enumerator catalog and the binary diagnostic surface unchanged; the two flags are orthogonal. See §4.4.6 for the evidence-axis framing and the observational-vs-semantic caveat that bounds what the score claims.

#### 5.3.2 Spec Coverage Gate

`llmll verify --spec-coverage` classifies every function in a module and computes the **effective specification coverage**. It runs the solver as plain `verify` does and exits on the verdict (the exit law in §4.4.4); the report prints on every run that reaches the solver, a refuted one included:

```
effective_coverage = (contracted + suppressed) / total_functions
```

| Classification | Meaning |
|---|---|
| **Contracted** | Has at least one `pre` or `post` clause |
| **Suppressed** | Has a `(weakness-ok name "reason")` declaration and no contracts |
| **Unspecified** | No contract, no suppression |

> [!NOTE]
> **Suppression accounting rationale.** `effective_coverage` includes suppressed
> functions because a documented `(weakness-ok "reason")` represents an explicit
> engineering decision — the team has reviewed the function and determined that a
> contract is not required at this time. This is qualitatively different from an
> un-reviewed function with no contract.
>
> However, suppression is not specification. The D10 warning (>50% suppressed)
> guards against gaming. For governance reporting, `suppression_debt`
> (= suppressed / total) is reported alongside `effective_coverage` for governance visibility.

Example output:

```bash
stack exec llmll -- verify program.llmll --spec-coverage
# Spec Coverage Report
# ────────────────────────────────────────────
#   Functions with contracts:     4 / 7   (57%)
#     Verified:                   2
#     Tested:                     1
#     Asserted:                   1
#   Intentional Underspecification:
#     ⊘ cache-evict — "eviction policy is unspecified by design"
#   Unspecified:                  2
#     sort-list, validate-input
# ────────────────────────────────────────────
#   Effective coverage: 71% (5/7)
```

A contracted generic that nothing reads at a type (§5.3) counts as contracted and not verified. It is named under the line `not verified, no call gives it a type`, and it does not count toward `effective_coverage`.

Use `--spec-coverage --json` for machine-readable output. The report nests under `.spec_coverage` in the `verify` document (§4.4.4). `llmll spec-coverage <file>` renders the same report from the saved `.verified.json` without the solver, exits 1 when the file fails the type check and 0 otherwise, and under `--json` prints the report alone, with `discarded_records` when the evidence-key checks discarded a record. `summary` carries the count `generic_unverified` when there is such a generic. The report alone has this shape:

```json
{
  "summary": {
    "asserted": 5,
    "contract_checked": 0,
    "contracted": 12,
    "effective_coverage": 0.85,
    "spec_coverage": 0.6,
    "suppressed": 5,
    "suppression_debt": 0.25,
    "tested": 3,
    "total": 20,
    "unspecified": 3,
    "verified": 4
  },
  "entries": ["..."],
  "laws": [],
  "warnings": []
}
```

The JSON output includes per-function `entries`, aggregate `summary`, interface `laws`, and governance `warnings`. Summary fields: `effective_coverage` (= (contracted + suppressed) / total), `spec_coverage` (= contracted / total, excluding suppressions), and `suppression_debt` (= suppressed / total).

**Division guard:** A module with 0 functions has `effective_coverage = 100%`.

**Governance guardrails:** See §4.5 for the `weakness-ok` warning rules (`W601`–`W603`).

#### 5.3.3 Verification Scope

The following table precisely defines what `llmll verify` can prove, what it tracks but cannot prove, and what is designed but not yet operational. The property-testing row is a checker, not a prover; it is listed here because it produces the `tested` tier:

| Fragment | Status | Prover or checker | What it covers |
|----------|--------|--------|----------------|
| **QF-LIA** (quantifier-free linear integer arithmetic) | **Shipped** | Z3 via liquid-fixpoint | `+`, `-`, `=`, `≠`, `<`, `<=`, `>=`, `>`, and the boolean connectives `and`/`or`/`not`, over `int`/`bool`. In a function body, in an `if` guard and in a `pre` or `post`, `min`, `max` and `abs` are proved as their `if` definitions (an if-then-else term, so a call in argument position proves too), unless the function or program declares a name of its own that shadows the builtin. Handles numeric bounds, conservation invariants, length preservation. ~80% of practical contracts. |
| **Abstracted products** (a product of two non-constant `int` terms) | **Shipped; sound, not complete** | Z3 via liquid-fixpoint; native z3 for a counterexample only | In a body, an `if` guard, a `pre` and a `post`: each monomial is a free symbol with the ground-fact family `product-facts` (below). A frame size `(* w h)` and an offset bound `(< (+ (* y w) x) (* w h))` verify. A false claim is `refuted` only with a validated native z3 model; an unprovable true one falls back with `abstraction:nonlinear:*` (§5.3.4). |
| **Abstracted divisions** (`/` or `mod` by a non-constant divisor) | **Shipped; sound, not complete** | Z3 via liquid-fixpoint; native z3 for a counterexample only | In a body, an `if` guard, a `pre` and a `post`: each `(/ e d)` and `(mod e d)` pair is a pair of free symbols with the ground-fact family `division-facts` (below). Each evaluation point owes `d ≥ 1`. A row index `(/ i w)` with `w ≥ 1` and `i ≥ 0` verifies `(<= (* result w) i)`. A false claim is `refuted` only with a validated native z3 model; an unprovable true one falls back with `abstraction:nonlinear:/` (§5.3.4). |
| **Termination** (`(decreases …)` measures) | **Shipped** | liquid-fixpoint | A `(decreases e₁ … eₖ)` clause on a recursive `def-shell` discharges termination: **well-foundedness** (`pre ⟹ eᵢ ≥ 0`) plus **call-site strict descent** (`measure(args') < measure(args)` at each intra-cycle call site; lexicographic order on ℕᵏ for k > 1, equal-arity across the SCC). A discharged SCC upgrades from partial to **total** correctness and becomes strict-core admissible; a non-decreasing measure is the hard verdict `measure-not-decreasing` (§4.2). A top-level function used as a value (passed to a higher-order callee) is a call-graph edge; it emits no descent obligation, so a cycle closed through one is never discharged and stays partial. Nonlinear/opaque measure components leave the SCC partial. A literal component (`(decreases x 0)`) is allowed: the compiler decides its comparisons, and a component that does not decrease still fails descent (`DECREASES-LIT-COMPONENT-1`). `list-length`, `string-length` and `bytes-length` components over a parameter are checked; a measured function whose body falls back emits no descent obligation and is reported `W-DECREASES-UNDISCHARGED`. A `(bytes-length x)` in the guard of a body `if`, with `x` a variable of either byte type, reflects as `bytesLen(x)`, so a loop guarded `(if (= i (bytes-length buf)) …)` stays body-faithful and its measure discharges. `(string-length s)`, `(list-length xs)` and `(string-empty? s)` in such a guard, with `s` or `xs` a parameter that no binder rebinds, reflect as `strLen(s)`, `listLen(xs)` and `strLen(s) = 0`, so `(if (>= i (string-length s)) acc (cc s (+ i 1) acc))` stays body-faithful and its measure discharges. A length guard on any other term still makes the body fall back with `Refused by: if`. A descent through `(string-slice s 1 (string-length s))`, or through the `Success` payload of a `match` on `(list-tail xs)`, discharges from the length lemmas of §13.12, so `(if (string-empty? s) 0 (+ 1 (slen (string-slice s 1 (string-length s)))))` is total under `(decreases (string-length s))` (`DECREASES-IF-GUARD-1`, `LIST-TAIL-MATCH-1`). The legacy `letrec :decreases` path checks non-negativity only; complex legacy measures emit `?proof-required(complex-decreases)`. |
| **Property-based testing** | **Shipped; statistical, not a proof** | QuickCheck generation, evaluated by the `llmll test` static evaluator (§5.1) | `check`/`for-all` blocks generate randomized inputs and attempt to falsify properties. Contracts that pass are marked `tested`. |
| **Lean path** (nonlinear arithmetic / inductive properties) | **Experimental `--leanstral` demo; production deferred** | Lean 4 + Mathlib kernel, via `labs-leanstral-1-5` | An **opt-in, experimental** `--leanstral` path discharges a *faithfully-translatable* obligation — the demo class is **nonlinear integer arithmetic** (`n^8`, a product over the degree limit of the product facts; `n*n ≥ 0` is proved by SMT since `MUL-VAR-1`) — by translating a **body-faithful** Lean 4 theorem (`result` bound to the body), having `labs-leanstral-1-5` prove it, and **kernel-checking the returned file with `lake env lean` + Mathlib**; the check does not yet confirm that the file proves the emitted theorem (`LEAN-STMT-BIND-1`). A SAFE kernel check records **`verified-lean`** (`DLVerifiedLean`) — a *distinct* evidence kind that is a **peer of SMT `verified`** (§5.3.4) — plus a re-checkable `.lean` certificate. This is **not the production Lean tier:** faithful translation across *all* escape classes (`/`/`mod` floor-vs-truncation, lists/inductive via the retry-with-error loop, Lean-staleness revalidation) remains deferred to the production Lean tier (see [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md)); general inductive properties in particular are **not** yet shipped. Needs `LLMLL_LEANSTRAL_API_KEY` + a local Lean 4 + Mathlib project; **fails closed** otherwise. The legacy `--leanstral-mock` path emits `by sorry` (rejected by the `sanitizeProof` anti-laundering guard). Scoped in [`docs/design/leanstral-demo-spec.md`](docs/archive/shipped-design-specs/leanstral-demo-spec.md) + [`docs/design/leanstral-integration-scope.md`](docs/design/leanstral-integration-scope.md). |
| **Cryptographic primitives** | **Asserted** | _(opaque — outside any decidable fragment)_ | `hmac-sha1` and `sha1` builtins are treated as axiomatically correct. Contracts on functions that use them are capped at `asserted` in the trust report. The TOTP benchmark (`examples/totp_rfc6238/`) demonstrates mixed display levels (verified + asserted + tested) across a single module. |

**What is NOT silently dropped:** Contracts outside `Σ_auto` are not ignored. They are:
1. Enforced as **runtime assertions** (unless stripped via `--contracts=none`)
2. Tracked as **`asserted`** verification level
3. Flagged with `?proof-required` holes when the predicate is detected as non-linear (a `/` or `mod` by a ground divisor `≤ 0`; a product of two non-constant terms or a division by a non-constant divisor creates no hole) or requiring induction
4. Propagated through the **trust report** — downstream `verified` conclusions that depend on `asserted` assumptions are flagged as epistemic drift

**Refinement-alias predicate routing.** Refinement-alias predicate obligations — generated at introduction sites by the checking-mode rule at §3.4.1 — route through the same channels as ordinary contract obligations; no separate channel is introduced. A predicate `p` in `(where [x: τ] p)` that is linear over the base-type binding is QF-LIA and auto-discharged by liquid-fixpoint (contract channel, `Contracts.hs` / `FixpointEmit.hs`); a predicate outside QF-LIA falls to items 1–4 above. See §5.3.5 for per-construct rows.

**Solver-completeness statement.** The auto-discharge boundary is the signature `Σ_auto`, the set of symbols for which liquid-fixpoint/Z3 is a complete decision procedure:

```
  Σ_auto  =  QF-LIA core  ∪  ( measure class | path-(a) )  ∪  ( datatype class | admissible sums )  ∪  ( array class | bytes[n] + map[{int,string},{int,bool,string}], exact reflection )
  Σ_auto ∩ alias predicates  ⊊  Σ_ref          ( boolean-builtin class ∈ Σ_ref \ Σ_auto )
```

The `Σ_ref` table of §3.4.4 lists only the symbols a refinement-alias predicate may use. The datatype class, the array class, `min`/`max`/`abs`, `compare` and the exact bit forms reach the verifier through bodies and contracts, not through alias predicates, so `Σ_auto` as a whole is not a subset of that table; the inclusion holds for the alias-predicate symbols only. This display is the definition of record of `Σ_auto`; §0, §3.4.3 and §3.4.5 summarize it.

For an obligation whose predicate uses only `Σ_auto` symbols, liquid-fixpoint/Z3 is a sound-and-complete decision procedure: in theory it returns SAFE or UNSAFE on the fixed VC. The implementation can still end without a verdict, when a resource limit stops the run (exit 5) or on a known emitter defect that crashes or hangs the solver (`ALIAS-SUM-SORT-1`, `BOOLMAP-GUARD-1`, `STR-SOLVER-SORT-1`). On a verdict, and "SAFE" is a decidable side-condition, not a quantifier over solver runs (the body-VC instance of this statement is §5.3.4). For an obligation using any symbol outside `Σ_auto`, no completeness guarantee holds; it routes to the runtime-assertion / `?proof-required` channels above (the four-item routing). The boundary rests on three facts:

- **QF-LIA core — complete, and a proper subset of QF-LIA.** Quantifier-free linear integer arithmetic is decidable (NP-complete); Z3 is a complete decision procedure. The verifier operates under unbounded mathematical integers rather than machine words, so QF-LIA's decidability is the result that applies here and QF-BV's is not. **Constant arithmetic is admitted.** A *ground constant* is an integer literal, or a closed term of ground constants under `+`, `-`, `*`, `/` and `mod`; it is folded to one integer with the codegen semantics (exact `Integer` arithmetic, Haskell `div` and `mod`), and a `/` or `mod` inside it folds only when its divisor folds to a value `> 0`. `(* c e)` and `(* e c)` with `c` a ground constant of any sign, and `(/ e c)` and `(mod e c)` with `c` a ground constant `> 0`, are admitted, recursively: `(* 8 r)`, `(mod (/ x 8) 4)` and `(+ (* 256 hi) lo)` verify, in a `def` body, a `def-shell` body, a contract and an `if` guard. The divisor must be positive because Haskell's `div`/`mod` round toward −∞ while SMT-LIB's are Euclidean; the two agree exactly when `c > 0`. Division and modulus by a positive numeral are a definitional extension of QF-LIA (`e = c·t + s`, `0 ≤ s < c`), so the decision procedure stays complete. **Still refused**, with the label naming the operator (`nonlinear:/`, `nonlinear:mod`, `nonlinear:*`): a divisor that is not a ground constant or is `≤ 0`, a product over the limits of the product class below, a constant bound by `let` (`(let [(k 8)] (* k x))`; write the literal), and `rem`, `^` and `**`.
- **Measure class — complete as a *local theory extension* (path-(a)).** A measure (`string-length`, `list-length`) emitted as a single uninterpreted function symbol carrying the range axiom `∀s. m(s) ≥ 0` is a local theory extension of QF-LIA+EUF (Sofronie-Stokkermans, *Hierarchic Reasoning in Local Theory Extensions*, CADE 2005): the axiom is complete by finite, terminating, non-recursive instantiation at the obligation's ground measure-terms, after which the problem is quantifier-free QF-LIA+EUF — decidable and complete (no convexity required; LIA is non-convex, and the Nelson–Oppen combination is complete via its nondeterministic variant). **The measure class is in `Σ_auto`:** `exprToPred` emits `string-length`/`list-length` as UF applications under the emission discipline below.
- **Datatype class — complete (acyclic sums, single-constructor products, and their acyclic compositions).** A constructor / selector over an *admissible* two-arm sum **or single-constructor product (a pair)** — one whose reachable type-closure is acyclic, decided by `admissibleDatatype` (`FixpointEmit.hs`) — is the SMT theory of algebraic data types (Barrett–Shikanian–Tinelli, *An Abstract Decision Procedure for a Theory of Inductive Data Types*, JSAT 3, 2007; Reynolds–Blanchette, *A Decision Procedure for (Co)datatypes in SMT Solvers*, JAR 2017 — the procedure z3 runs: constructors, selectors, distinctness), combined with QF-LIA by **polite-theory combination** (Ranise–Ringeissen–Zarba, *Combining Data Structures with Nonstably Infinite Theories*, FroCoS 2005; Jovanović–Barrett, *Polite Theories Revisited*, LPAR 2010). The **quantifier-free theory of recursive data types is itself decidable** (BST 2007 / Reynolds–Blanchette 2017), so `admissibleDatatype`'s acyclicity gate is *not* guarding datatype-theory decidability; it firewalls the recursive **measure** a recursive type invites (`len(cons x xs) = 1 + len(xs)` is a quantified axiom whose non-terminating instantiation leaves the decidable local-theory-extension regime of the measure class above). `typeToSortA`/`typeToSort` lower an admissible sum binder to its native datatype sort and a pair to the polymorphic product `(Pair2 s0 s1)`; `bodyToPredM`/`exprToPred` reflect a constructor application `(Ctor e)` / `(pair a b)` to the constructor term and `first`/`second` to the selectors — including the lowercase Result builtins `ok`/`err`. Admissibility is **closed under acyclic composition**: a payload or component may itself be a pair, sum, or `Result` (pair-of-`Result`, nested `Result[Result[…]]`, composed `Result[(int,int),…]` all verify). A `list`-carrier payload and a recursive type stay firewalled (fall back cleanly). Nullary enums (int-tag) and opaque-received sums (skolem-branch, payload-consuming match) stay pure QF-LIA. A received admissible sum or `Result` that a contract clause names as a value, that the body returns, or that is passed to a callee whose contract names it, is also bound at its datatype sort, and each match arm is linked to that binder by `tag = k ⇒ v = Cₖ p`, a fact true of every run and guarded by the tag. A **directly recursive** datatype is firewalled by `admissibleDatatype` and falls back — its constructors are rejected at the strict-core gate (`def-shell` required). A datatype recursive **only through a carrier** (`list[…]`, and any other sort lowered opaquely) is *not* caught by that arbiter, and does not need to be: its recursion is unreachable from a body-faithful VC by two independent mechanisms. The carrier lowers to an uninterpreted sort, so the emitted `FQDataDecl` is acyclic and no defining equation exists to unfold (`(type Tree (| Leaf) (| Node list[Tree]))` emits `ctor_node_0 : Lst`, and `listLen` over it is a family-1 uninterpreted function carrying ground range facts only); `admissiblePayload` admits `int`, `bool` and `string` payloads only, so a `match` that binds the recursive payload does not reach the body-faithful tier; and a construction that supplies one does not reach it either, because the carrier-typed argument is never declared in the constraint's environment and `FQ-FREEVAR-GUARD-1` withdraws the body VC. That second mechanism is a guard on a malformed constraint, not a designed firewall, and the compiler test suite pins it (`ModuleSpec` ACR-4, ACR-7). Such a type may therefore be **carried** through a verified function opaquely — as a parameter, a return, or a pair component projected past. **What is firewalled is reasoning about the recursion, not mentioning the type.**
- **Array class — complete (`bytes[n]` + `map[{int,string},{int,bool,string}]`, exact reflection).** The bytes and map operations (§13.12) reflect into the quantifier-free extensional theory of arrays — `bytes-get`→`select`, `bytes-set`→`store`, `bytes-zero`→the const array, `bytes-length b`→the term `bytesLen(b)`, whose defining equation `bytesLen(v) = n` is earned per position rather than asserted per binder (below); a `map[int,int]` binder splits into the two-array presence-plus-value encoding (`m$has`/`m$val`, presence as an int 0/1 array), with `map-has`→`select(m$has,k)=1`, `map-get`→a presence-gated value select, `map-put`→paired stores, `map-empty`→const arrays — decidable per Stump–Barrett–Dill–Levitt (LICS 2001), with const arrays per de Moura–Bjørner's combinatory array logic (FMCAD 2009, Z3's native procedure), combined with QF-LIA by the same polite-combination citations as the datatype class. Byte-range facts (`0 ≤ select(…) ≤ 255`) are emitted ground per occurring **bytes-rooted** read (the path-(a) discipline extended; an int-valued map-component select carries no such fact, but a **bool**-valued map value read carries the ground `0 ≤ select(…) ≤ 1` fact — the same discipline at the value sort, making the `{0,1}` encoding exact). The bytes index-in-bounds/value-range and map key-presence preconditions are PROVE-polarity call-site obligations. Emission is **activation-gated** (a function participates only if its contract or body mentions a bytes/map op, or a parameter or its return type is a bytes or map type) and governed by the **exact-reflection rule** (design record: `docs/archive/shipped-design-specs/data-scope-lever-a-arrays-proposal.md` §6.1): a body-faithful VC — hence a `refuted` verdict — is emitted only when every symbol in the obligation reflects exactly; whole-`bytes`/`map` `=` never reflects to array equality, and the not-yet-reflected residue routes to the fallback channel whole. Read-modify-write map bodies, cross-call map assume-guarantee, map-returning callee results, conditional (`if`) map-store bodies (a map-valued `if` or an `if` in a stored value, path-split per arm), `map[int,bool]` (bool values via the int-0/1 value bridge, each value read range-pinned to `{0,1}`), and `map[int,string]` (string values via a genuine `Str` value-array sort `(Map_t int Str)`, a `map-get` comparable to the interned `strlit_` constants, composing with string-literal distinctness + length) all discharge. The string-value surface is complete for API-shaped code — string-map returns, param-string put values, and string RMW chains discharge; string `map-empty` construction verifies via type-directed defaults and string KEYS are admitted (`{int, string}` is the key class, literal keys exact via string-literal distinctness, literal/var key pairs deliberately fact-free); the residue is non-{int,string} key sorts and the degenerate direct read on `(map-empty)`. **The bytes length is earned at every position it can occupy, and no half of it is asserted from a declaration.** At a `bytes[n]` **parameter**, `bytesLenParamPre` conjoins `bytesLen(v) = n` into the effective precondition, so §5.3.4's call rule proves it at each call site under PROVE polarity and the callee assumes it, exactly as for a hand-written `pre`. At a `(bytes-zero)` **construction** the constructor establishes its own by axiom (below). At a `bytes[n]` **return**, `bytesLenRetPost` conjoins `bytesLen(result) = n` into the effective **post**, where `augmentContractPost` folds it in, so the body VC proves it as a goal and each caller recovers it as an assumed post through the ordinary assume-guarantee step (§5.3.4). One consequence is a capability rather than a restriction: **a `bytes[n]`-returning function is body-faithful and verifiable with no hand-written contract at all**, since its declared return alone supplies a post to prove. A bytes or map **parameter returned at a tail position** (the whole body, an `if` arm, a `let` body) is a body leaf equated with `result` under its own path condition (`MAP-IF-1`), so the identity on `bytes`, an `if` that returns a parameter beside a `bytes-set`, `map-put` or call arm, and a recursive fill that returns its parameter at the base case are body-faithful. A map call leaf is split into its two arrays only when the callee's contract names a map op (`CALLEE-MAP-RET-SORT-1`); a `let`-bound bytes or map leaf, a `let` alias of a map parameter and a `match` whose arms return maps still fall back. The asserted-and-unearned reading applies to the `0 ≤ select(m$val,k) ≤ 1` value-range fact a `map[k,bool]` binder carries, and applies to it permanently: that fact is established by the sealed `map-empty` / `map-put` constructors and is uniform over the type's inhabitants rather than parametric in an index, so there is nothing to earn and nothing to export; that arm of the wildcard restriction (§3.4.6) extends `admits` to the map class at both the argument and return seams, with no reaching-SAFE witness for this arm (a measured class member, not a demonstrated exploit). **`(bytes-zero)` establishes its own length rather than borrowing it**: the constructor's VC node carries the axiom `bytesLen(result) = n`, read off the determining `-> bytes[n]` return the type checker already requires (§13.12). That axiom is what makes the length derivable at all, since the const array is a total function in the array theory carrying no length, so `bytesLen` applied to it is otherwise uninterpreted. **`Σ_auto` is unchanged by it.** No new symbol, sort, or theory is introduced: `bytesLen` is the family-1 UF the array class already declares and the const array is already the `bytes-zero` reflection, so the completeness statement above stands as written and no wider fragment is admitted. What the axiom adds is a trust-channel dependency rather than a decidability one. It is valid because codegen reads the same annotation to emit an n-length zero value, so it rides the `codegen_semantics_version` stamp, the same category as `bytes-set`'s length-preservation fact, and it is disclosed on the trust report as a `codegen-determined` builtin axiom (§13.12).
- **The byte type of any length — exact where it can be, partial and abstracted elsewhere.** A `bytes` binder takes the same `byteArraySort` and the same `bytesLen` symbol as a `bytes[n]` binder, but declares no length, so it has no length fact until a `pre` or an operation supplies one. `bytes-length`, `bytes-get` and `bytes-set` reflect on it exactly as above, in a body and in a clause. Every other byte operation is outside the fragment in a `pre` or `post`, so the clause is contract-only (`Refused by: app:<name>`). In a body, `(bytes-widen b)` is the identity on `b` and adds no assumed post, so a length fact transfers only if `b` already had one. `bytes-make`, `bytes-tabulate`, `bytes-slice`, `bytes-concat`, `bytes-concat-many`, `bytes-to-list` and `bytes-from-string` reflect only partly: each result is a fresh term with a length fact (§13.12) and no content fact. The solver therefore knows only part of what they return, and an UNSAFE answer whose failing check depends on such a result falls back with `Refused by: abstraction:app:<name>` instead of refuting (§5.3.4): the result, or a value computed from it, reaches the goal or a path condition such as a branch guard. A failure that does not depend on one is `refuted`: every hypothesis that the failing check depends on is the authored one, and the cited site may follow an earlier failing check on the same input (`CALL-RESULT-MARK-1`). The exact length of a `bytes-make`, `bytes-tabulate`, `bytes-slice`, `bytes-concat`, `bytes-to-list` or `bytes-set` result is known when its inputs do not depend on such a result, so an index at a slice's length is refuted (`ABSTRACTION-LEN-EXACT-1`); `bytes-concat-many` and `bytes-from-string` state only a bound. `bytes-from-list` and `bytes-to-string` are not reflected: their `Result` has an array payload, which `admissiblePayload` refuses, so a caller falls back with `Refused by: app:<name>`. `(bytes-make n v)` states `bytesLen(result) = n` and nothing about its content (`BYTES-MAKE-ALIAS-1`): v0.40.0 reflected it as the constant array of `v`, which made two makes with one fill one solver term and proved any post. `Σ_auto` is unchanged: no new symbol, sort or theory. Design record: [`docs/design/byte-io-proposal.md`](docs/design/byte-io-proposal.md) Rev 2, Part 4, with Amendment Rev 2a.
- **Bit and character-code builtins — exact or refused.** The three exact bit forms of §13.7a are linear terms (`e · 2^c`, `e div 2^c`, `e mod 2^w` with a ground positive divisor), so they stay in QF-LIA; every other bit form refuses. In a body, `string-code-at` is the uninterpreted function `strCode(s, i)` with the ground range fact `0 ≤ strCode(s, i) ≤ 1114111`, and `string-from-code` is a fresh string `r` with `strLen(r) = 1`; both pres are PROVE-polarity call-site obligations. The two facts are sealed-builtin axioms (§13.12). Because the solver knows only part of what these two return, an UNSAFE answer whose failing check depends on one of their results falls back rather than refuting (§5.3.4); `strLen(r) = 1` of a `string-from-code` result is exact and does not make a check depend on it. In a `pre` or `post` the two character builtins are outside the fragment: the clause is contract-only.
- **Abstracted products — sound, not complete.** A product of two non-constant `int` terms is normalized to a polynomial, and each monomial becomes one free integer symbol, with a fixed set of ground theorems of integer multiplication, the family `product-facts` (F1 to F11: sign, zero and one, growth, monotonicity, the integer row step, literal bounds, squares, equation links, congruence and literal factors). The set does not change when conjuncts are reordered, when the sides of an equation are exchanged, or when a variable is renamed. SAFE is a proof of the property, resting on `int-unbounded-1`. UNSAFE is not: the function is `refuted` only when an interpreted solver query (native z3) gives a model that an exact evaluation confirms, and otherwise it falls back (§5.3.4). Such a model is a counterexample to the verification condition; a callee result in it is assumed. A constraint over a stated limit (degree 6, closure 256, size 256, 32 settled forms) refuses with `nonlinear:*`. A constraint with more than 64 product pairs loses its monotonicity and congruence facts, and every product in scope counts toward that, related to the goal or not. Nothing here is outside the trust of `verified`. No class of programs is claimed complete; the witness table (`scripts/tests/fixtures/mul_var_1/`) is the coverage evidence. **`Σ_auto` does not widen:** a VC that holds a product is class (b), nonlinear, for every consumer of the fragment classification (the contract-fragment class, obligation-mining strength, CLASSIFY-MEASURE and the `refine` reuse check), so a product contract stays `non_qf_lia`. An `if` in a `pre` or `post` stays outside the fragment, with or without a product (`CONTRACT-IF-1`). Design record: [`docs/design/mul-var-proposal.md`](docs/design/mul-var-proposal.md) Rev 3b.
- **Abstracted divisions — sound, not complete (`DIV-VAR-1`).** A `/` or `mod` by a non-constant divisor gives each pair `(e, d)` a quotient symbol `q` and a remainder symbol `r` (printed `div##k` and `mod##k`), with a fixed set of ground theorems, the family `division-facts`: D0, Euclidean division (`d ≥ 1 ⟹ e = d·q + r ∧ 0 ≤ r ≤ d − 1`); G, the Galois connection of floor division (`d ≥ 1 ⟹ (d·t ≤ e ⟺ t ≤ q)` and `d ≥ 1 ⟹ (q ≤ t ⟺ e ≤ d·t + d − 1)`, for each `t` in a trigger set); and D4, congruence between two pairs. The facts are added in the same pass as `product-facts`, over the same rule closure, and have the same three invariances. Every evaluation point owes `d ≥ 1`: in a body it is a call-site obligation (`call-pre:/`, `call-pre:mod`), and in a clause it is a definedness entry (below). SAFE is a proof of the property. UNSAFE is `refuted` only when native z3 gives a model that an exact evaluation with Haskell `div` and `mod` confirms; the native query assumes `d ≥ 1` only for a divisor whose obligation was proved. A constraint with more than 32 division pairs refuses with `nonlinear:/`. `Σ_auto` does not widen: a VC that holds a division is class (b), nonlinear, as for a product. `rem` stays refused. Design record: [`docs/design/image-library-proposal.md`](docs/design/image-library-proposal.md) Part C.
- **Outside — no completeness.** Nonlinear integer arithmetic (a `/` or `mod` by a ground divisor `≤ 0`, and a product or division the classes above refuse) is QF-NIA, undecidable (Matiyasevich 1970, Hilbert's 10th); the decidable real case (QF-NRA, Tarski) does not apply, since `int` is a mathematical (unbounded) integer, so these route to `?proof-required`. The boolean-builtin class (`regex-match`, and the other three `regex-*` builtins on the same ground) needs an SMT string/regex theory and is not auto-discharged. `string-lower`, `string-upper`, `string-compare`, `list-sort`, `list-sort-by`, `list-reverse`, `map-keys`, `map-entries` and `regex-replace-all` are uninterpreted: a caller falls back (`Refused by: app:<name>`). So is `compare` at any type other than `int` and `bool`, where it unfolds (below).

**Generic definitions are verified per instance (§3.5).** `verify` walks from every non-generic definition through its calls and collects each pair of a generic `def-shell` and its type arguments, with aliases expanded; rule 2 of §3.5 makes the set finite. Each pair becomes an ordinary `def-shell` copy named `f@[T…]`, with the type arguments substituted into parameters, return, `pre`, `post`, `decreases` and annotations, and a call to another generic in it goes to that generic's copy. The copy is emitted and verified exactly as a hand-written definition would be, so a refinement alias as a type argument states its obligations in the copy through `augmentContractPre` and `augmentContractPost` (§3.4.1): `pick-min@[PositiveInt]` assumes `x > 0 ∧ y > 0` and proves `result > 0`. A type argument that nothing fixes is specialized at `int`, which is sound because the type is unobservable (AMBIG-TVAR-1). The generic source itself is never emitted; with no instance it is reported `unverified (generic, not instantiated)`, and if it owes a check the headline names it and `--strict-verified-core` fails (§5.3). A call in a definition, in a `check` or in a `def-main` slot gives an instance. A generic named as the value of a slot, as in `:done? f`, is read at the type of the state when the step gives a known one; otherwise it gets no instance there and is named. A `pre` that nothing checks at such a use is an edge from `def-main` to the copy, `def-main -> need@[bool]` (§5.3.4). An imported generic is not named: it is the library's own result. `verify` prints `generics: N definitions, M instances` (JSON: `generics` with `definitions`, `instances` and `per_definition`). The copy of an imported generic is verified in the importing module's run and stored in its sidecar. **`compare` unfolds definitionally** at `int`, to `(if (< a b) -1 (if (= a b) 0 1))`, and at `bool`, with `false < true`, in a body, a contract or an `if` guard, so it stays QF-LIA with no assumed post and no new axiom; `Σ_auto` and the sealed axiom set are unchanged. At a pair whose components are `int`, `bool` or such a pair, it unfolds lexicographically through the `Pair2` selectors, with equality only at `int` and `bool` components; at `string`, and at a pair with a `string` component, it is uninterpreted and the caller falls back. A property over a generic is tested at a concrete instance, and its `tested` record lands on that copy only (§5.3.4).

**Opaque calls add no symbol.** A call to an uncontracted function, whether named or made through a function-typed parameter of the function being verified, is translated as a fresh result variable at the return type's sort, with no assumption on it and no `pre` to prove; it is hoisted out of an `if` condition, an argument or a scrutinee like any call. `(def-shell min2-by [le: (fn [int int] -> bool) a: int b: int] -> int (post (or (= result a) (= result b))) (if (le a b) a b))` proves, because its post holds whatever `le` returns. The variable is a declared binder, not a function symbol, so `Σ_auto` is unchanged. **Two calls with equal arguments return equal results (`CALL-CONGRUENCE-1`).** For each pair of calls to one callee on one path, the later call assumes `(not (a1 = b1 && ...)) || (r1 = r2)` over the two argument lists and the two result variables. This covers a named callee, contracted or not (self-calls included), and a call through a function-typed parameter, when every declared parameter type and the declared return type is `int`, `bool` or `string`. A `float`, any other type, or a type named through an alias takes no part. Two calls pair by the callee's binder after alpha-renaming, so a local binder that shadows a parameter never pairs with the parameter. `(def-shell t [le: (fn [int int] -> bool) a: int b: int] -> int (post (= result 0)) (if (le a b) (if (le a b) 0 1) 0))` proves. The fact needs a deterministic callee: a `haskell.*` export reached through a `def-shell` wrapper or passed as a function value is trusted as deterministic within one run, which the trust report lists under `ffi_assumptions` (§4.4.4, §7). A pair the rule does not cover gets two unrelated variables, so a post that holds only because they agree is not proved: the function falls back with cause `abstraction-unsafe` (§5.3.4), not `refuted`. A refinement on the parameter's argument or return types is neither assumed nor proved, because `check` does not enforce it where a function value is passed: a `use-pos` whose post rests on `f`'s `PositiveInt` return is refuted. Only parameters are covered; a call through a `let`-, `match`- or lambda-bound function value falls back. At a call to a named callee, an argument in a function-typed position (a variable, a named function or a lambda) is not translated. No translated clause of the callee can mention that parameter, since an application of it is outside the fragment and `=` on functions is a `check` error. A `pre` or `post` that applies a function-typed parameter stays outside the fragment.

**Emission side-condition (path-(a)).** The measure-class completeness is contingent on emitting the range bound as **ground facts `m(t) ≥ 0` per occurring measure-term `t`**, not as a quantified axiom `∀s. m(s) ≥ 0` left to E-matching — the quantified form forfeits completeness (the solver may return `unknown`). This extends the measure discipline of §3.4.4.

> [!IMPORTANT]
> **The production Lean verification path is deferred; an experimental `--leanstral` demo path ships.** SMT verification (Z3/liquid-fixpoint) produces `verified`; the opt-in, experimental `--leanstral` path produces **`verified-lean`** (`DLVerifiedLean`) — a *distinct* evidence kind, a **peer** of SMT `verified` (§5.3.4), kernel-checked by Lean 4 + Mathlib — for a **faithfully-translatable** obligation only (the demo class is nonlinear arithmetic). This is **not** the production tier: faithful translation across all escape classes remains deferred to the production tier (see [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md)). No SMT-`verified` claim rests on Leanstral, and a `verified-lean` result requires a live kernel check against a local Lean 4 + Mathlib project — it fails closed without `LLMLL_LEANSTRAL_API_KEY` + that project, and the `sanitizeProof` guard rejects any degenerate (`sorry`/`admit`/empty) proof term. A post reads `verified-lean` only while its `.proof-cache.json` entry's `obligation_hash` equals the hash of the live obligation: after an edit of the function or its contract, the post renders `asserted` until `--leanstral` runs again. The hash is of the theorem LLMLL emitted, not of the file the kernel checked, and nothing yet checks that the file proves that theorem or uses no axiom beyond Mathlib's; `isTaintedProof` screens axioms by substring only (`LEAN-STMT-BIND-1`, open). Until that row closes, `verified-lean` records that a Lean file type-checked, not that this obligation was proved. Every SAFE `verify` and every `llmll trust-report` render apply this check. Obligations outside the demo's faithful-translation class — including general inductive properties — remain tracked as `asserted` with explicit `?proof-required` holes until the production tier ships.

#### 5.3.4 Body-Faithful Verification

The `.fq` emitter encodes function bodies as verification conditions for functions in the decidable `Σ_auto` fragment (QF-LIA + measure + acyclic-datatype + array + Bool, §5.3.3). For a function with postcondition Q, precondition P, and body B, the emitter generates constraints of the form:

```
P ∧ (result = ⟦B⟧) ⟹ Q
```

where ⟦B⟧ is the body's symbolic translation into the liquid-fixpoint constraint language. This closes the faithfulness gap: when both the contract and the body are in `Σ_auto` (§5.3.3), `DLVerified "liquid-fixpoint"` with `erBodyFaithful = True` means "the implementation satisfies the contract for all well-typed inputs on which it terminates", relative to the callee contracts and builtin axioms it assumes; it is total correctness when no undischarged recursive cycle is reachable (§4.2).

Body-faithfulness (VC emitted) is necessary but not sufficient: `DLVerified "liquid-fixpoint"` is assigned **only when liquid-fixpoint returns SAFE on the body VC** `P ∧ (result = ⟦B⟧) ⟹ Q`. A body-faithful VC the solver reports UNSAFE is *refuted* (§4.4) — not *unproven* — and assigns no `verified` evidence; it writes no `.verified.json` entry, except under the abstraction rule below. Under QF-LIA confinement the SAFE verdict is a decidable side-condition on the fixed VC (liquid-fixpoint/Z3 is a sound-and-complete decision procedure for the fragment), not a quantifier over solver runs.

**Abstraction verdict.** When the solver answers UNSAFE and every failing constraint of a function holds two or more call results of one callee (a contracted function, a self-call, or a call through a function-typed parameter) that congruence does not cover (§5.3.3, opaque calls: a parameter or return type other than `int`, `bool` and `string`), the function is not reported `refuted`. Each such call gets its own result variable and nothing says that equal arguments give equal results, so the counterexample may need the two calls to disagree, which no pure function does. The function falls back with cause `abstraction-unsafe`, and `W-BODY-FALLBACK` names `abstraction:app:<callee>` with the repair hint `If two calls to '<callee>' take equal arguments, bind one call with let and reuse its result.` `verify` prints `abstraction fallback: <fn> (abstraction:app:<callee>)`; `verify --json` gains the optional key `abstraction_fallback` (`{<fn>: "abstraction:app:<callee>"}`), and `solver_verdict` is the effective verdict. `--strict-verified-core` refuses the function after the solver (`strict_errors` cause `fallback`), `patch` writes such a fill and reports it as not proved, and the proof artifact keeps the raw `solver_result`, so replay still reproduces. The rule covers a `decreases` or descent constraint too: such a function falls back with `W-DECREASES-UNDISCHARGED`. A failing constraint with a single call keeps `refuted`, except for the two character builtins below, and a function with any failing constraint outside the rule keeps `refuted`. The cost: a false `post` whose only refutation needs two self-calls also falls back instead of being refuted (`ABSTRACTION-VERDICT-1`; since `CALL-CONGRUENCE-1`, only for callees that congruence does not cover). **One result is enough for a partly reflected builtin.** The reflection of `string-code-at`, `string-from-code`, `bytes-make`, `bytes-tabulate`, `bytes-slice`, `bytes-concat`, `bytes-concat-many`, `bytes-to-list` and `bytes-from-string` is partial (§5.3.3). A failing constraint falls back with `abstraction:app:<name>`, with no call count, when the failing check depends on such a result: the result, or a value computed from it through a recorded fact, occurs in the goal or in a path condition (a branch guard, a `pre` conjunct, the result equation). A function parameter never carries the dependence, and a constraint that holds a kvar falls back (fail-closed). The hint reads `The verifier knows only part of what '<name>' returns, so the counterexample may be one no run can produce.` So `(+ (string-code-at s 0) (string-code-at s 5))` under only `(> (string-length s) 0)` is refuted at the second call (`CALL-RESULT-MARK-1`). The exact length of a result counts as known when its length equation reads no partially known value (`bytes-slice` `e − s`, `bytes-concat`, `bytes-to-list`, `string-from-code` 1, `bytes-make` `n`, `bytes-tabulate` `n`, `bytes-set`), so `(bytes-get row w)` with `row = (bytes-slice b 0 w)` is refuted (`ABSTRACTION-LEN-EXACT-1`). When some failing check of a function does not depend on such a result, the function is `refuted`, and a failing check that does is printed as a warning with the diagnostic kind `lh-may-fail`, not cited. The cost: a check behind a branch guard that reads such a result keeps the fallback, as in `(if (> c 64) (string-code-at s 5) c)` with `c = (string-code-at s 0)`; so does a `let`-bound index read twice through a slice (`CONE-DEF-DIRECTION-1`). The run-time check still stops each one.

**Payload-fact verdict.** A refinement on a `Result` or sum payload is available in a `match` arm when the verifier assumes it. Two cases are not assumed: the callee has no `post`, or the refinement is inside a pair, a list or a nested payload. When every failing constraint of a function depends on a value computed from such a payload, the counterexample may be one that no run can produce. The function is then not `refuted`: `verify` prints `abstraction fallback: <fn> (payload-fact:<name>)`, exit 0, and `--strict-verified-core` exits 1. A failure on a value that is not computed from the payload keeps `refuted`. The cost: a true violation that reads the payload is also reported as not proved. To prove the function, give `<name>` a `post`, or test the value in the arm (`PAYLOAD-FACT-DROP-1`).

**Product verdict.** A failing constraint that holds a product of two non-constant terms (§5.3.3) is rechecked by native z3, with the product interpreted and the product facts dropped (rlimit 10000000, 5 s). Only a `sat` whose model passes exact evaluation of the VC gives `refuted`, exit 1, and `verify` prints the model under the `refuted` error, with source-level names only:

```
error: body verification of 'mv-m1' failed — implementation does not satisfy postcondition (constraint #0)
   VC counterexample: h=1 r=2 result=0 w=2 x=2 y=0. Callee results in it are assumed, not computed.
```

A native `unsat` never gives `verified`. Any other answer leaves the function in fallback with cause `abstraction-unsafe` and construct `abstraction:nonlinear:*`; `verify` prints `abstraction fallback: <fn> (abstraction:nonlinear:*)`, and `W-BODY-FALLBACK` reads:

```
W-BODY-FALLBACK mv-w23: the post is not proved. A product is in the failing constraint.
  Refused by: abstraction:nonlinear:*   at /statements/1/body
  Product facts did not prove it. Native z3 found no counterexample.
  The post stays a run-time check. A strict-core def that calls mv-w23 will be refused.
```

The third line names the pair limit instead when the constraint is over it, and a product over a limit refuses with `Refused by: nonlinear:*` and `This constraint is over the limit for products after its equations are applied.` A refused product in a `pre` falls back as `contract-pre-outside-fragment`. The recheck runs in `verify`, `patch` (a fill that falls back is reported `'f' was not proved: a product is in the failing constraint, and native z3 found no counterexample (abstraction:nonlinear:*). Its postcondition was assumed.`), `diverge-report` and `--cdp`, where a mutant is killed only by a validated `sat`. `replay-artifact` on a product artifact requires the stored VC byte for byte, reruns the recheck, and fails closed when a recorded `refuted` or `ill-defined` verdict does not reproduce. A definedness constraint that holds a product and fails without a validated model gives `welldef:abstraction:nonlinear:*`.

**Division verdict.** A failing constraint that holds a division by a non-constant divisor (`div##k` or `mod##k`, §5.3.3) is rechecked the same way, in the same native z3 query, with `/` and `mod` interpreted by Haskell `div` and `mod` and the division facts dropped. A first query assumes `d ≥ 1` for each divisor whose obligation was proved. When it confirms no counterexample, a second assumes `d ≥ 1` only under the conditions where that was proved, so a division guarded in one branch says nothing about another branch (`DIV-BRANCH-REFUTE-1`); if its model divides by 0, a third excludes such models. A model with a divisor of 0 is unreadable and gives no refutation, so a function that fails can still be reported as not proved, also when it fails at other inputs (open: `ZERO-DIVISOR-MODEL-1`). The limits are shared with products and hold for each query: rlimit 10000000, 5 s. An unprovable true claim falls back with construct `abstraction:nonlinear:/`, and `W-BODY-FALLBACK` names a division:

```
W-BODY-FALLBACK k: the post is not proved. A division is in the failing constraint.
  Refused by: abstraction:nonlinear:/   at /statements/0/body
  Division facts did not prove it. Native z3 found no counterexample.
  The post stays a run-time check. A strict-core def that calls k will be refused.
```

(`(post (= (mod (+ i w) w) (mod i w)))` under `(pre (and (>= w 1) …))`.) A constraint with more than 32 division pairs refuses with `Refused by: nonlinear:/` and `This constraint is over the limit for divisions after its equations are applied.` A constraint that holds a division by a constant divisor below 1 refuses with `Refused by: nonlinear:/` and names it: `A division in it has the constant divisor -2, below 1; the solver's division differs from the run time's there.` In a body, each `/` and `mod` by a non-constant divisor owes `d ≥ 1` at its call site, with the tag `call-pre:/` or `call-pre:mod`. A failure is an error, or an `lh-may-fail` warning when the counterexample uses a value the verifier knows only in part:

```
error: the divisor of '/' in 'row-of' is not proved to be at least 1 (call-pre:/) (constraint #1)
```

`patch` reports such a failure as `callee-precondition-unmet` with `callee` `"/"` or `"mod"` and `required_pre` `(>= <divisor> 1)`, and a fill that falls back as `'f' was not proved: a division is in the failing constraint, and native z3 found no counterexample (abstraction:nonlinear:/). Its postcondition was assumed.` `replay-artifact` reruns the native recheck for a VC that holds `div##` or `mod##` as well as one that holds `mul##`. A variable `/` or `mod` in a `?proof-required` predicate gives the warning `?proof-required predicate contains a division by a non-constant divisor: verify may prove it with the division facts; where they do not, Leanstral obligation required`, and no `non-linear-contract` hole. The trust report lists the fact family `division-facts` for a function whose VC holds one.

**A refused call-pre keeps a refute-only copy.** When the product pass refuses a call-site precondition constraint (a product, a refused division, or a limit), it keeps a copy whose goal is the callee pre's conjuncts before the first one that holds a product or a refused division, in source order. The run time evaluates the pre's `and` from left to right, so a false conjunct in that prefix stops the call before the division runs. An UNSAFE answer on the copy refutes the function, which stays in fallback; a SAFE answer proves nothing. With `vf.f`'s pre `(and (>= y 1) (> (/ x y) 0))`, the call `(vf.f 7 (- 0 2))` in `vg.g` is refuted, exit 1, with `error: call-site precondition of 'vf.f' not satisfied in 'g'`, and at run time stops with `Precondition violated in f` (`DIV-WD-REFUTE-LOST-1`). No copy is kept when the prefix is empty, when every prefix conjunct is true on its face, or for a function that the free-variable or name-collision guard routed. A failing copy that carries an abstraction, callee-post-unassumed or uncleared product mark refutes nothing.

**Callee-post verdict.** A call whose callee `post` the verifier does not assume in full leaves an authored hypothesis out of the caller's VC: the post is outside the fragment, or a call-site sort guard drops a conjunct, and the call result is a fresh variable with no fact. An UNSAFE answer on such a constraint is not a disproof. A function is reported `refuted` only when every hypothesis that a failing check depends on is the authored one. When every failing constraint of a function holds such a call result or the calls of the abstraction verdict, and not every one holds only the latter, the function falls back with cause `callee-post-unassumed` on the same path. `W-BODY-FALLBACK` names `post-unassumed:app:<callee>` (qualified for an imported callee, `post-unassumed:app:xlib.pos-only`) and adds `The solver's counterexample may need a fact from the post of '<callee>', which the verifier did not assume at this call. A callee post is assumed only when all of it is inside the decidable fragment.` `verify` prints `callee-post fallback: <fn> (post-unassumed:app:<callee>)`; `verify --json` gains the optional key `post_unassumed_fallback` (`{<fn>: "post-unassumed:app:<callee>"}`). `patch --require-proof` refuses such a fill with `PatchNotProved`, and the proof artifact keeps the raw `solver_result`. A caller wrong for another reason, or whose callee post is assumed in full, keeps `refuted`. The cost: a caller wrong only where the unassumed callee post would decide it falls back instead of being refuted (`CALLEE-POST-UNASSUMED-1`). A callee post atom that compares a parameter of a sum with a nullary constructor, `(= p C)`, is assumed at a call whose argument is a constructor literal (decided by the constructor) or a parameter the caller matches (as its tag test); with any other argument, or against a payload constructor term `(C e…)`, the post is not assumed (`CALLEE-POST-CTOR-EQ-1`). Preconditions are not rewritten this way.

**A `match` in a clause** is in the fragment only when every arm is a boolean term and at least one arm is more than a bare variable. Any other arm, a catch-all included, makes the owning function fall back with `Refused by: match`. A call falls back, and is listed `call-pre unchecked`, when the callee's `pre` reads a `map[int,bool]` value as a boolean other than in a direct `=` or `!=` against a bool literal or another such read.

**Clause well-definedness.** The solver reads `map-get`, `bytes-get` and `bytes-set` as total array operations; at run time each is partial (§13.12). An exact bit form (§13.7a) in a clause is partial in the same way, with `π` = `e ≥ 0` over its operand: `(post (= result (bit-shl x 3)))` with no pre on `x` is `ill-defined`, `(bit-shl x 3) needs (>= x 0)`. So is a `/` or `mod` by a non-constant divisor, with `π` = `d ≥ 1`: an unguarded `(pre (= (/ e d) q))` is `ill-defined`, `the pre of 'unguarded' is not defined where it is evaluated: (/ e d) needs (>= d 1)`, and the guarded `(pre (=> (>= d 1) (= (/ e d) q)))` sends no definedness constraint. So for each such operation in a translated clause, `verify` emits a definedness obligation `C ⟹ π`: `π` is the operation's precondition (`map-has m k`; `0 ≤ i < bytesLen(b)`; for `bytes-set` also `0 ≤ v ≤ 255`), and `C` is the clause's short-circuit context, the earlier operands of `and`, `or` and `=>` and the arm of a `match`. The constraints carry the clause tags `wd-pre` and `wd-post`. An obligation whose `π` is, conjunct by conjunct, already a conjunct of `C` or of the path's hypotheses is a tautology and is not emitted, as in `(and (map-has m k) (> (map-get m k) 0))`; the check is syntactic, and every other obligation is emitted. `wd-pre` is emitted for a function whose `pre` and `post` both translate and that no contract-level guard refuses; `wd-post` is emitted on each path of such a function that has a body VC. A function with no `post`, a hole body and a `letrec` get none, and the run-time guard (§4.4.2) is their only check. Where a caller assumes a callee's `post`, it also assumes that post's definedness conditions, except those whose `π` is in their own `C`. For a `/` or `mod` by a non-constant divisor in that post, the condition assumed is `d ≥ 1` only when the callee is an imported function whose post is at a positive tier (`verified` by liquid-fixpoint or Lean) in its sidecar, read through the staleness gate (`ProgramGraph.importProvedFns`); for any other callee it is `d ≠ 0`, because a post that held at run time shows only that its divisions did not stop (`DIV-POST-WD-EVIDENCE-1`). A name the entry module defines is never in that set. `verify`, the proof-artifact recheck and `patch` use the same set. The verdict is decided per function. A failing constraint is **complete** when every hypothesis is the authored one, and **marked** when it holds a callee result whose `post` was not assumed or the calls of the abstraction verdict. A complete failing definedness constraint makes the function `ill-defined` (§4.4), exit 1, with the diagnostic `the post of 'mk' is not defined where it is evaluated: (map-get result 3) needs (map-has result 3)`. This does not need a body VC, so a function whose body falls back can be `ill-defined` and keep its fallback cause. When every failing constraint of a function is a marked definedness constraint, the function falls back with cause `clause-welldef-unproved` and construct `welldef:<inner>`, `verify` exits 0 and warns `W-CLAUSE-WELLDEF-UNPROVED`. The hard markers `ill-defined`, `measure-not-decreasing` and `refuted` count complete constraints only, and are reported in that order. When a definedness constraint of the function fails, the `refuted` and `measure-not-decreasing` texts say that the counterexample may sit at a point where the clause is undefined.

**Self-comparisons.** A goal that compares a term with itself is decided before the solver: `=`, `>=` and `<=` hold and `!=`, `>` and `<` fail on two structurally equal operands, because every solver term is a total function of its symbols. So `(post (= k k))` verifies and `(post (> k k))` is refuted, and the same holds for a call-site pre and a refinement. liquid-fixpoint reduces such a goal to `true` itself and then stops the whole file with `RHS without single conjunct`; it no longer receives one (`POST-SELF-EQ-1`). Definedness is a separate obligation: `(post (= (/ k d) (/ k d)))` with no `pre` is still `ill-defined`.

**Name-collision fallback.** The `.fq` printer maps a source name to a solver symbol, and the map is not injective: `a-b`, `a?b`, `a.b` and `a_b` print alike (a binder can no longer be spelled with `.`, §2.2). A constraint in which two source names print as one symbol, one name is bound twice, or a binder spells an internal name (`result`, `v`, `_bv_*`, `strlit_*`, `ctor_*`) could identify two values, so a false program could verify. The owning function's body VC is withdrawn: it falls back with cause `fq-name-collision`, its post is assumed, and `verify` raises `W-FQ-NAME-COLLIDE`, which names the clashing spellings. A flagged constraint that no function owns makes the run a file error, exit 1, with no sidecar. A parameter named `v` does not clash: a `v = t` refinement whose `t` names `v` uses another refinement variable. A source binder can no longer spell a `_bv_*` name: both parsers refuse it (§2.2, `BV-NAME-RESERVE-1`), because a parameter such as `_bv_y_0` was not flagged when a `let` in its body made that binder, and the function could verify falsely. `_bv_*` stays in the list for any path that still reaches it. Constructor and field names are checked the same way (`FQ-CTOR-SYM-COLLIDE-1`): two constructors whose names differ only in case, `-` or `_` (`Mu-a` beside `Mu_a`), or a constructor spelled like another constructor's field selector (`Ab_0` beside field 0 of `Ab`), print as one symbol. The datatype, and every datatype with a field of its sort, is left out of the solver file; each function that uses it falls back with cause `fq-name-collision` and `W-FQ-NAME-COLLIDE` names the spellings; the other functions of the file keep their verdicts. Rename one of the names. **Names of the solver.** A binder may have the name of a solver keyword (`data`, `mod`, `class`, `in`, `as`): the printer escapes it. A binder with the name of a function that the solver defines (`concat`, `extract`, `repeat`, `strLen`, `not`, `app`, `Set_*`, `Map_*`, `bv*`) collides in the same way: each function with a constraint that reads it falls back with `fq-name-collision` and `W-FQ-NAME-COLLIDE`, and the other functions of the file keep their verdicts (`FQ-RESERVED-NAME-1`). A user sum whose name prints as a sort the emitter or the solver owns (`Lst`, `Str`, `Flt`, `Jsn`, `Map_t`, `Pair2`, `Result`, `Int`, `Bool`, `Real`, `BitVec`, `Set_Set`, `Map`, `Set`, `int`, `bool`, `unit`, `real`) collides with that sort the same way, local or imported.

**Coverage:** `ELet` with alpha-renaming (shadowing-safe; a pair pattern, nested to any depth and with `_`, is read as `first` and `second` of the value, which is evaluated once; a pattern that holds a constructor or a literal, or binds a name twice, falls back with `Refused by: let-pattern`, `LET-PAT-HANG-1`), `EIf` with path-sensitive constraint emission (an `if` in argument or operand position is first lifted to a fresh `let`, `IF-ARG-1`; an `if` inside a lambda body is not; a `let`-bound `if` whose condition and arms are pure, with both arms int or both bool, is one binding, an `ite` at int and `((not c) || a) && (c || b)` at bool, `PATH-CAP-TERM-1`), `EApp` to contracted functions (assume-guarantee), `EApp` to an uncontracted function or through a function-typed parameter (an opaque result, §5.3.3), an **n-arm sum `EMatch`** — `Result`, or a user ADT of **any arity** whose arms are nullary constructors or single-payload constructors whose payload is an admissible scalar (`int`, `bool`, `string`) or is not used in its arm (the int-tag discriminant is naturally n-ary — arm *i* guards on `<v>$tag = i`, the final arm or a wildcard is the `¬prior` else) — **at any nesting depth** (under `let`/`if`, nested within another arm, and **sequentially** — a multi-path match bound in a `let` and threaded into a following match), over a scrutinee that is a parameter, a `let` alias of a sum parameter, a `first`/`second` projection of a declared pair parameter, or a `let`-bound call result at a datatype sort (a scrutinee with a datatype value links each arm to it, `tag = k ⇒ v = Cₖ p`, an unused payload through a skolem at its field sort; any other scrutinee falls back), consuming the matched payload's declared refinement, an **admissible-sum constructor application** `(Ctor e)` (via the datatype theory §5.3.3), and all QF-LIA operators. The type checker enforces match exhaustiveness only when it knows the scrutinee's type. For a scrutinee of unknown type (a call to a `def` with no return annotation, or a `let`-bound value of one) the verifier lowers a constructor match only when its arms name every constructor of the sum or hold a catch-all; otherwise the function falls back with `Refused by: match`. Before v0.49.0 the last arm was read as the else, so such a match could verify and the run stop with `non-exhaustive match` (`ENUM-MATCH-EXHAUST-1`). Each arm's tag and payload binders are declared in every constraint of the function, including the call-pre and descent constraints of a call inside the arm (`ARM-CALL-FREEVAR-1`), and a payload binder's declared refinement is assumed only under its own arm's tag, as `tag ≠ k ∨ p` (`PAYLOAD-REFINE-GUARD-1`). A scrutinee that is not a parameter is keyed on its `let`-renamed binder, never on its source name, and takes its tags from the declaration order of its sum type; a match whose arms do not all name constructors of one sum falls back (`SCRUT-SHADOW-TAG-1`, `SCRUT-UNSEEDED-TAG-1`). A `match` on a `let`-bound sum value (a constructor, an alias of one, or a datatype-sorted call result) links the match tag to the value with the datatype's `is$` testers, which hold on every run. A wildcard or other arm that no run reaches is no longer reported REFUTED, and a `let` alias of a constructor no longer crashes the solver. A payload arm on a `let`-bound value is now translated instead of falling back. An enum or alias-sum call result keeps the range-only tag. Testers are emitted for sums declared in the file and for imported sums the file reaches, which the importer's `.fq` declares (`SCRUT-UNLINKED-REFUTE-1`, `SCRUT-IMPORTED-TAG-1`, `XMOD-CTOR-POST-1`); a qualified constructor value `m.C` is the constructor `C`. A `match` written directly on an enum call result tests the call's value, and an enum call result carries its tag range `0 <= v <= n-1` (`SCRUT-CALL-ENUM-1`). A catch-all arm `(x body)` binds `x` to the matched value in `body`, shadowing any outer `x`. The match's tag fact also reaches the call-pre and descent constraints of a call inside an arm, so a call in an arm that no run reaches is not refuted on its callee's `pre` (`SCRUT-DEAD-ARM-PRE-1`). The arm links of a match on a `let`-bound value ride that fact, on the match's own path, so a match inside one `if` branch or one outer arm verifies instead of falling back with `W-FQ-FREEVAR` (`SCRUT-IF-FREEVAR-1`). A parameter of a sum declared in the file that is matched more than once, directly, through a `let` alias chain or in sequence, is declared at its datatype sort, so the payloads of the two matches are equal (`SCRUT-SEEDED-ALIAS-1`); an imported sum is covered, a recursive sum is not. A `let`-bound `Result` constructor is still declared `int` with no payload link, so `(let [[r (ok 5)]] (match r ((Success a) a) ((Error e) 0)))` can be refuted against a post that needs `a` (`SCRUT-RESULT-LET-1`). A post that references the **matched scrutinee's constructor** (`result = C₁ ⇒ sig = C₂`) discharges: the arm discriminant is a free int-tag equality `(= sig$tag k)` with a range fact, and a scrutinee-constructor desugar rewrites `sig = C` to `sig$tag = k` (QF-LIA; no datatype testers). A contract clause may also `match` on `result` or on a datatype-sorted parameter, and may test `(is-ok x)`: a match reflects as first-match implications over constructor equality with the datatype's selectors (`Success`/`Error` name `ok`/`err`), and `is-ok` as `x = ok (ok_0 x)`; a match on any other scrutinee refuses the whole contract. A constructor of a non-admissible (recursive) sum, a match on a sum that reaches a recursive type by any path (a carrier included), whether or not the arm uses the payload, `letrec` (own body), and non-linear expressions other than a product (§5.3.3) fall back conservatively to contract-only verification. So does a function that builds a constructor of a sum recursive through a pair or `Result` field, whose field sort is collapsed (`W-BODY-FALLBACK`, refused by `ctor-carrier-collapse`; `ADT-CARRIER-SORT-1`). A refined payload of a sum is obliged where the sum is built, for every payload arm; when the argument is not a forwarded parameter with the same declared refinement, the obligation cannot be placed on the call's path, and the calling function falls back (`Refused by: payload-sub`) rather than being refuted path-blind (`PAYLOAD-INTRO-PATH-1`). An argument that is a call result (directly or through `let` aliases) is reflexive when its callee is a top-level function with a `post` whose declared return carries the same payload refinement (`CALLRES-PAYLOAD-SUB-1`). This rests on the return check: a function returning a sum or `Result` owes, at each return leaf and under that leaf's path and the pre, the declared payload refinement of the constructor it returns; a parameter or such a call result owes nothing, and a leaf that cannot be placed falls back (`Refused by: payload-return`) (`PAYLOAD-RETURN-CHECK-1`). A refinement nested inside an unrefined payload is not checked (`PAYLOAD-NESTED-RETURN-1`). Under the same callee conditions, a `match` on a call result (direct or a `let` alias) gives each payload binder of a refined arm that arm's declared refinement inside the arm only (`CALLRES-MATCH-PAYLOAD-1`). A `let` of an `if` whose branches are such calls carries each call's refinement on that call's branch (`PAYLOAD-FACT-DROP-1`).

**Compositional call-chain verification:** When a body-faithful function calls a contracted callee, the verifier:
1. **Proves** the callee's precondition is satisfied at the call site (PROVE polarity — caller obligation)
2. **Assumes** the callee's postcondition holds for the call result (assume-guarantee)
3. **Binds** a fresh symbolic variable for the call result

**A caller with no body VC.** A function whose body falls back, or that declares no post, emits no call-site obligation: nothing proves a callee's `pre` at its calls, and the runtime `pre` assertion is the only check there. `verify` names these calls on one line: `call-pre unchecked: <caller> -> <callee>, …`, where a callee reached through `open` is named module-qualified (`adjudicate.tally`). A callee passed as a value to a higher-order builtin counts. **A refined parameter type or a refined payload type is an implicit `pre` here** (`REFINED-PARAM-UNCHECKED-1`): with `[n: Pos]` and `Pos ≜ (where [n: int] (> n 0))`, the callee is listed and its caller obligation is `(> n 0)`, joined to an explicit `pre` by `and`; a refined payload gives `(match p ((C x) φ) (_ true))`. The run time does not assert an implicit `pre`, as it does an explicit one. **A sized `bytes[n]` parameter's length is an implicit `pre` too** (`LAMBDA-BYTES-LEN-1`): `mid [b: bytes[32]]` gives `(= (bytes-length b) 32)`; the run time does not assert it either (`BYTES-PARAM-RT-LEN-1`). An unsized `bytes` owes nothing, and the refinements inside a pair or a list element are not implicit `pre`s. The generator of a `bytes-tabulate` does not count: the caller's T2 obligation proves its `pre` at every index (§13.12), and a caller that falls back proves no T2 and is listed. **The line reports edges, not callers.** A body VC proves the `pre` of each direct call it translates and nothing else, so a body-faithful caller is listed too for a pre-carrying callee that it passes as a value or calls inside a lambda body: with `pos-le` carrying `(pre (> x 0))`, both `(min2-by pos-le a b)` and `(min2-by (fn [x: int y: int] (pos-le x y)) a b)` are SAFE and print `call-pre unchecked: … -> pos-le`. A call through a parameter or local binder names no function and is not an edge (§4.4.4). The trust report lists the callee's `requires` under the caller's `caller_obligations`. The headline counts these edges, so a SAFE run with one prints `⚠️`, not `✅` (§5.3), and the `--strict-verified-core` error names the callee of a no-post caller: `bad (no-post; call-pre unchecked: need)`. Three more kinds of edge are listed. A self-call is an edge when the caller has no body VC, or when the self-reference is in a lambda or is a value (`rec -> rec`). A call or a function value in any `def-main` slot (`:init`, `:step`, `:done?`, `:on-done`, `:status`) is an edge from `def-main` (`def-main -> need`): the harness calls these with run-time state, which nothing proves. An unchecked edge inside an imported function that the entry reaches is listed module-qualified (`lib.wrapi -> lib.need`); an imported function that nothing in the entry reaches is not. The exit status of a default `verify` does not change; `--strict-verified-core` fails every listed edge (cause `call_pre_unchecked`, below).

**Sequential chains.** For a path with contracted calls `c₁ … cₙ` in binding order (§4.7; chained via an `ELet` that binds a call result used by a later call, or by nested application), each call `cₖ`'s precondition is discharged under the accumulated context of the prior calls on its path:

```
guard_k  ∧  P_caller  ∧  ⋀_{i<k} Q_{c_i}[r_i]   ⟹   Pre_{c_k}[args_k]
```

where `Q_{c_i}[r_i]` is callee `cᵢ`'s contract postcondition over its fresh result variable `rᵢ` (ASSUME polarity), `rᵢ` is bound in the constraint environment, and `guard_k` is the path guard accumulated through enclosing `EIf`/`EMatch`. A `let`-bound call result is the call's result variable itself (no separate symbol), so a later call referencing an earlier result reasons about that result's assumed post. The single-call rule above is the `k = 1`, empty-prefix instance; the context is **per-path** — a call in one branch does not assume a post from a call in another. This is the standard modular procedure-call (sequential-composition) discipline.

**Short-circuit operators.** A call in a later operand of `and`, `or` or `=>` is verified only on the path that evaluates it (§4.7, §13.3): its precondition need hold only when the earlier operands let evaluation reach it, and its postcondition is assumed only there. `(if (and (map-has r i) (>= (map-get r i) 0)) …)` verifies as its nested-`if` form does; `<=>` evaluates both operands and is unchanged.

**Trust-tier side-condition.** Discharging `cₖ`'s precondition under a prior call's *assumed* post is sound relative to that callee's own `(pre ⟹ post)` at its trust tier. The chaining function's effective tier is therefore the **meet (§4.4) over its own evidence and every transitive callee's tier**: a body-faithful function whose chain traverses an `asserted`-tier call degrades to `asserted`, not `verified`, even when its own VC is SAFE. (This meet is taken by the transitive trust closure over the syntactic call graph, independent of which call-pre obligations are emitted.)

A recursive function's own body VC is emitted: each member of a recursive cycle (found by `stronglyConnComp`) assumes its callees' contract posts and proves its own body, by the mutual-recursion rule of §0.1, at partial correctness unless a `(decreases …)` clause discharges (§4.2). The chained rule assumes callee contract posts, never callee bodies, so it introduces no circularity within a cycle. Only `letrec` emits no body VC. A `let`-bound *non-call* value used in a later call's precondition is threaded into the chain context as its defining equality, filtered to the subset of bindings in scope at the call.

**Cross-module callees.** An imported contracted callee is treated identically to a same-file one: its contract is seeded into the body-VC `ContractEnv` from the module cache (`emitFixpointWithCache`), so the caller proves the imported `pre` and assumes the imported `post` — the imported *body* is never re-verified. One difference: a division in a proved imported callee's `post` gives the caller `d ≥ 1`, where a same-file callee gives `d ≠ 0` (clause well-definedness, above). The caller is therefore **body-faithful across the `import` boundary**, with its tier riding the meet (§4.4) against the imported callee's tier (an imported `asserted` callee yields an `asserted` caller). Module import cycles are a hard error, so the import graph is acyclic and this is the ordinary compositional Hoare rule under a topological order — no fixpoint argument. Nullary-enum constructor values in an imported contract are desugared against the merged (entry ∪ imported) alias map, so their int tags agree with the caller's own body. Cross-module ADT identity is nominal-by-name (no structural check is performed); this rides the type checker's resolution and does not widen that gap.

**Path limit:** Functions with >4096 execution paths (from deeply nested or sequential `EIf`) fall back to contract-only verification with the warning `body VC for 'f' exceeded 4096 path limit — falling back to contract-only verification` (cause `path-cap-exceeded`). This prevents solver timeouts while maintaining soundness. The function's `decreases` is not discharged either (`W-DECREASES-UNDISCHARGED`), its calls are listed `call-pre unchecked`, and `--strict-verify` still exits 0 on it. A `let`-bound `if` of pure int or bool parts adds no path (`PATH-CAP-TERM-1`, coverage above), so the cap is reached by `if`s whose arms are strings or hold a call or a division by a variable, and by tail `if`s.

**Contract stripping:** `--contracts=unproven` strips postcondition runtime assertions for functions that are both `DLVerified` and body-faithful (`erBodyFaithful = True`), in imported modules only today (`CONTRACTS-ENTRY-STRIP-1`). Preconditions are never stripped — body VCs prove postconditions, not preconditions. Functions that fall back to contract-only verification retain all runtime assertions regardless of proof status.

**Strict verified core:** `--strict-verified-core` hard-errors if any function in the transitive call graph (a) falls back from body-faithful verification (`erBodyFallback`; a genuine `Σ_auto` escape — a merely cross-module call is body-faithful, not a fallback — or an `abstraction-unsafe` or `callee-post-unassumed` fallback, which only the solver run reveals, so the gate after the solver refuses it with cause `fallback`; in every `CALLEE-POST-UNASSUMED-1` witness the file already fails before the solver, because the callee falls back, or, across modules, by conjunct (d)), (b) carries overflow-tainted verified evidence (`erOverflowTainted`), (c) is **refuted** — body-faithful but the solver reported its body VC UNSAFE (§4.4) — or (d) has an `asserted`-tier dependency. Conjunct (a) covers every function with a body and no `post`, which falls back with cause `no-post` (`unfilled-hole` if its body holds a hole), whatever its parameter types. A legacy-grammar `letrec` has no body VC and falls back under (a). (e) The gate also fails every edge of the `call-pre unchecked:` list ("A caller with no body VC", above), including edges from `def-main` and inside reached imports, with cause `call_pre_unchecked`: `ERROR: --strict-verified-core: 1 call(s) are not checked against the callee's pre: def-main -> need`. (f) The gate fails each generic that the headline names as not verified (§5.3), with cause `generic_uninstantiated`: one that owes a check and has no call that gives it a type, or that is also used where its type is not known. To pass, call it once at a concrete type in its own file, or annotate the binding that the use reads. A caller that already falls back under (a) is reported once, by its fallback entry. Conjunct (c) is transitive by assume-guarantee composition: a caller cannot be admitted on a postcondition the solver disproved, even when the caller's own VC is SAFE. Conjunct (d) reaches across modules: a body-faithful function that reaches an imported contract whose level (read from that module's sidecar, after the staleness gate) is below `verified` is refused with `import_assumed`, naming the import it reaches. Strict-core admits a recursive function without a discharging `(decreases …)` measure, and its callers: their proofs are partial correctness, which is what the soundness statement covers (§0.1), and `termination_assumed_fns` names them. A `def` is never among them, because `check` already refuses a `def` that reaches such a recursion (§4.2); the admitted ones are `def-shell` functions. Use this to enforce that every function in a module is proved, at partial correctness for undischarged recursion.



#### 5.3.5 Verification Matrix

The following matrix documents the verification status of each syntax construct. "Typechecked" means the construct is accepted by the type checker. "Runtime assert" means contracts on functions using the construct are enforced as runtime assertions. "SMT contract" means the construct's contracts can be checked by the solver. "SMT body-faithful" means the construct's implementation is encoded as a verification condition.

| Construct | Typechecked | Runtime assert | SMT contract | SMT body-faithful | QuickCheck | Fallback behavior |
|---|---|---|---|---|---|---|
| `ELit` (int, bool) | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `EVar` (int- or bool-typed) | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `EVar` (`string`, `Result`, payload-sum or pair parameter, a pair alias included) | ✅ | ✅ | ✅ | ✅ (`Str` sort / datatype theory, §5.3.3) | ✅ | — |
| `EVar` (other types, such as `float`, `list` or a function) | ✅ | ✅ | ❌ | ❌ | ✅ | runtime |
| `EOp`/`EApp` (+, -, =, <, <=, >=, >, !=) | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `EOp`/`EApp` (*, /, mod) with a ground-constant operand (`*`) or a ground-constant divisor `> 0` (`/`, `mod`) | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `EOp`/`EApp` (`*`) of two non-constant terms, within the limits | ✅ | ✅ | ✅ (product facts; sound, not complete) | ✅ (product facts) | ✅ | not proved: fallback, `abstraction:nonlinear:*`; false with a validated native z3 model: `refuted` (§5.3.4) |
| `EOp`/`EApp` (`/`, `mod`) by a non-constant divisor, within the limits | ✅ | ✅ | ✅ (division facts; sound, not complete; `d ≥ 1` a definedness obligation) | ✅ (division facts; `d ≥ 1` a call-site obligation, `call-pre:/`, `call-pre:mod`) | ✅ | `d ≥ 1` not proved: `refuted` or `ill-defined`; not proved: fallback, `abstraction:nonlinear:/`; false with a validated native z3 model: `refuted` (§5.3.4) |
| `EOp`/`EApp` (`/`, `mod`) by a ground divisor `≤ 0`, and `*` or `/` over the limits | ✅ | ✅ | ❌ | ❌ | ✅ | runtime + `?proof-required` (§5.3.3) |
| `ELet` (single `PVar`, int RHS) | ✅ | ✅ | ✅ | ✅ | ✅ | — |
| `ELet` (pattern/non-int RHS) | ✅ | ✅ | ❌ | ❌ | ✅ | runtime |
| `EIf` (int guards, ≤4096 paths; at the tail, as a `let` right side, or in argument position, lifted to a `let`) | ✅ | ✅ | ✅ (int or bool arms: an `ite`, or `((not c) ∨ a) ∧ (c ∨ b)` at bool; each arm's definedness owed only under its branch; `CONTRACT-IF-1`) | ✅ (path-split; a `let`-bound `if` of pure int or bool parts is one binding, `PATH-CAP-TERM-1`) | ✅ | in a `pre` or `post`, arms of another sort or two bare-variable arms → contract-only, `Refused by: if` |
| `EIf` (>4096 paths) | ✅ | ✅ | ✅ | ❌ | ✅ | contract-only + warning; the `decreases` discharge is lost too (§5.3.4, path limit) |
| `EApp` (contracted callee, non-recursive, same-file or imported) | ✅ | ✅ | ✅ | ✅ (assume-guarantee) | ✅ | — |
| `EApp` (uncontracted callee) | ✅ | ✅ | ✅ | ✅ (opaque result: a fresh variable, no assumption, no `pre`; §5.3.3) | ✅ | — |
| `EApp` through a function-typed parameter | ✅ | ✅ | ✅ | ✅ (opaque result, as for an uncontracted callee; a refinement on the function type is not assumed; §5.3.3) | ✅ (a parameter bound to a lambda; a named function passed as a value does not reduce, `PBT-FN-VALUE-1`) | a call through a `let`-, `match`- or lambda-bound function value → contract-only; in a `def`, `core-membership-violation` |
| Argument in a function-typed parameter position (variable, named function, `ELambda`) | ✅ | ✅ | ✅ | ✅ (not translated; no clause of the callee can mention it; §5.3.3) | ✅ | an argument that can stop the program → contract-only, `Refused by: lambda` for a lambda: it holds a partial builtin (`/`, `mod`, `unwrap`, `map-get`, `bytes-get`, …), a hole, or a `match` that is not visibly complete, or it is a partial builtin's name (`LAMBDA-USER-CALL-1`). The same holds for such a name inside a list, a pair, `ok`, `err` or a constructor. The check is syntactic, so `(fn [y: int] (/ y 2))` falls back too. A `haskell.*` export is taken as total (`EXPORT-FN-ARG-1`) |
| `EApp` (recursive self / cycle, contracted) | ✅ | ✅ | ✅ | ✅ (assume-guarantee; **partial** by default, **total** with a discharging `(decreases e₁ … eₖ)` — single or lexicographic, equal-arity SCC — §4.2) | ✅ | no measure → `termination_unverified` flag; discharge → total + strict-core admissible; bad measure → `measure-not-decreasing`; mixed-arity mutual SCC refused (stays partial) (§4.2, §4.4.4) |
| `EApp` (builtins: `string-length` etc.) | ✅ | ✅ | ✅ | ❌ | ✅ | contract-only |
| `EApp` (list and string builtins with a length lemma: `list-empty`/`[]`, `list-prepend`, `list-append`, `list-reverse`, `list-sort`, `list-sort-by`, `list-map`, `list-filter`, `range`, `string-concat`, `string-slice`, `string-char-at`, `string-lower`, `string-upper`, `string-trim`, `int-to-string`, §13.12) | ✅ | ✅ | ❌ (in a `pre` or `post`: contract-only, `app:<name>`), except a binary `string-concat`: ✅ (the uninterpreted `llmllStrCat(a, b)`, with its length lemma) | ⚠ partial (a fresh term with a length lemma, exact or a bound, and no content fact; a binary `string-concat` also reflects as `r = llmllStrCat(a, b)`) | ✅ | an UNSAFE answer that rests on content or on a bound (`list-filter`, `string-trim`, `int-to-string`) → contract-only, `abstraction:app:<name>`; a function argument of `list-map`, `list-filter` or `list-sort-by` that is not total → contract-only, `Refused by: app:<name>, lambda` (§13.12) |
| `EMatch` on `list-tail`, `list-head` or `list-nth` (the call the direct scrutinee, its list a variable, §13.12) | ✅ | ✅ | ❌ | ⚠ partial (both arm lemmas, each under its own tag; the payload's content is not reflected) | ✅ | a refutation that reads the payload content → `abstraction:app:<name>`; under `unwrap-or` or bound by a `let` before the match → contract-only |
| `EApp` (bytes ops: `bytes-get`/`bytes-set`/`bytes-length` on `bytes[n]` or `bytes`, `bytes-zero`, §13.12) | ✅ | ✅ | ✅ (reflected: `select`/`store` / `bytesLen(b)`, with `= n` earned per position, §5.3.3 / const array) | ✅ (array class §5.3.3; index-in-bounds + value-range as PROVE call-site obligations; activation-gated to functions mentioning a bytes op or with a bytes parameter or return type; a bytes parameter at a tail position is a body leaf) | ✅ | whole-bytes `=`, mixed bytes+map obligations, any non-exact reflection → contract-only (exact-reflection rule) |
| `EApp` (`bytes-widen`, §13.12) | ✅ | ✅ | ❌ (in a `pre` or `post`: contract-only, `app:<name>`) | ✅ (exact: the identity on its argument) | ✅ | — |
| `EApp` (partial bytes ops: `bytes-make`/`bytes-tabulate`/`bytes-slice`/`bytes-concat`/`bytes-concat-many`/`bytes-to-list`/`bytes-from-string`, §13.12) | ✅ | ✅ | ❌ (in a `pre` or `post`: contract-only, `app:<name>`) | ⚠ partial (array class §5.3.3: a fresh term with a length fact only; `bytes-make`'s `n ≥ 0`, `0 ≤ v ≤ 255`, `bytes-slice`'s range and `bytes-tabulate`'s T1 to T3 are PROVE call-site obligations) | ✅ | an UNSAFE answer whose failing check depends on such a result (§5.3.4) → contract-only, `abstraction:app:<name>` (`CALL-RESULT-MARK-1`; an exact length does not count, `ABSTRACTION-LEN-EXACT-1`); `bytes-from-list`, `bytes-to-string` → contract-only, `app:<name>` |
| `EApp` (map ops: `map-has`/`map-get`/`map-put`/`map-empty`, §13.12) | ✅ | ✅ | ✅ (two-array int-0/1 presence encoding: presence select / presence-gated value select / paired stores / const arrays) | ✅ (array class §5.3.3; key-presence as a PROVE call-site obligation; `map[int,{int,bool,string}]` v1 — bool values via the int-0/1 bridge (range-pinned `{0,1}`), string values via a genuine `Str` value-array sort (a `map-get` comparable to interned `strlit_` constants); incl. let-bound put/get pipelines, read-modify-write bodies, cross-call assume-guarantee, map-returning results, conditional (`if`) map-store bodies, an `if` that returns a map parameter beside a map-store or call arm; activation-gated, also by a map parameter or return type) | ✅ | non-{int,string} key sorts / direct reads on `(map-empty)`, whole-map `=`, and a bool-get used outside `=`/`!=` → contract-only, whole (exact-reflection rule) |
| `EMatch` two-arm sum (`Result`, or user ADT both arms single-payload) | ✅ | ✅ | ✅ | ✅ (two-path, any nesting; consumes payload refinement) | ✅ | — |
| constructor application `(Ctor e)` / `(Ctor)` over an admissible sum (incl. Result `ok`/`err`) | ✅ | ✅ | ✅ | ✅ (datatype theory, §5.3.3) | ✅ | recursive sum / non-admissible Result payload → fallback; user-sum recursive ctor → strict-core gate → `def-shell` |
| `EMatch` n-arm admissible sum (mixed nullary/payload, nested, sequential) | ✅ | ✅ | ✅ | ✅ (n-ary int-tag chain; exhaustiveness type-checked) | ✅ | arms that neither name every constructor nor hold a catch-all, on a scrutinee whose type the checker does not know → contract-only, `Refused by: match` (`ENUM-MATCH-EXHAUST-1`); recursive/non-admissible payload → runtime; a requesting def's `Response` arm binder carries the declared builtin fact under a proved control tag (§9.7, control-tag facts), still QF-LIA |
| `EPair`/`first`/`second` (scalar / admissible-sum / nested / list component; in an `if` guard, a projection of a pair parameter to an `int`, `bool` or `string` component) | ✅ | ✅ | ✅ | ✅ (datatype theory, §5.3.3) | ✅ | opaque-pair / `Result` / recursive-sum / non-`Σ_auto` component → runtime |
| `letrec` (own body VC) | ✅ | ✅ | ⚠ measure well-formedness only | ❌ | ✅ | runtime + `:decreases` check |
| `EDo` | ✅ | ✅ | ❌ | ❌ | limited | runtime |
| `ELambda` | ✅ | ✅ | ❌ | ❌ | ✅ | runtime |
| **Int overflow** | ✅ | ✅ | ✅ on `int` (Z3 `Int` = Haskell `Integer`, both unbounded) | n/a on `int` | ✅ | gap closed on `int`; re-arms on a future `machine-int` opt-in |
| `TCustom` alias predicate obligation at intro site (QF-LIA `p`) | ✅ | ✅ (host pre/post; alias predicate solver-only, never runtime-asserted — §3.4.5) | ✅ (contract channel) | ✅ | ✅ | no separate channel; routes via `Contracts.hs` / `FixpointEmit.hs`; §3.4.1 checking-mode rule |
| `TCustom` alias predicate obligation at intro site (non-QF-LIA `p`) | ✅ | ✅ (host pre/post; alias predicate solver-only, never runtime-asserted — §3.4.5) | ❌ | ❌ | ✅ | `erBodyFallback` → contract-only / `asserted` tier; **no** runtime assertion for a refinement-typed binding (`augmentContractPre` verifier-local — unlike a non-QF-LIA *contract* obligation, which does assert; §3.4.5) |
| Refinement-aliased return `-> A` introduction obligation `p[body/result]` | ✅ | ✅ (host pre/post; return-alias predicate solver-only — §3.4.5) | ✅ (QF-LIA `p`, contract channel) | ✅ (QF-LIA `p`) | ✅ | the §3.4.1 introduction at the return position (§3.4.6, §4.1), **discharged via `augmentContractPost`**: the body-VC proves `p[result/x]` (`verified` / `refuted` / `erBodyFallback` per §5.3.3) and the refinement is exported as a caller-assumable guarantee (assume-guarantee, §5.3.4 meet). A non-`Σ_auto` return refinement forces `erBodyFallback` (the §3.4.5 firewall) via the untranslatable-augmented-post path — no special guard. |
| `?delegate` / `?delegate-async` body (`def-shell`) | ✅ | ❌ (`on-failure` clause executes at runtime if present; unresolved → `?delegate-pending`) | ❌ (`asserted` tier; host-function contracts verified contract-only) | ❌ | skip | `asserted`; `guardDelegate` (in `PBT.hs`) blocks `DLTested` PBT write-back on delegate-body functions regardless of `on-failure` fallback path; `on-failure` enables runtime execution but does not promote trust; see §11.2 |
| `?delegate` / `?delegate-async` body (`def`, pre-resolution) | ✅ | ❌ | ❌ | ❌ | skip | authoring intermediate; admitted in `def` pending resolution; post-resolution, agent loop re-typechecks resolving value's admissibility before merging into `def`-form host; pre-resolution trust is `asserted` unconditionally regardless of pre-clause evaluability — two mechanisms converge: (a) `guardDelegate` in `PBT.hs` (`pbtTrustWriteback`) blocks `DLTested` write-back when body is `EHole(HDelegate _)` / `EHole(HDelegateAsync _)` for `SDef` forms — evaluable-pre path; (b) pre-clause unevaluability propagation (`QC.discard` saturation → `PBTSkipped` → no lift) — unevaluable-pre path. Mechanisms are independent and non-interfering. Post-resolution, the merging agent re-runs `checkCalleeAdmissibility` and re-verifies the resolved body; see §11.2. |

> [!NOTE]
> **Predicate-carrying `?proof-required` in `pre`/`post`.** When the predicate-carrying form `(?proof-required :reason "tag" pred-expr)` appears in a `pre` or `post` clause, the predicate `pred-expr` is type-checked as `bool` and emits a Haskell runtime assertion at codegen (Runtime assert column: ✅ — actively executed, not a no-op); a violation fails with the `Precondition violated in <name>` or `Postcondition violated in <name>` message of a plain clause. If `pred-expr` contains non-linear operators (`*`, `/`, `mod`, `^`), `llmll check` emits a `QF-LIA` warning naming the function and clause. SMT contract and SMT body-faithful columns are ❌ for the carrying form regardless of predicate linearity — the predicate is enforced at runtime, not submitted to the solver. The bare `?proof-required` leaf in `pre`/`post` emits no runtime assertion: the clause adds no guard to the built program; the predicate-carrying form is what enables active runtime enforcement. Both forms apply in an imported module as in the entry module (§4.4.2). Body-position `?proof-required` (either form) emits an `error` stub and is unaffected by this rule.

> [!NOTE]
> **Callee admissibility in `def` bodies.** Built-in LLMLL operators (members of `builtinEnv`) are unconditionally admitted inside `def` bodies, including operators appearing in contract clause expressions. The core-mode callee-admissibility check at `checkCalleeAdmissibility` (in `TypeCheck.hs`) applies three admission legs — body-faithful `EvidenceRecord`, `trustedPrelude` membership, and `builtinEnv` membership — identically whether the `EApp` node appears in the function body or in a `pre`/`post` predicate clause. The trust tier of `builtinEnv` callees propagates into the caller via the meet per §4.4.1: QF-LIA primitives (`+`, `-`, `=`, `<`, etc.) are body-faithful by construction and leave the meet unchanged; axiomatized trusted-prelude builtins (`string-length`, `list-head`, etc.) produce the assume-guarantee tier at the call site. See the `§12` grammar production comment for the production-level statement. A callee from another module whose sidecar entry is not admissible and whose body or contract holds a product of two non-constant terms gets a variant of `core-membership-violation`: `def 'c': callee 'm.f' was verified but is not body-faithful. Its body holds a product of two non-constant terms at (* x (* x x)); verify may fall back on such a product.`, with the suggestion to run `llmll verify` on the callee's module and read `W-BODY-FALLBACK` for the cause. It does not name the cause, because the sidecar does not record it (`CORE-ADMIT-CAUSE-1`). A division by a non-constant divisor is named the same way, and the text names the clause that holds the term (`Its body holds`, `Its pre holds` or `Its post holds`): `def 'g': callee 'dd.h' was verified but is not body-faithful. Its post holds a division by a non-constant divisor at (/ 1 (- (- 0 1) y)); verify may fall back on such a division.`

> [!NOTE]
> **Integer overflow model.** Z3 reasons over mathematical integers (unbounded). LLMLL `int` lowers to Haskell `Integer` (unbounded) at codegen, so the verifier and runtime semantics agree on `int` — there is no overflow gap on `int`. The gap re-arms only for programs that opt into a future bounded `machine-int` primitive (per [`docs/design/int-3-machine-int-sketch.md`](docs/design/int-3-machine-int-sketch.md)) under QF-BV verification with the higher solver cost that implies; on `int` there is no overflow event.

> [!IMPORTANT]
> **`overflow_tainted` marking — dormant on `int`.** The `overflow_tainted` machinery (`erOverflowTainted` field on `EvidenceRecord`, `overflow_tainted` JSON projection in trust report / `.verified.json` sidecar / obligation-report trust channel, `--strict-verified-core` refusal, `bodyHasOverflowArith` walker) is preserved across the trust-report / sidecar / obligation surface, but the trigger is disarmed on `int`: the body-VC emitter call to `addOverflowTainted` (in `FixpointEmit.hs`) is commented out, and the walker — though still defined and round-trippable — is not reached on production verify runs. `examples/banking_ledger/banking.llmll`'s `safe-subtract` is the demonstrating case (admitted under `--strict-verified-core`). The **reader-side** counterpart — `VerifiedCache.sidecarNeedsRevalidation`, which invalidated any verified body-faithful sidecar *lacking* the field — is **disarmed**: with the emitter dormant the field is legitimately absent on every verified sidecar, so the trigger fired on all of them and `--trust-report` could never surface `verified`. The disarm is sound only while all `int` codegen is unbounded; a future `machine-int` opt-in under QF-BV (per [`docs/design/int-3-machine-int-sketch.md`](docs/design/int-3-machine-int-sketch.md)) re-arms the **emitter** with a type-aware predicate that fires on `machine-int` but not `int`, and must re-arm the **reader** via a `codegen_semantics_version` stamp (not field-absence) so the disarm's antecedent is not silently inherited by the bounded-codegen construct that falsifies it.
>
> **`overflow_tainted` trigger set:** the marking is purely syntactic — it does not consult refinement predicates that might witness bounds — and the trigger set is `EOp` / `EApp` applications of `+`, `-`, `*`, `/`, `mod`, `rem`, `^`, `**` whose operands are not all integer literals whose folded value fits `Int64`. Compile-time constant arithmetic like `(+ 40 2)` is cleared. The taint never propagates transitively across calls — it is per-function-body — because the call-site verification still proves the callee's post against the caller's pre under Z3's unbounded-integer semantics. The discharge paths are: (i) wrap the post-condition in `?proof-required` and complete via Leanstral; (ii) a future codegen switch; (iii) a future `machine-int` opt-in under QF-BV.

### 5.4 The Proof Artifact (`--proof-artifact` / `replay-artifact`)

**The proof artifact (staged MVP).** `llmll verify <file> --proof-artifact <FILE>` writes one serializable record per verification run that **consolidates** the justification surfaces — the trust report (§5.3 tiers, transitive closure, drifts), the obligation report (`consumed_guarantees`, `caller_obligations`), the `.fq` VC, and the `.verified.json` sidecar — plus the determinism-pin delta fields no other output carries: the solver versions/options, the `codegen_semantics_version` stamp (§5.3.5), and the source hash. It is a **synthesis, not a new verification primitive**: it introduces no new proof obligation, no `Σ_auto` growth (§5.3.3), and no `?proof-required`; it composes `trust_report_version` rather than bumping it. Design of record: [`docs/design/proof-artifact-proposal.md`](docs/archive/shipped-design-specs/proof-artifact-proposal.md).

**What it buys — hermetic, auditable re-verification, not solver-free checking.** `llmll replay-artifact <FILE>` recomputes the source hash and, on a match, re-runs the stored VC under the pinned `solver_version` / `solver_options` / `resource_limits`. The recorded verdict must reproduce; replay **fails closed** on a source/AST hash mismatch, a solver-pin mismatch, or an `unknown`/timeout outcome — a distinct non-verdict that demotes to "needs re-verify," never read as SAFE or UNSAFE. Two inputs are not yet checked: replay does not re-derive the VC from the source, so an edited `vc` field can replay as reproduced (`REPLAY-VC-BIND-1`), and it does not compare `codegen_semantics_version` (`REPLAY-CODEGEN-VERSION-1`). This is the **replay (R-) property** — the F\*-`.hints` (Swamy et al., POPL 2016) and Dafny verification-caching (Leino–Wüstholz, *Fine-Grained Caching of Verification Results*, CAV 2015) precedent. It is **not** *independent checkability* (the C-property: validating a verdict without trusting or re-running the solver), which has a different trusted base and is reserved for the future Lean tier — the format-agnostic `certificate` field is populated there, never by a Z3 proof object. `unsat_core` is a reserved field (deferred; Z3's core is not cheaply surfaced through liquid-fixpoint); the staged MVP ships the R-property on the full `vc`.

**Anti-laundering as a well-formedness invariant.** A per-function record carrying a **positive tier** (`verified` / `tested`) is **ill-formed** unless its qualifying fields cohere: it is not `refuted`, its `fallback_reason` is empty when `verified` (body-faithful) and otherwise one of the fixed cause strings enumerated in [`docs/proof-artifact.schema.json`](docs/proof-artifact.schema.json), and a recorded `discriminative_axis` carries its `basis`. This is enforced LCF-style by a smart constructor (Milner, *Edinburgh LCF*, 1979) — a positive-tier record is mintable **only** through the kernel that refuses the missing qualifiers, on both emit **and deserialization**, so a hand-forged artifact claiming `verified` while flagged `refuted` fails to parse. Evidence-laundering by field omission/contradiction within a record is thereby an *unrepresentable state*, not a discouraged practice (a record whose fields cohere but whose `vc` was edited is the open `REPLAY-VC-BIND-1` case above) — a checkable, non-SMT condition with the same status as the §3.4.4 predicate well-formedness rule.

---

## 6. Hole-Driven Development (`?`)

When an LLM encounters ambiguity or an unimplemented TODO, it **must** use a Hole. Never guess or hallucinate an implementation — emit a hole and document what is needed.

A program with holes can be **parsed, type-checked, analyzed and built**; executing a hole aborts the program with `hole: <name>` (§1, NC-035). The compiler reports the type of every hole so the resolving agent knows exactly what to produce.

| Hole form | When to use |
|-----------|-------------|
| `?name` | Named placeholder. The resolving agent must provide an expression of the inferred type. |
| `?choose(opt1, opt2, ...)` | Ask the human or Lead AI to pick one of the named options. |
| `?request-cap(wasi.net.connect)` | Request a capability grant from the human operator. |
| `?scaffold(template ...)` | Cold-start a module from a `llmll-hub` skeleton (see §6.1). |
| `?delegate @agent "description" -> Type` | Delegate implementation to a named agent (see §11.2). |
| `?delegate-async @agent "description" -> Type` | Non-blocking delegation. `return_type` is the inner type `T`; the compiler wraps it in `Promise[T]` (see §11.2). |
| `?proof-required` | A contract predicate outside the decidable QF arithmetic fragment. Two forms: (1) bare leaf `?proof-required` — marks the clause `asserted`, emits no runtime assertion (the clause adds no guard); (2) predicate-carrying `(?proof-required :reason "tag" pred-expr)` in `pre`/`post` position — `pred-expr` is type-checked as `bool` and emits a Haskell runtime assertion of `pred-expr` at codegen; non-linear predicates emit a `QF-LIA` warning at `llmll check`. Body-position `?proof-required` (either form) emits an `error` stub and is unchanged. Non-blocking. See §6 and `getting-started.md §4.11`. |

> [!NOTE]
> **`?delegate` / `?delegate-async` trust and verification.** These hole forms are authoring intermediates admitted by the typechecker anywhere an expression of the declared type is expected. In `def-shell` bodies, the host function's trust tier is `asserted`; PBT `DLTested` write-back is suppressed by `guardDelegate` regardless of whether an `on-failure` clause provides a runtime fallback. In `def` bodies, both forms are admitted pending out-of-process resolution; post-resolution, the agent loop re-runs the typechecker's core-membership predicate before merging the resolving value into the `def`-form host. Pre-resolution trust is `asserted` unconditionally regardless of pre-clause evaluability: `guardDelegate` extends to `SDef` forms, blocking `DLTested` write-back on the evaluable-pre path; pre-clause unevaluability independently produces `PBTSkipped` on the unevaluable-pre path. Both paths converge on `asserted`. See §5.3.5 (verification matrix rows) and §11.2 (inference rules, `on-failure` type rule, async delegation flow).

> [!NOTE]
> **Bare `?proof-required`: a gap signal without a predicate payload.** The bare leaf form records that the clause involves reasoning outside the verifier's decidable fragment; no predicate expression is embedded. The intended predicate is documented in source comments, function docstrings, or trust-report annotations. The compiler treats bare `?proof-required` as `asserted` for trust-level purposes (per §5.3.5). **Predicate-carrying form:** `(?proof-required :reason "tag" pred-expr)` in `pre`/`post` position *does* embed the predicate as an optional `Expr` payload — `HoleKind.HProofRequired Text (Maybe Expr)` in [`compiler/src/LLMLL/Syntax.hs`](compiler/src/LLMLL/Syntax.hs). The compiler type-checks `pred-expr` as `bool` and emits a runtime assertion of `pred-expr` at codegen; the bare form emits none. Body-position `?proof-required` (either form) is unchanged and emits an `error` stub regardless of predicate presence.

**Usage in expressions:** A hole can appear anywhere an expression is expected:

```lisp
(def-shell display-word [word: Word guessed: list[Letter]]
  (post (= (string-length result) (string-length word)))
  ?display_word_impl)            ;; hole: compiler knows return type is string
```

### 6.1 Scaffold Holes (`?scaffold`)

A `?scaffold` hole solves the **cold-start problem**: before a Lead AI can write a `(def-interface ...)`, it needs a structurally valid starting point. Instead of generating a module from a blank slate (maximizing hallucination risk), the LLM requests a known-good skeleton:

```lisp
(?scaffold web-api-server
  :language llmll
  :modules  [routing auth persistence]
  :style    rest
  :version  "0.1")
```

`?scaffold` is designed to **resolve at parse time**: the compiler would fetch and expand the skeleton before semantic analysis begins. **The compiler does not do this yet** (v0.52.0): `check` accepts `?scaffold` as an ordinary hole of type `unit` and warns, and no skeleton is fetched; use `llmll hub scaffold` instead. In the design, the expanded skeleton has all `def-interface` boundaries pre-typed and implementation details pre-filled as named `?` holes.

---

## 7. FFI & Capability System

A `llmll` module reaches the outside world only through `wasi.*` namespaces it declares with `import`; the compiler checks the declaration (below). **No sandbox confines a built program** (`SAFE-HASKELL-CLAIM-1`): the binary runs as an ordinary process with the invoking user's authority, no generated module carries `{-# LANGUAGE Safe #-}` (the generated runtime uses `unsafePerformIO`), and no Docker or `seccomp-bpf` layer runs it. The published Docker image packages the toolchain, not built programs. A WASM-WASI target is planned (Future — WASM Sandboxing in the roadmap).

**What the compiler checks, exactly.** When a `wasi.*` function is called, the type checker verifies that the calling module declares an import for that function's **namespace**, the first two segments of its dotted path. Calling `wasi.fs.read` requires `(import wasi.fs)` in that module. The check is non-transitive: module B importing module A does not inherit A's `wasi` imports, so each module re-declares what it reaches. It is implemented as `checkWasiCapability` in [`TypeCheck.hs`](compiler/src/LLMLL/TypeCheck.hs) and exercised by the capability fixtures in [`compiler/test/fixtures/`](compiler/test/fixtures/).

```lisp
(module cloud-storage
  (import wasi.fs (capability read-write "/data"))
  (import wasi.http       (capability post "https://api.logging.com")))
```

> [!WARNING]
> **The `capability` clause is currently declarative, not enforced, and this section claimed otherwise for a long time.** The checker reads the import *path* and nothing else. Four consequences hold today:
>
> 1. A bare `(import wasi.fs)` **with no `capability` clause at all** authorizes every `wasi.fs.*` call. The clause is not required, even though the missing-import diagnostic asks for one.
> 2. The granted **verb** is not checked. `(capability read "/data")` authorizes `wasi.fs.write` and `wasi.fs.delete`.
> 3. The granted **target** is not checked, at compile time or at run time. `(capability read-write "/data")` does not confine anything to `/data`, and a computed path is unconstrained.
> 4. Any unrecognized verb parses and is ignored.
>
> So the property that holds is **module-scoped declaration of effect namespaces**, which is real and useful for auditing, and it is weaker than least authority. Whether LLMLL should adopt object-capabilities, enforce the verb statically, or route the target through the contract channel is an open design question tracked as `CAP-1-REAL` in [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md). Write the clause anyway: it is the declaration a future enforcing checker will read, and it is what the effect summary (§11.2) and reviewers use today.

Capabilities can carry the `:deterministic` flag. The flag is **reserved**: the parser reads it and the JSON-AST carries it, but it causes no capture and no injection (§10a). It is a type error on a `wasi.env` or a `wasi.fs` import (below):

```lisp
(import wasi.clock  (capability monotonic-read :deterministic true))
(import wasi.random (capability get-bytes      :deterministic true))
```

> **The verbs the parser names.** Nine verbs are recognised: `read-write`, `read`, `write`, `connect`, `serve`, `post`, `get-bytes`, `get` (the verb `wasi.http.get` documents) and `monotonic-read`; the parser tries `get-bytes` before `get`, longest match first, so both parse. Any other identifier, `exec`, `stdout` and `delete` among them, parses as a custom verb. `(capability get-bytes :deterministic true)` checks clean. As the warning above says, no verb is enforced.

> **`:deterministic true` is refused on a `wasi.env` import and on a `wasi.fs` import.** Each is a
> type error, not a default. No capture runs today (§10a). The refusals guard a capture mechanism
> that is specified and not built (`REPLAY-INJECT` in the roadmap): if it is built, the flag would
> record a capability's return values in `<module>.event-log.jsonl` and replay them from there. The
> environment carries credentials by convention, so a captured environment read would write a
> secret in plaintext. `wasi.fs.stat` differences the wall clock against a file's modification time,
> so it returns a different value on a later run over an unchanged tree, and the flag would claim a
> replay determinism the operation does not have. It is a refusal rather than a default because a
> default that fails open writes a secret whenever somebody copies a clock import. Redaction of a
> captured value is not designed yet. Today replay runs each read again: a module that reads the
> environment is replayable in its control flow and is **not** replayable in that value, because a
> replayed run reads the live environment.

> **`:deterministic true` is accepted on a `wasi.io` import**, the `stdin` capability included
> (§8.1). No replay claim can reach a byte read today: `wasi.io.stdin-bytes` runs only in
> `:mode cli`, which writes no event log (§9.5), and console mode refuses it (§13.9). `check`
> matches capabilities by namespace only, so a refusal on `stdin` would not bind an import that
> omits it. If `REPLAY-INJECT` is built, it decides how a captured byte read is recorded.

**One capability per `import`.** An `import` takes one `(capability …)` clause; a second clause in
the same `import` is a parse error. Declare two capabilities of one namespace as two `import`s, as
§8.1 does for `stdin` and `stdout`.

**External Bridge (FFI):** A program reaches existing Haskell packages through a **declared interface**: an `import` with the `haskell.*` prefix whose `interface` list gives each function an LLMLL name and an LLMLL type. The program calls the function by that name. `check` refuses a C library import (`c.*`, Tier 2) with `ffi-tier2-refused`.

```lisp
(import haskell.filepath (interface [
  [take-extension    (fn [p: string] -> string)]
  [replace-extension (fn [p: string e: string] -> string)]
]))

(def-shell retarget [p: string] -> string
  (if (= (take-extension p) ".txt") (replace-extension p "md") p))
```

In LLMLL, FFI imports are resolved through a **two-tier lookup**. The compiler checks each tier in order:

| Tier | Prefix | Mechanism | Stub generated? |
|------|--------|-----------|----------------|
| **1 — Hackage** | `haskell.*` | Qualified GHC `import` of the package's module (`import qualified System.FilePath`); package added to `package.yaml`; each interface entry becomes one forced, typed binding in `Lib.hs`. | No |
| **2 — C libraries** | `c.*` | Refused at `check` with `ffi-tier2-refused` (v0.34.1). No `c.*` program built before, because the generated stub could not marshal LLMLL types. Proper C support is `FFI-TIER2-1`. | — |

> There is no `rust.*` namespace. Tier 1 accepts the nine Hackage packages below and no other.

**Tier 1 packages.** Each package is read from one module: `aeson` (`Data.Aeson`), `bytestring` (`Data.ByteString`), `containers` (`Data.Map.Strict`), `directory` (`System.Directory`), `filepath` (`System.FilePath`), `process` (`System.Process`), `text` (`Data.Text`), `time` (`Data.Time`) and `vector` (`Data.Vector`). Any other `haskell.*` package is `ffi-unknown-package`. Versions come from the generated `stack.yaml` resolver, `lts-22.43`.

**Tier 1 names.** An entry name maps to its export from kebab-case to camelCase: `take-extension` binds `System.FilePath.takeExtension`. A name containing `?`, `!`, `'` or `.` has no Haskell name and is `ffi-name-unmappable`, so symbolic operators are unreachable. An entry name is a top-level name of its module: a builtin's name is `builtin-redefinition`, and a name that another top-level definition of the module uses is `duplicate-definition`. Identical entries (same name, package and type) count once, and identical entries in two modules give one binding. The same name at two types, or from two packages, in two different modules is not yet a `check` error; GHC rejects the build with `Multiple declarations` (`FFI-XMOD-DUP-1`). Interface names are not exported: each module that calls an entry declares it.

**Tier 1 types.** An entry's parameters and result may use `int`, `float`, `string`, `bool`, `unit`, `list[T]`, `map[K,V]`, pairs and `Result[T,E]` over these, and the boundary types below. A parameter may also be `bytes[n]` or a function type over these. `ffi-type-unsupported` refuses a user type (a sum type or a `where` refinement alias) and any other type name; a function type anywhere in the result (write a curried result as more parameters); and `bytes[n]` anywhere in the result, because nothing checks the length of bytes a Haskell function returns. On the Haskell side `int` is `Integer` and `string` is `String`.

**Tier 1 effects.** `Command` or `Promise` anywhere in an entry's type is `ffi-effect-refused`: a Tier 1 entry is a pure function, and effects go through the `wasi.*` builtins. A `def` that calls an entry is `core-membership-violation`, because a Hackage function has no body to verify. Call it from a `def-shell`.

**The generated binding.** Each entry becomes one binding in `Lib.hs`, applied to all its arguments, whose result is forced in full by a forcer chosen from the result type:

```haskell
-- haskell.text interface entry to-upper
{-# LINE 5 "/abs/path/boundary.llmll" #-}
to_upper :: String -> String
{-# LINE 5 "/abs/path/boundary.llmll" #-}
to_upper a1 = llmll_full llmll_uS ((Data.Text.unpack :: Data.Text.Text -> String) (Data.Text.toUpper ((Data.Text.pack :: String -> Data.Text.Text) a1)))
```

`llmll_full` forces the whole result when the result is first demanded. LLMLL is call-by-value (§4.7), so that demand is the nearest enclosing argument, `let` binding or `do` step. A failure inside a library result appears there, not later at an unrelated site.

When an entry has a function parameter, the binding passes the library a wrapper that evaluates each argument the library supplies, from left to right, before it calls the LLMLL function, so §4.7 holds for a callback too. If the callback returns a function, that function is wrapped in the same way. The library still decides whether and how often it calls the function, and a result that it never reads is not evaluated.

**Boundary types.** Three type names are valid only inside a `haskell.*` interface entry. Each states the Haskell type an export needs; the caller sees an ordinary LLMLL type.

| Boundary type | Haskell type | Caller sees | Where it may appear |
|---|---|---|---|
| `hs-text` | `Data.Text.Text` (strict) | `string` | arguments and result |
| `hs-maybe[T]` | `Maybe T` | `Result[T, unit]` | arguments and result |
| `hs-int` | `Int` | `int` | result only |

```lisp
(import haskell.text (interface [
  [to-upper (fn [s: hs-text] -> hs-text)]
  [strip    (fn [s: hs-text] -> hs-text)]
  [length   (fn [s: hs-text] -> hs-int)]
]))
(import haskell.containers (interface [
  [lookup (fn [k: string m: map[string, int]] -> hs-maybe[int])]
]))

(def-shell normalise [s: string] -> string (to-upper (strip s)))
(def-shell count-or-zero [k: string m: map[string, int]] -> int
  (match (lookup k m)
    ((Success n) n)
    ((Error u) 0)))
```

Callers see `length : (fn [string] -> int)` and `lookup : (fn [string map[string, int]] -> Result[int, unit])`. Every converter the binding emits carries an explicit Haskell type, such as `(Data.Text.pack :: String -> Data.Text.Text)` or `(toInteger :: Int -> Integer)`, so GHC checks the declared boundary type against the export. Boundary types nest inside `list`, `map`, pairs, `Result` and `hs-maybe`. `ffi-type-unsupported` refuses `hs-int` as an argument (narrowing `int` to `Int` wraps outside ±2^63; `FFI-NARROW-1`), any boundary type inside a function-typed parameter, `hs-text` in the key type of a `map` argument, and a bare `hs-maybe`. Both front ends parse the three names anywhere; outside an interface entry `check` reports `unknown type 'hs-text': boundary types are valid only inside a haskell.* interface entry` (`ffi-type-unsupported`). [`compiler/test/fixtures/ffi-tier1/boundary.llmll`](compiler/test/fixtures/ffi-tier1/boundary.llmll) is a complete program.

**Lone surrogates.** Converting a `string` to `hs-text` (`Data.Text.pack`) replaces each lone surrogate (U+D800–U+DFFF) with U+FFFD. GHC decodes argv and directory listings with the file-system encoding, which maps an undecodable byte to a lone surrogate, so a `string` from `wasi.proc.args` or `wasi.fs.list` can change at the boundary. The conversion is total, so this is not a precondition. A changed argument shows in the result. Two `map` keys that differ only by a lone surrogate would merge and lose a value with no signal, so `hs-text` is refused in the key of a `map` argument; a result key goes through `unpack`, which is injective.

**What `check` cannot see.** `check` does not run GHC, so two questions are decided at `build`:

1. **Export existence.** A misspelled export such as `[take-extention (fn [p: string] -> string)]` passes `check`.
2. **Type agreement.** The declared type, after conversion, must be an instance of the export's type, which is often polymorphic: `Data.Map.Strict.insert :: Ord k => k -> a -> Map k a -> Map k a` accepts a declaration at `string` and `int`. A declaration the export does not instantiate passes `check`.

Both fail closed, and the `LINE` pragmas make GHC report both at the `.llmll` import line:

```
typo.llmll:2:42: error: [GHC-76037]
    Not in scope: ‘System.FilePath.takeExtention’
    NB: the module ‘System.FilePath’ does not export ‘takeExtention’.
```

The line is correct; the column counts characters in the generated Haskell, not in the source. A JSON-AST program has no source line: its binding carries a comment (`-- haskell.filepath interface entry take-extention (no source line: read from JSON-AST)`) instead of a pragma, and its GHC error points at `Lib.hs`. `FFI-SIG-TABLE-1` moves both questions into `check`.

**Reach.** Rows marked M were measured with `ghci :t` in the `lts-22.43` snapshot; the rest follow from the type rules and were not measured export by export. Exports marked P are **partial**: they call `error` on some inputs that pass `check`.

| Package | Module | Reach | Still unreachable, and why |
|---|---|---|---|
| filepath | `System.FilePath` | most named functions: `takeExtension`, `takeFileName`, `takeDirectory`, `replaceExtension`, `splitPath`, `joinPath`, `normalise`, `isAbsolute` | symbolic operators have no entry name |
| containers | `Data.Map.Strict` | `insert`, `delete`, `member`, `union`, `fromList`, `toList`, `keys`, `elems`, `findWithDefault`, `filter`, `insertWith`; `lookup` and `lookupMin` through `hs-maybe`, `size` through `hs-int` (M) | a callback that needs a boundary type; `!` has no entry name |
| text | `Data.Text` | through `hs-text`: `toUpper`, `toLower`, `strip`, `splitOn` (P), `replace` (P), `isInfixOf`, `isPrefixOf`, `words`, `lines`, `intercalate`, `length` (M) | `Char` arguments (`map`, `filter`, `cons`); `Int` arguments (`take`, `justifyLeft`) need `FFI-NARROW-1` |
| bytestring | `Data.ByteString` | none | `bytes` (§3.2) lowers to `ByteString`, but the boundary refuses it until `FFI-BYTES-1` |
| time | `Data.Time` | `isLeapYear` (`Year` is `Integer`); nothing that takes or returns a `Day` (M: `Day` is abstract) | `Day` needs `FFI-OPAQUE-1`; `Int` arguments (`gregorianMonthLength`) need `FFI-NARROW-1` |
| aeson | `Data.Aeson` | none (M: lazy `ByteString`, `Value`, type classes) | `FFI-OPAQUE-1`; the native `Json` operations (§13.13) cover the common case |
| vector | `Data.Vector` | none (M: `Vector` is abstract) | `FFI-OPAQUE-1` |
| directory | `System.Directory` | `exeExtension` (a `string` constant) | every other export is IO |
| process | `System.Process` | `showCommandForUser` | every other export is IO |

`Data.Text.splitOn` calls `error` when the delimiter is empty, and `Data.Text.replace` calls `error` when the needle is empty. Both pass `check`. The failure appears at the first use of the result, and the program exits 1 with `Data.Text.splitOn: empty input` (or the `replace` equivalent). Guard the argument in the calling `def-shell` until `FFI-CONTRACT-1` lets the entry carry a `pre`.

**Trust report.** In the JSON trust report, every entry whose function calls an interface entry, directly or through its callees, carries an `ffi_assumptions` list. Each row `{origin, package, export}` means: this verdict assumes `<package>.<export>` is deterministic within one run at the declared type (equal arguments give equal results), has no hidden effects, and returns a value on the arguments it receives; the last assumption is false for the exports marked P below. `CALL-CONGRUENCE-1` (§5.3.3) is the first verifier rule that uses the determinism. `origin` is the function itself for a direct call, or the callee through which the assumption arrives; rows cross module boundaries. The key is omitted when the list is empty. The trust level does not change. A `check` property that reaches an interface entry cannot earn `tested`: `llmll test` reports it `skip` and names the export (§5.1). The text report prints one line per row: `≈ assumes haskell.filepath export takeExtension (ASSUMED, not proved: …)` for an export the function calls, and `≈ inherits haskell.filepath export takeExtension via pa.ext-of (…)` for one reached through a callee. The obligation report's trust channel carries the same rows as `ffi-assumption` assumptions (§11.2). Design record: [`docs/design/ffi-tier1-proposal.md`](docs/design/ffi-tier1-proposal.md).

```json
{ "name": "ma.exta",
  "ffi_assumptions": [ { "export": "takeExtension", "origin": "ma.exta", "package": "filepath" } ] }
```

**Tier 2 — refused.** `check` refuses every `c.*` import, with or without an `interface` list, in S-expression and in JSON-AST, and in an imported module (the importer then fails `check`):

```lisp
(import c.stdlib (interface [
  [rand-of (fn [x: int] -> int)]
]))
```

`llmll check` exits 1 with this error; `--json` gives it the kind `ffi-tier2-refused`:

```
error: c.stdlib: Tier 2 (C) imports are not supported. The generated stub cannot marshal LLMLL types, and no call site can reach it. Use a haskell.* Tier 1 import or a wasi.* builtin.
```

Before v0.34.1 such an import passed `check`, and `build` failed: GHC cannot marshal `Integer`, the `ccall` name was the LLMLL name, and nothing imported the stub module. The trust report also gave a `c.*` caller no `ffi_assumptions` row. Design record: [`docs/design/ffi-determinism-proposal.md`](docs/design/ffi-determinism-proposal.md) Part 1.



---

## 8. Module System

The module system provides **multi-file compilation**, namespace isolation, export control, and the `llmll-hub` package registry.

### 8.1 Module Name and File Path

A `(module Name ...)` declaration is accepted at the top of any file. The module name is a single `IDENT` used for documentation and tooling display only — the **canonical module path** is derived from the file's location relative to the source root. This prevents mismatches between declared names and import paths.

```lisp
(module hangman
  (import wasi.io (capability stdin  :deterministic true))
  (import wasi.io (capability stdout :deterministic false))

  ;; Module body: type declarations, def/def-shell, def-interface, check, gen
  (type Word (where [s: string] (> (string-length s) 0)))

  (def-shell game-won? [state: GameState]
    (all-guessed? (state-word state) (state-guessed state))))
```

Each `import` carries one capability (§7). `(capability stdin :deterministic true)` checks clean; `stdin` is the capability that `wasi.io.stdin-bytes` declares (§13.9).

### 8.2 File-System Module Resolution

`(import foo.bar.baz ...)` is resolved using a configurable **module root list** (default: directory of the entry-point source file, then `~/.llmll/modules/`):

```
foo/bar/baz.llmll        (S-expression — tried first)
foo/bar/baz.ast.json     (JSON-AST      — tried second)
~/.llmll/modules/foo/bar/baz.llmll   (hub cache — tried last)
```

If both `.llmll` and `.ast.json` exist for the same path, `.llmll` takes precedence.

> [!NOTE]
> **Grammar-mode inheritance for imported modules.** All imported modules — whether
> resolved from the local source root, `extraRoots`, or the `llmll-hub` cache
> (`~/.llmll/modules/`) — are parsed under the **same `GrammarMode` as the invoking
> command**. The default grammar mode is `GrammarCoreInversion`.
>
> Any imported `.ast.json` file containing `{"kind": "def-logic"}` is rejected
> with a `removed-construct` diagnostic (exit 1) under **all** grammar modes —
> def-logic is not a valid construct. `{"kind": "letrec"}` produces a
> `core-grammar-violation` (exit 1) under `GrammarCoreInversion`. Hub publishers
> must ship `schemaVersion 0.16.0` modules using `def`/`def-shell` node kinds (`0.15.0`, `0.14.0`, `0.13.0`, `0.12.0`, `0.11.0`, `0.10.0`, `0.9.0`, `0.8.0`, `0.7.0` and `0.6.0` are still accepted by the reader).
>
> `wasi.*`, `haskell.*`, and `c.*` builtin-namespace imports carry no parseable
> file and are exempt from grammar-mode checking.

### 8.3 Declaration Ordering

All `import`, `open`, and `export` declarations should appear **before** any `def`, `def-shell`, `type`, or `def-interface` statements — both inside a `(module ...)` block and at file scope. The parser accepts declarations in any position, but **ordering has semantic impact**: the type-checker processes statements sequentially, so an `(open A)` placed after a `(def f ...)` will not inject A's names into `f`'s body scope.

Recommended order:
1. `import` declarations (trigger module loading)
2. `open` declarations (inject bare names into scope)
3. `export` declaration (restrict visibility to importers)
4. `type`, `def-interface`, `def`, `def-shell`, `letrec`, `check` declarations

### 8.4 Cycle Detection

Circular imports are a **compile error**. The compiler performs a DFS-based cycle check before loading any module. The diagnostic names the full cycle:

```json
{
  "kind":    "circular-import",
  "cycle":   ["foo.bar", "foo.baz", "foo.bar"],
  "message": "Circular import detected: foo.bar → foo.baz → foo.bar"
}
```

### 8.5 Namespace Resolution (Current Behavior)

`(import foo)` triggers DFS file loading and seeds the type-checker with **qualified names only** (`foo.f`, `foo.g`). Codegen concatenates all imported module statements into a single flat `Lib.hs` with bare Haskell names.

**A build's top-level names share one scope.** The build closure of an entry module is the entry module plus every module it reaches through `import`, directly or indirectly. Because all of them land in one `Lib.hs`, each top-level name in the closure is declared by exactly one module. Types (`type`, `def-interface`) and values (`def`, `def-shell`, constructors) are separate namespaces, so `(type Box (| Box int))` is legal. A second declaration of a name in another module is a `check` error of kind `duplicate-definition`, whether or not either module is opened, and whether or not the name is exported:

```
error: duplicate top-level definition 'Phase': type declared in modp1 and in modp2; a build's top-level names share one scope (LLMLL.md §1, §8.5)
```

The same module reached by two import paths is one declaration, not a collision. A type's identity is its declaring module plus its name, so `foo.T` and an opened `T` are the same type.

**Builtin names are in that scope too.** Every builtin (§13) is bound at the top level of every build, so a `def`, `def-shell`, `letrec` or `def-invariant` whose name is a builtin is a `check` error of kind `builtin-redefinition`. The constructor form of the same error is in §3.3. A parameter, `let`, `match` or lambda binder that holds a plain value may still shadow a builtin (§1):

```
error: 'string-concat' is a builtin and cannot be redefined at the top level; rename it. A parameter or let binding may shadow it.
```

A binder that is a function may not. A parameter, `let`, `match`, lambda, `do`, `where` or `for-all` binder that is function-typed, or that is applied, is a `check` error of the same kind when it has a builtin's name, in both front ends. The names `rem`, `cons`, `nil`, `runtime-error`, `Success` and `Error` count as builtins for this rule:

```
error: binder 'mod' in 't' has the name of a builtin. A binder that is a function, or that is applied, may not take a builtin's name; rename it (for example 'mod-fn').
```

In JSON-AST an `op` node takes one of the 16 schema operators `+ - * / = != < > <= >= and or not mod => <=>`; an `op` node that names anything else is refused at load with `json-decode-error`, in every command that reads the file (D4 of `NAME-RESOLVE-1`). Write an `app` node for any other builtin:

```
op 'abs' is not a JSON-AST operator. An "op" node takes one of: + - * / = != < > <= >= and or not mod => <=>. Write a builtin call as an "app" node: {"kind":"app","fn":"abs","args":[...]}
```

**A name is a builtin by scope, not by spelling.** Each name is resolved once against the scopes above; a later stage reads the resolved node and does not compare spellings. A user function named `rem`, `cons`, `nil` or `runtime-error` is therefore verified like any other function: a caller uses its contract, and `llmll checkout` lists the call in `consumed_guarantees`. A refinement predicate written on a parameter or the return type sees the function's parameters; one written in a `type` declaration sees only top-level names. Inside a parameter's or the return type's predicate an applied head is always the builtin, as `check` reads it, so with a parameter `abs: int` the predicate `(< (abs s) 4)` on another parameter calls the builtin `abs`.

To call imported functions, either write the qualified name (§8.5.1) or use `(open foo)` to inject bare aliases into the type-checker's scope, then call with bare names:

```lisp
(import app.auth)
(open app.auth)                  ;; inject bare aliases for all exports

;; Call with bare name:
(hash-password raw-str)
```

Both patterns work: **`import` → qualified call**, and **`import` → `open` → bare call.**

A name that an imported module declares but that is not in scope is an **error** at every gate (`check`, `verify`, `build`), of kind `name-not-in-scope`. The message names the module and the fix:

```
error: 'Ran' is declared in lib; add (open lib) or write lib.Ran
error: 'h' is declared in priv and is not exported
error: 'inc' is used before (open open-aux-lib); move the open above its first use
```

> [!NOTE]
> **Loader permissiveness.** The DFS module loader uses permissive typechecking for
> imported modules: a bare name that **no** module in the build declares produces a
> warning, not an error, as it does under plain `llmll check`. The `name-not-in-scope`
> and `duplicate-definition` errors above are not relaxed for imported modules: a
> dependency that uses an imported name without `open` or a qualifier fails to load.

#### 8.5.1 Qualified Access

A qualified name `M.f`, `M.C` or `M.T` resolves when the current module imports `M` and `M` declares the name. A qualified value or constructor must also be exported by `M`. `open` is not required:

```lisp
(import app.auth)
(app.auth.hash-password raw-str)
```

A qualified name always means the definition in `M`, also where a parameter or another local binder has the same bare name; `verify`, `llmll run` and `llmll test` agree on this. Codegen emits the bare Haskell name, and renames a local binder that would capture it. The bare name is otherwise safe because §8.5 makes every top-level name unique in the build. A qualified name whose module is in the build but is not imported by the current module is an error that says `add (import M)`. The rule holds in every module of the build, not only the entry. A dependency reaches only the modules it imports itself (§1 item 7), whatever the entry imports:

```
error: dep uses 'sib.f', and sib is not imported there; add (import sib) to dep
```

Per-module Haskell output remains the long-term path; when it ships, the one-scope-per-build rule can narrow to one scope per module plus its opened names.

Every command that takes a file loads the modules it imports: `check`, `test`, `build`, `run`, `verify`, `checkout`, `patch` and `refine`. `llmll serve`'s `POST /typecheck` and `POST /sketch`, and `llmll repl`, receive source text with no file location, so they refuse an `(import M)` of a user module with the error `import-needs-file`. A `wasi.*` import is a capability, not a module, and they accept it.

### 8.6 `open` — Bare-Name Injection

`(open path)` injects a module's exported names into the current scope as bare names. This is **required** for calling imported functions by bare name under strict typechecking (used by `llmll build`); a qualified name resolves without it (§8.5.1). An optional name list restricts which names are injected:

```lisp
(open app.auth)                  ;; all exports as bare names
(open app.auth (hash-password))  ;; only hash-password as a bare name
```

`open` is a compile-time alias injection — it makes the type-checker aware of bare names. Codegen is unaffected (bare names already exist in the concatenated `Lib.hs`).

`(import A)` alone loads module A's definitions into `Lib.hs` but does **not** make them accessible by bare name in the type-checker. Without `(open A)`, only qualified names (`A.f`) are in scope; they resolve and build (§8.5.1).

`open` is order-sensitive: it injects names only into the statements that follow it. A use placed before the `open` that would bind it is an error at every gate (`'inc' is used before (open open-aux-lib); move the open above its first use`).

> **Collisions.** Two opened modules cannot export the same bare name: two declarations of one name in a build are already a `duplicate-definition` error (§8.5), whether or not either is opened. Opening the same module twice is not a collision and gives no diagnostic. A module cannot export a name that shadows a builtin, because a top-level declaration with a builtin's name (for example `abs`) fails that module's own `check` with `builtin-redefinition` (§8.5).

> **Property-based testing.** The PBT static evaluator used by `llmll test` honors the same bare-name injection rule: a `(check ...)` block whose body calls an imported function evaluates only when the imported module is in bare-name scope via `(open ...)`. Without `open`, the property body cannot reduce to a literal Bool and `llmll test` reports the check as `Skipped`. A qualified reference (`module.fn ...`, `module.Ctor ...`) with `import` alone evaluates (`PBT-QUAL-1`, v0.30.2). The evaluator also receives the type declarations of every imported module, exported or not, so a property that reaches an imported constructor runs instead of being skipped (`PBT-XMOD-CTOR-1`). `llmll test` does not run the duplicate-name check of §8.5, so a module closure that `check` rejects can still run its properties (`TEST-BUILD-SCOPE-1`).

### 8.7 `export` — Visibility Control

```lisp
(export hash-password verify-token)   ;; only these two names visible externally
```

If no `export` declaration is present, **all** top-level `def`, `def-shell`, `type`, `def-interface`, and `gen` declarations are exported (open default). `check` and `def-invariant` blocks are **never exported**.

The `export` declaration must appear before the first `def` or `def-shell`.

> [!NOTE]
> **Export enforcement scope.** Export control is enforced at compile time by every
> gate: using an unexported name of an imported module, bare or qualified, is a
> `name-not-in-scope` error under `llmll check` as well as `llmll build`.
>
> The generated `Lib.hs` contains all definitions from all imported modules, including
> unexported ones, because exported functions may depend on private helpers and type
> aliases. True codegen-level hiding requires per-module Haskell file emission with
> Haskell `module` export lists, planned for a future release.

### 8.8 Cross-Module `def-interface` Enforcement

> [!WARNING]
> **Specified, not yet run (`IFACE-CONFORM`).** `checkInterfaceMismatch` in [`Module.hs`](compiler/src/LLMLL/Module.hs) implements the check below and is unit-tested, but `check`, `verify` and `build` do not call it. Today an implementation whose type differs from its interface passes: a `def-interface` declaring `hash-password` as `(fn [raw: string] -> int)`, implemented as a `def-shell` returning `string`, and called from an importing module, prints `OK`.

When module B imports module A and calls a function declared under A's `def-interface`, the compiler is specified to:

1. Looks up the interface shape in A's exported `ModuleEnv`.
2. Checks structural compatibility for every method.
3. Expands type aliases from A's scope before comparison.
4. Emits a compile error if any method is missing or type-incompatible:

```json
{
  "kind":      "interface-mismatch",
  "module":    "app.auth",
  "interface": "AuthSystem",
  "method":    "hash-password",
  "expected":  "(fn [string] -> bytes[64])",
  "got":       "(fn [string] -> string)",
  "pointer":   "/statements/2/body"
}
```

### 8.8.1 Algebraic Laws for Interfaces (`:laws`)

Interfaces can declare **algebraic laws** that a conforming implementation is meant to satisfy. Laws are `(for-all ...)` properties attached to a `def-interface` via the `:laws` clause. The compiler type-checks law expressions with interface methods and bindings in scope.

> [!WARNING]
> **Laws are not enforced (`IFACE-LAWS-1`).** Nothing binds an implementation to a law. `llmll test` reports every law `skip`, because an interface method has no body to evaluate, and exits 0; a false law is skipped the same way. The emitted `prop_` does not compile against the generated class today, so a program with `:laws` does not `build`. Treat `:laws` as documentation until the row closes.

```lisp
;; Idempotent normalizer: normalizing twice is the same as normalizing once
(def-interface Normalizer
  [normalize (fn [x: string] -> string)]
  :laws [(for-all [x: string] (= (normalize (normalize x)) (normalize x)))])

;; Monoid laws: identity and associativity
(def-interface Monoid
  [mempty   (fn [] -> string)]
  [mappend  (fn [a: string b: string] -> string)]
  :laws [(for-all [x: string] (= (mappend (mempty) x) x))
         (for-all [x: string] (= (mappend x (mempty)) x))
         (for-all [a: string b: string c: string]
           (= (mappend (mappend a b) c) (mappend a (mappend b c))))])
```

**Note:** `def-interface` members must be function-typed (`(fn [args] -> ret)`) — there is no bare-value/constant member form, so a nullary-constant interface member like `mempty` is declared `(fn [] -> T)` and called as `(mempty)`, including inside `:laws`.

**Syntax:** `:laws` is an optional clause after the method list. It contains a list of `(for-all [bindings] expr)` properties. Each `for-all` binding follows standard typed-parameter syntax.

**Type checking:** Law expressions are type-checked in a scope where all interface methods are available as bound variables. The `for-all` bindings are added to this scope. The body expression must have type `bool`.

**Codegen:** Each law property generates a `prop_` function in the emitted Haskell (see the warning above: it does not compile today). `--spec-coverage` lists the laws in a separate "Interface laws" section that counts every law as tested, whatever `llmll test` reported (`IFACE-LAWS-1`).

**JSON-AST:** Laws are represented as an array of property objects in the `def-interface` node. `parseLawProperty` and `AstEmit.hs` law emission ensure round-trip compatibility.

```json
{
  "kind": "def-interface",
  "name": "Normalizer",
  "methods": [
    { "name": "normalize", "fn_type": { "kind": "fn-type", "params": [{"name": "x", "param_type": {"kind": "primitive", "name": "string"}}], "return_type": {"kind": "primitive", "name": "string"} } }
  ],
  "laws": [
    { "kind": "for-all",
      "bindings": [{"name": "x", "param_type": {"kind": "primitive", "name": "string"}}],
      "body": { "kind": "app", "fn": "=", "args": [
        { "kind": "app", "fn": "normalize", "args": [{ "kind": "app", "fn": "normalize", "args": [{ "kind": "var", "name": "x" }] }] },
        { "kind": "app", "fn": "normalize", "args": [{ "kind": "var", "name": "x" }] }
      ] }
    }
  ]
}
```

Omitting `:laws` is valid — interfaces without laws parse and compile unchanged.

> [!NOTE]
> **Cross-module contract metadata.** `ModuleEnv` stores per-function
> contract metadata via `meContracts :: Map Name ([(Name, Type)], Contract, Maybe Type)`,
> populated from `buildModuleEnv`. This enables cross-module compositional verification
> and obligation reports that reference imported contracts. See the
> [`CHANGELOG.md`](CHANGELOG.md) for when this shipped.

### 8.9 `llmll-hub` Registry

The `hub.` import prefix resolves modules from the local `llmll-hub` cache (`~/.llmll/modules/`). The cache is populated from local tarballs only: there is no registry-by-name fetch, and nothing is downloaded. Install a `.tar.gz` with:

```bash
llmll hub fetch --from-file ./llmll-crypto-0.1.0.tar.gz
```

The tarball's top-level directory encodes package and version (`llmll-crypto-0.1.0/`), and its contents are installed to `~/.llmll/modules/llmll-crypto/0.1.0/`.

Import syntax:

```lisp
(import hub.llmll-crypto.hash.bcrypt (interface [
  [bcrypt-hash (fn [raw: string] -> bytes[64])]
]))
```

The `hub.` prefix prevents local files from accidentally shadowing registry packages. Publishing, semantic versioning beyond `major.minor.patch`, and a web registry API are deferred (not version-pinned).

Modules in `llmll-hub` are ordinary `.llmll` or `.ast.json` sources. They carry no proof metadata: an importer re-verifies them, or reads their `.verified.json` sidecar, like any other module. Third-party modules must be explicitly wrapped (§7).

> [!NOTE]
> Hub-cached modules (both `.llmll` and `.ast.json`) inherit the invoking command's
> grammar mode per §8.2. Hub publishers must ship `def`/`def-shell` node kinds.

---

## 9. IO & Side Effects: The Command/Response Model

`llmll` uses a strictly functional approach to IO. **Logic functions never perform side effects.** Instead, they return `Command` values that *describe* the intended effect. The runtime executes these commands and feeds the result back as the next `Input`.

> **Lineage.** The model belongs to the family of Haskell's pre-monadic I/O. The Haskell 1.2
> Report (Hudak et al., SIGPLAN Notices 27(5), 1992, §7) typed a program as
> `Dialogue = [Response] -> [Request]`, a lazy function from the stream of responses to the stream
> of requests, and built continuation I/O on top of it. Haskell 1.3 replaced both with monadic I/O
> (Peyton Jones and Wadler, *Imperative Functional Programming*, POPL 1993). LLMLL departs from
> `Dialogue` in one respect and keeps two of its costs.
>
> - **The departure.** A program is one step of a Mealy machine, called once per turn, not a
>   function over a response stream. `:init` takes no response (§9.5), and step *n* receives only
>   the response to command *n−1* (§9.7). A first command that depends on a response, which hangs
>   a `Dialogue` program, cannot be written. The step's shape is an arrow (Hughes, *Generalising
>   Monads to Arrows*, SCP 2000), and its structure is fixed before it runs, which is what lets
>   each step be verified as an ordinary function.
> - **Cost kept: a response is not tied to its command.** `Response` classifies shape, not
>   provenance (§9.7), so a program records what it is waiting for in its own state. Parameterizing
>   `Command[a]` would close this (`CMD-A` in [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md)).
> - **Cost kept: no bind inside a step.** A dependent sequence spans turns, and the program writes
>   its continuation into its state. A bind surface that the compiler lowers to this machine,
>   with known continuations only, is parked as `EFFECT-BIND-1`.
>
> A builtin's declared fact about its response (§13.9) is trusted, not checked, and plays the role
> of the trivial adaptor that Lux gives an atomic I/O primitive (*Declarative Debugging Meets the
> World*, ENTCS 216, 2008, §4). His evidence is recorded at runtime; LLMLL's is assumed by the
> solver.

### 9.1 The Core Pattern

Every logic function that interacts with the world follows this signature:

```
(State, Input) -> (NewState, Command)
```

The AI's logic is pure. The runtime is the only actor that touches the OS.

```lisp
(def-shell handle-request [state: AppState request: string]
  (if (string-contains request "/valid")
      (pair (update-state state) (wasi.http.response 200 "OK"))
      (pair state                (wasi.http.response 400 "Bad Request"))))
```

### 9.2 Constructing Commands

Commands are constructed by calling **capability-namespaced constructor functions** (see §13.9 for the full list). These are qualified identifiers — they use dot notation and require the matching `import` declaration.

```lisp
;; Must have: (import wasi.io (capability stdout ...))
(wasi.io.stdout "Game initialized.\n")   ;; : Command

;; Must have: (import wasi.http (capability serve 8080))
(wasi.http.response 200 "OK")           ;; : Command

;; Must have: (import wasi.fs (capability write "/data"))
(wasi.fs.write "/data/log.txt" content) ;; : Command
```

Commands can be stored in `let` bindings and passed as values. They are opaque — you cannot pattern-match on a `Command` or inspect its fields.

### 9.3 Sequencing Multiple Commands (`seq-commands`)

If a single logic step must emit multiple side effects, use `seq-commands` to compose them into a single `Command`:

```lisp
(def-shell log-and-respond [state: AppState req: HttpRequest]
  (let [(log-cmd  (wasi.io.stderr "Request received"))
        (resp-cmd (wasi.http.response 200 "OK"))]
    (pair state (seq-commands log-cmd resp-cmd))))
```

`seq-commands` executes its arguments in order (left then right). It can be nested for three or more commands:

```lisp
(seq-commands cmd1 (seq-commands cmd2 cmd3))
```

**`seq-commands` is discard-left on the response channel.** A composed command performs both effects but yields only the **right** operand's `Response` (§9.7); the left operand's is overwritten. This follows from the composition being `a >> b`. A step that needs the left command's result must return that command alone and consume its response on the next turn.

### 9.4 Runtime Execution Loop

The LLMLL host runtime processes each `Command` as follows:

1. **Execute** the physical IO via the OS.
2. **Feed** the outcome back to the logic as a `Response` (§9.7), which the next `:step` receives as its third argument. `wasi.fs.read` yields the file's contents as `RText`, and an IO failure yields `RErr` rather than raising.

> [!IMPORTANT]
> **Authority is checked at compile time, not here.** Two steps are **not implemented**, and the runtime performs neither. There is no runtime permission check and no `CapabilityError`: `CodegenHs` emits no capability code at all. There is no guarded mode and no interception of sensitive commands such as `wasi.fs.delete`. What the compiler does enforce is described in §7. This gap is tracked as `CAP-1-REAL` in [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md).

### 9.5 Entry Point Declaration (`def-main`)

`def-main` declares the program's runtime harness — how the compiled executable starts, reads input, and terminates. Without a `def-main`, the compiler generates a **library only** (no `Main.hs`).

#### Syntax

```lisp
(def-main
  :mode    (console | cli)               ;; required, selects the harness template
  :init    init-expr                      ;; returns (State, Command) pair
                                          ;; required unless the state type is unit
  :step    step-fn                        ;; console: (State, string, Response) -> (State, Command)
                                          ;; cli:     (State, Response) -> (State, Command)
  :done?   done-pred                      ;; State -> Bool (optional in console; required in cli)
  :on-done on-done-fn                     ;; State -> Command (optional)
  :status  status-fn)                     ;; State -> int (optional)
```

Fields are parsed in the order shown. Every optional field is read sequentially, so a `def-main` that
writes `:on-done` ahead of `:done?`, or `:status` ahead of `:on-done`, does not parse.

A console `:step` takes **three** parameters, `(State, string, Response)`. A `cli` `:step` takes **two**, `(State, Response)`, because it reads no input line. Any other arity, or a `Response` parameter of the wrong type, is rejected with `def-main-step-arity`.

`:mode http` is not a mode. It is a parse error that names `HTTP-SERVE-1`, the parked design for a server harness; outbound HTTP calls are `wasi.http.*` commands from a `console` or `cli` program.

#### Modes

| Mode | Harness behaviour |
|------|-------------------|
| `console` | Interactive loop: `:init` creates state + welcome message, then loops on stdin calling `:step` until `:done?` returns `true`. When `:on-done` is also declared, it is called with the final state when `:done?` becomes `true` — before the loop exits. |
| `cli` | Loop without an input line: performs `:init`'s command, then calls `:step` on the state and the last `Response` until `:done?` returns `true`. Writes no event log. See "The `cli` loop" below. |

#### Key semantics

- `:init` must return a `(State, Command)` pair. The `Command` is executed (e.g., print welcome message), and the `State` is passed to the first `:step` call.
- **`check` tests the shape of `:init`.** It reports `def-main-init-shape` when the type of `:init` is not a pair, when the first element does not match the state parameter of `:step`, or when the second element is not a `Command`. An `:init` whose type is not known at `check`, such as a call to a helper with no declared return type, passes, and GHC rejects a wrong shape at `build`. `:init` is also subject to the capability check of §7, like `:step`. The rule applies in both modes.
- **`:init` is required unless the `:step`'s declared state type is `unit`.** With no `:init` the harness starts the program on `()`, so a step declaring any other state type is rejected at `check` with `def-main-init-required`. The rule applies in both modes. A state type that is an alias of `unit` is accepted. The two repairs are to declare `:init`, or to declare the state parameter as `unit`.
- `:step` receives the current state, one line of input (`console` only), and the `Response` of the previous command. It must return a `(NewState, Command)` pair. Program arguments come from `wasi.proc.args` in both modes.
- `:done?` receives the new state after each step. If it returns `true`, the loop exits. It is optional in `console` and **required** in `cli`, where it is the only exit: a `cli` `def-main` without it is rejected with `def-main-done-required`. In `cli` a `:done?` whose return type is not `bool` is the error `def-main-done-type`; in `console` it is a warning.
- `:status` (optional) is a **projection from the state type to `int`**, a function the author must keep total (nothing checks it). It is applied to the final state when `:done?` holds, and the process exits with the result. Absent means exit 0. In `console` it is **not** consulted when stdin exhausts first; see "The terminal status" below.
- The `Command` returned by `:step` is executed directly as an IO action (it is **not** printed or shown).

#### Complete example

```lisp
(def-main
  :mode console
  :init (start-game "hangman")
  :step game-loop
  :done? is-game-over?)
```

#### The `:on-done` hook, and the terminating step

> [!IMPORTANT]
> **`:on-done` is the canonical place to print end-of-game messages**, and it is the
> *only* place that works.

**The terminating step's command is not performed.** The harness evaluates `:done?` on the state a
step produced, and when it returns `true` the loop settles without performing that step's `Command`:

1. `:step` runs and returns `(state', cmd)`.
2. The harness checks `:done?` on `state'`. If `true`, `cmd` is **discarded**, `:on-done` is called,
   and the loop exits.
3. Otherwise `cmd` is performed, its `Response` is delivered to the next `:step` (§9.7), and the loop
   continues.

This is what makes the response channel well defined: a response can only be delivered to a step that
runs, and no step runs after the terminating one, so performing its command would produce a response
with nowhere to go.

The consequence for output is direct. A `:step` that renders the final board on the turn that ends
the game renders nothing at all, because that turn's command is the one discarded. **Terminal output
for the final state must move into `:on-done`.**

```lisp
;; Anti-pattern: game-loop renders the final board as part of its own Command.
;; That command belongs to the terminating step, so it is discarded and the
;; board is never printed.
(def-main
  :mode console
  :init (start-game "hangman")
  :step game-loop           ;; renders board AND "You won!" on the winning turn
  :done? is-game-over?)

;; Canonical pattern: game-loop renders only on turns that continue.
;; show-result renders the final state exactly once, after the loop settles.
(def-main
  :mode console
  :init   (start-game "hangman")
  :step   game-loop         ;; renders the board on every non-final turn
  :done?  is-game-over?
  :on-done show-result)     ;; renders the final board and "You won!" / "Game over!"
```

`show-result` has signature `State -> Command`. It is called with the final state immediately before
the loop exits. Output produced by `:on-done` appears **after** the last performed `:step` command
and **exactly once**, regardless of how many times `:done?` is checked.

> [!WARNING]
> Before this rule, the terminating step's command *was* performed, and the hazard this section
> described was the opposite one: a final message rendered twice. Programs written against that
> behavior lose their last render rather than duplicating it. The four game examples under
> `examples/` have not yet been repaired and are known to be affected.

#### The `cli` loop

A `cli` program is a console program with no input line. The harness performs `:init`'s command and
keeps its `Response`. It then calls `:step` on the state and the last `Response`. If `:done?` holds on
the new state, the step's command is discarded (as in console, see above), `:on-done` runs, and the
process exits with `:status`, or 0 if `:status` is absent. Otherwise the harness performs the command,
keeps its `Response`, and calls `:step` again. The harness does not read stdin, and a `cli` program writes
no event log (§10a). The program may read stdin itself, as bytes, with `wasi.io.stdin-bytes`, and write
bytes to stdout with `wasi.io.stdout-bytes` (§13.9); both run only in `:mode cli`.

**The loop is unbounded, and that is allowed.** A `cli` program whose `:done?` never holds runs until it
is killed. No warning fires: a process that never stops on purpose is a legitimate program. Because
the loop is part of the harness rather than of the call graph, the trust report states it separately
from `termination_unverified`: a `:mode cli` program's report carries the top-level marker
`unbounded_entry_loop` (§4.4.4).

**A step limit is a counter in the state.** There is no `:fuel` field. A program that wants a bound keeps
a count in its state and tests it in `:done?`, so the bound is part of the program and visible to
`check`:

```lisp
(def-shell tick [s: int r: Response] -> (int, Command)
  (pair (+ s 1) (wasi.io.stdout (string-concat (int-to-string (+ s 1)) "\n"))))
(def-shell fin [s: int] -> bool (>= s 4))
(def-shell bye [s: int] -> Command (wasi.io.stdout "end\n"))
(def-shell code [s: int] -> int s)
(def-main :mode cli :init (pair 0 (wasi.io.stdout "start\n"))
          :step tick :done? fin :on-done bye :status code)
```

This prints `start`, `1`, `2`, `3` and `end`, and exits with status 4. The step that reaches 4 has its
command discarded, so `4` is not printed.

#### The terminal status (`:status`), and the two terminal paths

A console program has two ways to stop, and the harness does **not** treat them alike. (A `cli` program has one: `:done?` holds.) `:status` is a
projection from the state type to `int`, applied on one of them.

| `:done?` | Terminal path | Behaviour |
|---|---|---|
| declared | it holds | `:status` is applied to the final state and the process exits with the result. `:status` absent means exit **0** |
| declared | stdin exhausts first | The process exits a fixed, disclosed **70**. **`:status` is not consulted** |
| not declared | stdin exhausts | The process exits **0**. Normal termination |

**The discriminator is whether `:done?` is declared, not whether it fired.** A program that declares
no completion predicate can never signal completion, so exhaustion is its only terminal path, and for
such a program EOF is the normal end of input rather than starvation. Gating on firing would make
every run of a stream processor exit 70, a false alarm on a successful run. Gating on declaration
keeps the guarantee exactly where it means anything: **no program that declares a completion
predicate can exit 0 without reaching it**, whatever its state type.

**Exhaustion is a harness-level condition, which is why `:status` cannot report it.** A projection
from state alone cannot distinguish a run that completed every stage from one whose input ran out,
because the distinguishing information lives in `:done?`, a predicate *outside* the state. Asking the
program to score a state it does not consider terminal is asking it to describe a condition it has no
knowledge of. The harness knows; the program does not. The cost is disclosed rather than hidden: see
"70 is not reserved" below.

**Declare the range on the named function's contract. The compiler injects nothing.** The useful
range of an exit status is `0..255`:

```lisp
(def exit-status [s: RunState] -> int
  (post (and (>= result 0) (<= result 255)))
  (if (all-stages-passed? s) 0 2))
```

With that postcondition the obligation is ground QF-LIA and liquid-fixpoint discharges it
automatically (§5.3.3). Without it, nothing constrains the projection. The exit is: `0` exits 0;
`1` to `255` exit with that value; a value in `-127..-1` sends the process signal `-n` when the host
has a signal of that number that ends a process (measured on macOS: `-1` exits 129, `-9` exits 137),
and otherwise exits 255; every other value, including 256, 300 and values outside `Int64`, exits
255. The refinement is the only thing standing between the program and those outcomes, and it binds
only where it is written.

`llmll check` warns in two cases, neither of them an error: `:status` declared with no `:done?` in
`console` mode, where the settle path is unreachable and the projection is dead code (the author
asked for an exit status and will silently get 0 on every run); and a named function whose return
position is not `int`. In `cli` mode a missing `:done?` is already the error
`def-main-done-required`, so the first case cannot arise there.

**70 is not reserved from the program.** A `:status` may return 70 deliberately, so a shell can tell
that neither outcome is success but cannot separate exhaustion from a deliberate 70. Reserving it was
considered and rejected: it buys a distinction nothing currently needs, at the cost of a hole in an
otherwise total `0..255` range.

One consequence worth stating separately, because effects have already happened when it fires. The
harness performs `:init`'s command **before** the loop's first end-of-input test, so a program
invoked with argv and an empty stdin acquires its arguments, performs whatever `:init` commands, and
terminates without a single `:step`. Where `:done?` is declared that exits 70, correctly: the program
never reached a state it considers terminal. It is the one path where a nonzero status coexists with
completed side effects.

In JSON-AST:

```json
{
  "kind": "def-main",
  "mode": "console",
  "init": { "kind": "app", "fn": "start-game", "args": [{"kind": "lit-string", "value": "hangman"}] },
  "step": { "kind": "var", "name": "game-loop" },
  "done?": { "kind": "var", "name": "is-game-over?" }
}
```

The optional fields carry their surface names, minus the leading colon: `init`, `done?`, `on-done`,
and `status` (`schemaVersion` 0.11.0; a `def-main` that declares no `:status` emits no `status` key
and round-trips byte-identically).

### 9.6 `do`-notation State Threading

For a sequence of steps that threads a state, LLMLL provides a `do` block as a cleaner alternative to deeply nested `let` and `seq-commands`. Each step yields a `(State, Command)` pair; only the final step's command is the block's result. The block is not monadic: it is not a Writer or State monad over `Command`, and it does not accumulate commands.

```lisp
(def-shell process-turn [state: GameState]
  (do
    [s1 <- (action1 state)]
    [s2 <- (action2 s1)]
    (action3 s2)))
```

#### Semantics

- **State threading enforced:** Every step inside a `do`-block must evaluate to exactly `(S, Command)`. The type `S` must be strictly identical across all steps in the block.
- **Named vs. Anonymous steps:** A named step `[s1 <- (expr)]` binds the state component of `expr`'s result to `s1` for subsequent steps. An anonymous step `(expr)` simply discards the state component and threads exactly the identical state. 
- **Compilation:** The `do` block is compiled directly into a pure `let` chain. No Haskell `do` or monads are emitted, so the block stays a pure expression in `def`/`def-shell`. Each step's `(State, Command)` pair is destructured via `let`; the final result is `(lastState, lastCommand)`. Every step is evaluated, including an anonymous step and a `:discard` step (§4.7).
- **Called functions need an explicit return-type annotation to be usable in a step.** Type inference for `do`-steps works in synthesis mode per step rather than resolving through unification: calling an unannotated `def`/`def-shell` function (no `-> RetType`) as a step infers `?` for its result and fails with `do-step-type-error`, even though the identical call outside a `do`-block, or with an explicit `-> (S, Command)` on the callee, type-checks fine. Give every function called from inside a `do`-block an explicit return-type annotation.
- **A dropped intermediate command must be declared.** A non-final step's `Command` component is bound but not executed. Because that is a surprise relative to monadic `do`-notation in other languages, where the point of sequencing is to execute effects in order, dropping one is an **error** unless the step carries an explicit `:discard` marker. **In LLMLL `def`/`def-shell`, effects are values, not statements; sequencing them is the agent's explicit responsibility.** The three ways to write a non-final step are: wrap the command in `seq-commands` (see §9.3) so it reaches the block's result, return it in the final tuple, or mark the step `:discard` to state that dropping it is intended. Code that looks effectful cannot silently drop effects; it either sequences them or says it is discarding them.

  ```lisp
  (do
    [s1 <- (pair s0 (wasi.io.stdout "a")) :discard]
    (pair s1 (wasi.io.stdout "b")))
  ```

  The marker rides the **bracketed** step form only. A step that wants to discard its command and does not need the state binding writes `[_ <- (expr) :discard]`. It is rejected on a **final** step, whose `Command` is the block's result and is therefore never dropped.

  Note that the two discards a step can perform are orthogonal and both are explicit: omitting the binder (`(expr)` rather than `[s <- (expr)]`) discards the **state** component, and `:discard` declares that the **command** component is dropped.

> [!WARNING]
> Using an anonymous step `(expr)` when `expr` returns a new state will result in **state-loss**. The bound state from prior steps is retained, but the updated state from `(expr)` is discarded. Always use named steps `[s <- (expr)]` to thread modified states properly.


---

### 9.7 The Response Channel

A `Command` carries an effect. A `Response` carries what performing it produced. Together they close
the loop: a console program can read a file, receive its contents, and branch on them, without any
function ever performing IO.

`Response` is a builtin sum type with six arms:

| Arm | Payload | Produced by |
|-----|---------|-------------|
| `RNone` | none | a command with no observable result (`wasi.io.stdout`, `wasi.io.stderr`, `wasi.io.stdout-bytes`, `wasi.fs.write-bytes`) |
| `RText string` | the text produced | `wasi.fs.read` |
| `RCode int` | a numeric outcome | operations whose result is a status or code |
| `RErr string` | the failure message | any command whose IO failed |
| `RList list[string]` | the entries produced | `wasi.fs.list`, `wasi.fs.list-kinds`, `wasi.proc.args` |
| `RBytes bytes` | the bytes read, never decoded | `wasi.fs.read-bytes`, `wasi.io.stdin-bytes` |

```lisp
(def-shell read-step [s: int input: string r: Response] -> (int, Command)
  (match r
    ((RNone)     (pair s (wasi.fs.read "/tmp/data")))
    ((RText t)   (pair (string-length t) (wasi.io.stdout t)))
    ((RErr e)    (pair s (wasi.io.stderr e)))
    ((RCode n)   (pair n (wasi.io.stdout "")))
    ((RList ns)  (pair (list-length ns) (wasi.io.stdout "")))
    ((RBytes b)  (pair (bytes-length b) (wasi.io.stdout "")))))
```

**A match must name all six arms or carry a wildcard.** A match written for the five arms before
`RBytes` is a `check` error that names the repair:

```
error: non-exhaustive match in 'f': type 'RNone | RText | RCode | RErr | RList | RBytes' has unmatched constructors: RBytes (covered: RNone, RText, RCode, RErr, RList); add ((RBytes _) ...) or a wildcard (_ ...)
```

**Delivery rules.**

- **One response per performed command.** A step receives the response to the command *it* returned
  on the previous turn, never a stale one. The response slot is cleared before each command is
  performed and read after.
- **`:init` supplies the first response.** The command in `:init`'s `(State, Command)` pair is
  performed like any other, and its response reaches the first `:step`. A program with no `:init`
  starts at `RNone`.
- **`seq-commands` is discard-left.** A composed command yields the right operand's response (§9.3).
- **The terminating step's command is not performed**, so it produces no response (§9.5).

**Arms classify shape, not provenance.** `Response` says what kind of value came back, not which
command produced it. `RCode` therefore carries HTTP statuses, process exit codes, clock readings, file ages and file
sizes alike, and a program that needs to know which of several commands a response belongs to records that
in its own state, where the coupling is visible in the program's type rather than implicit in the
harness. An arm is admissible when it names a payload *shape* that no existing arm can carry without
a decoding step that can fail; naming an arm after the capability that produced it is not admissible.
`RBytes` passes on that reading: bytes carried as hex on `RText` would need a decoder that returns a
`Result`, and its `Error` branch is dead code that no channel discharges.

**Control-tag facts.** A builtin's declared fact (§13.9) reaches a program through
the program's own control tag, not through the arm. A def *requests* the fact when its `pre` has a
conjunct `(= p T)`, `p` a parameter whose type is an all-nullary sum declared in this module, `T` one
of its constructors, and the def takes a `Response`. The compiler then binds `T` to the one builtin
every returned `(σ, Command)` pair carries beside it, checks that `p` and the `Response` reach the
def from `:step` unchanged, and requires an `(export …)` list that names neither a constructor of the
tag type nor a def from which a requesting def is reachable; `(export)` satisfies it. Under those
three rules the arm binder of a match on the `Response` carries the declared fact, and the caller
discharges `(= p T)` on the call-pre channel. A module with no request sees none of this.

```lisp
(export)
(type Ctl (| Boot) (| Ran) (| Halt))
(def-shell go [r: int p: Ctl c: Command] -> ((int, Ctl), Command)
  (pair (pair r p) c))
(def-shell ran-step [p: Ctl x: Response] -> int
  (pre (= p Ran))                        ;; the request: Ran is bound to wasi.http.response
  (post (>= result 100))
  (match x ((RCode n) n) (_ 100)))       ;; n : {v : int | v >= 100} in this arm
(def-shell step [s: (int, Ctl) input: string x: Response] -> ((int, Ctl), Command)
  (match (second s)
    ((Boot) (go (first s) Ran (wasi.http.response 200 "")))
    ((Ran)  (go (ran-step Ran x) Halt (wasi.io.stdout "done")))   ;; literal tag inside its own arm
    ((Halt) (go (first s) Halt (wasi.io.stdout "")))))
```

- **The issuing rule** (design §5.2) is syntactic and runs over every def whose declared return is a
  `(σ, Command)` pair, plus `:init`. It reads the pair `(pair (pair _ T) C)` where `T` is a
  constructor written in the source and `C` a builtin command; an `if`, a `match` and a `let` are
  walked, a `let`-bound command is copied, `seq-commands` yields the head of its right operand, and
  a call to another pair-returning def of this module is read with the arguments substituted (so a
  helper such as `go` above is read at each of its call sites). Any other form is `⊥`, which
  withholds every binding in the module and is a `check` error naming the def. A tag paired with
  two builtins binds to nothing: `W-RESP-FACT-UNBOUND`, and the request receives no fact.
- **The delivery rule** (design §5.3) is a greatest fixpoint over every call site in the module. A
  tag is delivered as a bare delivered-tag parameter, `(second s)` of a delivered state, a one-line
  projection def applied to it, a `let` alias of either of those, or the bare constructor `T`
  written inside the `((T) …)` arm of a match on a delivered tag; a `Response` is delivered only as
  a bare delivered-response parameter. `:step`'s state and response are the sources. A `let`-bound
  literal, a constructor application and a call result are refused, and the error names the def, the
  call and the parameter.
- **A requesting def is only called directly.** Using a def that requests a fact, or one that passes its
  response on to such a def, as a value (a `let` alias, an argument, a pair or constructor component, a
  returned function) is a `RESP-FACT-1` error, because the delivery rule reads call sites.
- **The export condition** (design §5.2) is checked against the module's own `(export …)` list.
- **The premise** of a program-determined fact is discharged at the issuing site: a literal
  argument folds at `check` (a literal that violates the fact is an error), and a scalar parameter of
  the issuing def yields one `call-pre:<builtin>` constraint under that def's `pre`. The trust report
  names the fact and its premise per function (§4.4.4).
- **A codegen-determined fact has no premise and emits no constraint.** Its value is not the
  program's, so there is nothing to prove at the issuing site; the argument rules above do not apply
  to it. It is assumed rather than proved, and the trust report marks it so (see **Declared facts**,
  §13.9). The delivery rule and the export condition are unchanged and do not read the category.
- **The control-tag type must be all-nullary** and declared in the entry module beside `def-main`;
  a payload-bearing tag, an imported tag type and a module without a console `def-main` are errors.

Design: [`docs/design/resp-fact-proposal.md`](docs/design/resp-fact-proposal.md) (Rev 6).

**Bulk payloads travel through the filesystem, not through an arm.** An operation whose result is
large writes it to a path and returns the path, which keeps the arm set small at the cost of leaving
that payload out of the event log. That cost is accepted deliberately and is tracked as
`REPLAY-INJECT` in [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md). `RBytes` is
the one arm that carries a file's contents, because bringing them into the program is what
`wasi.fs.read-bytes` is for; routing them through the filesystem would be the read itself.

> [!NOTE]
> Matching on `Response` sits under the §5.3.5 row for an n-arm admissible sum, so it is
> body-faithful or contract-only depending on the arms the match names. A `def` or `def-shell` is
> verified body-faithfully when every arm it names binds its payload to a name and no named arm
> carries a payload sort outside the fragment. Two things return it to contract-only verification:
> reading the payload of the `RList` or `RBytes` arm, whose `list[string]` and `bytes` payloads are
> not admissible (`Refused by: match-payload-sort`), and writing a payload as `_` instead of binding
> it (`Refused by: match-wildcard-payload`). Because exhaustiveness is type-checked, a body-faithful
> `Response` match names the arms it reads and covers the others with one wildcard arm `(_ …)`.
> `((RBytes _) …)`, the repair `check` suggests for a five-arm match, makes the match fall back;
> `(_ …)` does not. An arm that binds the `RList` or `RBytes` payload to a name and does not read it
> stays body-faithful. Neither trigger is specific
> to `Response`: both are the pre-existing Σ_auto boundary of §5.3.5, and an identically shaped user
> sum behaves the same way.

## 10. Compilation & Execution Pipeline

The pipeline accepts two source formats: S-expressions (`.llmll`) and JSON-AST (`.ast.json`).

1. **AI Implementation:** LLM generates `.llmll` S-expressions *or* `.ast.json` (preferred for AI agents — schema-constrained; structurally valid by construction when generation is constrained by the schema, which the compiler itself does not validate against, §12).
2. **Parse & Semantic Check:** Compiler parses the source, verifies types and immutability, catalogs all `?holes`. Reports structured JSON diagnostics with RFC 6901 JSON Pointers to offending AST nodes. `llmll holes --json` lists all unresolved holes.
3. **Human/Lead-AI Review:** Holes are resolved through checkout and patch (§11.2). The compiler does not intercept or approve effects such as `wasi.fs.delete` (§9.4); the effect summary (§11.2) lists them for a reviewer.
4. **Transpilation:** Validated `.llmll` is converted to **Haskell** (`.hs` + `package.yaml`). Generated modules are ordinary Haskell; they are not compiled under `{-# LANGUAGE Safe #-}` (`SAFE-HASKELL-CLAIM-1`), and the capability model is checked at `check` time only (§7).
5. **Binary Generation:** `ghc` compiles the generated Haskell to a native binary.
6. **Contract & Property Testing:** `pre`/`post` contracts run as runtime assertions in the built binary (`build --contracts`). `llmll test` does not run the binary: it evaluates each `check`/`for-all` block in the compiler's static evaluator (§5.1), and a property that reaches a term the evaluator does not reduce is reported `skip`. Failures are reported as JSON diagnostics.
7. **Execution:** The binary runs as an ordinary process. No sandbox, syscall filter or capability-derived policy confines it (`SAFE-HASKELL-CLAIM-1`); a WASM-WASI target is planned.
8. **Event-Log Replay:** A `:mode console` program records its turns, and `llmll replay` reports whether a re-run on the same inputs gives the same output (§10a). Replay detects a change in observable behavior. It does not reproduce a run.



---

## 10a. Event Log Specification

A `:mode console` program writes an event log, and `llmll replay` uses the log to detect a change in
the program's observable behavior. This section specifies what ships. It replaces an earlier
description of per-call value capture with injection on replay, which was never built (`EVENT-LOG-2`,
see `docs/design/event-log-scope-proposal.md`). That mechanism is preserved as the unscheduled
roadmap row `REPLAY-INJECT`.

### The mechanism

The console harness writes `<module>.event-log.jsonl` next to the program. The file holds one
header line, then one event for each turn of the loop (§9.4). Each event records the stdin line the
turn received and the stdout the turn produced. **Only the console harness writes a log.** A program
in another mode writes none, and `llmll replay` has nothing to read for it.

`llmll replay SOURCE LOG` builds the program, runs it as a new process, writes each recorded input
to its stdin in order, and compares the output against the recorded result. It reports how many
events matched and each event that diverged.

### The guarantee

Replay is a **divergence oracle over the observable I/O trace**. It detects that the program's
observable behavior changed. It does **not** reproduce a run: on replay, every command runs again
for real.

### What replay cannot separate

Under the response channel (§9.7), the output of a turn can depend on the `Response` of a command:
a clock read, a file read, an environment read, a process run, or an HTTP call. When the world gives
a different response on replay, the output changes while the program does not, and replay reports a
divergence. **Replay cannot tell "the program changed" from "the world changed".** This applies to
every command whose response depends on the world, not only to the sources in the table below.

Measured at v0.28.1: a program that reads `wasi.clock.monotonic` on one turn and prints the reading
on the next replays at `2/4 events matched` with no change to its source. The two diverging events
are the two that print a clock reading.

### Sources of Non-Determinism

The "Known, not addressed" column describes the `REPLAY-INJECT` design. None of it is built.

| Source | Problem | Known, not addressed |
|--------|---------|----------------------|
| **IEEE 754 floats** | NaN canonicalization differs across host platforms | Reject non-canonical floats at the sandbox boundary (GHC NaN rules; `wasm-determinism` extension with WASM target) |
| **Monotonic clock** | Wall-clock calls diverge across replay runs | Record the return value; replay it from the log |
| **PRNG** | Non-seeded random generation diverges on replay | Log seed + call sequence; replay re-seeds from log |

### The `:deterministic` Capability Flag

```lisp
(import wasi.clock  (capability monotonic-read :deterministic true))
(import wasi.random (capability get-bytes      :deterministic true))
```

The flag is **reserved**. The parser reads it and the JSON-AST carries it. It causes no capture and
no injection, and a program with the flag logs and replays the same as a program without it. It is
a type error on a `wasi.env` import and on a `wasi.fs` import; §7 gives the reasons. Those refusals
guard `REPLAY-INJECT` and stay in force.

### Event Log Format

```json
{"type":"header","version":"0.3.1","module":"clockw"}
{"type":"event","seq":0,"input":{"kind":"stdin","value":"a"},"result":{"kind":"stdout","value":"700718874047000"},"captures":[]}
```

`version` is the log format version, not the compiler version. `seq` counts events from 0.
`captures` is always `[]`. It is reserved so that `REPLAY-INJECT` can fill it without a format
change.

**Line framing.** The wire bytes of a turn are `output ++ "\n"`. An event therefore occupies
`count('\n', output) + 1` lines of stdout, not one. Replay reads that many lines for each event.

**The settle entry.** The command of the terminating step is not performed (§9.5), so its entry
has result kind `none`. Replay does not read output for it. The entry keeps the input count equal to the
recorded run.

### Limits

- **`:on-done` output is not logged.** It goes to stdout outside the log. A passing replay is not
  evidence that `:on-done` ran, or ran correctly.
- **`:init` output is not logged and is not newline-framed.** It joins the output of the first turn.
  A program whose `:init` command prints therefore fails replay at `seq 0` with no change to its
  source. Measured at v0.28.1: `1/2 events matched`, `expected="a" actual="welcomea"`.

The repair for each limit changes the stdout bytes of shipped programs. Both repairs belong to
`REPLAY-INJECT`.

---

## 11. Multi-Agent Concurrency (The Swarm Model)

`llmll` is designed to be written concurrently by a swarm of specialized AI agents. What ships today supports a division of labor through typed holes, contracts and checkout locks (§11.2): an agent fills one locked hole, and the fill lands only if the program still type-checks and is not refuted. Interface conformance (§8.8, `IFACE-CONFORM`), AST-level merging (§11.3) and invariant enforcement (§11.4) are not yet implemented.

### 11.1 Interface-First Compilation (The Treaty)

Before concurrent development begins, a Lead AI (or Human) defines the boundaries using `def-interface`. This establishes a contract all agents must adhere to.

```lisp
(def-interface AuthSystem
  [hash-password (fn [raw: string] -> bytes[64])]
  [verify-token  (fn [token: string] -> bool)])
```

In `def-interface`, parameter names in `fn-type` are **optional and documentation-only**. Both of the following are equivalent and valid:

```lisp
;; Named parameters (preferred: documents intent clearly)
[hash-password (fn [raw: string] -> bytes[64])]

;; Anonymous parameters (also valid)
[hash-password (fn [string] -> bytes[64])]
```

Once the interface is compiled, Agent A can implement the internal logic while Agent B concurrently writes the API that consumes it. The interface is a shared declaration; the compiler does not yet check an implementation against it (§8.8, `IFACE-CONFORM`).

### 11.2 Hole Delegation

A `?hole` does not always require human intervention. An AI can delegate a sub-task to a specialized agent while continuing to build the rest of its module.

> [!WARNING]
> **No run-time dispatcher exists (`DELEGATE-RUN-1`).** The agent named in `?delegate @agent` is recorded in the AST and reported by `llmll holes` and `checkout`; nothing sends the task to that agent. An agent fills a delegate hole only through the checkout/patch lifecycle below. In a built program, a `?delegate` with `on-failure` evaluates the fallback, a `?delegate` without one aborts with `delegate: <agent>` when reached, and every `?delegate-async` compiles to `error`, so `await` returns `Error` (`CodegenHs.emitHole`). The outcome table below separates what ships from the design.

#### Built-in Failure Type

`DelegationError` is a pre-declared sum type. All delegations may produce it:

```lisp
(type DelegationError
  (| AgentTimeout    unit)  ;; Agent did not respond within the runtime deadline
  (| AgentCrash      unit)  ;; Agent returned an error signal
  (| TypeMismatch    unit)  ;; Agent returned a result incompatible with the declared type
  (| AgentNotFound   unit)) ;; Named agent is unavailable
```

#### Blocking Delegation

`?delegate` requires an explicit `-> ReturnType` annotation. An optional `(on-failure ...)` clause provides a fallback:

```lisp
(def-shell login-route [req: HttpRequest fallback-hash: bytes[64]]
  (let [[password  (get req :pass)]
        [hashed-pw (?delegate @crypto-agent
                     "Implement secure PBKDF2 hashing"
                     -> bytes[64]
                     (on-failure fallback-hash))]]
    (db.insert user hashed-pw)))
```

The `(on-failure e)` side condition (`Γ ⊢ e : T`) requires `e` to already be a value of the delegate's return type — `bytes[64]` has no literal syntax in LLMLL, so a realistic fallback is a value threaded in from the caller (here, `fallback-hash`), not a literal constructed inline. `(err DelegationError)` would type as `Result[?, DelegationError]`, not `bytes[64]`, and is rejected.

Without `(on-failure ...)`, an unresolved delegation becomes a `?delegate-pending` hole — analyzable but not executable:

```lisp
hashed-pw (?delegate @crypto-agent "Implement PBKDF2 hashing" -> bytes[64])
;; Compiler: ?delegate-pending [type: bytes[64]] [agent: @crypto-agent]
```

#### Async Delegation

`?delegate-async` types as `Promise[t]`. The design is that the module runtime resolves the promise when the agent completes; no such runtime exists (see the warning at the top of §11.2).

`return_type` is the inner type `T`, not `Promise[T]`. The compiler wraps it in `Promise[T]` automatically. A top-level `Promise[...]` in `return_type` is stripped as a legacy compatibility measure. `Promise[Promise[T]]` is a parse error.

**`await` returns `Result[t, DelegationError]`, not bare `t`.** The generated code wraps `Async.wait` in exception handling, so a failure is captured as an `Error` value rather than propagating as an uncaught exception. At run time the payload is the exception's text, not a `DelegationError` constructor (`toHsType` lowers `DelegationError` to `String`), and because every `?delegate-async` compiles to `error`, every `await` of one returns `Error`. This preserves the LLMLL invariant that logic functions cannot crash from IO.

**Inference rules:**

```
?delegate @A "desc" -> T                    ⊢  T
?delegate @A "desc" -> T (on-failure e)     ⊢  T,  given Γ ⊢ e : T
?delegate-async @A "desc" -> T              ⊢  Promise[T]
await e : Promise[T]                         ⊢  Result[T, DelegationError]
```

The `(on-failure e)` rule's `Γ ⊢ e : T` side condition is enforced by `compiler/src/LLMLL/TypeCheck.hs` `inferHole HDelegate`. Ill-typed fallbacks (e.g., a `string`-returning fallback on an `int`-returning delegate) produce a typecheck error.

**Delegate return type vs interface method signature.** The `?delegate ... -> T` return type is determined at the delegation site, not by any `def-interface` method the agent identifier might also satisfy. A `def-interface` declares the agent's contract surface; a `?delegate` is a placeholder for a value of type `T` to be supplied at the delegation site. The two are linked by the agent identifier (`@agent-name`), not by syntactic return-type equality — the agent may produce a `T` shaped differently than any specific interface method's signature, and the typechecker checks only the local `?delegate -> T` and the `Γ ⊢ e : T` side condition on the fallback.

**JSON-AST `agent` field convention.** In JSON-AST, the `agent` field of `hole-delegate` / `hole-delegate-async` stores the **bare agent identifier without the `@` sigil**. The `@` is surface S-expression syntax (and `llmll holes` display-time rendering); it is not part of the stored identifier in the typed AST or the JSON. Example: surface `?delegate @crypto-agent ...` corresponds to JSON-AST `"agent": "crypto-agent"`.

```lisp
(def-shell build-report [state: AppState data: ReportData]
  (let [[chart-future (?delegate-async @viz-agent
                         "Render a bar chart from data"
                         -> ImageBytes)]]
    (let [[chart-result (await chart-future)]]
      (match chart-result
        ((Success img) (pair state (wasi.http.response 200 img)))
        ((Error err)   (pair state (wasi.http.response 500 "Agent failed")))))))
```

> [!IMPORTANT]
> **Type of `await`:** `await : Promise[t] -> Result[t, DelegationError]`. The type checker infers `Result[t, DelegationError]` for any `(await expr)` where `expr : Promise[t]`. An un-`await`ed `Promise[t]` remains `Promise[t]`.



#### Delegation Outcome Table

What the compiler does today, with no dispatcher (`DELEGATE-RUN-1`):

| Form | `check` / `verify` | Built program |
|------|--------------------|---------------|
| `?delegate` filled through checkout/patch | the fill replaces the hole and is checked like any code (§11.2, below) | runs the fill |
| `?delegate` with `on-failure e`, not filled | type-checks `e : T` | evaluates `e`; no agent is contacted |
| `?delegate`, no `on-failure`, not filled | `?delegate-pending` hole | aborts with `delegate: <agent>` if reached |
| `?delegate-async`, not filled | types as `Promise[T]` | `await` returns `Error` on every run |

The rows below are the **design**, not current behaviour:

| Scenario | Designed result |
|----------|----------------|
| Delegation succeeds, type matches | AST node replaced with implementation |
| Delegation succeeds, type mismatch | Compile error: `TypeMismatch` |
| Agent unavailable, `on-failure` provided | Fallback expression inserted |
| Agent unavailable, no `on-failure` | `?delegate-pending` hole — blocks execution |
| `?delegate-async`, agent succeeds | `await` returns a `Success` value (matched as `(Success v)`) |
| `?delegate-async`, agent fails | `await` returns an `Error` value carrying `DelegationError` (matched as `(Error e)`) |

#### Hole Resolution via JSON-Patch

`?delegate` holes can be resolved programmatically by agents through the **checkout/patch lifecycle**. This is the primary agent-coordination mechanism for filling holes without human intervention.

**Workflow:**

1. **Checkout.** An agent calls `llmll checkout <file.ast.json> <pointer>` to lock a hole. The compiler validates the RFC 6901 pointer resolves to a `hole-*` node, creates a lock entry in `.llmll-lock.json`, and returns a checkout token. The lock has a 1-hour TTL; stale locks are auto-expired.

2. **Patch.** The agent submits an RFC 6902 JSON-Patch wrapped in an LLMLL envelope containing the checkout token and patch operations:

```json
{
  "token": "a1b2c3d4...",
  "patch": [
    { "op": "test",    "path": "/statements/2/body", "value": { "kind": "hole-delegate", ... } },
    { "op": "replace", "path": "/statements/2/body", "value": { "kind": "lit-int", "value": 42 } }
  ]
}
```

3. **Re-verify.** The compiler applies the patch to the JSON-AST, re-parses, re-typechecks, and, if the check gives the solver any work, re-verifies via SMT (`emitFixpoint` + `liquid-fixpoint`); a refined type and a `decreases` count, not only a written `pre` or `post`. What is checked again is described under "What a patch checks" below. If the patch introduces a type error, the result is `PatchTypeError` with diagnostic pointers referencing the patch operation (e.g., `patch-op/1/body` instead of `/statements/2/body`). If the patch violates a contract, the result is `PatchVerifyError` with SMT diagnostics. If the solver is not installed, or runs and returns no verdict, the result is `PatchVerifyUnavailable` and the patch is not applied: an unproven patch is never reported as a success.

4. **Commit or reject.** On success (`PatchSuccess`) the updated `.ast.json` is written and the lock is cleared. A SAFE re-verify does not by itself mean the fill was proved: a body outside the decidable fragment falls back and its postcondition is assumed (§5.3.3). `PatchSuccess` therefore carries `verification`, one entry per patched function with `body_faithful` and, when false, `fallback_cause` and `fallback_constructs`. Under `llmll patch --require-proof`, a patched function whose postcondition was assumed makes the result `PatchNotProved`, with a diagnostic naming the refused constructs; a function with no postcondition has nothing to prove and does not count. On failure (`PatchTypeError`, `PatchVerifyError`, `PatchNotProved`, `PatchApplyError`, `PatchAuthError`, `PatchVerifyUnavailable`) the original file is unchanged and the lock is preserved for retry. `llmll patch` exits 1 on a rejection and 3 on `PatchVerifyUnavailable`, so a caller can tell "change the patch" from "retry once a solver is available".

**Scope containment:** All patch operations must target nodes within the checked-out subtree. A token for `/statements/2/body` cannot be used to modify `/statements/0/body` — this prevents lateral hole theft between agents. An operation above the checked-out node, `test` included, is refused in the same way: the result is `PatchAuthError` with `scope violation: op path P is outside checkout scope H`, the file is not written, and the lock is kept. At a hole that is an array element, such as a call argument, only `replace` and `test` are accepted, because `add` and `remove` there would move its siblings. A hole cannot be deleted: `remove`, or a `null`, at the hole itself is `PatchAuthError`; to ask for no condition, fill the hole with `true`.

**What a patch checks.** `patch`, `refine` and `POST /patch` check what a fill can change:

| The fill is in | Functions checked |
|---|---|
| the body of a function that declares its return type | that function, every copy of a generic in the file, and every member of the call cycle that the function is in after the fill, because each member owes a descent |
| the body of a function that declares no return type | the whole file, because the fill can change the type that its callers read |
| a `pre`, a `post`, a parameter or return type, or a `decreases` | the whole file |
| a `refine` that adds functions | the whole file |

A refuted function among those checked refuses the patch, also when the fill did not cause it; the diagnostic points at that function. `verification` and `--require-proof` read only the patched function. A generic is reported once per copy, by the name of the copy (`k@[int]`); a patched generic that owes a check and that no call gives a type is reported with `fallback_cause` `generic_uninstantiated`, and `--require-proof` refuses it. A `refine` that adds a function with a contract always needs a solver that answers; otherwise the result is `PatchVerifyUnavailable`. `patch` does not read other files that import this one: run `llmll verify` on them.

`PatchSuccess` always has the key `call_pre_unchecked`, a list of `{caller, callee}` with the shape that `verify --json` uses. It names calls where nothing checked the precondition of the callee. After a fill of the body of a function that declares its return type, the list holds the calls of the patched function, of its copies when it is generic, of its call cycle and of the copies of generic functions that the fill creates, and the calls inside the imported functions that they reach, generic ones included. After any other fill, it is the list that `verify` gives for the file. So an empty list after a body fill does not mean that the file has no such call: one inside another function of the file, or inside a copy of another generic that the file already had, is older than the fill and is not listed. A copy is known by its full name, so an old generic used at a new type is a new copy. When a parse or type error made `verify` refuse the file before the fill, and the fill removes that error, every copy counts as new. Every copy also counts as new when the file before the fill passes only because `verify` reads the evidence of an earlier run, for a `def` whose hole calls another `def` of the file; the list can then name an older call. Run `llmll verify` for the full list. An unchecked call does not refuse the patch, also under `--require-proof`; `verify --strict-verified-core` is the gate for that.

**Supported RFC 6902 operations:** `replace`, `add`, `remove`, `test`. The `test` operation is the agent's guard against stale patches — it asserts that the hole hasn't been modified since checkout.

**CLI commands:**

| Command | Purpose |
|---------|---------|
| `llmll checkout <file.ast.json> <pointer>` | Lock a hole, get token |
| `llmll checkout <file> --release <token>` | Explicitly abandon a checkout |
| `llmll checkout <file> --status <token>` | Query remaining TTL |
| `llmll patch <file.ast.json> <patch.json> [--require-proof]` | Apply patch + re-verify; `--require-proof` refuses a fill whose postcondition was only assumed |
| `llmll refine <file.ast.json> <refine.json>` | Fill a hole + spawn contracted sub-holes, atomically |

**HTTP endpoints** (via `llmll serve`): `POST /checkout`, `POST /checkout/release`, `POST /patch` — governed by the same bearer token auth as `POST /sketch`. `POST /typecheck` and `POST /sketch` take source text with no file, so they refuse an `(import M)` of a user module with the error `import-needs-file` (§8.5.1); `/checkout` and `/patch` name a file and load its imports.

> Checkout requires `.ast.json` input. S-expression sources are rejected with: `"checkout requires .ast.json input; run 'llmll build --emit json-ast' first"`. Patches are restricted to hole-filling; `refine` (below) is the one bounded extension — general AST mutation is planned for a future release.

**The `refine` op — cascading decomposition.** `refine` is the dual of `patch`: one request installs a checked-out hole `H`'s body **and** adds new top-level contracted defs `Gᵢ` (each with a `?body`) that the body references, atomically, reusing the `patch` lifecycle (staleness compare-and-swap + assume-guarantee re-verify). `H` verifies *modulo* each `Gᵢ`'s contract; each `Gᵢ` becomes a new frontier hole — decomposition grows top-down instead of being authored up front. A **scope-relaxation safety predicate** bounds the op: a spawned def must be introduced by exactly one body-replace plus additive `add /statements/-` ops, **fresh** (name unbound), **body-referenced** by the fill, and hole-bodied. A **feasibility (no-miracle) gate** — running before the vacuity gate — rejects a spawn whose invented sub-contract *no* body can discharge (some input satisfies `pre` with no `result` satisfying the post, `∃input. pre ∧ ∀result. ¬post`), reported with a minimal witnessing input; z3-discharged under the `qsat` tactic (complete for quantified LIA), fail-open outside the decidable Int/Bool fragment and without z3 (`LLMLL.Feasibility`). A **CDP vacuity gate** rejects a spawn whose invented sub-contract a trivial identity/constant/projection body already satisfies. Each spawned sub-contract also carries an advisory `reuse_suggestions` list — in-scope defs whose contract *subsumes* it (contract subtyping `preₛ ⟹ pre_D ∧ post_D ⟹ postₛ`, α-normalized, solver-checked) — plus a non-blocking `W-REUSE` warning on an exact contract-equivalent; reuse retrieval never rejects a refine. Demo: `examples/refine-demo/`.

#### Context-Aware Checkout

`llmll checkout` returns the **local typing context** alongside the lock token. This is the single highest-impact feature for agent first-attempt accuracy — agents need not infer what’s in scope from surrounding AST context.

The checkout response includes four optional fields (present when the compiler has sketch data for the target hole):

| Field | Type | Content |
|-------|------|---------|
| `in_scope` | `[ScopeEntry]` | Bindings visible at the hole site (Γ delta: `tcEnv \ builtinEnv`). Each entry has `name`, `type` (LLMLL notation), and `source` (`param`, `let-binding`, `match-arm`, `open-import`). Sorted by source priority; truncated at 50 entries with `scope_truncated: true`. |
| `expected_return_type` | `string` | The expected type at the hole site (τ as a type label). **Populated** for a function-body hole when the enclosing function declares a return type (`-> RetType`, §4.1) — the body hole records `HoleTyped RetType` — for a sub-expression hole whose type is fixed by local inference (siblings / surrounding context), and for a `?delegate` hole, where it is the delegate's declared `-> T` (the inner `T` for `?delegate-async`). Absent when none applies (e.g. a body hole with no declared return and no inferable context). |
| `available_functions` | `[FuncEntry]` | **Populated** with the contracted-user vocabulary — every same-module `def`/`def-shell` carrying a `pre` or `post`, plus every **imported** exported contracted function under the name this module calls it by (bare when `(open ...)`-ed, qualified otherwise; `status: "imported"`) — and the function whose hole is being checked out marked `status: "hole"` (never `"filled"`) — as `name`, `params` (with types), `returns` / `return_type`, `pre` / `post` / `tier`, and `status`. (The broader vision — the full non-`wasi.*` Σ including builtins, monomorphized against concrete scope types so e.g. `list-head` reads `list[int] → Result[int, string]` when `xs : list[int]` is in scope — is only partly realized: builtins are not yet included.) |
| `type_definitions` | `[TypeDefEntry]` | User-defined types referenced by in-scope bindings. Sum types include constructors; aliases include the base type. Depth-bounded expansion (max 5 levels) with cycle detection (`recursive: true`). |
| `scope_truncated` | `bool` | `true` if the scope was truncated to the 50-entry limit; absent or `false` otherwise. |

**Contract context.** `checkout` also returns the enclosing function's contract context for the hole. Unlike the typing fields above (omitted when absent), these are emitted unconditionally — `null` when the enclosing function lacks the clause:

| Field | Type | Content |
|-------|------|---------|
| `contract_pre` | `string` \| `null` | The enclosing function's precondition as an S-expression (e.g. `(>= balance amount)`). |
| `postcondition_goal` | `string` \| `null` | The postcondition the fill must satisfy (e.g. `(= result (- balance amount))`). |
| `path_condition` | `[string]` \| `null` | Guard expressions on the path to the hole; non-empty only for holes inside `if` / `match` branches. |
| `assumptions` | `[string]` \| `null` | Facts that hold at the hole site, beyond `contract_pre`: the refinement predicate of each in-scope refinement-typed **param**, α-renamed to the binder (`x: PositiveInt` where `PositiveInt ≜ (where [v:int] (> v 0))` → `"(> x 0)"`, resolved through same-file aliases), the **definitional equality** `(= y e)` of each in-scope let-binding whose RHS the emitter can translate (any `Σ_auto` term — QF-LIA, measures, pair/constructor terms, the §5.3.3 array class; a call/opaque RHS is skipped), and the **case hypothesis** of each enclosing match arm on a variable scrutinee (`(= s (Ctor x))`; nullary arm: `(= s Ctor)`), accumulated outermost-first across nested and sequential matches — a binder that shadows a hypothesis's name drops that hypothesis rather than mis-scope it. Sourced strictly from the hole's in-scope binder set and path, so path-correct by construction. Sound but deliberately incomplete: complex scrutinees, wildcard/variable/literal arms, and `def-invariant` axioms are not yet surfaced (the body VC does assume the corresponding facts — a disclosed brief-vs-verifier asymmetry for the remaining provinces). |

These contract fields are assembled from a parse + sketch type-check (no constraint emission, no solver), so `checkout` stays at type-check cost. The whole-program view of the same obligations — across every hole, unproven contract, call-site failure, and `refuted_fns` — remains `llmll verify --obligation-report`.

**Obligation ids name their site, and the contract channel is not hole-only.** An obligation id is `oblig:<function>:<channel>:<site>:<fingerprint>`. The site is a **name, not a position**: a hole obligation's site is the hole's name, and a per-call-site precondition obligation's is the call's argument vector alpha-normalized against the enclosing function's parameters. Reordering a call moves its id with the call; renaming a parameter does not move it. A callee that is a builtin carries no surface argument vector, so those obligations keep the un-sited form. `contract_channel` and `trust_channel` are carried by `hole-obligation`, `contract-obligation` and `precondition-obligation`; on a precondition obligation the trust channel describes the **caller**, whose evidence the reader is judging. `type_channel` is carried by `hole-obligation` alone, because `expected_type` has no referent where there is no hole. A `termination-obligation` and a `branch-obligation` carry no channel, and a branch obligation instead emits `path_condition`, one structural entry holding that arm's own constructor guard over the scrutinee, and `postcondition_goal`, the enclosing function's post, as top-level keys. **The trust channel's `assumptions` array is populated**: each row is a `builtin-axiom` naming a sealed builtin, its assumed post and the stamp it rides, an `inherited-axiom` naming the callee it came from, a `ground-fact` naming the family, or an `ffi-assumption` naming a Hackage export (`origin`, `package`, `export`; the function's own when `origin` is that function, inherited through `origin` otherwise; obligation report `schema_version` 0.12.5). A builtin axiom splits its post into tagged `conjuncts`, `reflection` for the conjunct that defines the encoding and `lemma` for a theorem about the operation. A row's `predicate` is its conjuncts joined by `&&`, each keeping its own parentheses. The text is a disclosure form and does not follow the `.fq` printing. An inherited row whose callee predates the disclosure reports as unrecorded rather than as axiom-free (§13.12). An empty array means the function assumes none of the four; a declared response fact (`assumed_facts`) is not projected into the channel (`RESP-FACT-OBLIG-1`). Across every kind `postcondition_goal` is the goal and `preconditions` is the assumption set, so a precondition obligation's goal is the **callee's** precondition instantiated with that call's own arguments, and its `preconditions` is the **caller's** own. Per-kind scope and the polarity rule: [`docs/design/oblig-0-spec.md`](docs/design/oblig-0-spec.md) §2.3 and §4.2.0.

**Effect summary.** `verify --obligation-report` additionally emits a top-level `effect_summary` — a per-function *over-approximation* of the coarse capabilities (sound except for the open `EFFECT-NULLARY-1` gap: a bare nullary command value reports `[]`) each function may reach through its call graph — **composed across module imports**, so an imported function's reachable capabilities propagate into its caller's summary: a sorted array of labels (`stdout`, `stdin`, `fs.read`, `fs.write`, `net.http`, `nondet`, `crypto`, `env.read`) or `"unbounded"` (⊤ — may exercise any capability) at opaque boundaries (`?delegate`/`?scaffold` holes, `haskell.*`/`c.*` FFI, calls into a module not loaded, and `wasi.proc.run` and `wasi.proc.exec`, each of which runs an arbitrary program and can therefore reach anything the catalog names and more). It is **informational** and orthogonal to trust — it never affects a function's trust tier or verification verdict. The report's `cross_module` field is `"supported"` when imports are loaded, else `"single-file"`. `effect_summary` arrived at obligation-report `schema_version` `0.12.0`; the label `stdin` (`wasi.io.stdin-bytes`) arrived with `BYTES-READ-1` and changed no schema version. `wasi.io.stdout-bytes`, `wasi.fs.read-bytes` and `wasi.fs.write-bytes` report `stdout`, `fs.read` and `fs.write`. **Known gap:** a nullary command named as a bare value (`wasi.io.stdin-bytes`, `wasi.proc.args`, `wasi.clock.monotonic`) contributes no label, so a function whose body is only that value reports `[]`; the applied form `(wasi.io.stdin-bytes)` reports the label (`EFFECT-NULLARY-1`). See [`docs/archive/shipped-design-specs/bundle-b0-effect-summary-proposal.md`](docs/archive/shipped-design-specs/bundle-b0-effect-summary-proposal.md).

**Pointer normalization:** RFC 6901 pointer segments with leading zeros are normalized: `/statements/02/body` → `/statements/2/body`.

**Monomorphization:** Polymorphic signatures in `available_functions` are rewritten against concrete types found in the scope. This is a presentation-only transformation — the underlying `builtinEnv` is not mutated.

**Scope truncation:** When the in-scope binding count exceeds the limit, entries are retained by source priority: `param` > `let-binding` > `match-arm` > `open-import`. Shadowing safety is structurally guaranteed by the single-entry-per-key invariant of the scope map.

### 11.3 AST-Level Merging (Semantic Source Control)

> [!WARNING]
> **Designed, not yet implemented.** The following describes planned behavior for a future release. The current compiler does not implement AST-level merging beyond the JSON-Patch hole-filling pipeline of §11.2.

The design envisions that `llmll` will bypass text-based merge conflicts by operating exclusively on the AST:

- **Concurrent additions:** Agent A adds a function + Agent B adds a type → the compiler will merge tree nodes seamlessly.
- **Logical conflicts:** Two agents redefine the same node incompatibly → the compiler is designed to generate a `?conflict-resolution` hole and flag the Lead AI. No `<<<< HEAD` markers.

The current module system provides `mergeModuleEnvs` (name unification across imports) and `mergeCS` (evidence-record reconciliation) in [`Module.hs`](compiler/src/LLMLL/Module.hs), but there is no `?conflict-resolution` hole generator or general AST-merge mechanism.

### 11.4 Global Module Invariants (`def-invariant`)

> [!WARNING]
> **Parses on both surfaces; invariant *enforcement* not yet implemented.** `def-invariant` produces its own `SDefInvariant` AST node — a first-class node, not a reduction to `SDefLogic`. It parses from **both** JSON-AST and S-expression source (the S-expression form in `Parser.hs`), is type-checked, and registers as a logic predicate in the VC environment. What is **not** implemented is enforcement: Z3 verification, on AST merge, that declared invariants are preserved. A `def-invariant` in `.llmll` source is accepted but has no invariant-enforcement effect.

A module can declare invariants that must hold over its state at all times. The example below is **illustrative, not runnable**: `sum`, `map-values`, `state-accounts`, and `state-total-supply` are not registered builtins or defined functions — they sketch the intended vocabulary of a future map-capable invariant surface (the data-scope extension track):

```lisp
(def-invariant balance-conservation [state: LedgerState]
  (= (sum (map-values (state-accounts state)))
     (state-total-supply state)))
```

This is the S-expression form (§12); it parses and produces a real `SDefInvariant` node — though this particular example additionally references undefined helpers (`sum`, `map-values`, …), so it type-checks only once those are defined. The equivalent JSON-AST:

```json
{ "kind": "def-invariant", "name": "balance-conservation",
  "param": { "name": "state", "param_type": { "kind": "named", "name": "LedgerState" } },
  "body": { "kind": "app", "fn": "=", "args": [
    { "kind": "app", "fn": "sum", "args": [{ "kind": "app", "fn": "map-values", "args": [
      { "kind": "app", "fn": "state-accounts", "args": [{ "kind": "var", "name": "state" }] } ] }] },
    { "kind": "app", "fn": "state-total-supply", "args": [{ "kind": "var", "name": "state" }] } ] } }
```

The design intent is that after any AST merge, the compiler will run Z3 verification of all declared invariants. A merge that breaks a global invariant would be rejected before it can produce runnable code. This is not yet implemented. A `def-invariant`'s own body and contract are verified as a `def`'s are, but it is not enforced as an invariant over any other code, and no merge runs it.

---

## 12. Formal Grammar Reference

The grammar is given in EBNF. `{ x }` means zero or more `x`. `[ x ]` means optional `x`. `( x | y )` means a choice. Terminals are in `"double quotes"`. Source files are UTF-8 (§2.1). Identifiers and other tokens are ASCII, except the Unicode aliases of §2.4; comments and string literals may carry any UTF-8 text.

```ebnf
(* ============================================================ *)
(* Top-level structure                                           *)
(* ============================================================ *)
program     = { statement } ;
statement   = type-decl | gen-decl | weakness-ok | def | def-shell
            | def-interface | def-invariant | def-main | module-decl | import
            | open-decl | export-decl
            | trust-decl
            | check | expr ;
              (* def / def-shell are the definition forms (GrammarCoreInversion,
                 the default). def-logic is rejected under
                 all grammar modes (removed-construct diagnostic + exit non-zero,
                 no auto-rewrite). letrec is available only under --grammar=legacy
                 (core-grammar-violation under --grammar=core-inversion).        *)

(* ============================================================ *)
(* Module                                                        *)
(* ============================================================ *)
module-decl = "(" "module" IDENT { import } { statement } ")" ;

(* ============================================================ *)
(* Imports                                                       *)
(* ============================================================ *)
import      = "(" "import" qual-ident
                [ "(" "capability" STRING { kv } ")" ]
                [ "(" "interface" "[" { iface-fn } "]" ")" ]
              ")" ;
kv          = ":" IDENT ( STRING | INT | "true" | "false" | IDENT ) ;

(* ============================================================ *)
(* Open and Export *)
(* ============================================================ *)
open-decl   = "(" "open" qual-ident [ "(" { IDENT } ")" ] ")" ;
              (* (open foo.bar)           — all exports into scope without prefix *)
              (* (open foo.bar (f g))     — only f and g are unprefixed           *)
              (* Must appear before any def / def-shell in the same scope.        *)

export-decl = "(" "export" { IDENT } ")" ;
              (* Listed names become the module's public interface.               *)
              (* Absent: all top-level defs exported (open default).             *)
              (* Collected regardless of position; parser enforces no ordering.  *)

(* ============================================================ *)
(* Trust declarations (§4.4.3) *)
(* ============================================================ *)
trust-decl  = "(" "trust" qual-ident ":level" TRUST_LEVEL ")" ;
TRUST_LEVEL = "tested" | "asserted" ;
              (* "contract-checked" is rejected at parse time (§4.4.1).        *)
              (* Acknowledges an unproven contract from an imported function.    *)
              (* Per-function, multiple per module. Idempotent (duplicates OK).  *)
              (* Must appear before any def / def-shell (same ordering as import).*)

(* ============================================================ *)
(* Types                                                         *)
(* ============================================================ *)
type-decl   = "(" "type" IDENT type-body ")" ;

type-body   = where-type                             (* refinement type alias *)
            | { "(" "|" IDENT type ")" }            (* sum type / ADT *)
            | type                                   (* plain alias; AST-TYPE-ALIAS-1 for JSON-AST *)
            ;

type        = primitive | list-type | map-type | result-type
            | promise-type | bytes-type | fn-type | where-type
            | pair-type | command-type | hs-maybe-type | IDENT ;

primitive   = "int" | "float" | "string" | "bool" | "unit" ;
list-type   = "list" "[" type "]" ;
map-type    = "map" "[" type "," type "]" ;
result-type = "Result" "[" type "," type "]" ;
promise-type= "Promise" "[" type "]" ;
bytes-type  = "bytes" "[" INT "]"
            | "bytes" ;                (* any length; not followed by "[" *)
pair-type   = "(" type "," type ")" ;
command-type= "Command" ;
hs-maybe-type = "hs-maybe" "[" type "]" ;
              (* Boundary type: valid only inside a haskell.* interface entry (§7). *)
              (* hs-text and hs-int are IDENTs that the checker reads as boundary types. *)

fn-type     = "(" "fn" "[" { fn-param } "]" ARROW type ")" ;
fn-param    = type | typed-param ;   (* named param is doc-only *)
where-type  = "(" "where" "[" IDENT ":" type "]" expr ")" ;

ARROW       = "->" | "→" ;  (* both produce TokArrow; canonical output is "->" *)
              (* → = U+2192. The other §2.4 aliases are accepted the same way; any other non-ASCII codepoint in token position is a lexer error. *)

(* ============================================================ *)
(* Shared definition sub-productions (used by def / def-shell)   *)
(* def-logic is rejected; see def / def-shell *)
(* productions below for the current definition forms.           *)
(* ============================================================ *)
typed-param    = IDENT ":" type ;
pre-clause     = "(" "pre"  expr [ ":source" STRING ] ")" ;
post-clause    = "(" "post" expr [ ":source" STRING ] ")" ;
decreases-clause = "(" "decreases" expr { expr } ")" ;
                  (* def-shell only. Termination measure: int-typed exprs over  *)
                  (* the params ('result' not in scope, as in pre). k = 1       *)
                  (* discharges via well-foundedness + call-site strict         *)
                  (* descent; k > 1 via the lexicographic order on ℕᵏ (§4.2).   *)
entropy-clause = "(" "spec-entropy" SPEC_ENTROPY ")" ;
SPEC_ENTROPY   = ":strict" | ":intentional" | ":unknown" ;
                  (* CDP: optional per-contract annotation; defaults to *)
                  (* :strict when absent. :intentional suppresses the low-DP     *)
                  (* diagnostic per §4.4.6. The parser also accepts the clause  *)
                  (* on `letrec`. Unknown labels are a parse error.             *)

(* ============================================================ *)
(* Core/shell grammar — GrammarCoreInversion is the default *)
(* Pass --grammar=legacy to parse letrec programs. *)
(* ============================================================ *)
def          = "(" "def"       IDENT "[" { typed-param } "]"
                 [ ARROW type ]
                 { pre-clause } { post-clause } [ entropy-clause ]
                 core-expr
               ")" ;
                 (* Repeated pre/post clauses and-fold left in author order;    *)
                 (* each keeps its own :source (§4.6).                          *)
                 (* Strict-core: body must satisfy isCoreBodySyntactic.         *)
                 (* Callee admission at EApp: body-faithful evidence, OR        *)
                 (* trustedPrelude membership, OR builtinEnv membership.        *)
                 (* Optional return-type annotation: when *)
                 (* present, the body is checked against `type` (Check-Hole at  *)
                 (* a bare-hole body records HoleTyped; Check-by-Synth else).   *)

def-shell    = "(" "def-shell" IDENT [ type-params ] "[" { typed-param } "]"
                 [ ARROW type ]
                 { pre-clause } { post-clause } [ entropy-clause ]
                 [ decreases-clause ]
                 expr
               ")" ;
                 (* Repeated pre/post clauses: same and-fold + :source          *)
                 (* retention as def (§4.6).                                    *)
                 (* Permissive form: no body restriction; no callee check.      *)
                 (* Optional return-type annotation; same *)
                 (* checking semantics as on def.                               *)

type-params  = ":type-params" "[" { type-param } "]" ;
type-param   = IDENT | "(" IDENT constraint ")" ;
constraint   = "eq" | "ord" | "key" ;
                 (* def-shell only (§3.5): on def, letrec, def-interface or     *)
                 (* type it is type-params-not-supported. A declared name is a  *)
                 (* type inside the definition; JSON-AST: "type_params" on      *)
                 (* def-shell and the Type kind "type-var".                     *)

core-expr    = literal | var | let | if | match | app | linear-op-expr | hole ;
                 (* Excluded: lambda, do, pair, await, rem, ^, **, and a     *)
                 (* `/` or `mod` whose divisor is a ground constant <= 0.    *)
                 (* A product of two non-constant terms (MUL-VAR-1) and a    *)
                 (* `/` or `mod` by a non-ground divisor (DIV-VAR-1) are     *)
                 (* core syntax, in S-expression and JSON-AST input alike.   *)

linear-op-expr = "(" ( "+" | "-" | "=" | "<" | "<=" | ">" | ">=" | "!=" )
                     expr expr { expr } ")" ;

(* ============================================================ *)
(* Interfaces                                                    *)
(* ============================================================ *)
def-interface = "(" "def-interface" IDENT { iface-fn }
                  [ ":laws" "[" { for-all } "]" ]
                ")" ;
iface-fn      = "[" IDENT fn-type "]" ;

(* ============================================================ *)
(* Invariants                                                    *)
(* ============================================================ *)
def-invariant = "(" "def-invariant" IDENT "[" typed-param "]" expr ")" ;

(* ============================================================ *)
(* Entry point                                                    *)
(* ============================================================ *)
def-main    = "(" "def-main"
                ":mode" ( "console" | "cli" )
                [ ":init"    expr ]
                ":step"     expr
                [ ":done?"   expr ]
                [ ":on-done" expr ]
                [ ":status"  expr ]
              ")" ;
              (* Fields are read in this order; an out-of-order optional
                 field does not parse. :status is a total State -> int
                 projection applied when :done? holds (§9.5). :done?'s
                 brackets are syntax only in cli mode, where it is
                 required (def-main-done-required). *)
              (* :init's brackets are SYNTAX ONLY. It is semantically
                 required unless the :step's declared state type is
                 unit: with no :init the harness starts the program on
                 (), so any other state type is a check error,
                 def-main-init-required. console and http are subject
                 to the rule; cli binds no initial state and is not
                 (§9.5). *)

(* ============================================================ *)
(* Property-based tests & generators                            *)
(* ============================================================ *)
check       = "(" "check" STRING [ subject-meta ] for-all ")" ;
subject-meta = ":subject" IDENT
             | ":subjects" "[" IDENT { IDENT } "]" ;
              (* Optional explicit-attribution clause; see Rule 10. *)
for-all     = "(" "for-all" "[" { typed-param } "]" expr ")" ;

gen-decl    = "(" "gen" IDENT expr ")" ;
              (* expr must have the base type of the named refinement type *)

weakness-ok = "(" "weakness-ok" IDENT STRING ")" ;
              (* Suppression governance — see §4.5.                        *)
              (* STRING is a non-empty reason for the suppression.         *)

(* ============================================================ *)
(* Expressions                                                   *)
(* ============================================================ *)
expr        = literal | var | let | if | match | app | qual-app
            | op | pair | await | do | lambda | hole ;

literal     = INT | "-" INT | FLOAT | "-" FLOAT | STRING | "true" | "false" ;
              (* Negative literals: '-' immediately precedes digits with no whitespace *)
FLOAT       = DIGITS ( FRAC [ EXP ] | EXP ) ;
DIGITS      = "0" | NZDIGIT { DIGIT } ;
FRAC        = "." DIGIT { DIGIT } ;
EXP         = ( "e" | "E" ) [ "+" | "-" ] DIGIT { DIGIT } ;
              (* FLOAT is the RFC 8259 number without its sign, with a fraction  *)
              (* or an exponent required: 0.5, 1.25e-3, 1e3, 1E+3. 1. and .5 are *)
              (* refused, and so is a leading + .                                 *)
              (* INT and FLOAT treat leading zeros differently: INT 007 is 7,     *)
              (* while FLOAT 00.5 and 01e3 are parse errors.                      *)
              (* A FLOAT is its exact decimal value rounded to the nearest double, *)
              (* ties to even. A literal whose rounded value is infinite, or a    *)
              (* non-zero literal that rounds to 0.0, is the parse-phase error    *)
              (* float-literal-range (1e400, 2e-324); subnormals are accepted     *)
              (* (4.9e-324). The exponent is read as text and never wraps:        *)
              (* 1e18446744073709551617 is float-literal-range. Every zero        *)
              (* literal, -0.0 included, denotes +0.0. JSON-AST lit-float applies *)
              (* the same range and rounding rules.                               *)
var         = IDENT ;

(* let is SEQUENTIAL: each binding is in scope for all subsequent bindings *)
(* The binding head is a pattern, not just an identifier.                 *)
let         = "(" "let" "[" { let-binding } "]" expr ")" ;
let-binding = "(" pattern expr ")"          (* canonical form *)
            | "[" pattern expr "]" ;        (* legacy form — also accepted *)
              (* Example: (let [(x 1) (y (+ x 1))] y)  => 2 (simple vars)         *)
              (* Example: (let [((pair s cmd) (authenticate state cred))] ...)      *)

if          = "(" "if" expr expr expr ")" ;

(* match: MUST be exhaustive. Use _ as the catch-all arm.              *)
(* Failing match (no arm matches, no _ ) raises MatchFailure at runtime *)
match       = "(" "match" expr { match-arm } ")" ;
match-arm   = "(" pattern expr ")" ;
pattern     = "_"                            (* catch-all wildcard *)
            | IDENT                          (* variable binding   *)
            | literal                        (* literal equality; its type must  *)
                                             (* match the scrutinee's, or check  *)
                                             (* fails: no int-to-float widening  *)
            | "(" IDENT { pattern } ")" ;   (* constructor pattern *)

app         = "(" IDENT { expr } ")" ;          (* plain function call *)
qual-app    = "(" qual-ident { expr } ")" ;     (* capability command  *)
op          = "(" OP { expr } ")" ;
pair        = "(" "pair" expr expr ")" ;
await       = "(" "await" expr ")" ;
do          = "(" "do" { do-step } ")" ;
do-step     = "[" IDENT "<-" expr [ ":discard" ] "]"  (* named: bind state component *)
            | expr ;                                    (* anonymous: discard state    *)
            (* ":discard" declares that a NON-FINAL step's Command is dropped;
               it rides the bracketed form only and is rejected on the final step. *)
lambda      = "(" "fn" "[" { typed-param } "]" expr ")" ;

qual-ident  = IDENT { "." IDENT } ;   (* e.g., wasi.io.stdout *)
            (* IDENT holds no ".": a binder name spelled with one is a parse *)
            (* error, kind invalid-name (§2.2, AST-NAME-DOT-1). So is one     *)
            (* that starts with _bv and then _, -, ? or . (BV-NAME-RESERVE-1). *)

hole        = "?" IDENT                                        (* named *)
            | "?" "choose" "(" { IDENT } ")"                  (* choice *)
            | "?" "request-cap" "(" STRING ")"                 (* capability request *)
            | "?" "scaffold" "(" IDENT { kv } ")"             (* scaffold *)
            | "?" "delegate" "@" IDENT STRING ARROW type
                [ "(" "on-failure" expr ")" ]                  (* blocking delegate *)
            | "?" "delegate-async" "@" IDENT STRING ARROW type ;  (* async delegate; type is inner T, not Promise[T] *)

(* ============================================================ *)
(* Operators (all built-in; see Section 13)                      *)
(* ============================================================ *)
OP = "+" | "-" | "*" | "/" | "=" | "!=" | "<" | ">" | "<=" | ">="
   | "and" | "or" | "not" | "mod" ;
```

### Grammar Key Rules

1. **Return-type annotation is optional, and its form is the arrow.** There is no `: ReturnType` after `[params]`; the form is `-> RetType`, placed immediately after the parameter brackets and before the contract clauses (the `[ ARROW type ]` element in the `def` and `def-shell` productions above). Omit it and the return type is inferred; declare it and the body is checked against it. See §4.1 for the checking semantics, the bare-hole-body case, and the refinement-aliased return.
2. **`check` requires exactly one `for-all`.** A bare boolean expression is not valid inside `check`.
3. **`check` block labels must be valid identifiers.** Labels become Haskell `prop_*` function names. Any character outside `[a-zA-Z0-9]` is automatically replaced with `_` by the compiler. Write labels like `"game-over-false-at-start"` rather than `"game over (initial state)"` — both are accepted but special chars are silently normalized.
4. **List literals** (`[]`, `[a b c]`) are valid in both S-expression and JSON-AST. In S-expression, `[expr ...]` in expression position desugars to `foldr list-prepend (list-empty)` — **not** a parameter list. In JSON-AST use `{ "kind": "lit-list", "items": [...] }`.

5. **`let` bindings are sequential.** Each binding sees all previous bindings. The current syntax is `(let [(x 1) (y (+ x 1))] y)` (evaluates to `2`). The double-bracket form `(let [[x 1] [y 2]] ...)` is also accepted and equivalent — both forms compile to identical AST nodes. The binding head may be a `pattern` instead of a simple identifier, enabling pair destructuring: `(let [((pair s cmd) expr)] ...)`. In JSON-AST, use `"pattern"` instead of `"name"` in the let-binding object.
6. **A `match` over a sum type must be exhaustive.** `check` requires every constructor to be covered, or a final `_` arm, for sums, `Result` and `bool`. A `match` over literals is not checked for exhaustiveness: use `_` as the final arm, because an uncovered value raises `MatchFailure` at run time.
7. **`result` is reserved** inside `post` clauses. Do not use it as a variable or parameter name anywhere.
8. **Named parameters in `fn-type` are doc-only.** `(fn [raw: string] -> bytes[64])` and `(fn [string] -> bytes[64])` are type-equivalent.
9. **JSON-AST identifier shape is stated by the schema.** The JSON-AST schema at `docs/llmll-ast.schema.json` requires:
   - `ExprApp.fn` matches `^[^.]+$` — no dots permitted in plain function-call position. The character class is intentionally permissive to accept operator identifiers (`+`, `-`, `<=`, `mod`, etc.) that may appear in `app` position when emitted by JSON-AST agents that do not partition operators into `EOp`.
   - `ExprQualApp.qual_fn` matches `^[A-Za-z_][A-Za-z0-9_?\-]*(\.[A-Za-z_][A-Za-z0-9_?\-]*)+$` — at least one dot required, character class matches `IDENT` per §2.1. This formalizes the `qual-ident = IDENT { "." IDENT }` EBNF rule above.
   The compiler does not validate a document against the schema. One schema rule is enforced by the reader: a `def` or `def-shell` head that carries a key its schema object does not declare is a parse error (`unexpected-key`), as an unknown clause keyword is in S-expression source (`compiler/src/LLMLL/ParserJSON.hs` `rejectUnknownKeys`). The JSON reader accepts a dotted `app.fn` and reads it exactly as the equivalent `qual-app`. It refuses a binder `name` (or `binding`) that holds `.`, with kind `invalid-name`, in every node, including those whose schema property has no pattern (§2.2). For either source format, the typechecker warns on a dotted name in function-call position unless it begins with `wasi.` (`compiler/src/LLMLL/TypeCheck.hs` `inferExpr`). What is checked against the schema is the compiler's own output: every document `llmll build --emit` writes from a tracked source must validate (`scripts/tests/test_schema_valid_1.py`).
10. **`check` may carry explicit subject metadata.** The optional `subject-meta` clause between the label STRING and the `for-all` expresses agent intent to lift trust evidence per declared callee. `:subject f` is singleton sugar for `:subjects [f]`. The annotated branch bypasses the head-position scan rule and lifts trust evidence per declared subject (§4.4.5). Empty `:subjects []` is rejected at parse time; duplicate names are deduplicated; cross-module subjects qualify through the existing `qualMap`. JSON-AST encodes this via the optional `CheckDecl.subjects: [Name]` field. See §4.4.5 *Annotated-subject branch* for the PBT-Lift semantics and the joint-witness scalar-exclusion rule.


---

## 13. Built-in Runtime Functions

These functions and operators are **always in scope**. They are provided by the LLMLL runtime and do not require a `capability` import, except for the command constructors in §13.9 which require the matching capability.

**Where a builtin takes two or more parameters of the same type, its row states the call form explicitly.** At such a signature a transposed call type-checks and `llmll check` reports OK, so nothing before execution catches it and the mistake surfaces only in the output. The orders are given per row because they are **not** uniform across this section: §13.6 alone holds three builtins that disagree about whether the subject or the operand comes first. Take the order from the row rather than from a neighbour.

### 13.1 Arithmetic Operators

| Operator | Signature | Notes |
|----------|-----------|-------|
| `+` | `int int -> int` | Addition |
| `-` | `int int -> int` | Subtraction |
| `*` | `int int -> int` | Multiplication. Verifies exactly when one operand is a ground constant; a product of two non-constant terms is proved by the product facts where they suffice (§5.3.3) |
| `/` | `int int -> int` | Integer division; raises `DivisionByZero` if right operand is `0`. **Codegen:** compiles to Haskell `` `div` `` (not `/`, which requires `Fractional`). Rounds toward negative infinity: `(/ (- 0 7) 8)` is `-1`. Verifies when the divisor is a ground constant `> 0`, or when `d ≥ 1` is proved where it is evaluated (§5.3.3). A clause's run-time check stops only at a divisor of `0`; at `d < 0` it runs, and `verify` reports a clause that can reach it `ill-defined` (§5.3.4). |
| `mod` | `int int -> int` | Modulo, rounding toward negative infinity: the result has the sign of the divisor, `(mod (- 0 7) 8)` is `1`. Verifies when the divisor is a ground constant `> 0`, or when `d ≥ 1` is proved where it is evaluated (§5.3.3). A clause's run-time check stops only at a divisor of `0`; at `d < 0` it runs, and `verify` reports a clause that can reach it `ill-defined` (§5.3.4) |

### 13.2 Comparison & Equality Operators

The `=` operator is **polymorphic structural equality** defined over every type that contains no function, `Command` or `Promise` value:

- **`int`, `float`, `bool`:** numeric/value equality.
- **`string`:** code-point-wise equality: the same length and the same code point at each index (locale-independent).
- **`list[t]`:** equal if same length and each pair of elements is `=`.
- **`map[k,v]`:** equal if same key set and each value is `=`.
- **`(a, b)` pairs:** equal if both components are `=`.
- **ADT constructors:** equal if same constructor tag and payload is `=`.
- **Functions, `Command` and `Promise`:** comparison is **not defined**. `=`, `!=` and `list-contains` are *rejected* (`equality-undefined`) at any argument type containing one, including a user type with such a field; that type also derives no printing. Compare a field that has equality instead, for example after matching on the constructor.
- **`Json`:** comparison is **not defined**, and `=`, `!=`, and `list-contains` are *rejected* at any argument type mentioning `Json` (including `list[Json]` and `Result[Json,string]`). Structural equality would make member order observable program behaviour; compare serializations instead: `(= (json-serialize a) (json-serialize b))`.

| Operator | Signature | Notes |
|----------|-----------|-------|
| `=` | `a a -> bool` | Polymorphic structural equality (see above) |
| `!=` | `a a -> bool` | Structural inequality |
| `<` `>` `<=` `>=` | `int int -> bool` | Ordered comparison (integers only). Strings are ordered by `string-compare` (§13.6), and lists are sorted by `list-sort` (§13.5) |
| `compare` | `a a -> int`, `a` ordered (§13.5) | `(compare a b)` is `-1`, `0` or `1` as `a` sorts before, equal to or after `b` by the order of §13.5: numeric at `int`, `false < true` at `bool`, `string-compare` at `string`, lexicographic at a pair. `(compare a b)` is `0` exactly when `(= a b)`. Comparing at a type that is not ordered is `order-undefined`; at a type parameter it needs `ord` (§3.5). Generated code calls `llmll_compare`, which returns an `Integer`, not Haskell's `Ordering`. The verifier unfolds it at `int`, `bool` and pairs of these, nested pairs included, in bodies, contracts and `if` guards; at other types it is uninterpreted (§5.3.3). `GENERIC-COMPARE-1`, `GENERIC-COMPARE-PAIR-1` |

### 13.3 Logic Operators

| Operator | Signature | Notes |
|----------|-----------|-------|
| `and` | `bool bool -> bool` | Short-circuit AND (right side not evaluated if left is `false`) |
| `or` | `bool bool -> bool` | Short-circuit OR (right side not evaluated if left is `true`) |
| `=>` | `bool bool -> bool` | Implication (right side not evaluated if left is `false`) |
| `<=>` | `bool bool -> bool` | Biconditional (both sides evaluated) |
| `not` | `bool -> bool` | Logical negation |

### 13.4 Pair / Record Operations

| Function | Signature | Notes |
|----------|-----------|-------|
| `pair` | `a b -> (a, b)` | Construct a 2-tuple (typed `TPair a b` internally) |
| `first` | `(a, b) -> a` | First projection — accepts any pair, including explicitly-annotated parameters |
| `second` | `(a, b) -> b` | Second projection — accepts any pair, including explicitly-annotated parameters |

> **Pair destructuring in `let` bindings.**
> `(let [((pair s cmd) (authenticate state cred))] ...)` destructures a pair result into `s` and `cmd`. Nested destructuring is supported: `(let [((pair word (pair g rest)) state)] ...)`. This works identically to pair patterns in `match` arms. In JSON-AST, use `"pattern"` instead of `"name"` in the let-binding object.

> **Pattern for records:** LLMLL has no native record syntax. Use nested `pair` values and named accessor functions. A 4-field record uses 3 levels of nesting:
> ```lisp
> ;; State = (word, (guessed, (wrong-count, max-wrong)))
> (def-shell make-state [w: Word g: list[Letter] wc: GuessCount mx: GuessCount]
>   (pair w (pair g (pair wc mx))))
> (def-shell state-word    [s] (first s))
> (def-shell state-guessed [s] (first (second s)))
> (def-shell state-wrong   [s] (first (second (second s))))
> (def-shell state-max     [s] (second (second (second s))))
> ```

### 13.5 List Operations

| Function | Signature | Notes |
|----------|-----------|-------|
| `list-empty` | `-> list[a]` | Empty list (monomorphic; type inferred from usage) |
| `list-append` | `list[a] a -> list[a]` | Append element to **end** of list. O(n) in the length of the list, so a list built element by element with `list-append` is quadratic: prepend in a fold, then `list-reverse` once |
| `list-prepend` | `a list[a] -> list[a]` | Prepend element to **front** of list |
| `list-contains` | `list[a] a -> bool` | Membership test using `=` |
| `list-length` | `list[a] -> int` | Number of elements |
| `list-head` | `list[a] -> Result[a, string]` | First element; `Error` on empty list |
| `list-tail` | `list[a] -> Result[list[a], string]` | All but first; `Error` on empty list |
| `list-map` | `list[a] (fn [a] -> b) -> list[b]` | Transform each element |
| `list-filter` | `list[a] (fn [a] -> bool) -> list[a]` | Keep elements satisfying predicate |
| `list-fold` | `list[a] b (fn [b a] -> b) -> b` | Left fold (accumulate from left) |
| `list-nth` | `list[a] int -> Result[a, string]` | Element at index; `Error` on out-of-range |
| `range` | `int int -> list[int]` | `(range from to)` produces `[from, from+1, ..., to-1]`. If `from >= to`, returns empty list. |
| `list-sort` | `list[a] -> list[a]`, `a` ordered | `(list-sort xs)`: the ascending permutation of `xs`, duplicates kept. Equal elements cannot be told apart, so the result is unique |
| `list-sort-by` | `list[a] (fn [a] -> k) -> list[a]`, `k` ordered | `(list-sort-by xs key)`: the **list comes first**, as in `list-map`, and the second argument is a **key function**, not a comparator as in Haskell's `sortBy`. Stable: elements with equal keys keep their input order. Each key is computed once. A multi-key order uses a pair key, `(pair (- 0 size) name)` |
| `list-reverse` | `list[a] -> list[a]` | The elements in reverse order, O(n). Descending order on a string key is `(list-reverse (list-sort-by …))`, which also reverses the input order of equal keys |

> **Ordered types.** `list-sort` and `list-sort-by` sort, and `compare` (§13.2) compares, at an **ordered** type: `int` (numeric), `string` (by `string-compare`, §13.6), `bool` (`false` before `true`), and a pair of ordered types (first components, then second). An alias is ordered when its expansion is. Sorting at any other type, such as `float`, `list`, `map`, `Json`, a user sum type or a function, is the `check` error `order-undefined`; sort by a key of an ordered type instead. On every ordered type, comparing equal coincides with `=`.

> **`range` example:**
> ```lisp
> (range 0 5)   ;; => list containing 0, 1, 2, 3, 4
> (range 3 3)   ;; => empty list
> (range 5 3)   ;; => empty list
> ```
>
> **List literals:** `[]` is the empty list; `[a b c]` is a three-element list — valid in both S-expression and JSON-AST syntax. In S-expression, `[expr ...]` in expression position desugars to `foldr list-prepend (list-empty)`. In JSON-AST, use `{ "kind": "lit-list", "items": [...] }`. The `list-empty` and `list-prepend` functions remain valid alternatives.
> ```lisp
> ;; list literal with let syntax:
> (let [(n       (string-length word))
>       (indices (range 0 n))]
>   (list-map indices (fn [i: int] (string-char-at word i))))
> ```

### 13.6 String Operations

> [!IMPORTANT]
> **The two-argument string builtins do not share an argument-order convention.** Each is `string string`, so a reversed call type-checks and `llmll check` reports OK. `string-contains` takes the **subject** first, `string-split` takes the **separator** first, and the five `regex-*` builtins take the **pattern** first; `regex-replace-all` takes the replacement last. A reader who infers a rule from two of them will be wrong about the third, so take the order from the row.

| Function | Signature | Notes |
|----------|-----------|-------|
| `string-length` | `string -> int` | Length in characters |
| `string-contains` | `string string -> bool` | `(string-contains subject needle)` tests whether `needle` occurs in `subject`. The **subject comes first**, the opposite of `string-split` below; a reversed call type-checks. |
| `string-concat` | `string string -> string` | `(string-concat left right)` yields `left` followed by `right`. The **left operand comes first**; a reversed call type-checks and transposes the result. |
| `string-compare` | `string string -> int` | `(string-compare a b)` is `-1`, `0` or `1` as `a` sorts before, equal to or after `b`, lexicographically by Unicode **code point**. Locale-free and case-sensitive (`"B"` before `"a"`); a proper prefix comes first, so `""` is least; `0` exactly when `(= a b)`. For strings without a lone surrogate this is UTF-8 byte order (`LC_ALL=C sort`, Python's `str` order). It is **not** UTF-16 order: U+FFFF sorts before U+10000. A lone surrogate (§7) sorts by its code point. `<` stays `int` only |
| `string-slice` | `string int int -> string` | `(string-slice s start end)` takes the `[start, end)` half-open slice. The **start comes first**; both indices are `int`, so a transposed pair type-checks and returns `""`. Out-of-range indices **clamp**: `start` and `end` are each clamped into `[0, string-length s]`, so a negative `start` reads from 0 and an `end` past the end reads to the end. This matches `string-char-at`'s out-of-range convention below. |
| `string-char-at` | `string int -> string` | Single character at index (as 1-char string). Returns `""` for negative or out-of-bounds indices. |
| `string-code-at` | `string int -> int` | `(string-code-at s i)` is the Unicode code point (`0..1114111`) of the character at index `i`. **Pre:** `0 ≤ i < (string-length s)`; a call outside it stops the program with a named error, unlike `string-char-at`. Agrees with `string-compare` on one-character strings. Verification: §5.3.3. |
| `string-from-code` | `int -> string` | `(string-from-code c)` is the one-character string whose code point is `c`. **Pre:** `0 ≤ c ≤ 1114111` and `c` is not a surrogate (`55296..57343`); a call outside it stops the program with a named error. |
| `string-split` | `string string -> list[string]` | `(string-split sep subject)` splits `subject` on `sep`. The **separator comes first**; both parameters are `string`, so a reversed call type-checks and fails only in its output. **An empty separator answers `[subject]`**: it matches at every position, so no split point is well defined and the subject comes back unsplit. `(string-split "" "")` answers `[""]`. **A character decomposition is not this builtin's job** and §13.5 prints the idiom that is: `(list-map (range 0 (string-length s)) (fn [i: int] (string-char-at s i)))`. |
| `string-trim` | `string -> string` | Strip leading/trailing whitespace and newlines (`Space`, `\t`, `\n`, `\r`) |
| `string-concat-many` | `list[string] -> string` | Concatenate a list of strings (variadic join without separator) |
| `regex-match` | `string string -> bool` | `(regex-match pattern subject)` matches `subject` against `pattern`. The **pattern comes first**, the opposite of `string-contains` above; a reversed call type-checks. POSIX ERE match via `regex-tdfa`; a leading `(?i)` matches without regard to case. An invalid pattern returns `False` (total), and is the `check` error `invalid-regex` when `check` can see it (note below). |
| `regex-find` | `string string -> list[string]` | `(regex-find pattern subject)`: the leftmost match as `[whole, g1, …, gN]`, one element per capture group; `[]` for no match. A group that took no part reads `""`. An invalid pattern returns `[]`. |
| `regex-find-all` | `string string -> list[list[string]]` | Every non-overlapping match, left to right, each shaped as `regex-find`'s. Empty matches are kept: `(regex-find-all "a*" "baaab")` has four elements. |
| `regex-spans` | `string string -> list[(int, int)]` | The `[start, end)` character span of each `regex-find-all` match, in the same order: `(regex-spans "a*" "baaab")` is `[(0,0) (1,4) (4,4) (5,5)]`, and `(string-slice s start end)` is group 0. |
| `regex-replace-all` | `string string string -> string` | `(regex-replace-all pattern subject replacement)` replaces every match of `pattern` in `subject`. The **pattern comes first and the replacement last**; all three are `string`, so a transposed call type-checks. Matching is `regex-spans`' (leftmost-longest, empty matches kept): `(regex-replace-all "a*" "baaab" "X")` is `"XbXXbX"`. The replacement is **literal text**, with no `\1` or `$1` group references; a literal replacement holding a backslash followed by a digit is the warning `regex-replacement-literal`. An invalid literal pattern is the `check` error `invalid-regex`; a computed invalid pattern answers the subject unchanged |
| `string-lower` | `string -> string` | Per-character simple lower-case mapping. Keeps the length; not full case folding (`ß` stays `ß`; `İ` becomes `i`). |
| `string-upper` | `string -> string` | Per-character simple upper-case mapping: `straße` becomes `STRAßE`. |
| `string-empty?` | `string -> bool` | True when string has length 0 |
| `path-normalize` | `string -> string` | Lexical POSIX path normalization, Python's `posixpath.normpath` with one difference: `.` and empty segments are dropped, and a `..` removes the segment before it when there is one that is not `..`. A relative path keeps a leading `..` (`../../a` stays `../../a`); an absolute path drops it (`/../a` is `/a`). A trailing `/` is dropped (`a/` is `a`), the empty string answers `"."`, and a leading `//` becomes `/` where Python keeps it. Pure and total; callable from a `def`. See the note below |

> [!NOTE]
> **Regex patterns are POSIX ERE, not PCRE.** Matching is leftmost-longest, capture groups included: `(regex-find "(a|ab)(b?)" "ab")` is `["ab" "ab" ""]`, where PCRE gives `a` and `b`. Matching is newline-sensitive: `.` and `[^…]` do not match a newline, and `^` and `$` match at each line. A leading `(?i)` is the only inline flag. Non-greedy `*?`, `(?:…)` and lookaround do not exist, and `\d`, `\w`, `\s` and `\n` mean the letters d, w, s and n: write `[0-9]`, `[[:alnum:]_]` and `[[:space:]]`. `\b` is a word boundary. A pattern `check` can see (a string literal, or the literal body of a nullary local definition) is compiled at check time; one that fails, or escapes a letter as above, is the error `invalid-regex`, with the POSIX form as the hint. A computed pattern is not seen, and an invalid one answers `False` or `[]` at run time; `regex-replace-all` answers the subject unchanged. To match without regard to case, use `(?i)`; to normalize before comparing or storing, use `string-lower`. `(regex-find "[A-Z]+" (string-lower s))` never matches. The fallback answer (`False`, `[]`, or the subject unchanged) is for an invalid pattern only: a stack overflow, a heap overflow or an interrupt (Ctrl-C) during a match ends the program (`REGEX-ASYNC-1`, v0.34.1).

> [!NOTE]
> **`path-normalize` reads no filesystem.** It works on the text of the path, so `a/link/../c` answers `a/c` whatever `link` points to, which is the answer Python's `normpath` gives and the one its documentation warns about. Normalizing twice gives the same result as normalizing once. To ask what a path names on disk, issue `wasi.fs.exists` (§13.9).

> [!NOTE]
> **Class A indexing primitives — boundary trust closure.** The indexing primitives `list-length`, `list-nth` (§13.5), `string-length`, `string-slice`, `string-char-at` (§13.6) keep concrete `Int` (`Int64`) signatures at the Haskell runtime layer per [`docs/archive/shipped-design-specs/int-2-boundary-shims.md`](docs/archive/shipped-design-specs/int-2-boundary-shims.md) §3.1. An index argument is not narrowed: it is compared as an unbounded `int`. An index outside the collection, including one outside `Int64`, gets the builtin's out-of-range answer: `list-nth` answers `Error`, `string-char-at` answers `""`, `string-slice` clamps, and `bytes-get` and `bytes-set` fail their precondition. The primitives assume the underlying Haskell representation fits in `Int64` — lists and strings whose length is at most `2⁶³ − 1 = 9_223_372_036_854_775_807` elements. Programs constructing collections beyond this bound are outside the builtin's input domain; the verification report does not cover their behavior. This is a sub-case of the existing FFI-builtin trust closure at §7.

### 13.7 Numeric Utilities

| Function | Signature | Notes |
|----------|-----------|-------|
| `int-to-string` | `int -> string` | Decimal representation |
| `string-to-int` | `string -> Result[int, string]` | Parse; `Error` on failure |
| `abs` | `int -> int` | Absolute value; proved as `(if (< a 0) (- 0 a) a)` (§5.3.3) |
| `min` | `int int -> int` | Minimum; proved as `(if (<= a b) a b)` (§5.3.3) |
| `max` | `int int -> int` | Maximum; proved as `(if (<= a b) b a)` (§5.3.3) |

### 13.7a Bit Operations

| Function | Signature | Pre | Result |
|----------|-----------|-----|--------|
| `bit-and` | `int int -> int` | `a ≥ 0`, `b ≥ 0` | Bitwise AND |
| `bit-or` | `int int -> int` | `a ≥ 0`, `b ≥ 0` | Bitwise OR |
| `bit-xor` | `int int -> int` | `a ≥ 0`, `b ≥ 0` | Bitwise XOR |
| `bit-shl` | `int int -> int` | `a ≥ 0`, `k ≥ 0` | `(bit-shl a k)` is `a · 2^k`. The **value comes first**. |
| `bit-shr` | `int int -> int` | `a ≥ 0`, `k ≥ 0` | `(bit-shr a k)` is `⌊a / 2^k⌋`. The **value comes first**. |

All five are pure and callable from `def`. Operands are unbounded `int` (§3.1), so there is no word width: a 32-bit rotate is written with `mod`, as `(+ (mod (bit-shl x 7) 4294967296) (bit-shr x 25))`. A call that fails its pre stops the program with a named error; the pre is compared on the full `Integer` value before any narrowing, and a shift count above the machine range gives `0` for `bit-shr` and a named error for `bit-shl`.

**Which forms verify.** Three forms reflect exactly into QF-LIA (§5.3.3): `(bit-shl e c)` as `e · 2^c` and `(bit-shr e c)` as `e div 2^c` when `c` is a ground integer in `0..4096`, and `(bit-and e m)` or `(bit-and m e)` as `e mod 2^w` when `m` is a ground `2^w − 1 ≥ 0`. "Ground" means after constant folding; a `let`-bound constant is not ground. `(bit-and x 255)` verifies and `(bit-and x 254)` does not. Every other form (`bit-or`, `bit-xor`, another mask, `-1` as a mask, a negative, non-ground or larger shift) makes the calling function fall back with `Refused by: app:<name>`, and its pre stays a run-time check. At an exact form the operand pre `e ≥ 0` is a PROVE-polarity call-site obligation.

### 13.8 Result Helpers

| Function | Signature | Notes |
|----------|-----------|-------|
| `ok` | `a -> Result[a, e]` | Wrap in `Success` |
| `err` | `e -> Result[a, e]` | Wrap in `Error` |
| `is-ok` | `Result[a, e] -> bool` | `true` if `Success` |
| `unwrap` | `Result[a, e] -> a` | Extract value; raises `UnwrapError` on `Error` |
| `unwrap-or` | `Result[a, e] a -> a` | Default value on `Error` |

**The three layers of Result.**

LLMLL distinguishes three syntactic surfaces for `Result[t, e]` values, each with a distinct constructor name. AI agents must use the right surface in the right position; mixing them is a typecheck error.

| Layer | Surface | Where used | Compiler citation |
|-------|---------|------------|-------------------|
| **Construct** | `(ok x)`, `(err e)` | Expression position — function bodies, `on-failure` clauses, `let` RHS | `compiler/src/LLMLL/TypeCheck.hs` (`Result`-related builtins) |
| **Match** | `(Success v)`, `(Error e)` | `match`-arm pattern position only | `compiler/src/LLMLL/CodegenHs.hs` (rewrites to Haskell `Right`/`Left`) |
| **Test** | `(is-ok x)` | Boolean test in expression position | `compiler/src/LLMLL/TypeCheck.hs` |

`Result.Ok` and `Result.Error` are **not** registered constructor names. Use `(ok x)` and `(err e)` for construction and `(Success v)` / `(Error e)` for match arms. An unbound `Success` or `Error` in expression position is the `check` error `constructor-as-value`, which names `(ok x)` or `(err e)` (§3.3).

```lisp
;; Construct
(def-shell safe-divide [a: int b: int]
  (if (= b 0) (err "division by zero") (ok (/ a b))))

;; Match
(match (safe-divide x y)
  ((Success q)  q)
  ((Error  msg) -1))

;; Test
(if (is-ok (safe-divide x y)) "ok" "fail")
```

**`?proof-required` for Result-returning contracts.**

When a contract on a Result-returning function asserts a property the verifier cannot discharge — typically because the postcondition involves a delegated call, nonlinear arithmetic, or map invariants — mark the contract clause `?proof-required` rather than weakening the spec or relying on `(weakness-ok ...)`. The marker promotes the obligation to the trust channel as `asserted` (per §5.3.5 verification matrix), records the gap in the trust report, and surfaces a structured hole to the obligation report. Agents receive credit for declaring the obligation; weakening the spec to silence the verifier is an anti-pattern.

```lisp
(def-shell verify-token [token: string]
  ;; Postcondition intent: result is Success or `err "invalid"`.
  ;; The predicate is non-linear (depends on the delegated body),
  ;; so the verifier cannot discharge it. Marker emitted; trust=asserted.
  (post ?proof-required)
  (?delegate @auth-agent "verify the token" -> Result[Claims, string]
    (on-failure (err "invalid"))))
```

**Bare-leaf form** (used in the example above): `?proof-required` records that the clause is outside the verifier's decidable fragment without embedding the predicate. In JSON-AST: `{"kind": "hole-proof-required", "reason": "non-linear-contract"}`. The intended predicate is documented in the surrounding source comment or trust-report annotation. Trust tier: `asserted`. See §6.

**Predicate-carrying form:** `(?proof-required :reason "non-linear-contract" pred-expr)` in `pre`/`post` position embeds the predicate and emits a Haskell runtime assertion at codegen. In JSON-AST: `{"kind": "hole-proof-required", "reason": "non-linear-contract", "predicate": { "kind": "op", "op": ">=", "args": [{"kind": "var", "name": "result"}, {"kind": "lit-int", "value": 0}] }}`. Non-linear predicates also emit a `QF-LIA` warning at `llmll check`.

### 13.9 Standard Command Constructors

These functions produce `Command` values. Each requires the corresponding `import` declaration — the compiler will reject a call to a command constructor whose capability has not been imported.

| Constructor | Signature | Required `import` | Effect |
|-------------|-----------|-------------------|--------|
| `wasi.io.stdout` | `string -> Command` | `(import wasi.io (capability stdout ...))` | Write text to standard output |
| `wasi.io.stderr` | `string -> Command` | `(import wasi.io (capability stderr ...))` | Write text to standard error |
| `wasi.io.stdin-bytes` | `Command` | `(import wasi.io (capability stdin))` | All of standard input, to end of file, as `RBytes`, never decoded. A second read delivers `RBytes` of length 0. **Nullary: a value, not a call.** **`:mode cli` only**: in console mode the harness reads standard input line by line, so the command delivers `RErr` and reads nothing, and `check` reports `byte-stdio-console` when a statement of the entry module names it. A function in an imported module is not checked; the run-time `RErr` is its backstop. Effect label `stdin` |
| `wasi.io.stdout-bytes` | `bytes -> Command` | `(import wasi.io (capability stdout ...))` | Write the bytes to standard output, never encoded, and deliver `RNone`; an empty value writes nothing. It writes to the same handle as `wasi.io.stdout`, so text and byte writes appear in command order. **`:mode cli` only**, with the same console rule as `wasi.io.stdin-bytes` |
| `wasi.http.response` | `int string -> Command` | `(import wasi.http (capability serve PORT))` | Return HTTP response (status, body) |
| `wasi.http.post` | `string string -> Command` | `(import wasi.http (capability post URL))` | Constructs a POST of `body` to `url`: `(wasi.http.post url body)`, the **URL first**. Both parameters are `string`, so a reversed call type-checks. **No network runtime in the Haskell backend**: the body is discarded and the command publishes `RErr`. See the note below this table |
| `wasi.http.get` | `string string -> Command` | `(import wasi.http (capability get URL))` | Fetch `url` and write the response body to `dest` as **bytes**, never decoded: `(wasi.http.get url dest)`, the **URL first**. Delivers `RNone` on a 2xx with the **complete** body renamed onto `dest`, and `RErr` otherwise, naming the status (`wasi.http.get: HTTP 404`) or the transport failure, with `dest` **unchanged**: the body streams into a temporary in `dest`'s directory and is renamed only when it arrived whole under a 2xx, so a truncated transfer never becomes a file for `wasi.fs.sha256` to pin. Redirects are followed, bounded at 10; the whole transfer has a **60-second budget**; the server certificate is validated against the host's store, with no insecure mode. `dest`'s parent directory is not created. A **literal** `url` not beginning `http://` or `https://` is a type error (`http-url-malformed`), which catches a reversed call and a leading method word; a computed one answers `RErr` before any request. **Realized in the generated program with `http-client` and `http-client-tls`, and paid only by a program that calls it**: the body, its imports and four `package.yaml` entries are emitted for that program alone, so every other generated project is unchanged. Effect labels `net.http` and `fs.write`; the trust report's `harness_assumptions` carries an entry for any module that calls it |
| `wasi.fs.read` | `string -> Command` | `(import wasi.fs (capability read PATH))` | Read file at path |
| `wasi.fs.write` | `string string -> Command` | `(import wasi.fs (capability write PATH))` | Write content to file at path: `(wasi.fs.write path contents)`, the **path first**. A reversed call type-checks and treats the contents as the filename |
| `wasi.fs.read-bytes` | `string -> Command` | `(import wasi.fs (capability read PATH))` | Read the file's **bytes** as `RBytes`, never decoded, so a file that is not UTF-8 reads whole (`wasi.fs.read` delivers `RErr` for it). An empty file delivers `RBytes` of length 0, not `RNone`. A directory, a missing path or any other IO failure delivers `RErr`. The whole file is read into memory |
| `wasi.fs.write-bytes` | `string bytes -> Command` | `(import wasi.fs (capability write PATH))` | Write the bytes to the file, never encoded, overwriting it: `(wasi.fs.write-bytes path data)`, the **path first**. The two parameter types differ, so a reversed call is a type error. Delivers `RNone`, or `RErr` on IO failure |
| `wasi.fs.delete` | `string -> Command` | `(import wasi.fs (capability delete PATH))` | Delete file at path (**sensitive**; see the note below). Idempotent on a missing path. A path naming a **directory** delivers `RErr` naming `wasi.fs.rmdir` |
| `wasi.fs.rmdir` | `string -> Command` | `(import wasi.fs (capability delete PATH))` | Remove an **empty** directory at path (**sensitive**). Idempotent on a missing path. `RErr` when the directory is not empty, and `RErr` when the path is a file. **Recursive removal is deliberately absent**: there is no runtime capability check (§7), so a recursive delete would run under a root that is declared and unenforced |
| `wasi.fs.list` | `string -> Command` | `(import wasi.fs (capability read PATH))` | List directory entries at path, sorted |
| `wasi.fs.list-kinds` | `string -> Command` | `(import wasi.fs (capability read PATH))` | List directory entries at path, sorted by name, each as a one-letter **kind**, one space and the name: `f` a regular file, `d` a directory, `l` a symlink, decided **without following it** (so a dangling link is `l`), and `o` anything else (FIFO, socket, device). The prefix is always two characters, so `(string-slice e 2 (string-length e))` is the name, also when it holds a space or a newline. An empty directory delivers `RList` with zero entries; a missing path or a file delivers `RErr`, as `wasi.fs.list` does. **The generated project depends on `unix` only when the program calls it** |
| `wasi.fs.mkdir` | `string -> Command` | `(import wasi.fs (capability write PATH))` | Create directory at path, with parents; idempotent |
| `wasi.fs.sha256` | `string -> Command` | `(import wasi.fs (capability read PATH))` | SHA-256 of the file's **bytes**, as lowercase hex |
| `wasi.fs.copy` | `string string -> Command` | `(import wasi.fs (capability read-write PATH))` | Copy a file's **bytes** from source to destination, overwriting; never decodes. `(wasi.fs.copy src dst)` puts the **source first**; a reversed call type-checks and overwrites the source instead |
| `wasi.fs.stat` | `string -> Command` | `(import wasi.fs (capability read PATH))` | The file's **age in seconds** as `RCode`, measured from its modification time to now. A **negative** computed age delivers `RErr` and is **not clamped to zero**: a future modification time means clock skew, a tampered timestamp or an unpacked archive, and reporting zero would claim maximal freshness to a liveness check. A **missing** path delivers `RErr`. **`:deterministic true` on this import is a type error** (§7). Its `RCode` arm carries a declared fact; see **Declared facts** below |
| `wasi.fs.size` | `string -> Command` | `(import wasi.fs (capability read PATH))` | The **size in bytes** of the regular file at the path, as `RCode`. Follows a symlink. A missing path, a dangling link, an unreachable path, or a directory, FIFO, socket or device delivers `RErr`. It never opens the file, so a FIFO cannot block it, and it needs search permission on the parent directory only: a file at mode 000 has a size. Effect `fs.read`; a program that calls it adds `unix` to its generated `package.yaml`, as `wasi.fs.list-kinds` does. Its `RCode` arm carries a declared fact; see **Declared facts** below |
| `wasi.fs.exists` | `string -> Command` | `(import wasi.fs (capability read PATH))` | A four-way presence answer as `RText`: `"absent"`, `"file"`, `"dir"` or `"symlink"`. Shares one probe with `wasi.fs.stat`, so the same call decides presence and age. A path that exists but **cannot be reached** delivers `RErr` rather than `"absent"`, so undecidable and absent stay distinguishable. A **dangling** symlink delivers `"absent"`, the probe following the link. A FIFO, a socket or a device answers `"file"`; `wasi.fs.list-kinds` distinguishes them |
| `wasi.env.get` | `string -> Command` | `(import wasi.env (capability read NAME))` | Read one environment variable. Delivers the value as `RText`, and an **unset** variable as `RErr`. A variable that is set and **empty** delivers `RText ""`, so empty and unset stay distinguishable. **`:deterministic true` on this import is a type error** (§7). A **literal** name that is empty or contains `=` is a type error; a computed one is not, and such a name delivers `RErr` indistinguishably from unset |
| `wasi.clock.monotonic` | `Command` | `(import wasi.clock (capability read))` | Monotonic nanoseconds. **Nullary: a value, not a call** |
| `wasi.proc.args` | `Command` | `(import wasi.proc (capability exec NAME))` | This process's argument vector, `argv[0]` excluded. **Nullary: a value, not a call** |
| `wasi.proc.run` | `string list[string] string string string int string -> Command` | `(import wasi.proc (capability exec NAME))` | Run executable with argv in a working directory, stdout/stderr redirected to paths, timeout in seconds, stdin read from a path: `(wasi.proc.run exe argv cwd stdout-path stderr-path timeout-secs stdin-path)`. The three trailing `string` parameters before the `int` are **working directory, stdout path, stderr path** in that order, and any permutation of them type-checks. **The stdin path sits AFTER the `int` deliberately**: `stdin-path` and `stdout-path` differ by one character and name opposite directions, so the `int` at position 6 makes that transposition a type error rather than a silent swap. **`"/dev/null"` means no input.** **Equal stdout and stderr path strings mean MERGE**, the counterpart to a shell's `2>&1`: one handle carries both streams. The test is **string equality, not path identity**, so `"log"` and `"./log"` do not merge. **No equality rule constrains the stdin path.** The three handles open in the order **stdout, stderr, stdin**, and that order is normative because it is observable: `WriteMode` truncates, so a caller naming one real file as both an output path and the stdin path gives the child an **empty** file, exactly as a shell's `cmd < f > f` does. **The interleaving is not specified**: it is the order the child flushes, not the order it writes, so a child that buffers one stream and not the other can emit them out of write order. **The child's stdin is never the caller's**: `std_in` is bound to the named path, so a child that reads stdin cannot consume the parent's own input. A timeout longer than about 292,000 years (`2⁶³ − 1` microseconds) acts as that bound. |
| `wasi.proc.exec` | `string list[string] ProcSpec -> Command` | `(import wasi.proc (capability exec NAME))` | Run executable with argv as the `ProcSpec` describes (the table below): `(wasi.proc.exec exe argv spec)`. Delivers the child's exit status as `RCode`, and `RErr` for a timeout, a missing executable, an IO failure, or a computed `proc-env` name or `proc-spec` timeout that cannot apply, which is reported **before the child starts**. **Prefer it to `wasi.proc.run` in new code**: each redirection is set by name, so a swap is not a silent permutation, and merging stderr into stdout is an operation rather than a string-equality rule. **A relative redirection path resolves against the calling program's working directory, not `proc-cwd`**: the program opens the three files before the child starts, as `wasi.proc.run` does. Pass an absolute path to put a file beside the child. A timeout longer than about 292,000 years (`2⁶³ − 1` microseconds) acts as that bound. |
| `seq-commands` | `Command Command -> Command` | _(none, built-in)_ | Execute two commands in order: `(seq-commands first second)` runs `first`, then `second`. Both parameters are `Command`, so a reversed call type-checks and silently inverts the order |

**Process specifications.** A `ProcSpec` (§3.2) says how `wasi.proc.exec` runs one child. Each builder is pure and answers a new value, and all seven are `def-shell`-only.

| Builder | Signature | Meaning |
|---------|-----------|---------|
| `proc-spec` | `int -> ProcSpec` | A specification with this timeout in seconds, which is required. Defaults: working directory `"."`, stdin `/dev/null`, stdout and stderr discarded, environment inherited |
| `proc-cwd` | `ProcSpec string -> ProcSpec` | Set the child's working directory |
| `proc-stdin` | `ProcSpec string -> ProcSpec` | Read the child's stdin from a path |
| `proc-stdout` | `ProcSpec string -> ProcSpec` | Write the child's stdout to a path |
| `proc-stderr` | `ProcSpec string -> ProcSpec` | Write the child's stderr to a path |
| `proc-stderr-to-stdout` | `ProcSpec -> ProcSpec` | Merge stderr into stdout's destination, the counterpart to a shell's `2>&1` |
| `proc-env` | `ProcSpec string string -> ProcSpec` | `(proc-env spec name value)`: set one variable for the child, **added to the inherited environment** |

```lisp
(wasi.proc.exec "make" ["test"]
  (proc-env (proc-stdout (proc-spec 120) "/tmp/out.log") "LC_ALL" "C"))
```

> **The environment is added to, never replaced.** The child inherits the program's environment, `PATH` included, and each `proc-env` adds or overrides one name in it. It applies to that child only: nothing changes the program's own environment, which is the boundary `wasi.env.get` keeps (§13.9 above). Two `proc-env` calls with one name keep the later value.
>
> **A setter called twice keeps the last value.** That covers the merge: `proc-stderr` after `proc-stderr-to-stdout` cancels it, and the reverse order merges again. `proc-stdout` and `proc-stderr` naming **one string** do **not** merge: the file is opened twice, as a shell's `>f 2>f` opens it, so use `proc-stderr-to-stdout` to merge.
>
> **A literal that cannot apply is a `check` error.** A literal `proc-env` name that is empty or contains `=` is `proc-env-name-malformed`, the rule `wasi.env.get` applies, and a literal `proc-spec` timeout below 1 is `proc-timeout-invalid`:
>
> ```
> error: a literal proc-env variable name cannot contain "=" (got "A=B"). wasi.proc.exec would answer RErr for this specification on every run.
>   suggestion: Pass the name and the value separately: (proc-env spec "LC_ALL" "C").
> error: a proc-spec timeout must be at least 1 second (got 0).
>   suggestion: Pass a positive number of seconds, e.g. (proc-spec 60).
> ```
>
> A computed name or timeout is not seen by `check`; `wasi.proc.exec` delivers `RErr` for it before the child starts. The name and the value are both `string`, so a swapped pair type-checks unless the name position holds `=` or nothing. `wasi.proc.run` is unchanged, and the authority of the two is the same: one namespace, one capability clause, and no runtime capability check (§7).

**Declared facts.** The compiler declares one property per `(constructor, Response arm)` that the
generated runtime is known to establish, and a program receives it only through the control-tag
rule of §9.7. Every fact rides the `codegen_semantics_version` stamp, and the
**category says what the fact rests on**.

| Constructor | Arm | Fact | Category |
|-------------|-----|------|----------|
| `wasi.http.response` | `RCode` | `{v : int | v >= 100}` | program-determined (argument 0) |
| `wasi.fs.stat` | `RCode` | `{v : int | v >= 0}` | codegen-determined |
| `wasi.fs.size` | `RCode` | `{v : int | v >= 0}` | codegen-determined |

**The two categories are not equally strong, and the trust report distinguishes them.** A
**program-determined** fact is *proved*: the value is the program's own argument, and the compiler
discharges the premise at the issuing site (a literal folds at `check`; a scalar parameter yields
one `call-pre:<builtin>` constraint). A **codegen-determined** fact is *assumed*: the value is not
the program's, no premise exists to prove, and the fact holds only because the generated code cannot
publish a violating value. `wasi.fs.stat`'s age satisfies `v >= 0` because a negative age is
delivered as `RErr` and never reaches the `RCode` arm — not because it was clamped.

A codegen-determined fact is therefore an **axiom about a sealed builtin**, the same class as
`bytes-set`'s length-preservation fact, and it enlarges the trusted set. The trust report says so
in the row itself rather than leaving the two indistinguishable:

```
≈ assumes Probed ⇒ wasi.fs.stat/RCode {v : int | (>= v 0)} [codegen-determined; premise: codegen:wasi.fs.stat] (ASSUMED, not proved: it rides codegen_semantics_version)
```

`wasi.proc.run` declares no fact: its `RCode` is the child's exit status, which the operating system
determines.

> **What a `Command` returns.** A `Command` value is not the result of an effect; it is a request to
> perform one. `(string-length (wasi.fs.read p))` is a type error, because `wasi.fs.read` evaluates to
> a `Command`, not to the file's contents. The result arrives on the **response channel** instead: the
> harness performs the command and hands what it produced to the next `:step` as a `Response`
> (§9.7). A console program can therefore read a file and branch on its contents, with no function
> performing IO. `wasi.fs.read` delivers contents as `RText` and an IO failure as `RErr`;
> `wasi.fs.list` delivers entries as `RList`, an empty directory as `RList` with zero entries, and a
> missing directory as `RErr`. The `cli` harness delivers responses the same way.

> **The text commands are pinned to UTF-8**, not to the ambient locale, so the byte image of a read
> or a write is a property of the program rather than of the environment that launched it.
> `wasi.fs.read` of a file that is not valid UTF-8 delivers `RErr`, and `wasi.fs.write` encodes as
> UTF-8 regardless of `LANG`. Bytes that are not text do not belong on this channel: `wasi.fs.sha256`
> hashes them and `wasi.fs.copy` moves them, neither decoding on the way through.
>
> **The same pin covers the program's own standard handles.** A generated program sets its locale to
> UTF-8 and pins its standard handles before its first read or write, so `wasi.io.stdout` and
> `wasi.io.stderr` write UTF-8 under any `LANG` rather than failing to encode a non-ASCII string
> under a POSIX one. The property is the same one the filesystem commands state: what a program puts
> on a channel is a fact about the program, not about the shell that launched it.
>
> **`wasi.fs.rmdir` delivers `RNone` and removes only an EMPTY directory**, with `RErr` for a
> non-empty one and `RErr` for a path that names a file. It is idempotent on a missing path, which
> matches `wasi.fs.delete` rather than introducing a second convention. The pair is deliberately
> split by kind: **`wasi.fs.delete` on a directory delivers `RErr`** naming `wasi.fs.rmdir`.
> Answering `RNone` there would be the collapse this section keeps warning
> about, one arm carrying both "done" and "nothing happened", and a caller could not tell a real
> deletion from a silent no-op.
>
> **`wasi.fs.stat` delivers an age in seconds as `RCode`, and a negative age as `RErr`.** The
> clamp an earlier design specified was withdrawn: clamping a negative age to zero reports
> *maximal freshness*, so the one input that should make a liveness check abstain would become its
> strongest evidence of progress. That is the same collapse this section warns about elsewhere, one
> answer carrying both "fresh" and "the clock is wrong". **`wasi.fs.exists` delivers a kind as
> `RText`** and shares `wasi.fs.stat`'s probe. Its kind is `RText` rather than `RCode` because
> `RCode` already carries exit statuses, monotonic nanoseconds and now ages, and a kind enum there
> would make `RCode 0` mean exit success, zero nanoseconds, age zero **and** path absent.
>
> **`wasi.fs.exists` answers about a path the program cannot enumerate, and the spec discloses that
> rather than asserting a subset relation.** Under a parent directory at mode 0111 (search, no read)
> the probe succeeds while `wasi.fs.list` on that same parent delivers `RErr`. So the probe is *not*
> bounded by what listing grants. The authority it exercises is bounded by the operating system,
> which the declared capability clause does not constrain — true of every `wasi.fs` name, because no
> capability code runs (§7). Capsicum and WASI preview 1 resolve a path beneath a
> pre-opened directory descriptor so a name outside the grant cannot be written; LLMLL takes an
> absolute string, and that is a scope boundary this version has chosen.
>
> `wasi.fs.mkdir` delivers `RNone`, `wasi.fs.sha256` a lowercase hex digest as `RText`,
> `wasi.clock.monotonic` nanoseconds as `RCode`, and `wasi.proc.run` the child's exit status as
> `RCode` — with a budget overrun, a missing executable, or any IO failure arriving as `RErr`.
> `wasi.http.get` delivers `RNone` for a 2xx whose complete body now sits at `dest`, and `RErr` for
> everything else, the payload never touching the response channel: like `wasi.fs.copy`, it moves
> bytes through the filesystem, which is why it needs no arm of its own.
> `wasi.proc.args` delivers the argument vector as `RList`, and an invocation with **no** arguments
> as `RList` with zero entries rather than as `RNone`: `RNone` is what the response slot holds when
> nothing published, so collapsing the two would make "invoked with no arguments" indistinguishable
> from "no command published anything".
>
> **`wasi.env.get` delivers a set variable's value as `RText` and an unset one as `RErr`, and the
> choice of `RErr` is the same distinction argued one paragraph above.** A variable can be set and
> empty, so `RText ""` means "set, and empty" while `RErr` means "not set". A builtin answering the
> empty string for absence would make the two indistinguishable: a caller would read a missing
> value as a present empty one while the program still type-checks and verifies. **The conflation that remains is on the name side, not the value side.** An unset
> name, a name containing `=`, and the empty name all answer `RErr`, so a *computed* name that
> cannot name a variable is indistinguishable from one that is merely unset. A **literal** empty
> name, and a **literal** name containing `=`, are type errors for exactly that reason; the rule
> reaches what a literal can express and no further.
>
> **`wasi.proc.args` reads argv through the response channel, not through an entry-point parameter.**
> A program that wants its arguments issues it as `:init`'s command and receives the vector as the
> first `:step`'s `Response` (§9.7). `:init`'s arity does not move to carry it. `argv[0]` is
> excluded, so `console` and `cli` agree on what "the arguments" means. It shares the `wasi.proc`
> namespace with `wasi.proc.run`, and the capability check matches the namespace rather than the
> verb (§7), so one `(import wasi.proc ...)` clause grants both.
>
> **`wasi.proc.run` takes an executable and an argument vector, never a shell string**, so no
> metacharacter in argv is interpreted. Its `capability exec` clause makes the set of programs a
> module can invoke readable from the module header. Like every other capability clause it is **not
> enforced** (§7), and even once enforced it would bound *which program runs*, never what that
> program is told to do: where the named program interprets its arguments as instructions, the
> authority delivered through argv is unbounded. `wasi.clock.monotonic` reads a clock whose epoch is
> unspecified, so only differences of two readings taken in the same process are meaningful; a
> reading persisted to a file and read back returns as a string, and nothing in the type system can
> observe the round trip.
>
> Two limits that remain. `wasi.http.post` has **no network runtime in the Haskell backend**: it
> writes a diagnostic to stderr, performs no request, and `llmll build` warns at codegen when a
> program calls it. And the "sensitive command triggers human review"
> behavior on `wasi.fs.delete` is **not implemented**; there is no guarded mode (§9.4). Both are
> tracked in [`docs/compiler-team-roadmap.md`](docs/compiler-team-roadmap.md).

**Example: Using multiple commands**

```lisp
(module game
  (import wasi.io (capability stdout :deterministic false))

  (def-shell initialize-game [word: Word]
    (pre (> (string-length word) 0))
    (let [[initial-state (make-state word (list-empty) 0 6)]]
      (pair initial-state (wasi.io.stdout "Game initialized.\n")))))
```

### 13.10 Clause-Scoped Bindings

The identifier `result` is a **reserved pseudo-binding** available only inside `post` clauses. It is automatically bound to the return value produced by the function body, after the body has been evaluated and before the postcondition is checked.

| Identifier | Scope | Value |
|------------|-------|-------|
| `result` | Inside `post` only | The return value of the function body |

```lisp
(def-shell add [x: int y: int]
  (post (= result (+ x y)))  ;; result = x + y, as returned by the body
  (+ x y))
```

`result` cannot appear in:
- `pre` clauses (the body has not run yet)
- `let` bindings (not a valid expression outside `post`)
- Parameter lists (reserved keyword — compile error)

### 13.11a Building Services (FAQ)

When building practical services (CLIs, file tools) in LLMLL, here are solutions to common patterns. A Tier 1 Hackage entry (§7) is a pure function; every effect goes through a `wasi.*` builtin.

1. **HTTP Requests (Input):**
   LLMLL has no HTTP server. `def-main` runs in `console` or `cli` mode (§9.5), and no Tier 1 package serves or parses requests: `haskell.warp` is `ffi-unknown-package`. To fetch a URL, use `wasi.http.get` (§13.9).

2. **CLI Arguments:**
   `wasi.proc.args` (§13.9) delivers the argument vector as an `RList list[string]` response. Parse it with the string builtins (§13.6), for example `string-split`. No Tier 1 package parses options: `haskell.optparse-applicative` is `ffi-unknown-package`.

3. **JSON Parsing & Serialization:**
   Use the native `Json` operations (§13.13). `haskell.aeson` is an accepted package but reaches nothing: its exports use `Value` and lazy `ByteString`, which have no LLMLL type (`FFI-OPAQUE-1`), and a user type such as `TodoList` is `ffi-type-unsupported` at the boundary.

4. **Atomic File Writes:**
   The built-in `wasi.fs.write` does not guarantee atomicity, and Tier 1 cannot help: an entry may not return `Command` (`ffi-effect-refused`), and `haskell.unix` is `ffi-unknown-package`.

5. **Path Manipulation:**
   Use Tier 1 `haskell.filepath`:
   ```lisp
   (import haskell.filepath (interface [
     [take-extension    (fn [p: string] -> string)]
     [replace-extension (fn [p: string e: string] -> string)]
   ]))

   (def-shell retarget [p: string] -> string
     (if (= (take-extension p) ".txt") (replace-extension p "md") p))
   ```
   This binds `System.FilePath.takeExtension` and `replaceExtension`. `(retarget "notes/a.txt")` is `"notes/a.md"`.

6. **Text Operations:**
   Use Tier 1 `haskell.text` with the boundary type `hs-text` (§7):
   ```lisp
   (import haskell.text (interface [
     [to-upper (fn [s: hs-text] -> hs-text)]
     [strip    (fn [s: hs-text] -> hs-text)]
   ]))

   (def-shell normalise [s: string] -> string (to-upper (strip s)))
   ```
   Callers pass and receive `string`. `(normalise "  héllo ")` is `"HÉLLO"`. `Data.Text.splitOn` and `Data.Text.replace` are partial on an empty delimiter or needle (§7).

### 13.11 Cryptographic Operations

Cryptographic builtins are **opaque primitives** — the compiler does not attempt to verify their correctness. Their results are classified as `asserted` in the trust report. Downstream contracts that depend on these builtins are capped at the `asserted` verification level.

| Function | Signature | RFC Reference | Notes |
|----------|-----------|---------------|-------|
| `hmac-sha1` | `bytes[20] bytes[20] → bytes[20]` | RFC 2104 (HMAC) | `(hmac-sha1 key message)`: the **key comes first**. Key and message are both `bytes[20]`, so a reversed call type-checks and returns a different MAC. Returns 20-byte MAC. |
| `sha1` | `bytes[20] → bytes[20]` | FIPS 180-4 (SHA-1) | Input is `bytes[20]`, output is 20-byte hash. **Lowers to the preamble's `sha1_hash` binding, not to `sha1`**: the two names differ. The declared input is narrower than FIPS 180-4, which admits any length. |

> [!IMPORTANT]
> **Implementation note:** The preamble SHA-1 implementation in `CodegenHs.hs` is a **simplified stub** (polynomial hash, not a faithful SHA-1). The trust report correctly classifies all functions depending on these builtins as `asserted`. For production use, replace the preamble with a real Haskell crypto library (`crypton` or `cryptohash-sha1`). The `sha1_hash` binding in `CodegenHs.hs`'s runtime preamble carries a comment marking this. (`cryptohash-sha256` is already a dependency of every generated project, added for `wasi.fs.sha256`, so the sibling `cryptohash-sha1` costs no resolver movement.)

> [!NOTE]
> **Extensible namespace.** `§13.11` remains extensible for primitives whose inputs carry a
> statically known length: an opaque primitive with concrete `bytes[N]` types, backed by a real
> Haskell crypto library in the preamble. The byte type of any length, `bytes` (§3.2), exists, and no
> hash function over it is proposed.
>
> **`sha256` was expected here and landed elsewhere.** It ships as `wasi.fs.sha256` in §13.9, a
> `Command` over a *path* rather than a pure function over `bytes[N]`, because `bytes[N]` requires a
> literal type-level length and a file's length is not statically known. Hashing therefore happens
> inside the sealed builtin, on the file's bytes. The distinction is not cosmetic: composing
> `wasi.fs.read` with a pure hash would hash locale-decoded **text**, and a file that is not valid
> UTF-8 does not survive that read at all.
>
> **The two sections differ in what they deliver.** `wasi.fs.sha256` is backed by
> `cryptohash-sha256` and is a real SHA-256, pinned by a known-answer test against the FIPS 180-4
> vector. `sha1` and `hmac-sha1` in this section are **stubs** and remain so: the preamble body is a
> polynomial rolling hash with no preimage or collision resistance, and `hmac-sha1` is built entirely
> from it. Neither is fit for any security purpose.

> [!IMPORTANT]
> **Stub backends, and what the trust report actually records.** Distribution builds intended for production use **must** replace the preamble `sha1` / `hmac-sha1` stub in `CodegenHs.hs` with a verified crypto backend (`crypton` or `cryptohash-sha1`). The evidence model records this through the ordinary `asserted` tier and through nothing else: every function whose trust closure reaches `sha1` or `hmac-sha1` is capped at `asserted` (the chain tier per §4.4.1), and that cap is real and emitted. **No separate stub-backend channel, field, or tier exists**; in particular, the trust report has no `asserted-with-stub-backend` annotation. One consequence is worth stating plainly: the report does not distinguish "asserted because the algorithm is opaque" from "asserted over a known-incorrect runtime implementation", so a consumer needing that distinction must read this section rather than the report. The symbols `sha1` and `hmac-sha1` keep their RFC 2104 / FIPS 180-4 contract names, and are not renamed to `sha1_stub`, because the contract is the standards specification; the stub status is an implementation defect.

**Usage in TOTP benchmark:**

```lisp
(def-shell hmac-sha1-wrap [key: bytes[20] message: bytes[20]]
  (hmac-sha1 key message))

(weakness-ok hmac-sha1-wrap "Cryptographic hash correctness is outside QF-LIA; asserted per RFC 2104")
```

`:source` (§4.6) is grammatically a suffix on a `(pre ...)`/`(post ...)` clause — it cannot appear bare in a body. `hmac-sha1-wrap` has no `pre`/`post` predicate to attach it to (it's unconditionally trusted via `weakness-ok`, not a contract), so RFC provenance here lives in the `weakness-ok` reason string instead — matching the real fixture, [`examples/totp_rfc6238/totp_filled.ast.json`](examples/totp_rfc6238/totp_filled.ast.json).

The `weakness-ok` declaration acknowledges that the wrapper has no meaningful contract — its correctness rests entirely on the axiomatically assumed `hmac-sha1` builtin.

### 13.12 Bytes and Map Operations

Operations over the compound types `bytes[n]`, `bytes` and `map[k,v]` (§3.2). A `bytes[n]` length outside `0..9223372036854775807` is the parse-phase error `bytes-length-range` (§3.2). Reads carry **PROVE-polarity preconditions** — the caller owes the obligation (there is no `Result`-wrapped read form). Both families **discharge statically** in the array class of `Σ_auto` (§5.3.3): bytes index-in-bounds and value-range, and map **key-presence**, are solver-checked call-site obligations — an out-of-bounds read, a read without a presence proof, or a dropped update in a verified function is *refuted*, not merely asserted. Map discharge covers `map[{int,string},{int,bool,string}]` (the admitted key sorts are `{int, string}`; int, bool via the int-0/1 bridge, and **string** values (literals AND string params) via a genuine `Str` value-array sort are the reflected value classes), including read-modify-write bodies, cross-module assume-guarantee, and map-returning callee results — for string-valued maps too; string `map-empty` construction and string keys are supported; the residue that falls back whole is non-{int,string} key sorts and direct reads on `(map-empty)`. All preconditions are additionally runtime-asserted in generated code regardless of static discharge. Under `llmll test`, a `check` sample that violates one of these preconditions (bytes index-in-bounds and value range, `bytes-make`, `bytes-tabulate` and `bytes-slice` ranges, map key-presence) is discarded rather than counted (§4.4.5).

| Function | Signature | Precondition | Notes |
|----------|-----------|--------------|-------|
| `bytes-length` | `bytes[n] → int`, `bytes → int` | — | Returns `n`, or the number of bytes. |
| `bytes-get` | `bytes[n] int → int`, `bytes int → int` | `0 ≤ i < (bytes-length b)` | The byte at index `i` (`0–255`). |
| `bytes-set` | `bytes[n] int int → bytes[n]`, `bytes int int → bytes` | `0 ≤ i < (bytes-length b)`, `0 ≤ v ≤ 255` | `(bytes-set b i v)` writes value `v` at index `i`: the **index comes first**. Functional update; length-preserving. Both trailing parameters are `int`, so a transposed call type-checks and is caught only by the runtime precondition, and only when the swapped values violate it. |
| `bytes-zero` | `→ bytes[n]` | — | All-zero buffer. Legal only as the whole body of a `def`/`def-shell` whose declared return is a literal `bytes[n]` — the return type determines `n`. **The same annotation gives the constructor its length in verification, not only at runtime:** the body VC assumes the axiom `bytesLen(result) = n` alongside the constant-zero array, so `(bytes-length result)` is derivable of a constructed buffer. Without it the length is not derivable at all, since the const array is a total function in the array theory and carries no length. `n` is read from the declared return and never from the `post`; a `post` declaring a different length is refuted, not believed. The axiom is a claim about a sealed builtin whose validity rides the `codegen_semantics_version` stamp, the same category as `bytes-set`'s length preservation, and it is not a solver discharge. |
| `bytes-make` | `int int → bytes` | `n ≥ 0`, `0 ≤ v ≤ 255` | `(bytes-make n v)`: `n` copies of byte `v`; the **length comes first**. A length above the platform `Int` maximum stops the program with `bytes-make: length N is too large to represent`. Partial in a body: a fresh term with the length lemma `bytesLen(result) = n` and no content fact (`BYTES-MAKE-ALIAS-1`). |
| `bytes-tabulate` | `int, generator, T1 … Tk → bytes` | T1, T2, T3 below | `(bytes-tabulate n gen a1 … ak)`: `n` bytes, where byte `i` is `(gen a1 … ak i)`, in O(n). Partial in a body: a fresh term with the length lemma `bytesLen(result) = n` and no content fact. |
| `bytes-slice` | `bytes int int → bytes` | `0 ≤ s ≤ e ≤ (bytes-length b)` | `(bytes-slice b s e)`: the half-open range `[s, e)`, in O(1). Unlike `string-slice` it does not clamp: an out-of-range offset is a failed precondition, not a short result. Length lemma `bytesLen(result) = e − s`; no content fact (`BYTES-SLICE-CONTENT-1`). |
| `bytes-concat` | `bytes bytes → bytes` | — | `a` followed by `b`. Length lemma `bytesLen(result) = bytesLen(a) + bytesLen(b)`. |
| `bytes-concat-many` | `list[bytes] → bytes` | — | All elements in order. Length lemma `bytesLen(result) ≥ 0`. |
| `bytes-from-list` | `list[int] → Result[bytes, int]` | — | `Success` when every element is in `0..255`; otherwise `Error i`, `i` the index of the first element outside it. A caller falls back (`Refused by: app:bytes-from-list`). |
| `bytes-to-list` | `bytes → list[int]` | — | Each byte as an `int`, in order. Length lemma `listLen(result) = bytesLen(b)`. |
| `bytes-widen` | `bytes[n] → bytes` | — | The same bytes, at the type of any length. The argument must be a `bytes[n]`; widening a `bytes` is a type error. Reflects as the identity, with no assumed post. Nothing converts back (`BYTES-NARROW-1`). |
| `bytes-from-string` | `string → bytes` | — | The UTF-8 encoding of the string, 1 to 4 bytes per code point. A code point in U+DC80..U+DCFF maps back to the single byte it stands for (how GHC decodes an undecodable byte in argv or a directory name), so a path from `wasi.proc.args` converts to its original bytes; any other lone surrogate encodes as U+FFFD. A string literal in source cannot hold a lone surrogate: such code points arrive only through argv or directory listings. Length lemma `strLen(s) ≤ bytesLen(result) ≤ 4 · strLen(s)`. |
| `bytes-to-string` | `bytes → Result[string, int]` | — | `Success` when the bytes are valid UTF-8, decoded strictly; otherwise `Error k`, `k` the offset of the first byte of the first invalid sequence. A caller falls back (`Refused by: app:bytes-to-string`). |
| `map-has` | `map[k,v] k → bool` | — | Key-presence test. |
| `map-get` | `map[k,v] k → v` | `(map-has m k)` | Read of a present key. |
| `map-put` | `map[k,v] k v → map[k,v]` | — | Functional update. |
| `map-empty` | `→ map[k,v]` | — | Empty map; type from context. |
| `map-keys` | `map[k,v] → list[k]` | — | The keys in **ascending key order** (§13.5 ordered types). The map comes first, as in `map-has`. Extensional: two maps that are `=` list alike, whatever order their keys were put in. |
| `map-entries` | `map[k,v] → list[(k, v)]` | — | The `(key, value)` pairs in ascending key order; `(map-entries m)` equals `(list-map (map-keys m) (fn [k] (pair k (map-get m k))))`. |

**`bytes-tabulate` (`BYTES-TABULATE-1`).** `gen` is the bare or module-qualified name of a top-level `def` with a `post`, whose last parameter is the index. A lambda, a parameter or local binder, a `def-shell` and a `def` without a `post` are the `check` error `tabulate-gen-not-named`. `n` and `a1 … ak` are evaluated once, in order, before the first index, even when `n` is 0. A verified caller owes three obligations, with `ι` a fresh index and `v` a fresh value: **T1** `n ≥ 0`; **T2** `0 ≤ ι < n ⟹ pre_gen(a, ι)`; **T3** `0 ≤ ι < n ∧ pre_gen(a, ι) ∧ post_gen(a, ι, v) ⟹ 0 ≤ v ≤ 255`. A failed one is refuted, and its message names it. If the generator's `pre` or `post` cannot be translated, the whole caller falls back. The built program also stops on a negative length, on a length above the platform `Int` maximum, and on a generator value outside `0..255`. The per-index statement is the generator's own `post`; the caller learns the length only, so a `post` that reads the content of the result falls back with `abstraction:app:bytes-tabulate`. An extra argument at a map type (a variable or a pure `map-put`/`map-empty` term) passes as its component pair, and T2 is instantiated with it (`TABULATE-MAP-ARG-1`).

**The generator is a callee.** Passing it has the effect of a direct call on the effective level, `depends-on-refuted`, the record key, strict-core admission and the termination graph; the trust report lists it under `dependencies`. A body-faithful caller over a generator that is not body-faithful and `verified` falls back with the cause `tabulate-gen-unverified` and the construct `tabulate-gen:<gen>`, unless the caller is refuted, ill-defined or fails its measure, which stands. A tabulate edge emits no descent obligation, so a recursive group that one closes is never discharged by `decreases`: it stays termination-assumed, and strict core refuses it. Design record: [`docs/design/image-library-proposal.md`](docs/design/image-library-proposal.md) Part B.

**The sealed-builtin axiom set.** Fourteen operations reach the solver carrying an **assumed post** that no obligation discharges: `bytes-get`, `bytes-set`, `bytes-zero`, `bytes-make`, `bytes-tabulate`, `bytes-widen`, `bytes-slice`, `bytes-concat`, `bytes-concat-many`, `bytes-to-list`, `bytes-from-string` and `map-get` in this section, and `string-code-at` (`0 ≤ result ≤ 1114111`) and `string-from-code` (`strLen(result) = 1`) from §13.6. The posts of `bytes-get`, `bytes-set`, `bytes-zero` and `map-get` equate the operation's result to the theory term it reflects to; `bytes-set` and `bytes-zero` additionally carry a length lemma (`bytesLen(result) = bytesLen(b)` and `bytesLen(result) = n` respectively). `bytes-widen`'s is the identity on its argument, with no lemma. `bytes-make`, `bytes-tabulate`, `bytes-slice`, `bytes-concat`, `bytes-concat-many`, `bytes-to-list` and `bytes-from-string` carry a length lemma only (the table above), on a fresh term; an UNSAFE answer resting on one of their results falls back with `Refused by: abstraction:app:<name>`, exit 0 (§5.3.4). `bytes-from-list` and `bytes-to-string` are not in the set: a caller falls back with `Refused by: app:<name>`. **A content reflection is sound only for a term that cannot appear twice with different lengths.** The byte sort is an array with a separate `bytesLen` symbol, so the array does not determine the length. v0.40.0 reflected `bytes-make` as the constant array of `v`: two makes with one fill and different lengths became one term, `bytesLen` took two values, the hypotheses were inconsistent and any post was proved (`BYTES-MAKE-ALIAS-1`). `bytes-zero` keeps its constant-zero reflection because it is legal only as the whole body of a `-> bytes[n]` definition, so a constraint holds at most one; a caller sees each callee result as a fresh term with its declared length, not through the reflection. If that restriction is relaxed, `bytes-zero` needs the same change. These are **axioms about sealed builtins**. Each is valid because codegen emits the operation the term describes, so each rides the `codegen_semantics_version` stamp rather than a solver discharge. **The set is these fourteen and the container length lemmas below.** It was opened once, for length facts only (AoC batch B5); no other builtin contributes an assumed post, and adding one is a change to the trusted base rather than an implementation detail. The trust report splits each post into its `reflection`, `lemma` and `bound` conjuncts.

Six **ground-fact families** ride the same stamp and are disclosed beside them: `measure-nonneg` (`m(t) ≥ 0` for each occurring measure application), `byte-range` (`0 ≤ select(b,i) ≤ 255` for each bytes-rooted read), `bool-value-range` (`0 ≤ select(m$val,k) ≤ 1` for each bool-valued map read) and `bytes-set-length` (`bytesLen(store(b,i,v)) = bytesLen(b)` for each `bytes-length` of a `bytes-set` result in a `pre` or `post`, guarded by the store's precondition `0 ≤ i < bytesLen(b) ∧ 0 ≤ v ≤ 255`, so a clause whose store is out of bounds gets no length fact). The fourth is the clause-side form of `bytes-set`'s length axiom above, which a function body assumes after it proves the same precondition; both read one definition. The fifth, `product-facts`, is the fixed set of ground theorems of integer multiplication over the monomials of a constraint that holds a product (§5.3.3); each is true of unbounded `int`, so it would be false under a fixed-width codegen and rides `codegen_semantics_version`. The sixth, `string-concat-length`, is the clause-side form of `string-concat`'s length lemma: `strLen(llmllStrCat(a, b)) = strLen(a) + strLen(b)` for each binary `string-concat` in a `pre` or `post`. These are injected per occurring term rather than per operation, so the report names the families a function's constraints used rather than one row per fact.

**Container length lemmas (AoC batch B5).** The list and string builtins below carry a length lemma on a fresh result, with no content fact. `L` is `listLen`, `S` is `strLen`, `r` is the result, and `clamp(v) = min(max(v, 0), S(s))`. Each lemma is defined once (`LLMLL.ContainerLength`) and is checked exhaustively in a small scope against the `llmll test` evaluator and a built program. An **exact** lemma fixes the length as a function of the arguments; an UNSAFE answer that rests only on exact lemmas is a refutation. A **bound** does not, so an UNSAFE answer that rests on one falls back with `abstraction:app:<name>`, exit 0; a post that follows from the bound verifies.

| Builtin | Lemma | Kind |
|---|---|---|
| `list-empty`, `[]` | `L(r) = 0` | exact |
| `list-prepend x xs`, `list-append xs x` | `L(r) = L(xs) + 1` | exact |
| `list-reverse xs`, `list-sort xs`, `list-sort-by xs k`, `list-map xs f` | `L(r) = L(xs)` | exact |
| `range a b` | `L(r) = max(0, b − a)` | exact |
| `list-filter xs p` | `0 ≤ L(r) ≤ L(xs)` | bound |
| `list-tail xs` | `Success t`: `L(xs) ≥ 1 ∧ L(t) = L(xs) − 1`; `Error`: `L(xs) = 0` | exact as an arm pair |
| `list-head xs` | `Success`: `L(xs) ≥ 1`; `Error`: `L(xs) = 0` | exact as an arm pair |
| `list-nth xs i` | `Success`: `0 ≤ i < L(xs)`; `Error`: its negation | exact as an arm pair |
| `string-concat a b` | `S(r) = S(a) + S(b)`; also the reflection `r = llmllStrCat(a, b)` | exact |
| `string-slice s a e` | `S(r) = max(0, clamp(e) − clamp(a))` | exact |
| `string-char-at s i` | `S(r) = 1` if `0 ≤ i < S(s)`, else `0` | exact |
| `string-lower s`, `string-upper s` | `S(r) = S(s)` | exact |
| `string-trim s` | `0 ≤ S(r) ≤ S(s)` | bound |
| `int-to-string n` | `S(r) ≥ 1` | bound |

The arm pairs apply when the call is the direct scrutinee of a `Success`/`Error` `match` and its list argument is a variable: each arm assumes its own lemma under its own tag, so a recursion on the `Success` payload of `list-tail` discharges `(decreases (list-length xs))`. The payload's content is not reflected; the element payload of `list-head` and `list-nth` is admitted for a `list[int]`, `list[bool]` or `list[string]` parameter, or when unused. Under `unwrap-or` or bound by a `let` before the match, these builtins fall back. A binary `string-concat` is also admitted in a `pre` or `post`, as `llmllStrCat(a, b)`, an uninterpreted symbol: `(post (= result (string-concat a b)))` verifies, and a refutation that rests on concatenated content (swapped arguments, a unit, associativity) falls back with `abstraction:app:string-concat`. A string literal's length (`S(strlit) = n`) is exact; its content is not. A function argument of `list-map`, `list-filter` or `list-sort-by` is not translated, so the arm keeps its lemma only when every construct of the argument is total: a literal, a variable that does not name a builtin with a run-time `pre`, an application of a head that has none over total arguments, an `if`, a pair or a lambda over total parts, a `let` with irrefutable patterns, and a `match` whose arms cover every value syntactically (a catch-all, `Success` and `Error` with irrefutable payloads, or both bool literals). Anything else, a hole included, makes the function fall back with `Refused by: app:<name>, lambda`. `llmll verify --trust-report` names each lemma on the function whose verdict rests on it; a bound row's tag ends `; bound]`.

Every such axiom is **disclosed rather than silent**. `llmll verify --trust-report` names each one on the function whose body VC assumed it, under the category `codegen-determined`, beside the `assumed_facts` rows that disclose the control-tag facts of §9.7. A function also **inherits** the axiom set of every function it calls, transitively; an inherited row names the function the axiom originated at, so a caller's justification surface names the sealed builtins its evidence rests on even when its own body uses none. A callee whose `.verified.json` predates the disclosure reports as **unrecorded** rather than as axiom-free, because the absence of a record is not evidence that no axiom was assumed. §5.4's anti-laundering invariant governs whether a record's own fields cohere; this disclosure governs what the record's tier rests on. The two are complementary and neither subsumes the other.

**An index bug that depends on slice content falls back; index in a callee instead.** An index bug at a position computed from parameters and slice lengths is `refuted`: with `row = (bytes-slice b 0 w)`, `(bytes-get row w)` fails at `w` (`CALL-RESULT-MARK-1`, `ABSTRACTION-LEN-EXACT-1`). An UNSAFE answer still falls back, exit 0, when the failing goal or a branch guard on its path reads slice content, or a length computed from slice content (§5.3.4); a `let`-bound index read twice through a slice falls back too (`CONE-DEF-DIRECTION-1`). The run-time check still stops the program with a named error, so nothing unsound is reported, but the bug is not `refuted`. In those cases, slice in the caller and index in a callee that takes the slice as a `bytes` parameter with a length `pre`. In the callee the slice is a parameter, so an index bug there is `refuted`:

```lisp
(def-shell get2 [s: bytes] -> int
  (pre (>= (bytes-length s) 3))
  (post (>= result 0))
  (bytes-get s 2))                    ;; (bytes-get s 3) here is refuted
(def-shell use [b: bytes] -> int
  (pre (>= (bytes-length b) 8))
  (post (>= result 0))
  (get2 (bytes-slice b 0 3)))         ;; the caller proves get2's pre from the slice's length lemma
```

[`examples/y4m/ybuf.llmll`](examples/y4m/ybuf.llmll) is a worked module of this pattern over a whole file buffer: every index is a parameter or a linear term over parameters, and all five defs verify. A wrong length post on a returned slice is `refuted`: the body's `result = e` equation is a definition, and an alias of an exact-length result carries its length (`ABSTRACTION-RESULT-LEN-1`). It still falls back when the result is an `if` term, when the slice bound is a product whose length lemma `MUL-VAR-1` rewrites, or through a `let` copy (`ABSTRACTION-RESULT-LEN-1 residue (1)`).

**Map keys are `{int, string}`** — a map operation at any other key type is a typechecker diagnostic on the *operation*; the `map[k,v]` type former itself is unrestricted.

### 13.13 JSON Operations

Operations over the sealed opaque type `Json` (§3.2). All eighteen are **`def-shell`-only**: a `def` body calling one is rejected with `core-excluded-builtin` (§4.1). Every partial operation returns `Result`, because a JSON value's shape is not statically expressible and there is no `match` form to discriminate it.

| Function | Signature | Notes |
|----------|-----------|-------|
| `json-parse` | `string → Result[Json,string]` | RFC 8259. Rejects duplicate member names and nesting deeper than 512. |
| `json-serialize` | `Json → string` | Deterministic; one-space indent; members in stored order. |
| `json-get` | `Json string → Result[Json,string]` | Member by name; `err` if absent or the receiver is not an object. |
| `json-get-string` | `Json string → Result[string,string]` | `err` unless the member is a string. |
| `json-get-int` | `Json string → Result[int,string]` | `err` unless the member is an **integer lexeme**. |
| `json-get-bool` | `Json string → Result[bool,string]` | `err` unless the member is a bool. |
| `json-get-number` | `Json string → Result[string,string]` | The member's **source lexeme**, unparsed. |
| `json-array` | `Json → Result[list[Json],string]` | The bridge to `list[t]`, for iteration. |
| `json-as-string` | `Json → Result[string,string]` | `err` unless the value **is** a string. Takes no key. |
| `json-as-int` | `Json → Result[int,string]` | `err` unless the value is an **integer lexeme**. |
| `json-as-bool` | `Json → Result[bool,string]` | `err` unless the value is a bool. |
| `json-as-number` | `Json → Result[string,string]` | The value's **source lexeme**, unparsed. |
| `json-object` | `Json` | The empty object. A **value**, not a call. |
| `json-set` | `Json string Json → Result[Json,string]` | `(json-set obj name value)`: the **receiver comes first** and the new value last. Functional update: replace in place, append when absent. Both `Json` positions share a type, so a transposed call type-checks. |
| `json-of-string` | `string → Json` | |
| `json-of-int` | `int → Json` | |
| `json-of-bool` | `bool → Json` | |
| `json-of-list` | `list[Json] → Json` | |

**Numbers are stored as source lexemes.** `json-parse` keeps a number's original text and `json-serialize` emits it unchanged, so a parsed number survives a round trip byte for byte and a large integer keeps full precision. `json-get-int` is therefore strict: `1.0` denotes an integral value but is not an integer lexeme, and returns `err`. There is no float projection; `json-get-number` returns the lexeme and the program decides what to do with it. Comparing that lexeme against a string literal is also what keeps such a check inside `Σ_auto`, where a float comparison would not be (§5.3.5).

**The `json-as-*` family is the `json-get-*` family minus the key**, and reads a `Json` value directly rather than a member of one. It exists for the element of a `json-array`, which is a scalar with no name to look it up by: `(json-get-string x "")` on such an element is `err`, because `json-get` on a non-object is `err`. Together with `json-array` the five projections are disjoint except on integers: an integer lexeme satisfies both `json-as-int` and `json-as-number`. An object or `null` satisfies none of them. None coerces: `(json-as-string v)` on the number `7` is `err`, not `ok "7"`. `json-as-int` is strict on `1.0` on the same ground as `json-get-int`.

**Duplicate member names are rejected**, compared after unescaping, per RFC 7493 §2.3. RFC 8259 §4 leaves the behaviour to the implementation; rejecting is what makes `json-set` replace-in-place total, so `(json-get (json-set v k x) k)` is `(ok x)` unconditionally.

**Verification.** `Json` lowers to an opaque carrier sort, exactly as `list[t]` does. No `json-*` name is reflected into the solver, so a body mentioning one takes the fallback routing of §5.3.3 and reaches `contract-checked` rather than a body-faithful VC. That is why the family is `def-shell`-only: the restriction makes the fallback explicit at `check` time instead of silent at emission. The accessors' *results* (`int`, `bool`, `string`) re-enter `Σ_auto` normally, which is the intended shape — extract scalars in a `def-shell`, then decide in a `def`.

**Trust tier.** The parser and serializer are sealed builtins backed by Haskell in the codegen preamble; their correctness is `asserted` (the §13.11 precedent). Unlike the §13.11 stubs they carry an oracle: the repository's build gate, at its execution stage, runs a round trip and a ten-case adversarial parse battery against hand-computed answers.

---
