# DRIFT-CT-2, doc-claim drift gate

Guards against **documentation drifting from actual compiler behaviour**, specifically
the class of stale *restriction* claims found in the 2026-07-19 external-critique triage
([`docs/design/critique-2026-07-19-triage.md`](../../docs/design/critique-2026-07-19-triage.md)),
where a doc asserted a program is rejected/broken but the compiler in fact accepts it.

Sibling of [`scripts/version_gate.sh`](../version_gate.sh) (DRIFT-CI-1, which guards
banner/schema equality). This gate guards **compiler-behaviour** claims.

## Why this class of drift is dangerous

Restriction claims ("X is a parse error", "Y is silently ignored", "Z is rejected") are
negative statements. Nobody writes a *passing* example for "this should fail", so the
normal example tests never exercise them, and when the underlying limitation is fixed,
the doc that documented it rots silently. All three stale claims in the 2026-07-19 review
were this shape. These claims are falsifiable against the compiler, so they can be gated.

## Fixture format

Each fixture is a `.llmll` file with a header:

```lisp
;; @doc:    <doc file and section the claim lives in>
;; @cmd:    <optional; subcommand+args to run, default "check {file}">
;; @run:    <optional; N, a count of stdin lines. Build the fixture and run the program>
;; @expect: check-ok | parse-error | check-error | warn:<substring> | output:<substring>
;; @norm:   <optional; NC-NNN identifiers of LLMLL.md sentences this fixture stands under, comma-separated>
;; @claim:  <the human-readable claim being guarded>
<the program>
```

`@cmd` lets a fixture exercise a subcommand other than `check`, `{file}` is replaced
with the fixture path (e.g. `@cmd: checkout {file}`). For non-`check` subcommands, pair it
with the `output:<substring>` verdict, which just asserts the cited string appears in the
command's output (the check-specific verdicts assume `check`'s output shape).

`@run: N` grades what a **built program** does, not what the compiler says
(REPORT-GATE-1). The gate builds the fixture with the subject, runs its one binary with N
lines of stdin, and applies `@expect` to the program's merged stdout and stderr. Pair it
with `output:<substring>`. Use `@cmd` or `@run` in a fixture, not both; with both, `@run` wins.
N is part of the claim. A console program reads one stdin line for each step, and with no
stdin it exits 70 before its first step, so a claim about what a step does needs N > 0.
The exit status is not graded. A build that fails, a missing install root, or a `bin/` that
does not hold exactly one file is a fixture failure (`build-failed`, `no-install-root`,
`no-single-binary`), never a skip. A run fixture needs `stack` on PATH; the cover links it
into its scrubbed environment beside the solver.

### Verdicts

| `@expect`               | Passes when `llmll check` output…                                     |
| ----------------------- | --------------------------------------------------------------------- |
| `check-ok`              | shows `✅ … OK` with no error (guards "this now works")                |
| `parse-error[:<sub>]`   | contains `:phase parse` (and, if given, the substring `<sub>`)        |
| `check-error[:<sub>]`   | contains a semantic `error:` but no parse error (and `<sub>` if given) |
| `warn:<substr>`         | contains a `warning:` line whose text includes `<substr>`             |
| `output:<substr>`       | output contains `<substr>` (subcommand-agnostic; for `@cmd` fixtures) |

The optional `:<substring>` on `parse-error`/`check-error` (and the required one on
`warn`) pins a **cited diagnostic message**, not just the verdict class, so a doc that
quotes a specific error/warning string is guarded against that string drifting too.

Asserting `check-ok` on a formerly-"broken" program locks in the fix, the gate flags a
regression. Asserting `parse-error` / `check-error` on a genuine restriction is the
forward drift-catcher: when a future change relaxes the restriction, the gate flips and
forces the doc (named in `@doc`) to be updated in the same PR.

## Running

The shell gate `scripts/doc_claims_gate.sh` was DELETED on 2026-08-17 when
TOOL-RFC-003 retired. `tools/doc-claims/docclaims.llmll` is the only
implementation, and it is an LLMLL program, so it is built before it runs.

```bash
# build the gate, then run it
( cd tools/doc-claims && llmll build docclaims.llmll -o /tmp/docclaims )
GATE="$( (cd /tmp/docclaims && stack path --local-install-root) )/bin/docclaims"

# run it: the repository root, the compiler it should exercise, a scratch
# directory, and a step budget on stdin (the port is a console step machine)
python3 -c "import sys; sys.stdout.write('x\n' * 400)" \
  | "$GATE" --root "$PWD" --subject "$(command -v llmll)" --work /tmp/dc-work

# the mutation cover; it needs fixpoint and z3 on PATH and refuses to run without them
python3 scripts/doc_claims_cover.py --gate "$GATE" --llmll "$(command -v llmll)"
```

CI runs both in the `spec-roundtrip` job of `.github/workflows/version-gate.yml`, after the
step that puts `fixpoint` on PATH and asserts the toolchain is complete. Three fixtures
(`shadow-alpha-renamed`, `display-level-verified`, `effective-level-post-meet`) have a solver
verdict as their witness, so the step cannot sit with the solverless documentation gates: placed
there it failed those three on run 34061569204, and the cover failed all three of its negative
controls with them. If no compiler is named or found the gate SKIPs (exit 0) rather than
failing (SKIP-SILENT-1); it cannot assert behaviour without a compiler.

The cover bounds each cell at 300 s and reports a cell that does not finish as `HANG`, its own
verdict, so a hang is a failure and not a wait. Cell 11 is why: it gives the port a subject that
fails every fixture, so the port prints its whole report, 18,316 bytes, in one step, and until
`CAPTURE-PIPE-1` the console step machine captured a step's stdout through a 16 KiB pipe it read
only after the step returned. That hung on macOS while Linux, with 64 KiB pipes, passed. The
capture sink is a temporary file now and the cell passes on both platforms.

## Adding a fixture

1. When a doc adds a "this fails / isn't supported / is rejected" claim, add a fixture that
   encodes it (`@expect: parse-error` / `check-error`).
2. When a fix removes a restriction, flip the corresponding fixture to `@expect: check-ok`
   in the **same** change that fixes the doc.

**Engineer definition-of-done:** if a change alters parse/check/verify behaviour, run this
gate and reconcile any flip, the fixture's `@expect` *and* the doc section it names.
Drift detection belongs at the point of change, not a downstream audit.

## Fixtures

Seeded from the 2026-07-19 sweep, then broadened by a systematic pass over the docs'
restriction claims (which surfaced the `export`/`trust` ordering cluster below).

| Fixture | Guards | Kind |
| ------- | ------ | ---- |
| `list-literal-in-if.llmll` | list literal as fn arg inside `if` parses (was "unexpected ]") | fixed-stale |
| `import-after-def.llmll` | capability import after a `def-shell` is honored (was "silently ignored") | fixed-stale |
| `def-invariant-sexpr.llmll` | `(def-invariant …)` parses in `.llmll` source (was "rejected") | fixed-stale |
| `decl-order-independent.llmll` | `export` + `(trust …)` after a def are honored (were "must appear before defs") | fixed-stale |
| `do-notation-discard-warn.llmll` | non-final do-step `Command` emits the discard warning (DO-1) | positive behaviour |
| `missing-capability.llmll` | `wasi.io.stdout` without a capability import is a compile error | genuine restriction |
| `def-logic-rejected.llmll` | `def-logic` rejected with `removed-construct` | genuine restriction |
| `letrec-default-rejected.llmll` | `letrec` rejected under the default grammar | genuine restriction |
| `stale-import-syntax-rejected.llmll` | bare `(import wasi.io stdout)` is rejected | genuine restriction |
| `checkout-requires-astjson.llmll` | `checkout` rejects a `.llmll` source (needs `.ast.json`) | genuine restriction (`@cmd`) |
| `open-after-def-typecheck.llmll` | `(open …)` after a def that uses its bare names: `typecheck` exits **1** with `is used before (open …)` (XMOD-SCOPE R4; was exit 0 with a warning) | genuine restriction (`@cmd`, multi-module) |
| `open-after-def-verify.llmll` | the same program: `verify` exits **1** with the same text | genuine restriction (`@cmd`, multi-module) |
| `open-aux-lib.llmll` | support module for the two above; its own claim is that it checks clean | positive behaviour |
| `duplicate-def-rejected.llmll` | two `(def f …)` in one module: `check` rejects with kind `duplicate-definition` (DUP-DEF-1; was GHC-only at `build`) | genuine restriction; first `@norm:` fixture (NC-011) |
| `duplicate-def-xmod-rejected.llmll` | two imported modules that each declare `Phase`, nothing opened: `check` rejects with kind `duplicate-definition` naming both (XMOD-SCOPE R1; was GHC-only at `build`) | genuine restriction (multi-module); second NC-011 fixture |
| `duplicate-def-xmod-aux-a.llmll`, `duplicate-def-xmod-aux-b.llmll` | support modules for the above; each checks clean alone | positive behaviour |
| `assume-guarantee-obligation.llmll` | `verify` lists `call-pre obligations: f` for a caller of a contracted callee (NC-005, NC-026) | positive behaviour (`@cmd: verify`) |
| `chain-body-faithful.llmll` | both members of a call chain are `body-faithful` and the module is SAFE (NC-027) | positive behaviour (`@cmd: verify`) |
| `mutual-recursion-partial.llmll` | a two-member cycle without `(decreases …)` verifies body-faithful at partial correctness (NC-007, NC-028) | positive behaviour (`@cmd: verify`) |
| `termination-unverified-mark.llmll` | the same cycle carries `"termination_unverified":true` in the JSON trust report (NC-034) | positive behaviour (`@cmd: verify … --trust-report --json`) |
| `shadow-alpha-renamed.llmll` | a `let` that reuses a parameter name verifies SAFE only because the verifier alpha-renamed it (NC-012) | positive behaviour (`@cmd: verify`) |
| `holed-typechecks.llmll` | a program whose body is a hole passes `check` (NC-014) | positive behaviour |
| `type-mismatch-rejected.llmll` | `(+ n "x")` is a `check` error "type mismatch in '+'" (NC-017) | genuine restriction |
| `nonlinear-body-fallback.llmll` | a nonlinear post is reported `body-fallback: g`, not flagged `?proof-required` (NC-020) | positive behaviour (`@cmd: verify`) |
| `display-level-verified.llmll` | the trust report prints `post: verified (liquid-fixpoint)` per clause (NC-022); needs `--strict-verify`, because `verify --trust-report` alone exits before proving when no sidecar exists | positive behaviour (`@cmd: verify … --strict-verify --trust-report`) |
| `trust-gap-caller.llmll` | calling a callee with no verified evidence warns "inherits this trust gap" at `check` (NC-023); depends on `trust-gap-callee.llmll` having NO sidecar | positive behaviour (multi-module) |
| `trust-gap-callee.llmll` | support module for the above; checks clean; never run `verify` on it in place | positive behaviour |
| `effective-level-post-meet.llmll` | `effective_level` stays `verified` when every `pre` is `asserted`: the meet is over post levels (NC-024); same `--strict-verify` reason | positive behaviour (`@cmd: verify … --strict-verify --trust-report --json`) |
| `import-non-transitive.llmll` | importing a module that imports `wasi.io` does not import `wasi.io` (NC-030) | genuine restriction (multi-module) |
| `import-non-transitive-callee.llmll` | support module for the above; declares `wasi.io` itself and checks clean | positive behaviour |
| `hole-abort-at-run.llmll` | a built program whose first step reaches a hole aborts with `hole: hp-impl` (NC-035, `emitHole`) | run-time behaviour (`@run: 3`) |
| `builtin-redefinition-rejected.llmll` | a top-level `def-shell` named `string-concat` is a `check` error of kind `builtin-redefinition` (NC-041, NC-042; RESERVED-NAME-1, was `check` OK) | genuine restriction |
| `builtin-shadow-local.llmll` | a parameter and a `let` binder that shadow builtins pass `check` (NC-042) | positive behaviour |
| `builtin-fn-binder-rejected.llmll` | a function-typed parameter named `mod` is a `check` error of kind `builtin-redefinition` (NC-048; was a false proof on v0.49.0) | genuine restriction |
| `haskell-name-renamed.llmll` | a program that names `show`, `data`, `loop`, `Just` and `Nothing` builds and prints `rn:42`, because codegen renames the colliding names (NC-043; RESERVED-NAME-1, was a GHC failure) | run-time behaviour (`@run: 3`) |

The `open-after-def-*` pair is one claim needing two fixtures. Until XMOD-SCOPE the documented
behaviour was that `typecheck` and `verify` **disagreed** on the same program (a warning against an
error), so neither command alone could guard it. XMOD-SCOPE rule R4 made the condition an error at
every gate, and the pair now guards that the two commands **agree**: a single fixture would pass
just as happily if the other command drifted back to a warning. `build` behaves identically to
`verify` (exit 1, same message) and is unguarded because it would pull GHC into the fast path for
no additional discrimination.

*fixed-stale* fixtures lock in a corrected claim (alert on regression); *genuine
restriction* fixtures are forward drift-catchers (alert the day the restriction is
relaxed and the doc must be updated).

**`@norm:` and the reverse gate.** A fixture that carries `@norm: NC-NNN` stands under the
`LLMLL.md` sentence with that marker; `DRIFT-CT-3` ([`../norm-claims/README.md`](../norm-claims/README.md))
checks that every `fixture`-dispositioned sentence names a fixture that names it back. This
gate ignores the line. Two `verify` fixtures pass `--strict-verify` because, with no sidecar
present, `verify --trust-report` prints an all-asserted report and exits before the solver
runs; a plain `--trust-report` fixture pins that early exit rather than the claim.

**Multi-module fixtures need no gate machinery.** `(import foo)` resolves `foo.llmll` relative to
the *importing file*, not the process CWD (verified v0.14.67 from a different working directory,
which is the CI condition). A support module therefore just sits in this directory, named to match
its module path. Because the gate globs every `*.llmll` here, the support module needs its own
valid header, so give it a `@claim` of its own rather than a placeholder: `open-aux-lib.llmll`
asserts that a well-formed module exporting a contracted `def` checks clean, which localizes a
failure to the support module instead of to the claim under test.

Known gaps (would need more machinery than a single-input fixture):

- **`patch` scope/op claims** (move/copy unsupported, scope containment), need a
  checked-out `.ast.json` plus a `patch.json`. Unlike the multi-module case above, these are
  multi-*format* fixtures: the extra input is not itself a `.llmll` the gate can glob.
- **JSON-AST-only claims** (e.g. the `let` simple-vs-pattern `oneOf`), a `.ast.json`
  fixture cannot carry the `;;`-comment header (invalid JSON); it would need a metadata
  sidecar. Worth adding if that seam proves to drift.
