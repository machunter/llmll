# AoC batch B2b fixtures

Inputs of `scripts/tests/test_aoc_b2b.py`. Each file is copied verbatim; no test
reads the reporter's own tree.

| file | origin |
|---|---|
| `up.llmll` | AoC 2026 report, Day 6, item I35 (triage witness: an uppercase parameter in a callee pre, a false `verified`) |
| `low.llmll` | AoC 2026 report, Day 6, item I35 (triage witness: the lowercase twin of `up.llmll`) |
| `day06_b_p5.llmll` | AoC 2026 report, Day 6, item I35 (reporter repro `scratch-b/p5.llmll`, an uppercase parameter in `decreases`) |
| `p6.llmll` | AoC 2026 report, Day 6, item I35 (reporter repro `scratch-b/p6.llmll`, the same parameter in a `pre`) |
| `i36.llmll` | AoC 2026 report, Day 6, item I36 (triage witness: a match on an enum call result) |
| `day06_solution_b_core.llmll` | AoC 2026 report, Day 6, item I36 (reporter solution core, with its workarounds) |
| `i42.llmll` | AoC 2026 report, Day 7, item I42 (triage witness: descent through a match on an enum call result) |
| `day07_solution_b_core.llmll` | AoC 2026 report, Day 7, item I42 (reporter solution core, with its workarounds) |
| `i47min.llmll` | AoC 2026 report, Day 8, item I47 (triage witness: a literal measure component) |
| `pdec0.llmll` | AoC 2026 report, Day 8, item I47 (reporter repro `scratch-b/pdec0.llmll`) |
| `pdec1.llmll` | AoC 2026 report, Day 8, item I47 (reporter repro `scratch-b/pdec1.llmll`) |
| `up.ast.json` | `up.llmll` through `llmll build --emit` of llmll 0.46.1 (JSON-AST input of I35) |
| `upok.ast.json` | the `ub_up_ok` program (caller body `(need L)`) through `llmll build --emit` of llmll 0.46.1 |
| `shadow_let_fv.ast.json` | the `ub_shadow_let_fv` program (a `let` binder `Oct` beside the constructor `Oct`) through `llmll build --emit` of llmll 0.46.1 (JSON-AST input of the QU1 refusal) |
