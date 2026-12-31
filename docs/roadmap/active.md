# Active Items: full records

> One section per open row of [Active Items](../compiler-team-roadmap.md#active-items) and of the [Trigger-gated Parking Lot](../compiler-team-roadmap.md#trigger-gated-parking-lot), in table order. Text is verbatim from the roadmap table as of 2026-12-08 (ROADMAP-READABLE-1), with paragraph breaks added between dated notes. Edit the record here; keep the one-line row in the index in step (status word, marker, first sentence).

## G0 — Campaign lane: DRIVER-LL

**THE LANE IS CLOSED as of 2026-09-12, at the end of Phase 4.** [`design/driver-ll-campaign-close.md`](../design/driver-ll-campaign-close.md) states what it measured: 8522 lines of LLMLL across 39 modules, ZERO FFI declarations, sixteen of sixteen stages writing a real artifact, and **581 `def-shell` against 55 proved `def`**. Ninety-one percent of the driver carries no proof BY CONSTRUCTION, and the campaign document's §5.4 said so before Phase 0 began: what was demonstrated is that the language can express the program, not that the program carries more proof than its predecessor. **The lane's yield is the TEN LANGUAGE ROWS it filed** by making a real program demand capabilities the language lacked, and those rows are where the remaining value is. Phase 5 is NOT ATTEMPTED and job (b) is NOT DONE, both by decision: §5.3 classified the plumbing as teaching-free and §8.1 lifts that exclusion only at a retirement step reported as utility rather than as a language result. Both are reopenable by decision and neither waits on a measurement.

### DRIVER-LL

**DRIVER-LL** (a fully functional RFC-SWARM driver in LLMLL) `[EXP][CT]`

**Group:** G0 — Campaign lane: DRIVER-LL · **Marker:** —

#### Status

**CLOSED 2026-09-12 at the end of Phase 4; see the lane note above and [`design/driver-ll-campaign-close.md`](../design/driver-ll-campaign-close.md). The record below is kept as the campaign's history. Phases 0-3 COMPLETE; sub-phases 4a, 4b, 4c, 4d, 4e and 4f SHIPPED; stage A PORTED (`3e1c1af`, v0.21.2). PROGRAM UNIFICATION IS TWO JOBS AND BOTH HALVES OF (a) HAVE SHIPPED at v0.23.2: (a1) `a3df712` and (a2) `b9be306`. ACCEPTANCE CLAUSE 2 HAS BEEN EXECUTED: `CLAUSE-2 PASS` over 11 of 16 stages, `1c4d208`, 2026-09-11.** **THE STAGE M AGENT CONTRACT SHIPPED at v0.23.3:** sub-phase 4e built a stage M that could not invoke its agent at all, measured with the campaign's own argument vector, and none of the three gates was on the templated path. Sub-phase state MEASURED from git on 2026-08-18 rather than carried forward, after this cell read "Next is 4c" while 4c and 4e were both already in main: **4a** `2b82464`, first tagged **v0.14.86** (v0.14.85 shipped `PROC-BOUNDARY-1`, the unblocker, not 4a); **4b** `ba2f93d`, **v0.14.87**; **4c** `b9904a6` (stages D, F, G), **v0.14.88**; **4e** `fa859b7` + `6511bf8` (`wave.llmll` and its seven-cell cover), **v0.14.88**. Parts of **4d** landed at v0.14.88 (`oracle.llmll` `375aaf6`, `--llmll-cmd` `4c0014f`); **4d** itself closed at `4eedf8b`, **v0.21.1** (stages H, K, N over `oracle.llmll`; the cover runs the real compiler, 52 cells from 39). **Neither 4a nor 4c had a CHANGELOG entry of its own** ("sub-phase 4c" appeared zero times) until v0.23.1 recorded both in the current entry; shipped sections are append-only, so neither gets a section of its own. **The 4d census prerequisite this cell named as next was already done at `3a4046b` (2026-08-06, v0.14.88), measured from git at the 4d release rather than carried forward. The stage A port shipped at v0.21.2. Next: 4f and program unification, the remainder of step (3); step (2)'s two G1 rows are CLOSED, `FALLBACK-CENSUS-1` at v0.22.0 and `SHELL-FALLBACK-SILENT-1` at v0.22.1, so the Phase 5 tier claim no longer waits on them. That clause read "stay owed" until 2026-09-10, while this same cell's Next Action step (2) already read DONE and named both commits, so the row contradicted itself.** The CI-gate port that followed 4e is TOOL-LL, complete and closed at v0.16.1. What remains is program unification and the Phase 5 conformance claim, 4f having SHIPPED at v0.23.1 (`ecaf418`); stage A's STOP was lifted at v0.21.0 and its port shipped at v0.21.2 (`3e1c1af`). The campaign was adjudicated LIVE on 2026-09-07, after this cell had read "nothing is queued" and the phase-4 restart record had said the same. Phases 0 and 1 released as v0.14.80; CAP-PROC v0.14.81; JSON-1 v0.14.82 closed Phase 2; **Phase 3 closes at v0.14.83 with stage A filed as a STOP**. [`../tools/llmll-driver/spine.llmll`](../../tools/llmll-driver/spine.llmll) runs stages **E, J, L and G2** end to end against the committed TFTP execution, built and RUN, zero FFI declarations, **nine** body-faithful `def`s carrying the pins as contracts, each stage's verdict shown eliminative by pin perturbation in both the verify and the runtime channel. **Stage A was a STOP, not an omission, until its port at v0.21.2**: it fetches over HTTP GET (`HTTP-GET-1`), no RFC source bytes are committed anywhere in this repository so its `if dest.exists()` skip cannot fire, and `self_test()` carries no stage A block, so it contributes nothing to the acceptance clause. Per the campaign's STOP rule the stage halts and files the gap. **Two stages are ported in part and say so in their own sections**: L pins only RFC-COV-1's exit status, which is the only value `self_test` pins for it, and G2 ports the strength half only, the pinned RFCs being deliberately absent from this repository. **Phase 4 is under way: sub-phases 4a and 4b have SHIPPED, and 4c is MERGED with its release ceremony HELD.** Its first three tasks shipped at v0.14.84 and its proposal stands at **Rev 11**. 4c's narrative and its version land with that ceremony, not before it. **4a** (`2b82464`, v0.14.85) lands the sequencer, the manifest, the resume gate and both halt channels, and it ships **with no shim**: it was blocked on the process boundary, `PROC-BOUNDARY-1` was specified and shipped to close it, and the port then took argv as flags and exits through `:status`, so nothing sits between the acceptance assertions and the program under test. **4b** (`ba2f93d`, v0.14.87) lands stages B, C and I plus §6's validation obligations as **one shared facility**: `verdict-of` takes no string, so no subject's conventions are in scope, and three of its clauses **prove** that 4b constructs exactly two of `Outcome`'s four arms where the design had asserted it. The transition cover stands at **31 cells**. Plans: [`design/driver-ll-phase4a-implementation-plan.md`](../design/driver-ll-phase4a-implementation-plan.md) and [`design/driver-ll-phase4b-implementation-plan.md`](../design/driver-ll-phase4b-implementation-plan.md), [`design/driver-ll-phase4c-implementation-plan.md`](../design/driver-ll-phase4c-implementation-plan.md), [`design/driver-ll-phase4d-implementation-plan.md`](../design/driver-ll-phase4d-implementation-plan.md), [`design/driver-ll-stage-a-implementation-plan.md`](../design/driver-ll-stage-a-implementation-plan.md). The 4b port also found `PROC-TIMEOUT-1`, filed above and not fixed there. **Two of Phase 4's filed gaps are Phase 5 constraints, recorded rather than repaired.** `SPEC-TIER-1`: driver-spec §15.1:504-505 requires every obligation to occupy exactly one of three tiers, yet §15.1:509's range sentence ("sections 4 through 13") contradicts both its own characterisation at `:509-510` and its enumeration at `:512-515`, neither of which covers reporting, so §13's prose MUSTs fit none of the three. It is a **target-spec defect** and driver-spec is pinned (§14:473-474), so it cannot be repaired here; it bounds what Phase 5's §15.4 conformance claim may assert, and no tier is manufactured for those MUSTs (stretching §15.2's scope sentence past "effectful operations" is the over-reading the phase has been refuted on twice). `FS-ISOLATION-1`: `audit_blindness` implements driver-spec §8:330-332 and the port defers it, like `--status`; a spec obligation deferred as operator surface, which carries a **disclosure obligation at phase close under §15.1:504-505** rather than being dropped. Both are filed in [`design/driver-ll-phase4-proposal.md`](../design/driver-ll-phase4-proposal.md) §14. Open work: [`design/driver-ll-open-work.md`](../design/driver-ll-open-work.md); findings: [`../experiments/rfc-swarm/DRIVER-LL-PORT-FINDINGS.md`](../../experiments/rfc-swarm/DRIVER-LL-PORT-FINDINGS.md)

#### Next action

**PLANNED; the lane closed 2026-09-12 and this cell is history.** In order: (1) DONE at v0.21.1: the 4d prerequisite (correct the census predicate in the 4c test, receiver-qualified and unaliased; [`design/driver-ll-phase4-proposal.md`](../design/driver-ll-phase4-proposal.md) §9.3 item 1) and sub-phase 4d, in parallel with the `HTTP-GET-1` design (G7); (2) **DONE**: `FALLBACK-CENSUS-1` at v0.22.0 (`0c331e5`, `cdb5968`) and `SHELL-FALLBACK-SILENT-1` at v0.22.1 (`43fd391`), the latter as two warnings rather than the one the decision packet proposed, with three measured corrections to its own wording ([`design/shell-fallback-silent-1-proposal.md`](../design/shell-fallback-silent-1-proposal.md)); the driver is built of `def-shell` (sequencer 174, wave 90, spine 51, registry 24, manifest 14, against about fifty `def`s, measured 2026-09-07 over [`../tools/llmll-driver/`](../../tools/llmll-driver)) and Phase 5's tier claim needs both rows closed; (3) the stage A port, DONE at v0.21.2 (`HTTP-GET-1` SHIPPED v0.21.0, `dc2c9cf`; the port `3e1c1af`), then 4f, DONE at v0.23.1 (`e49e968`, merged `ecaf418`): stage O and `report.omission-free?`, the driver-spec section 13 validator, with cover cells O1 to O4 passing on CI and seven of section 13's eight MUSTs left UNCHECKED under `SPEC-TIER-1`; then program unification, which is **TWO jobs under one name**, both measured from source on 2026-09-10 after the phrase was found in nineteen places that all USE it and none define it. **It read "NO PROSE DEFINES" until 2026-09-11**, when [`design/driver-ll-program-unification-proposal.md`](../design/driver-ll-program-unification-proposal.md) defined it; that clause is retired as CLOSED rather than left standing. **(a) Merge the three executables into one. DONE at v0.23.2; the sentences below are the 2026-09-10 measurement that scoped it and are kept as the record.** The driver was [`../tools/llmll-driver/sequencer.llmll`](../../tools/llmll-driver/sequencer.llmll) (2861 lines), [`../tools/llmll-driver/wave.llmll`](../../tools/llmll-driver/wave.llmll) (885) and [`../tools/llmll-driver/spine.llmll`](../../tools/llmll-driver/spine.llmll) (771) plus fifteen module files; **re-measured 2026-09-11 after (a2) it is ONE executable**, `sequencer.llmll` (3053), with `wave.llmll` (995) and `spine.llmll` (776) now libraries, and `registry.llmll`'s `stage-ported?` answers true for **11 of 16 stages** and false for E, G2, J, L and M, **which are not missing**: E, G2, J and L are real in `spine.llmll` and M in `wave.llmll`. **THAT READING OF `stage-ported?` IS DEAD SINCE (a2) AND THE COUNT OF STUBBED STAGES IS FOUR, not five.** `started-step` consults the `stage-fanout` kind tag **before** it consults `stage-ported?`, so stage M's `false` in that table is never read; the row is left in place because clause 3 **deletes** the table rather than correcting it, and the comment above it says so. Do not re-derive "five stubbed stages" from that table. The comment above `stage-ported?` says the five stay stubbed in the sequencer until unification retires that table, and the comment above `sequencer.llmll`'s `verify-safe?` and `body-faithful-all?` says both are duplicated from `wave.llmll` because sharing them needs a fourth module, so that duplication retires there too; the same schedule is pinned by the ported-stage census in [`../scripts/tests/test_driver_ll_4c.py`](../../scripts/tests/test_driver_ll_4c.py) and by the stage A plan's Routing, where `spine.llmll`'s header still says stage A is not there, a sentence true of the spine and false of the campaign. **(b) Port the plumbing campaign section 5.3 EXCLUDED**, so the LLMLL driver can replace [`../scripts/rfc_to_implementation.py`](../../scripts/rfc_to_implementation.py) (**2032 lines today** against the campaign document's 1814, so that figure has moved): argparse, `copytree`, tempdir handling and path juggling, plus the operator CLI surface (`--agent-cmd`, `--workdir`, `--self-test`, `--audit-blindness`) and the run layout, which section 5.3 says a replacement cannot do without. Section 5.3's Rev 2 qualification holds that exclusion **through Phase 4** and lifts it **at the retirement step only**, where it is reported as utility and not as a language result (section 8.1). **THE GATE ON (b) IS THE THING TO SETTLE FIRST:** section 8.1 sets retirement on **Phase 4 acceptance** and explicitly NOT on `self_test()`, which replays the mechanical stages only and covers five of fifteen, because retiring the tested artifact on a partial test would retire it on the strength of that partial test; and the 4f plan's section 14 records that **acceptance clause 2, a live campaign run against a target already run in Python and judged on decisions rather than bytes, HAS NEVER BEEN EXECUTED**, with no cover cell standing in for it. **THAT CLAUSE IS NO LONGER TRUE. The gate came down on 2026-09-10 and the run happened on 2026-09-11 (`1c4d208`): `CLAUSE-2 PASS`, 7 thresholded items met, 2 disclosed `NOT CHECKED` (`T2b`, `T5`), sixteen stages terminal, fifteen `complete` and one `stopped`, eleven agent sessions under `claude-opus-5`. Artifacts at [`../experiments/rfc-swarm/runs/rfc826-llmll-2026-09-11/`](../../experiments/rfc-swarm/runs/rfc826-llmll-2026-09-11). IT IS A PASS OVER 11 OF 16 STAGES AND NOT A FULL CLAUSE 2 RESULT**: §8's Success clause needs every deterministic decision class to agree, and five read stubs at run time. **The run halted at stage O and a stub four stages upstream is the cause**: stage M was stubbed, stage N authored 0 mutants, the report recorded the kill matrix VOID, and the §13 validator then demanded all 29 rows by name. The agent report is correct and the validator behaves as 4f built it; under §7 the halt is a **reportable** divergence in the conservative direction, because the reference has no equivalent check. **A full clause 2 run needed (a2) AND the stage M agent contract, and has not been re-run.** (a2) alone was not enough: the folded stage M could not invoke its agent, so a re-run would have burned ten model sessions and produced a result a reader would misattribute to agent quality. Both have shipped, at v0.23.2 and v0.23.3. The comparator the pre-registration §6 named as the gate is [`../experiments/rfc-swarm/tools/clause2_compare.py`](../../experiments/rfc-swarm/tools/clause2_compare.py) (`0b0a024`, merged `2033974`), which decides clause 2 over a live run directory and the committed oracle: **nine** thresholded cells and **seven** reported ones, with `T2b` and `T5` disclosed `NOT CHECKED` rather than asserted, and `T3` unchecked unless the caller passes the run's console capture. Its cover is [`../scripts/tests/test_clause2_compare.py`](../../scripts/tests/test_clause2_compare.py), **four** of whose cells are negative controls. It re-derives the reference's predicates and calls no part of the LLMLL driver, because a comparator that asks the driver whether the driver was right restates an opinion instead of checking it. **`T5` is the one cell that cannot be written yet**: it compares against the reference's recorded stage status, which lives in a per-stage `MANIFEST.json`, and no committed run carries one; §8's success clause admits a disclosed `NOT CHECKED`, so it does not hold the run. The run plan is [`../experiments/rfc-swarm/CLAUSE-2-PRE-REGISTRATION.md`](../../experiments/rfc-swarm/CLAUSE-2-PRE-REGISTRATION.md), at **Rev 6**, which registers divergence semantics before the run so a disagreement is a result rather than an argument, and whose §6.4 now carries the executed run's result and one correction to §6.3. Its §6.2 adds an obligation the July oracle did not meet: the run pins its model in the agent invocation and records it in an operator-written `RUN-PROVENANCE.json`, argv being the only channel because `wasi.proc.run` has no env parameter (`PROC-ENV-1`). `P1` and `P2` (`3f68a55`, `7220d6b`) enforce that pin, and their witness is the oracle's own 2026-07-25 invocation, which named a binary and no model. §4.2 and §4.3 of that document stand: the oracle's model is unrecoverable and n is 1, which is why five of the six decision classes are reported rather than thresholded. **(a) IS NOW SCOPED AND HALF SHIPPED, so "neither has a plan" is retired rather than left standing.** [`design/driver-ll-program-unification-proposal.md`](../design/driver-ll-program-unification-proposal.md) defines the phrase and splits (a) into **(a1)** one binary and **(a2)** retire the stub table; [`design/driver-ll-stage-m-fanout-proposal.md`](../design/driver-ll-stage-m-fanout-proposal.md) answers the stage-M multiplicity question (a2) blocked on. **(a1) SHIPPED v0.23.2** (`a3df712`): seven duplicates collapsed into `common.llmll`, the wave's fifteen colliding names renamed, `spine.llmll` made a library, zero `open-shadow-warning` across every driver module. **(a2) SHIPPED v0.23.2** (`b9be306`): stage M folds into the stage loop over a new `stage-fanout` kind tag and two new `Ctl` arms (`FanBoot`, `Fan`), `wave.llmll` loses its `def-main`, the `wave` state machine is reached as `sequencer wave ...`, and stage M writes both declared outputs for the first time. **Completion-test clauses 1, 2, 4 and 5 CLOSED at v0.23.2; CLAUSE 3 CLOSED at v0.23.4** (`c7e167a`): `stage-ported?` and `stage-fanout` are deleted, `stage-machine` replaces both, stages E, G2, J and L are ported into the stage loop, and the stub path is deleted with the last of them, so sixteen of sixteen stages write a real artifact and §2.5's clause closes too. **Program unification is COMPLETE. PHASE 4 IS CLOSED at 2026-09-12**, and its close and gap inventory are [`design/driver-ll-phase4-close.md`](../design/driver-ll-phase4-close.md), which did not exist until then: 4f's acceptance required both and a grep over docs/ and CHANGELOG.md found neither. **ACCEPTANCE CLAUSE 2 RE-RAN at v0.23.4 and is a FAIL**, one thresholded item unmet (`T1`), six met, two disclosed `NOT CHECKED`; artifacts at [`../experiments/rfc-swarm/runs/rfc826-llmll-2026-09-12/`](../../experiments/rfc-swarm/runs/rfc826-llmll-2026-09-12), recorded at `CLAUSE-2-PRE-REGISTRATION.md` §6.5. **THE RUN HALTED AT GATE J AND THE GATE WAS RIGHT**: stage G dispositioned ten of twenty-six characteristic-core rows out, every one an ARP packet octet-layout obligation under barriers B4 and B5 which are both on the closed list, and driver-spec §6:224-227 requires a halt. It REPRODUCES across two independent runs and disagrees with the July 2026 oracle, which drew nineteen behavioural core rows from ninety-one and excluded none. The disagreement is at stage F and not at the gate, and a narrower core passes this gate more easily, which is the blind-spot shape `spine.stage-j-pins`'s own comment names. **This is a finding about the language's reach on RFC 826 and not a port defect**, and the phase closes on it rather than on a pass manufactured against an easier target. **(b) is UNBLOCKED by clause 3 and is NOT DONE BY DECISION**, recorded in the campaign close §4. **THE RETIREMENT GATE WAS NEVER OPERATIONALIZED and that is a finding about the campaign, not about the driver.** §8.1's criterion has FOUR conjuncts and two have no test: zero FFI is MET and measured; a complete run FAILED on the gate halt; "reproduces a committed campaign's artifacts" cannot be met by any run, the artifacts being agent-authored, which is why the pre-registration replaced it with a thresholded/reported split at §§4.2-4.3; and "bounded authority end to end" is `T2b`, which the comparator reports `NOT CHECKED` because no artifact defines a check for it. A gate half of which was never given a test cannot be cleared by running anything. (4) Phase 5 under `SPEC-TIER-1` and `FS-ISOLATION-1`, bounded by `PROC-TIMEOUT-1`. Rows the campaign filed and still waits on stay in their groups and are not duplicated here: `CAP-1-REAL` (G5), `CONSOLE-INIT-1`, `PROC-TIMEOUT-1`, `MATCH-CATCHALL-1` (G2), `STRLIT-BODY-1` (G1), `RESERVED-NAME-1` (G3), `HTTP-GET-1` (G7). **As filed:** Five phases: DO-ACCUM-1 (P0-marker / DISCARD-1; sequenced first for attributability, **not** because Phases 1-5 depend on it), EFFECT-RESP, CAP-PROC + JSON-1 in parallel, the mechanical spine (stages A/E/G2/J/L over the proved cores already shipped in [`../tools/llmll-driver/`](../../tools/llmll-driver) at v0.14.70), then the agent-delegated stages with a **serial** wave, then the §15.4 conformance claim. Serial is a decision, not a limitation found late: LLMLL has no concurrency surface, and parallelism is throughput rather than correctness. Standing rule, pre-registered: every `haskell.*` or `c.*` declaration written in driver code is a **filed gap with a named missing capability**, and the FFI declaration count is a reported metric of every phase; the bar from Phase 3 onward is **zero**. Without it the exercise measures persistence rather than the language. Supersedes [`design/rfc-swarm-roadmap-proposal.md`](../design/rfc-swarm-roadmap-proposal.md) §5.2 ("do not activate R2") **for this campaign only**; §5.2 stands for the demo, whose acceptance criteria it was scoped to. Design: [`design/driver-in-llmll-campaign.md`](../design/driver-in-llmll-campaign.md).

## G1 (P1) — The verdict: soundness and disclosure

### PBT-WITNESS-SCOPE-1

**PBT-WITNESS-SCOPE-1** (a `tested` record survives a change of its property outside the body, and survives a run in which the property fails) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-31

#### Status

**OPEN, HIGH.** Filed 2026-12-31 from the `XMOD-PBT-STALE-1` adversary pass (loop run `verdict-fixes-2a`, step 2, F1); older than that change. The witness hash covers the property's body only, and nothing lowers a record when its property fails. Witness: `(def-shell inc [x: int] -> int (post (> result x)) (* x 2))`, `(type Pos (where [v: int] (> v 0)))`, `(check "solo" (for-all [x: Pos] (> (inc x) x)))`. After `llmll test`, change `x: Pos` to `x: int`: `trust-report` still says `tested (100 samples)`. `llmll test` then fails with `x = 0`, and `trust-report` still says `tested`. The same holds for an edited alias predicate, an edited helper that the property calls, and a changed `:subject`, in the entry file and through an import. Two smaller parts: a record in the importer's own sidecar is kept by the same property text in another module, and `(open lib)` shows a record with one subject as `tested-joint`.

#### Next action

**PLAN:** Hash the binders with their types, the refinements and helpers they reach and the subjects together with the body, and lower a record when its property fails. This invalidates every `tested` record once.

### ZERO-DIVISOR-MODEL-1

**ZERO-DIVISOR-MODEL-1** (`verify` reports a failing function as not proved, exit 0, when the solver's example divides by 0) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-31

#### Status

**OPEN, HIGH.** Filed 2026-12-31 from the `DIV-BRANCH-REFUTE-1` adversary pass (loop run `verdict-fixes-2a`, step 1, ADV-A1-1); older than that change. It never gives a false `verified`. Witness: `(def-shell m [x: int e: int] -> int (post (or (< x 1) (= result (mod e x)))) (if (>= x 1) (mod e x) 0))` and `(def-shell f [x: int e: int] -> int (pre (>= x 0)) (post (>= 0 result)) (- 1 (m x e)))`: `verify` says `partial` and `Native z3 found no counterexample`; `llmll test` finds `e = 0, x = 0`. `evalPred` in `ProductRecheck.hs` evaluates every part of an `or`, also the part that the run time skips. Two kinds: another input fails too, so a query without zero divisors finds it, but it is asked only when the constraint has a proved divisor; or the only failure is at divisor 0. Asking that query always was tried in step 1 and taken back: it hid the unproved divisor in the message of `patch` (`test_dv_e3b`), and refuted two programs that hold on the grid. Low, in the same place: the message says that z3 found no counterexample also when z3 crashed or did not answer.

#### Next action

**PLAN:** Let `or` and `and` ignore an unreadable part when another part decides the value, then measure false refutations on generated programs. Say in the message when z3 did not answer.

### TEST-AXIOM-ERASE-1

**TEST-AXIOM-ERASE-1** (`llmll test` erases the disclosed builtin axioms from the sidecar, so an importer's trust report no longer shows them) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-31

#### Status

**OPEN, MEDIUM.** Filed 2026-12-31 from the `SIDECAR-WRITE-FAIL-1` adversary pass (loop run `verdict-fixes-2a`, step 3, F4); older than that change. For a `lib` with a verified `f` that calls `bytes-make`, `verify lib.llmll` writes `builtin_axioms {"f": ["bytes-make"]}`. `llmll test lib.llmll` then writes the key empty, and `caller_obligations` too, but keeps `axiom_disclosure_version`, which says that the set was recorded. `verify main.llmll --trust-report` on an importer then has no `inherited_axioms`. `doTest` in `compiler/app/Main.hs` saves empty values for both.

#### Next action

**PLAN:** Carry both keys over in `doTest`, as `demotePositiveRecords` does. Test: `verify`, then `test`, leaves both keys unchanged.

### SIDECAR-IO-1

**SIDECAR-IO-1** (other evidence files that cannot be read or written still end `verify` with a raw exception, and a write that fails part way destroys the old sidecar) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-31

#### Status

**OPEN, low.** Filed 2026-12-31 as the residue of `SIDECAR-WRITE-FAIL-1` (loop run `verdict-fixes-2a`, step 3); all fail closed. (1) The proof cache under `--leanstral-mock`, a `--proof-artifact` path that cannot be written and a sidecar that cannot be read end in a raw exception, exit 1, and `--json` prints nothing. (2) A full disk during the write leaves a cut sidecar, and all its records are lost; the message says so. (3) A damaged sidecar of about 200 KB cannot be written again (`file is locked`) until the user deletes it. (4) A refuted `verify --obligation-report` leaves the old `verified` record and does not say so. (5) After a solver crash and a failed write, `--trust-report` still shows `verified`, as the file does.

#### Next action

**DECIDE:** Whether a sidecar is written as a new file and renamed into place. That keeps the old file when a write fails, but a writable sidecar in a read-only folder can then no longer be written.

### LET-BOOL-PARAM-1

**LET-BOOL-PARAM-1** (a `let` that names a `bool` parameter stops the solver, so the file gets no verdict) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-31

#### Status

**OPEN, low.** Filed 2026-12-31 from the adversary pass of loop run `verdict-fixes-2a` (step 3, F10); older than that run, and it fails closed. `(def-shell f [x: int b: bool] -> int (pre (>= x 0)) (post (>= result 0)) (let [(k b)] (if k 1 0)))` gives `SOLVER ERROR` for the whole file.

#### Next action

**PLAN:** Find where the `let` binder loses the sort of the parameter, and give it the parameter's sort. The change is in the emitter, so it waits for `EMITTER-STRUCTURE-1`.

### INFER-RET-REFUTE-1

**INFER-RET-REFUTE-1** (`verify` refutes a correct caller of a function whose refined return type is inferred, not declared) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-29

#### Status

**OPEN.** Filed 2026-12-29 from the `PATCH-CONTRACT-HOLE-1` step 2 adversary pass; the same on v0.54.0. `(def-shell p [n: (where [v: int] (> v 0))] n)` with `(def-shell c [m: (where [v: int] (> v 0))] -> int (post (> result 0)) (p m))`: `❌ REFUTED: c`, exit 1, although `p` returns its argument, which is above 0. With `-> (where [v: int] (> v 0))` written on `p`, the file is `✅ SAFE`. Never a false `verified`. The inferred refinement is proved for the function and not assumed at its callers. `patch` now checks the whole file for a function with no declared return type, so it refuses such a fill too. Workaround: declare the return type.

#### Next action

**PLAN:** Assume the inferred refined return at the callers, as a declared one is assumed, or mark a failure that depends on it as "not proved". It edits `FixpointEmit.hs`, so it follows `EMITTER-STRUCTURE-1`.

### GENERIC-REACH-1

**GENERIC-REACH-1** (a generic with no contract, used at an unknown type, hides a contracted generic that it calls and that was proved only at another type) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-27

#### Status

**OPEN.** Filed 2026-12-27, MEDIUM, from the `SOUNDNESS-2` step 3 re-check (P1); the same on v0.53.0. A generic `k` with a `post` is called at `int` by one function. A generic `c` with no contract calls `k`, and `:done? c` runs it at `string`, over a state whose type the step does not give. Only `k@[int]` is checked; the headline is `✅` and the strict gate exits 0. No run was found that breaks a `post`. `GENERIC-CALL-UNCHECKED-1` names a generic with no contract only for a `decreases`, a hole, or a use of something with a precondition, and `k` has a copy, so neither is named. Without the call at `int`, `k` is named.

A second case of the same kind: an imported generic with a `post` and no `pre`, used at an unknown type, is not reported in the importer (`:done? hlib.c` with an unannotated step gives `✅ SAFE`). With a `pre`, the edge is listed.

#### Next action

**PLAN:** In `Specialize.unverifiedGenerics`, follow the calls of a contract-free generic that has a use at an unknown type, and name it when it reaches a function with a contract. Decide whether the importer names an imported generic in the same case. Count the tracked programs that move from strict exit 0 to 1 first.

### XMOD-NOPOST-UNCHECKED-1

**XMOD-NOPOST-UNCHECKED-1** (an imported function with no contract that can stop, or that is an unfilled hole, is not disclosed in the importer, which gets `✅ SAFE`) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-27

#### Status

**OPEN.** Filed 2026-12-27, HIGH, from the `EVIDENCE-MODULES-1` design review; reproduced on 0.53.0. `lib.llmll` holds `(def-shell bad [n: int] -> int (/ 10 n))` and `(def-shell hole [n: int] -> int ?later)`. An entry with `(def-shell a [n: int] -> int (post true) (lib.bad n))` and `(def-shell b [n: int] -> int (post (= result result)) (lib.hole n))` is `✅ SAFE`, `all_proved` is true, and `--strict-verified-core` exits 0. No key names the two imports; `--trust-report` counts them as `no contract`. Control: the same callee in the entry file fails the strict gate as `bad (no-post)`, and `lib.llmll` alone fails it for both. `STRICT-XMOD-1` (v0.26.5) refuses an imported contract that is not proved, and these functions declare none.

#### Next action

**PLAN:** Name each imported function that the entry reaches and that has no body proof, in the headline, in JSON and in the strict gate. First count the tracked programs that this moves from strict exit 0 to 1. Settle it with `NOPOST-BODY-VC-1`: its body VC with `post true` gives an imported function the evidence this check reads, so the two may ship together. It changes what the strict gate accepts.

### EXPORT-FN-ARG-1

**EXPORT-FN-ARG-1** (a `haskell.*` export inside a function argument is taken as total, so a program that stops in it is `✅ SAFE`) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-27

#### Status

**OPEN.** Filed 2026-12-27, MEDIUM, from the `SOUNDNESS-2` step 2 adversary pass (A3); the same on v0.53.0. With `findMin` imported from `haskell.containers` and `app [f: (fn [int] -> int) x: int]`, the call `(app (fn [y: int] (second (findMin m))) x)` is `✅ SAFE`, strict exit 0, and the program stops on an empty map. The direct call `(second (findMin m))` falls back (`Refused by: app:findMin`). The same holds for `findMin` passed by name, and for `list-map` with either form. The trust report prints `≈ assumes haskell.containers export findMin`; `LLMLL.md` §7 says that a verdict assumes an export returns a value. Cause: `fnArgMayStop` treats a call to an export as total.

#### Next action

**DECIDE:** Whether an export in a function argument makes the caller fall back, as a direct call does, or stays an assumption that only the trust report shows. The first changes what the strict gate accepts; count the tracked programs that move first.

### MATCH-PROJ-REFUTE-1

**MATCH-PROJ-REFUTE-1** (a `match` on `(first p)` with a `Result` component refutes a correct function, and a `let` of it stops the solver) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-27

#### Status

**OPEN.** Filed 2026-12-27. Pre-existing on v0.52.0, reproduced on `b1fb4e74`. (1) `(def-shell c [p: (Result[int, string], int)] -> Result[int, string] (post (match result ((Success v) (< v 4)) ((Error e) true))) (match (first p) ((Success k) (if (< k 4) (first p) (ok 0))) ((Error e) (first p))))` is REFUTED, and no run breaks the post. The arm binder is linked to one copy of `(first p)`, and the returned `(first p)` is not joined to it. (2) `(let [[r (first p)]] (match r …))` gives `SOLVER ERROR` for the whole file. Way round for (1): `(let [((pair a b) p)] (match a …))` verifies.

#### Next action

**PLAN:** Give a projection of a pair with a `Result` component one datatype-sorted name for the whole body, as the pair pattern does. Acceptance: both witnesses verify, and the twin with `(< v 3)` stays refuted.

### BOOLMAP-GUARD-1

**BOOLMAP-GUARD-1** (a body `if` that reads a `map[int,bool]` value stops the solver for the whole file) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-23

#### Status

**OPEN.** Filed 2026-12-23, lifted from `S1-ADV-RESIDUE-1` item (3). Reproduced on v0.52.0: `(def-shell g [m: map[int,bool] k: int] -> int (pre (map-has m k)) (post (>= result 0)) (if (map-get m k) 1 0))` gives `SOLVER ERROR`.

#### Next action

**PLAN:** Sort a bool map read in a body guard.

### STR-SOLVER-SORT-1

**STR-SOLVER-SORT-1** (a refined string return or payload, and a `let` bound to a string variable, stop the solver for the whole file) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-23

#### Status

**OPEN.** Filed 2026-12-23, lifted from `S1-ADV-RESIDUE-1` items (1) and (2) and `B4-ADV-RESIDUE-1` item (4). Reproduced on v0.52.0: `(type Ne (where [s: string] (> (string-length s) 0)))` with `(def-shell nm [n: int] -> Ne (post (>= (string-length result) 1)) "ab")` gives `SOLVER ERROR` (`The sort Str is not numeric`). The payload and `let` forms were measured on earlier versions and not run again.

#### Next action

**PLAN:** Sort refined string payloads and returns, and keep the `Str` sort for a `let` bound to a string variable.

### VERIFY-ASSUMED-EXIT-1

**VERIFY-ASSUMED-EXIT-1** (plain `verify` exits 0 when a stated `post` is only assumed, so a wrong body outside the fragment passes a gate that reads the exit status) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-23

#### Status

**OPEN.** Filed 2026-12-23 from the assessment ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md), decision 2). The user decided that plain `verify` will exit non-zero in this case. Witness on v0.52.0: `(def-shell last-len [xs: list[int]] -> int (post (= result (list-length xs))) (let [[r (list-tail xs)]] (match r ((Success t) (list-length t)) ((Error e) 0))))` is wrong, prints `⚠️ … assumed, not proved`, and exits 0; `--strict-verified-core` exits 1. This is a breaking change. It touches `STRICT-VERIFY-GATE-1`, whose settled design ([`design/verdict-promise-proposal.md`](../design/verdict-promise-proposal.md) §2) leaves the exit status unchanged.

#### Next action

**DECIDE:** Language-team: which exit status, whether an unproved import or an unproved termination also counts, what `--strict-verified-core` then adds, and how existing gates migrate.

### EVIDENCE-MODULES-1

**EVIDENCE-MODULES-1** (separate modules in which proofs are written and checked, for facts the solver cannot prove) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-27

#### Status

**OPEN.** Filed 2026-12-27 on a user decision of 2026-12-26. A proposal exists outside this repository: indexed types and proof terms, allowed only in evidence modules, checked by the compiler and exported to Lean. It would reverse items 2 to 6 of `LLMLL.md` §3.4.2 for these modules only; ordinary modules keep the present rules. What is approved is this row and a design review. No code and no agent trial is approved.

#### Next action

**DECIDE:** Bring the proposal into `docs/design/` and review it (language-team, then professor). Questions to settle: (1) indices are erased, so ordinary code could pass a value at the wrong index; (2) an ordinary lambda given to an evidence function can stop or not end; (3) which assumptions the Lean export may contain, and what an unproved assumption can make reachable; (4) whether an agent trial comes before or after the first stage.

### ADV-RESIDUE-LIST-1

**ADV-RESIDUE-LIST-1** (one checklist for adversary leftovers that fail safe: missing pins, unreachable guards, extra fallbacks and labels) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-23

#### Status

**OPEN.** Filed 2026-12-23 by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)) to replace six rows. New leftovers of this kind are added here, not as rows; a wrong verdict, a crash or a hang on an ordinary program gets its own row. The solver errors on a bool map guard and on string sorts were lifted into `BOOLMAP-GUARD-1` and `STR-SOLVER-SORT-1`.

**Merged 2026-12-23 from `B1-PIN-GAPS-1`.** **OPEN.** Filed 2026-12-08 from the soundness-adversary pass on AoC batch B1 (ADV-B1-1, step 1; F2, step 4); behaviour correct, test gap only. (1) `patch --require-proof` accepted a `letrec` with a false post before `STRICT-LETREC-1`, and now refuses it; no test pins the refusal, so a change that records the letrec fallback for the strict gate only would bring the false acceptance back. (2) Three mutants of `importBodyVCFns` (`ProgramGraph.hs`) survive because an import not at a positive tier is already in `import_assumed_fns`, which fails `✅`, `all_proved` and the strict gate first.

**Next action was:**

**PLAN:** Add a `patch --require-proof` cell over the `L3` letrec fixture of `scripts/tests/test_aoc_b1.py`, and a unit cell that calls `importBodyVCFns` directly on a cache whose import is verified but not body-faithful.

**Merged 2026-12-23 from `B2A-PIN-GAPS-1`.** **OPEN.** Filed 2026-12-08 from the soundness-adversary pass on AoC batch B2a (step 3 F1, step 5 F1-F5); behaviour correct, test gap only. (1) `scripts/tests/test_aoc_b2a_sa_chain.py` (6 cells), `test_aoc_b2a_adv_closure.py` (2) and `test_aoc_b2a_adv_mutants.py` (4) kill mutants M01, M03, M14, M17, M24 and the alias-chain mutant, but no `version-gate.yml` step pins them. (2) The backup filters of `fqDropData` and the routing pass (mutants M02, M05, M07, M08, M09) survive end to end, because routing removes every touching constraint first. (3) The `SCRUT-IF-FREEVAR-1` edit in `buildOpaqueSumBranch` cannot be reached (its scrutinee is always a source parameter), and `B2A-IF-4` is described as testing it while it tests the `bodyToPredM` Result clause.

**Next action was:**

**PLAN:** Pin the three files in a CI step, add an hspec unit cell that calls `fqDropData` on a hand-built `FQFile`, and remove the unreachable edit or say in its comment that it cannot be reached.

**Merged 2026-12-23 from `B2B-ADV-RESIDUE-1`.** **OPEN, low.** Filed 2026-12-10 from the soundness-adversary passes on AoC batch B2b; behaviour correct or fails safe. (1) The adopted files `test_aoc_b2b_adv_s2.py`, `test_aoc_b2b_adv_s7.py`, `test_aoc_b2b_s3_extra.py`, `test_aoc_b2b_adv9_bound_head.py` and the `test_aoc_b2b_adv_s9*.py` files are in no `version-gate.yml` step. (2) The step-6 guard `not (callerBound c')` in `desugarCallCtorEq` and the `bodyToPredM` bound-head guard survive deletion end to end, because `checkBinderNames` and the `%` refusal stop every program first (the second is killed by hspec B2B-ADV-S9-BH-1 only); the proposed unit cell for the first needs `desugarCallCtorEq` and `CallCtorEqCtx(..)` exported. (3) The `CALLEE-POST-CTOR-EQ-1` (b) rewrite keys on the syntactic scrutinee name, so a parameter matched only after a `let` shadows it gives `q$tag` and falls back with `W-FQ-FREEVAR` (fails safe). (4) A `match` on an enum call inside an operator argument, `(+ (match (mode-free x) …) …)`, falls back (`Refused by: match`); the `let`-bound form verifies. **Evidence 2026-12-11** (AoC batch B2c adversary passes; behaviour correct): (5) four mutants of the B2c code survive the suite and cannot be reached end to end, because an earlier check removes their input: `RootCall` guard removed in the call-site alias rule (a `let` alias of a sum parameter is refused first, `Refused by: let`); the outer `_ -> Nothing` of `classifyReturnLeaf` (no other leaf shape reaches it); R1 in the call-site rule and in `callRetRefs` (R3 excludes a function-typed parameter, whose contract has no post); `returnPayloadUnplaced` dropped from the path-loop guard (no return constraint is emitted for an unplaced path, and the fallback still fires). Unit cells that call `classifyReturnLeaf` and `payloadSourceReflexive` directly would kill them. `test_aoc_b2c_adv_s2.py` is in no CI step either.

**Next action was:**

**PLAN:** Pin the adopted files in a CI step, export the step-6 helper and add its unit cell, key the (b) rewrite on the binder, and lower a call match in an operator argument.

**Merged 2026-12-23 from `B4-ADV-RESIDUE-1`.** **OPEN, low.** Filed 2026-12-11 from the soundness-adversary passes on AoC batch B4 (loop run `aoc-b4`) and its doc pass; every item gives a fallback or no verdict, never a wrong one. (1) `scripts/tests/test_adv7_b4.py` (2 cells, the step 7 full pass) is in no `version-gate.yml` step. (2) New in B4 (step 3, F1): an int-valued `match` as an arm of a clause `if` reflects as a bool term, so `clauseIfSort` decides the arm bool and the join is built over int terms; `(def-shell mm [o: Opt y: int g: bool] -> int (post (>= (if g (match o ((Some v) v) ((None) 0)) y) 0)) 0)` gives `SOLVER ERROR` (`Sort mismatch`), where v0.47.1 fell back with `Refused by: if`. The root is older: a bare int `match` in a post already gives `SOLVER ERROR` on v0.47.1. (3) New in B4 (step 4, F1): a map-parameter leaf beside a call to a map callee with no contract falls back with cause `mixed-map-tail` and `Refused by: unclassified` (`nopost_callee_leaf.llmll`); v0.47.1 said `body-outside-fragment`, `Refused by: if`. (4) Pre-existing (step 1 recheck, R1): `(let [(a "ab") (b a)] (string-length b))` gives `SOLVER ERROR` (`Cannot unify`) on v0.47.1 and on the branch. `STRLIT-LET-FACT-1` sorts a `let` bound to a string literal at `Str`; a `let` bound to a string variable still gets `int` from `predSortOf`. (5) By design (plan D7): a clause `if` whose two arms are bare variables is not sorted, so AoC B3, `(def mx [a: int b: int] -> int (post (= result (if (> a b) a b))) (if (> a b) a b))`, still falls back with `contract-post-outside-fragment`, `Refused by: if` (measured 2026-12-12 on the branch build); `(post (= result (max a b)))` verifies. (6) Pre-existing (step 7 observation): `llmll test` accepts `(Success 0)` as a value in a `check`, while `verify` and `check` refuse it ("usable only as a match pattern"). The step 7 surviving mutants (ADV7-F1, ADV7-F2) are killed by the adopted cells C-1b, G-2b, G-4b and `test_adv7_b4.py`.

**Update 2026-12-19** (AoC soundness batch S1, v0.50.0). Item (1) is done: `test_adv7_b4.py` is pinned (`29e5cfc1`). Item (2) is done: `mm` falls back with `Refused by: match` (`90f3299b`, cell `test_cm_b4_if_int_match`). Items (3) to (6) stay open.

**Next action was:**

**PLAN:** Keep the `Str` sort for a `let` bound to a string variable, name the construct in a `mixed-map-tail` fallback, and sort two variable arms of a clause `if` from their declared types.

**Merged 2026-12-23 from `B5-ADV-RESIDUE-1 residue (7)`.** **OPEN, low.** Filed 2026-12-19 when `B5-ADV-RESIDUE-1` closed for items 1 to 6 ([Closed record](closed-rows.md)). A completeness limit, never a wrong verdict: a lambda argument of `list-map`, `list-filter` or `list-sort-by` that holds a partial builtin makes the function fall back (`LAMBDA-BODY-OBLIG-1`).

**Next action was:**

**PLAN:** Translate the lambda's call-pres, or list them as `call-pre unchecked`, instead of falling back.

**Merged 2026-12-23 from `S1-ADV-RESIDUE-1`.** **OPEN, low.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`); every item gives a fallback, a solver error or an imprecise text, never a wrong verdict, and items 1 to 4 and 6 are pre-existing on v0.49.0. Items 1 to 4 and 8 were measured again on `ccfc037c`. (1) `ADV12-STR-PAYLOAD`: a `match` that binds a refined string payload, `(type S (where [s: string] (> (string-length s) 0)))` in `(type R (| K S) (| N))`, gives SOLVER ERROR. (2) A function that returns a refined string, `-> Ne` with a post on `string-length`, gives SOLVER ERROR. (3) `ADV11-BOOLMAP-GUARD`: a body guard that reads a `map[int,bool]` value, `(if (map-get m k) 1 0)`, gives SOLVER ERROR; the call-site form is closed. (4) `ADV13-RENAME-CAPTURE`: a refinement whose `match` binder has the name of the function's parameter, `(type A (where [v: Result[int, int]] (match v ((Success p) (and (> p 0) (is-ok v))) ((Error e) false))))` on a parameter `p: A`, gives SOLVER ERROR at a call. (5) A clause `match` whose arms are all bool variables falls back; v0.49.0 decided it. (6) `ADV13-INTBUILTIN-SCOPE`: a binder `min`, `max` or `abs` blocks that builtin in the whole clause or body, also outside the binder's scope. (7) `ADV10S1-EOP-OPERAND-FALLBACK`: `(let [[and false]] (and and true))` falls back; v0.49.0 proved it. (8) The top-level `builtin-redefinition` message still says "A parameter or let binding may shadow it", which is true only of a plain value. (9) `F8-LABEL`: some fallbacks through a local binder name `let` and not the call.

**Next action was:**

**PLAN:** Sort refined string payloads and returns, and a bool map read in a body guard; rename the refinement's binders before substitution; scope `markIntBuiltins`; correct the message and its copy in `LLMLL.md` §8.5.

**Added 2026-12-27 from `VERDICT-FIXES-1`** (loop run `verdict-fixes-1`); each item fails safe. (1) A true refutation becomes "not proved" when the function reads a part of the payload that the refinement does not cover, such as `(second q)` of a `Result[(Nat, int), string]`; a seed per pair component would keep it. (2) `(match (let [[u (mk x)]] u) …)`, and an `ok` or `err` inside a pair bound by `let`, give `SOLVER ERROR`. (3) An import that calls its own generic is never proved for the importer (`call-pre unchecked: lib.w -> lib.g`). (4) A map bound by `let` whose term names a variable that a later binder binds again falls back, also when nothing reads the map; four cases in about 11,000 generated functions were `✅` on v0.52.0. (5) `check` accepts a pair pattern on a value that is not a pair; `verify` falls back with `let`. (6) A JSON-AST parameter named `kw##data_7` prints as `data_7` in a report, which can be another parameter. (7) `Feasibility.sanitizeId` writes parameter names to z3 with no escape, so a parameter `as` may make that check abstain (read, not run).

#### Next action

**PLAN:** Work through the items below when their code is next touched. The missing CI pins close together when CI runs every solver cell (step 2 of the assessment order).

### BYTES-PARAM-RT-LEN-1

**BYTES-PARAM-RT-LEN-1** (nothing checks a `bytes[n]` parameter's length at run time, so a call the verifier reports as unchecked has no run-time backup) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-20

#### Status

**OPEN.** Filed 2026-12-20 from the step 3 adversary of LAMBDA-BYTES-LEN-1 Rev 1 (finding L2, pre-existing on v0.50.0; `loop-runs/lbl-rev1/step-1/attempt-2/adversary/report.md`). Rev 1 step 3 makes a sized `bytes[n]` parameter's length a declared precondition for `call-pre unchecked`. The comment on `uncheckedCallPres` says that for an unchecked call "the runtime assertion is the only check". That holds for an explicit `pre`, which the generated code checks at entry. It does not hold for the length: no entry check exists. Probe: `mid [b: bytes[32]] -> int (post (= result 32)) (bytes-length b)` reached from a lambda with a `bytes[16]`. `verify` now discloses `call-pre unchecked: h -> mid`; the built program stops with `Postcondition violated in mid`, so only the `post` caught it; with `--contracts none` it would return 16 silently. Related: decision X6 of `design/indexed-types-proposal.md` (libraries keep run-time checks).

#### Next action

**DECIDE:** Add an entry length check for `bytes[n]` parameters when contracts are on (cost: one comparison per call), or state in `LLMLL.md` that the length of a `bytes[n]` parameter is a verifier fact only, with no run-time check. Then fix the `uncheckedCallPres` comment either way.

### LAMBDA-BODY-UNTYPED-1

**LAMBDA-BODY-UNTYPED-1** (a `let`-bound lambda whose untyped parameter is used at one type is applied at another; `check` accepts it and GHC refuses the build) `[CT]`

**Group:** G2 — Diagnostics and one-shot correctness · **Marker:** PLAN · **Filed:** 2026-12-21

#### Status

**OPEN.** Filed 2026-12-21 from the step 4 adversary of LAMBDA-BYTES-LEN-1 Rev 1 (finding A2, pre-existing on v0.50.0; `loop-runs/lbl-rev1/step-2/attempt-1/adversary/report.md`, fixture `a2_int_strlen_preexisting.llmll`). `(let [(f (fn [x] (string-length x)))] (list-map xs f))` with `xs: list[int]` passes `check` on v0.50.0, on the LAMBDA-BYTES-LEN-1 branch and on its step 4 rule, because the body was typed with `x` unknown and is never checked against `int`. GHC then refuses the generated Haskell. Not a false proof: the build fails. The `bytes[n]` and `map[k,bool]` cases are refused by LAMBDA-BYTES-LEN-1; this row is the same gap for every other type.

#### Next action

**PLAN:** Re-check a `let`-bound lambda body against the parameter type at its application, or refuse a used untyped parameter of a `let`-bound lambda passed to a call, with "annotate the parameter".

### SHELL-CALL-PRE-1

**SHELL-CALL-PRE-1** (a call from a `def-shell` body that falls back proves nothing about the callee's `pre`, and `verify` does not say so) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-09-26

#### Status

**OPEN, Part 2 PARKED 2026-10-01 on yield; Part 1 SHIPPED v0.26.14** (`68a1112`): `caller_obligations` now finds a callee reached through `open`, and `verify` prints `call-pre unchecked: <caller> -> <callee>` for each call from an entry-module function with no body VC. [`design/shell-call-pre-1-proposal.md`](../design/shell-call-pre-1-proposal.md) Rev 3, settled 2026-10-01, answered the DECIDE with both shapes (Part 1 discloses, Part 2 proves in a side query) and checks Part 2 against `LLMLL.md` §4.7. **Part 2 was built and decided nothing.** Stage A of [`design/shell-call-pre-1-part2-implementation-plan.md`](../design/shell-call-pre-1-part2-implementation-plan.md) is commit `514057b` on the branch shell-call-pre-1/part2-walker, kept unmerged: a walker over bodies that fall back, a separate kvar-free side query, and a `call sites:` count line. It left every verdict, exit status and main `.fq` unchanged on the nine tool programs.

**Measured on v0.27.0, it decided 0 of 16 call sites** (pathlint 2, sequencer 10, spine 2, wave 2), and no site had a single kept fact. Nine are `unproved (context)`, where the argument comes from a helper with no `post`; seven are `unproved (argument-outside-fragment)`, mostly `list-length` around a `list-filter` or a call. The plan's stop rule (fewer than 3 sites decided) applies, and the extra solver run costs about 40 ms, over the plan's 10% limit on pathlint (+77%) and wave (+67%). Filed 2026-09-26 from [`tools/VERIFICATION.md`](../../tools/VERIFICATION.md) (`3101259`). Measured on v0.26.5: `tools/doc-path-lint/pathlint.llmll`, changed on a copy to call `tally` with `-5` (its `pre` is `seen >= 0`), still verifies `SAFE` with exit 0 and prints no `call-pre obligations` line. A two-module program that makes the same kind of call builds, and the binary stops with `pre-condition failed`, exit 1, so the `pre` survives as a runtime assertion. **Fail-closed at run time, not ruled out statically.** The six `adjudicate` tools and the driver all have this shape: a `def-shell` program over a proved core, so each core's proof rests on a `pre` that no caller proves. **Noted 2026-10-21** by the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder): the three programs print 13 `call-pre unchecked` sites on v0.30.10 (10, 2 and 1). None of them is among the four programs the parked branch measured.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (G6) Consumer evidence for Part 2: a no-post shell that breaks a callee pre gets a clean `✅` (`NOPOST-CALLPRE-HEADLINE-1`); the shared cause is `NOPOST-BODY-VC-1`.

#### Next action

**MEASURE** again when a helper that feeds a measured site gains a `post`: rebuild the parked branch and rerun the stage A gate on the four programs. The yield is limited by the tools, not by the walker: the nine `context` sites need `post`s on their helpers, which is tool work, and spine's `bad-barrier-count` also needs `excluded >= listed-barrier`, which no length fact gives. Stage A was not shipped alone, because its count line adds nothing to the `call-pre unchecked:` line. **Related, considered 2026-10-14 and not filed** (item A of [`design/external-review-v0-29-0-triage.md`](../design/external-review-v0-29-0-triage.md)): ghost-state contracts that check the ORDER of calls in a `def-shell` body hit this row's obstacle first, because a body that falls back carries no VC to thread the ghost value. No row is filed until a count shows how many `def-shell` bodies in `tools/llmll-driver/` sequence two or more order-sensitive calls.

### TRUST-REFUTED-PERSIST-1

**TRUST-REFUTED-PERSIST-1** (an importer renders a refuted callee `asserted`, because `refuted` is never saved) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-15

#### Status

**OPEN**, filed 2026-10-15 from §3.6 of [`design/trust-report-gate-1-proposal.md`](../design/trust-report-gate-1-proposal.md) (Rev 1, settled 2026-10-14), the open gap `TRUST-REPORT-GATE-1` named and left out of its scope. `refuted` is a verify-time status beside the display level and is not saved in `.verified.json` ([`archive/shipped-design-specs/verified-contract-refuted-status-proposal.md`](../archive/shipped-design-specs/verified-contract-refuted-status-proposal.md) §3.2). An importer therefore renders a refuted callee `asserted`; its caller gets asserted-dependency drift, and `--strict-verified-core` refuses it. No path claims `verified` for a refuted callee, so this is a loss of precision, not a soundness hole (professor review H4). HASH-PRE-ASYM's evidence key now covers everything a proof read, which removes §3.2's reason for not saving `refuted` (review H5). **Noted 2026-10-31** by the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md)): a second witness, reproduced on 0.33.2. An importer of a refuted `def-shell` gets `Function bad-inc has an unproven contract (level: asserted)` from `check`. **Noted 2026-10-31** by `ABSTRACTION-VERDICT-1` (v0.34.0): a function the abstraction rule moves to the `abstraction-unsafe` fallback is not `refuted`, and a saved record must not persist it as `refuted`.

#### Next action

**DECIDE:** language-team decision on saving a `refuted` record in `.verified.json`, keyed by `evidenceKey`, so an importer renders the callee `refuted`. The saved meaning is "the body VC is not entailed by the declared contracts": a refuted VC is relative to callee contracts and uninterpreted measures, so it is not necessarily a run-time failure. The change reverses refuted-status proposal §3.2 and cites HASH-PRE-ASYM as the reason the reversal is now safe.

### PBT-SUBJECT-1

**PBT-SUBJECT-1** (`tested` evidence lifts a `post` named by `:subject` whether or not the property states that post) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); swarm F15). Swarm: `codec.encode`'s post is the round trip `decode(encode img) = img`; the trust report shows `post: tested (100 samples)` because a line-length property names `:subject encode`, while the round-trip property itself was skipped (see `PBT-XMOD-CTOR-1`). Not reproduced separately at filing; the mechanism is the documented `:subject` linkage (OBLIG-PBT-4). Related: `PBT-VACUITY-1`.

**Evidence 2026-12-06** (`PBT-XMOD-CTOR-1`, merge `664d7609`): the round-trip property now runs. `llmll test codec.llmll` goes from 1 passed, 3 skipped to 4 passed, so `decode(encode img) = img` is now evaluated and passes. The question below is unchanged: `encode`'s `tested` post is still lifted by the line-length property as well.

#### Next action

**DECIDE:** Whether a property lifts a subject's post only when it entails it (for example, its body contains the post instantiated at the subject's call), or whether the report must print which property backs each `tested` post and `LLMLL.md` §4.4 must say the link is the author's claim.

### TRUST-IMPORT-DEPTH-1

**TRUST-IMPORT-DEPTH-1** (an importer's trust report shows `verified` and no drift when an imported callee rests on an unproved function in its own module) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN.** Filed 2026-12-19, measured on a clean build of `ee9f1266` (v0.49.0). In module `base`, `h` falls back, so its post `(and (>= result 0) (< result 12))` is asserted, and it is false at run time (the body returns 13). `g` has the post `(< result 12)` and the body `(h x)`. An importer has `(def ug [x: int] -> int (post (< result 12)) (base.g x))`. Its `--trust-report` shows `ug` and `base.g` as `post: verified`, prints no drift line, and the JSON gives `effective_level` `verified` and `drifts` `[]`. The same three functions in one file give two drift lines and `verified: 0`. This contradicts the transitive propagation that `LLMLL.md` states ("no `verified` conclusion rests silently on an `asserted` assumption", and the report "computes the transitive trust closure" over all imported modules). Cause, read in the code: `mkEntry` (`TrustReport.hs`) looks up each callee by the name in the source, `h`, while the evidence of an imported module is keyed `base.h`, so the edge is dropped and `transitiveClose` stops at the first imported function. The verdict is not affected: the headline says `1 proved on unproved imported contracts: ug (via base.h)`, and `--strict-verified-core` exits 1. Different from `TRUST-SUMMARY-1` (how the summary counts) and `TRUST-REFUTED-PERSIST-1` (a refuted callee shown as `asserted`).

#### Next action

**PLAN:** Resolve the calls inside an imported module to their qualified names when the report builds its dependency lists; `qualifiedCallGraph` already computes this graph for `partial_fns`. Acceptance: the witness prints the same drift lines for `base.g` and `ug` as the one-file twin, in text and JSON, through one and two levels of import and with an `open` import; a twin whose `h` is proved prints none; check every other reader of the dependency lists, and whether the change moves the importer's stored evidence.

### TRUST-SUMMARY-1

**TRUST-SUMMARY-1** (the trust report's `Summary` counts do not match its own per-function lines) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F13, swarm F19). Netpbm `netpbm.llmll`: 17 rows read `post: tested (100 samples)`, the summary says `tested: 7`; the 10 others have `pre: asserted` and are counted `asserted`, while 17 rows with `pre: asserted \| post: verified` count as `verified`. Swarm: `asserted: 0` while per-function lines say `pre: asserted`. Imported functions are counted in the importer's summary (`main`: `verified: 30`, mostly core modules); reproduced on 0.33.2 with a two-module pair where `top.llmll`'s summary counts `base.get-w` and `base.row-len`. Both examples' READMEs count per row instead.

#### Next action

**DECIDE:** What one summary line counts (a function at its meet, or each channel), and whether imports are counted or listed separately; then make the text and JSON summaries follow it and pin it in the trust-report schema.

### PBT-COMPILED-1

**PBT-COMPILED-1** (a property that calls a Tier 1 export can never be evaluated by `llmll test`) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). The duplicate-file finder's `(for-all [a: string b: string] (= (list-length (sort-strings [a b])) (if (= a b) 1 2)))`, where `sort-strings` calls `haskell.containers`, reports `PBTSkipped`. `llmll test` evaluates properties in the compiler's static evaluator (`LLMLL.md` §10 step 6) and cannot run Haskell code, so this skip is structural, not a missing evaluator case. `PBT-EVAL-PARITY-1`'s branch names the export in `skip_reason`, and the skip still contributes no evidence. **Spec drift:** `LLMLL.md` does not say that a property reaching a Tier 1 call is skipped (§4.4.5, §7). Related: `PBT-CODEGEN-REFINE-1`.

#### Next action

**DECIDE:** Whether `llmll test` gains a compiled mode that builds each property with the program and runs it under GHC, so that Tier 1 calls evaluate with codegen semantics by construction, or keeps `skip`. Either way, §4.4.5 and §7 state what a property over a Tier 1 call earns. The trade is build time per `test` run against no evidence for FFI-reaching properties.

### PBT-CODEGEN-REFINE-1

**PBT-CODEGEN-REFINE-1** (compiled `check` blocks ignore refinement types) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the `PBT-GEN-NEG-1` measurement, following the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). `emitCheck` in [`CodegenHs.hs`](../../compiler/src/LLMLL/CodegenHs.hs) treats a `TDependent` as a plain alias, so a compiled `check` block samples the base type and ignores the predicate, as the static runner did before `PBT-GEN-NEG-1`. Related: `PBT-COMPILED-1`.

#### Next action

**PLAN:** Emit the refinement as a generator filter (§5.2 rejection sampling), sharing `PBT-GEN-NEG-1`'s generator semantics so the two runners sample the same space.

### UNWRAP-OR-LEN-1

**UNWRAP-OR-LEN-1** (a `list-tail`, `list-head` or `list-nth` under `unwrap-or` gets no length lemma, so `(unwrap-or (list-tail xs) xs)` falls back) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-14

#### Status

**OPEN.** Filed 2026-12-14 from AoC batch B5 (loop run `aoc-b5`; user decision 3 of the plan, 2026-12-12: out of B5 scope). After v0.49.0 a `match` on `(list-tail xs)`, `(list-head xs)` or `(list-nth xs i)` carries arm-guarded length lemmas (`LIST-TAIL-MATCH-1`), but `unwrap-or` has no row in the lemma table (`LLMLL.ContainerLength`), so `(unwrap-or (list-tail xs) xs)` still falls back with `app:unwrap-or` in its label. Witnesses `scripts/tests/fixtures/aoc2026/frontend/b5_access.llmll` (`h`, `n`, `t`) and `b5_rec.llmll` (`cnt`) keep that fallback. An agent that wants the length writes the `match`.

#### Next action

**DECIDE:** Whether `unwrap-or` over a `Result` builtin carries the two arm lemmas as an `ite` on the tag, or the row stays out of the fragment and `LLMLL.md` §13.12 says so.

### HEAD-OF-TAIL-CMP-1

**HEAD-OF-TAIL-CMP-1** (the payload of `(list-head t)`, where `t` is bound by a `list-tail` match, cannot be compared, so the function falls back) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-12-19

#### Status

**OPEN.** Filed 2026-12-19 from the reflection design ([`design/reflection-proposal.md`](../design/reflection-proposal.md), M6), measured on a clean build of `ee9f1266` (v0.49.0). Witness: `(def-shell v1 [xs: list[int]] -> bool (post (or result (not result))) (decreases (list-length xs)) (match (list-tail xs) ((Error e) true) ((Success t) (match (list-head t) ((Error e2) true) ((Success b) (<= b 3))))))` falls back with `body-outside-fragment`, `Refused by: app:list-head, app:list-tail`. The same match that ignores `b` is body-faithful, and so is a comparison of the heads of two list parameters. So the label names the matches and not the refused payload. A recursive `sorted` over a list has this shape: it falls back, and its `decreases` is not discharged. Fail-safe: a missed proof, not a false one.

#### Next action

**MEASURE:** Find where the payload of `list-head` on a `list-tail` binder loses its element sort, and whether `list-nth` and a nested `list-tail` lose it too. Acceptance: `v1` and a recursive `sorted` with a trivial post are body-faithful, the `decreases` of `sorted` is discharged, a false post on each is refuted, and the fallback label names the payload when it is still refused.

### LIST-PARAM-LEAF-1

**LIST-PARAM-LEAF-1** (a list parameter returned unchanged, as a whole body or as one `if` arm, sends the function to fallback, so a length post over it is assumed) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN.** Filed 2026-12-19 from the dependent-types probe (see Lever C in the roadmap), measured on a clean build of `ee9f1266` (v0.49.0). `(def-shell idl [x: int xs: list[int]] -> list[int] (post (= (list-length result) (list-length xs))) xs)` falls back with `body-outside-fragment`, `Refused by: var`. In an `if` the label names the wrong term: `(if (<= x 0) (list-prepend x xs) xs)` with the post `(>= (list-length result) (list-length xs))` falls back with `Refused by: app:list-prepend`, while the same function with `(list-reverse xs)` in place of the last `xs` is body-faithful and verified. Fail-safe: a missed proof, not a false one. A wrong body that returns `xs` is also not refuted (exit 0). v0.48.0 fixed the same shape for map and `bytes` parameters (`markTailArrLeaves`, `IF-TERM` batch B4); lists were not in that change. Workaround: `(list-reverse (list-reverse xs))` gives the length fact at a run-time cost.

#### Next action

**PLAN:** Pin a list parameter at a tail position to `result` under its own path condition, as v0.48.0 does for map and `bytes` parameters, and make the fallback label name the refused leaf. Acceptance: both witnesses above verify; each has a twin with a false length post that is refuted, exit 1; census run, because the change moves verdicts; check whether `checker_soundness_version` increases.

### RESULT-LET-SCRUT-LEN-1

**RESULT-LET-SCRUT-LEN-1** (a `match` on a `let`-bound `list-tail`, `list-head` or `list-nth` result gets no arm lemma, so `(let [[r (list-tail xs)]] (match r …))` falls back) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-14

#### Status

**OPEN.** Filed 2026-12-14 from AoC batch B5 (loop run `aoc-b5`, plan Rev 4, accepted by the operator in feedback 4). The arm lemmas of v0.49.0 (D7a) are attached to the `match` guard inside the call's post, and the `ELet` site has no guard, so the let-bound scrutinee stays a fallback: measured on v0.48.0 and the branch, `Refused by: app:+, app:list-tail`. Pinned by `rl_let` in `scripts/tests/test_aoc_b5.py`. Workaround: match on the call directly.

#### Next action

**PLAN:** Carry the arm lemma pair from the `let` site to a later `match` on the binder, guarded by that match's tag, with a refuted twin per builtin; the cone rule of D7a must read the guarded conjunct there too.

### PBT-VACUITY-1

**PBT-VACUITY-1** (`tested` evidence counts vacuous samples: an implication-shape property passes on samples whose guard is false) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-22

#### Status

**OPEN.** Filed 2026-10-22 from the `PBT-GEN-NEG-1` close-out, following the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). `LLMLL.md` §5.1.1 says `DLTested n` counts evaluations, not genuine exercises of the postcondition: under `(if pre then post else true)` every sample whose `pre` fails counts as a pass, and the same section names a coverage-instrumented count as "a possible follow-on". Now that `PBT-GEN-NEG-1` draws signed and refinement-respecting values, the guard rejects a different share of samples, and nothing reports that share. No row covered it.

**Merged 2026-12-23 from `PBT-NOREDUCE-PASS-1`.** **OPEN.** Filed 2026-10-24 from the type-classes value probe of 2026-10-24 (witnesses w6, w9). Measured on a build of `c61486f7`: `(check "bad2 is false" (for-all [i: int] (if (>= i 1) (not (bad2 i)) true)))`, where `bad2` calls the unmodelled `json-serialize`, reports `PBTPassed` with `samples_run` 100 and records a `pbt_witnesses` entry: only the `i < 1` samples reduce. The same property without the guard is `PBTSkipped`. w9, `(= (count-by xs (fn [x: int] 1)) 0)`, false for every non-empty list, passes the same way, because only the empty-list samples reduce. `LLMLL.md` §4.4.5 discards a sample for a failed precondition; a sample that does not reduce is not one. The probe also reports that the give-up diagnostic blames "precondition failures" for non-reducing samples; not reproduced in this pass. **Noted 2026-10-31** by the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md)): a third witness. A swarm property guarded around a call to the nonexistent `map-set` passes and records `tested` (reproduced on 0.33.2; see `UNKNOWN-FN-1`).

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (G1) A pre failure reached through a callee is one way a body does not reduce; see `PBT-CALLEE-PRE-1`.

**Narrowed 2026-12-04:** a sample that runs out of evaluation fuel now makes the property skip (`PBT-FUEL-PASS-1`, closed); a sample stuck on an unmodelled form is still discarded.

**Next action was:**

**DECIDE:** Whether a sample that does not reduce makes the property `skip` (no evidence), or is counted and disclosed separately from precondition discards with a floor on reduced samples. Related: `PBT-VACUITY-1`.

**Merged 2026-12-23 from `CHECK-FIXED-1`.** **OPEN.** Filed 2026-12-09 from the Advent of Code 2026 report (Days 6-9, `LLMLL-FEEDBACK.md` section L), reproduced on v0.46.1 (`b5747717`) on 2026-12-09; item I37. The evaluator runs 100 samples (`nSamples = 100`, `PBT.hs:357`; the report said 1000): fixed-input checks took 50 s to 6 min per agent stage. A check guarded by `(if (= k 0) body true)` with a mutated expected value passed on 2 of 12 seeds (4..15), because `k = 0` is not always sampled, and it records `tested` evidence. Near `PBT-VACUITY-1` and `TEST-FUEL-1` (batch B8b).

**Next action was:**

**DECIDE:** Decide between a fixed-case `check` form that runs once and a sampler that always draws boundary values (0, 1, -1) first; in both, report how many samples a guarded property exercised.

#### Next action

**DECIDE:** Whether `llmll test` counts and reports the samples on which the property's guard held, and whether a pass with fewer than a stated number of non-vacuous samples still earns `tested`. Owner: language-team, with the engineer for the count.

### VERIFY-JSON-TERM-ASSUMED-1

**VERIFY-JSON-TERM-ASSUMED-1** (`verify --json` top-level `termination_assumed_fns` lists proved functions only) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-10-21

#### Status

**OPEN, low.** Filed 2026-10-21 from the `DECREASES-LEN-1` measurement, following the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). `headlineCounts` in [`Main.hs`](../../compiler/app/Main.hs) builds the top-level list from proved functions only, so a module whose recursive functions all fall back reports `termination_assumed_fns: []` there while `trust_report.termination_assumed_fns` lists every one. Measured on v0.30.10: four entries under `trust_report`, none at top level.

#### Next action

**PLAN:** List every function proved only if a called function terminates, or rename the key to say it covers proved functions. Either way, change `verify_json_version`.

### PBT-FN-VALUE-1

**PBT-FN-VALUE-1** (`llmll test` does not apply a named top-level function passed as a value, so a property over such a call is skipped) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-10-24

#### Status

**OPEN.** Filed 2026-10-24 from the `PBT-FN-PARAM-1` close-out. `evalC` applies a parameter bound to a lambda, but a named top-level function passed as an argument does not reduce. Measured on a build of `ee3e8258`: with `(def inc [x: int] -> int (+ x 1))` and `(def-shell app1 [f: (fn [int] -> int) x: int] -> int (f x))`, `(for-all [x: int] (= (app1 inc x) (+ x 1)))` is skipped ("property body did not reduce on any sample (1000 evaluated, 0 returned bool …)"), while the same property with `(fn [y: int] (+ y 1))` passes. A skip earns no evidence, so this is missing evidence, not false evidence. **Noted 2026-10-31** by the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md)): the netpbm blur property `(list-map rows row-map)` was skipped; eta-expanding `row-map` fixed it.

#### Next action

**PLAN:** `evalC`'s `EVar` case reduces a name only from the environment or as a nullary constructor, so `inc` in argument position does not reduce. Give a variable that names a program function a value the evaluator can apply (for example a lambda over its parameters that calls it), so a call through a parameter bound to it reduces, as `PBT-FN-PARAM-1` did for a lambda; add a true and a false regression property.

### POST-CALL-XMOD-1

**POST-CALL-XMOD-1** (a verified imported `def` may be called in a body but not named in a `pre` or `post`) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F2, swarm F4). Posts must restate projections and index formulas in full: the swarm's `kernel.hflip-sample` post writes `3*(w-1-i/3)+(i mod 3)` nine times, and netpbm's `hdr-rest` accessor cannot state what it returns. Minimal witness on 0.33.2: `base.llmll` verifies `(def get-w [p: (int, int)] -> int (post (= result (second p))) (second p))`; an importer's `(def w-of [p: (int, int)] -> int (post (= result (get-w p))) (get-w p))` falls back with `contract-post-outside-fragment; app:get-w`, while the identical body term is admitted.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (B2) The same-file case: `(post (lt result (+ b 1)))` with `lt` a proved lambda-free `def` is `contract-post-outside-fragment … Refused by: app:lt`. The report's largest cost: two of three agents generated their source from Python templates to inline the predicate into every contract (one solution is 23 KB, mostly inlined formulas).

**Marker corrected 2026-12-23.** Settled 2026-12-19 in [`design/contract-call-proposal.md`](../design/contract-call-proposal.md) Rev 2.

#### Next action

**PLAN:** Build the settled design; it waits for the verifier on/off test (assessment order, step 8).

### NO-CONTRACT-RECORD-1

**NO-CONTRACT-RECORD-1** (a function with no contract gets no verification record, so no `def` can call it) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F1). Netpbm had to add a `post` restating the body to every accessor. Minimal witness on 0.33.2: `nc.llmll` = `(def hdr-c [h: (int, int)] -> int (first h))` verifies; an importer's `(def chan [h: (int, int)] -> int (post (>= result 0)) (max (hdr-c h) 0))` fails `check` with `callee 'hdr-c' is not body-faithful and not in the trusted prelude`, and the suggestion "Verify 'hdr-c' with (llmll verify)" has already been followed. The same-module half is `STRICT-SIBLING` (settled by design) and is not this row.

#### Next action

**DECIDE:** Whether a contract-free `def` whose body is in `Σ_auto` gets a record (for example, an inferred post `result = body`), or whether `check` says that a callee needs a contract, instead of telling the user to verify it again.

### SIG-SCALAR-ARM-1

**SIG-SCALAR-ARM-1** (a `Result` or pair that carries a list, an image or a `Command` withdraws the whole function, even when the contract reads only a scalar arm) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F4). Netpbm: `next-int`, `parse-samples`, `decode-body`, `decode-header`, `decode`, `int-args`, `apply-op`, `process` and `step` all report `contract-signature-outside-fragment ... Refused by: guard:signature`, including posts that state only `(not (= e ""))` on the `Error` arm. The swarm's shell sits at 11 of 50 verified, largely on this and `LIST-LEN-AXIOM-1`. It is the documented §5.3.5 boundary (non-`Σ_auto` payloads). Not reproduced separately at filing.

**Evidence 2026-12-09** (Day 7 of the Advent of Code 2026 report, item I39). A recursive shell returning `(map[int,int], int)` is refused at the signature (`contract-signature-outside-fragment`, `guard:signature`), so a memoised recursion that returns its memo and a value has no verified form; agent A defunctionalised it into an int-returning machine with 15 map parameters.

#### Next action

**DECIDE:** Whether a signature with a non-`Σ_auto` component may enter the fragment with that component abstracted (an uninterpreted sort), so a contract over the scalar arm verifies, or the boundary stays and §5.3.5 names it as such.

### ALIAS-SUM-SORT-1

**ALIAS-SUM-SORT-1** (an alias to a user sum is sorted `int`, so liquid-fixpoint crashes) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-04

#### Status

**OPEN.** Filed 2026-11-04 from the `CTOR-FIELD-SORT-1` plan. Measured on main `d5eb7b20`: `(type T (\| Big int) (\| Small int))`, `(type TA T)`, and `(def mk [n: int] -> TA (post (= result (Big n))) (Big n))` stop `verify` with "elaborate solver failed". `typeToSortA` (`FixpointEmit.hs:3398-3430`) follows an alias to a pair but not an alias to a sum, so `result` is sorted `int`. A constructor field typed by such an alias has the same defect, because the field sort follows `typeToSortA` on purpose.

**Evidence 2026-12-31** (loop run `verdict-fixes-2a`, on v0.56.0). The defect is wider: a result typed by any alias or refinement whose solver sort is not `int` stops the solver, also in every file that imports such a function. `typeToSortA` is now in `compiler/src/LLMLL/Emit/Sort.hs`. A fix there alone was tried and taken back: `FixpointEmit.hs` sorts the result of a call and the payloads of a sum or a `Result` without the alias map, so seven small programs lost their verdict. Both parts must change together; with both, 17 programs gave the right verdict. That waits for `EMITTER-STRUCTURE-1` (user decision 2026-12-30).

#### Next action

**PLAN:** Resolve an alias chain that ends in a sum type in `typeToSortA`. This changes binder sorts, so run a byte-identical `.fq` sweep and refute-crux. Acceptance: the witness verifies; a wrong post `(= result (Small n))` is refuted.

### FREEVAR-PARAM-1

**FREEVAR-PARAM-1** (a wrong post is reported assumed when the body uses a parameter the constraint environment lacks) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-11-04

#### Status

**OPEN.** Filed 2026-11-04 from the `CTOR-FIELD-SORT-1` plan. Measured on main `d5eb7b20`: `(def mk [t: T] -> W (post (= result (Wrap (Big 0)))) (Wrap t))` with `(type W (\| Wrap T))`. The post is wrong for `t = Small 0`. `verify` prints W-FQ-FREEVAR and SAFE: the binder `t` is not in the constraint environment, so FQ-FREEVAR-GUARD-1 withdraws the body obligation and the post is assumed. The fallback is disclosed, so this is not a false `verified`, but a refutable post gets no refutation. Not yet known: whether every sum-typed parameter is missing from the environment, or only one used solely in the body.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (F4) A second shape, answering part of the MEASURE: a callee post naming `(string-length s)` gives `W-FQ-FREEVAR … naming s` when the caller's post does not mention `s`; a wrong caller post then exits 0 under `--strict-verify`. Mentioning `s` in the caller's post proves the right program and refutes the wrong one.

#### Next action

**MEASURE:** Find which parameter types are left out of the constraint environment and why, then decide whether the binder is added (the post is then refuted) or the cause is named more precisely.

### PAIR-REFINE-ENTRY-1

**PAIR-REFINE-ENTRY-1** (a refinement on a pair component is neither proved at a call nor assumed in the callee) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-03

#### Status

**OPEN.** Filed 2026-11-03 from [`design/clause-welldef-proposal.md`](../design/clause-welldef-proposal.md) Rev 2 (D6). Settled 2026-11-04: [`design/pair-refine-entry-proposal.md`](../design/pair-refine-entry-proposal.md) Rev 1. Reproduced on v0.35.1, and again on 0.36.0, with `(type Idx (where [i: int] (and (>= i 0) (< i 4))))`. A caller passes `(pair 9 n)` to `h [p: (Idx, int)]`, and `verify` says SAFE, exit 0. In `h`, the post `(< (first p) 4)` follows from the type and is refuted. `(>= (bytes-get b (first p)) 0)` verifies. `resolveAllRefinements` (`FixpointEmit.hs:6313`) returns nothing for a `TPair`, so neither side sees the refinement. `LLMLL.md` does not say whether a pair component is a place where a refinement is introduced and checked.

#### Next action

**PLAN:** A pair component is a place where a refinement is introduced, at any depth, as for a scalar parameter. At a parameter, the component fact joins the effective pre, at the selector path (`first p`, `second (first p)`); at a return, it joins the effective post. Callers prove it, and the callee assumes it. No new syntax or axiom. Hand-written clauses gave the expected verdicts: the call with 9 is refuted, the call with 3 verifies, and the post in `h` verifies. The property-test generator (`PBT.hs`) already reads these refinements. Acceptance: the witness call fails, and the post in `h` verifies. List and map elements stay open in `LIST-REFINE-ENTRY-1`.

**Evidence 2026-12-04** (`PAIR-NEST-PROJ-1` soundness-adversary pass, F3): with `(type Pos (where [x: int] (> x 0)))`, `t: ((Pos, int), int)` and post `(> result 0)`, the body `(first (first t))` fell back (`Refused by: app:first`) and is now refuted, because the component refinement is not assumed. The one-level form was already refuted.

### LIST-REFINE-ENTRY-1

**LIST-REFINE-ENTRY-1** (a refinement on a list element or map value is neither proved nor assumed) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-11-04

#### Status

**OPEN.** Filed 2026-11-04 from [`design/pair-refine-entry-proposal.md`](../design/pair-refine-entry-proposal.md). `list[Idx]` and `map[int,Idx]` have the same gap as a pair component, but a fact about every element is outside the fragment the solver decides, so the pair rule cannot cover them. The property-test generator already respects them.

#### Next action

**DECIDE:** Whether such a type is refused at `check`, kept with a warning that the refinement is not enforced, or enforced through a run-time check.

### WD-PRE-NOPOST-1

**WD-PRE-NOPOST-1** (a function with no `post`, or a `letrec`, gets no `wd-pre`, so its ill-defined `pre` verifies and a caller can prove it at a call) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-05

#### Status

**OPEN.** Filed 2026-11-05 from the `CLAUSE-WELLDEF-1` implementation. The emission gate of [`design/clause-welldef-proposal.md`](../design/clause-welldef-proposal.md) Rev 3 §4.2 emits `wd-*` constraints only for a function whose pre and post both translate, so a function with no `post` gets no `wd-pre`; the engineer reports the same for a `letrec`. Reproduced on a build of `253490b5`: `(def-shell g [m: map[int,int]] -> int (pre (>= (map-get m 3) 0)) 0)` verifies SAFE, exit 0; the same `g` with `(post (= result 0))` is `ill-defined`, exit 1, "the pre of 'g' is not defined where it is evaluated: (map-get m 3) needs (map-has m 3)". So the false call-site discharge of witness xm2 (design §2.3) remains for such a callee: a caller proves the pre from the total encoding, and the run stops in the pre. The run-time guard reports the stop as "Precondition of g is undefined".

#### Next action

**PLAN:** Emit `wd-pre` for every function whose pre translates and that no contract-level guard refuses, with or without a `post`, and for a `letrec`. Acceptance: the no-post `g` above is `ill-defined`, exit 1; a guarded pre (`(and (map-has m 3) (>= (map-get m 3) 0))`) verifies; hspec and pytest pass. Check whether the change needs `checker_soundness_version` "8": a sidecar written under "7" can record a no-post function whose pre is ill-defined.

### POST-CONJ-SPLIT-1

**POST-CONJ-SPLIT-1** (one out-of-fragment conjunct withdraws a whole `post`, including conjuncts that are in the fragment) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Settled 2026-11-04: [`design/post-conj-split-proposal.md`](../design/post-conj-split-proposal.md) Rev 3. Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F6). Every netpbm transform's post is `(and (image-ok? result) (= (img-header result) (img-header img)))`; `image-ok?` folds over a list, so the post is withdrawn whole (`Refused by: app:image-ok?, app:img-header`) and the header half of 8 transforms is never proved. Not reproduced separately at filing.

#### Next action

**PLAN:** As settled in [`design/post-conj-split-proposal.md`](../design/post-conj-split-proposal.md) Rev 3. `verify` splits a top-level `and` in a post into per-conjunct obligations, proves the admitted ones, and reports the rest `asserted` per conjunct. `callee-post-unassumed` then fires when not every conjunct of a callee post was assumed. A partly proved function gets the `CLAUSE-WELLDEF-1` post check and can be `refuted`; a `clause-welldef-unproved` failure falls back the whole function. Ships after `CLAUSE-WELLDEF-1`, with `proof_artifact_version` 0.3.0. At ship, the documentation-lead updates the "drops a conjunct" text (`LLMLL.md:1160`, `docs/getting-started.md:567`) and the W-BODY-FALLBACK sentence.

**Note, 2026-11-07:** `FQ-NAME-COLLIDE-1`, approved for v0.37.1, takes `proof_artifact_version` 0.3.0 and `checker_soundness_version` "8". If it ships first, this row takes 0.4.0 and keeps "8". The settled record still says 0.3.0 and "7" (Rev 3, lines 23, 33, 336, 364 and 450), and it needs an amendment when `FQ-NAME-COLLIDE-1` ships.

### WEAKNESS-MUTANT-1

**WEAKNESS-MUTANT-1** (`--weakness-check` tries only trivial implementations, so a plausible wrong body that satisfies a weak post goes unreported) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); swarm F7). Swarm reviewers found four wrong bodies that verified SAFE against the posts as written (`sample-at` reading out-of-range as 0, `row-sum3` wrong-channel neighbour, `hflip-sample`/`crop-sample` defensive fallback read, `blur-sample` with `cur` for `above`); `--weakness-check` said "No spec weaknesses detected" on each. Hand-written branch mutants and index-valued properties found them. Related: `CDP default-on` (parked), the adversarial spec-weakening benchmark (closed).

#### Next action

**MEASURE:** Run a branch/operand mutation pass over the swarm's four modules and count how many surviving mutants `--weakness-check` reports today versus a mutant-based check; then decide whether the check gains mutants.

### VERIFY-PROGRESS-1

**VERIFY-PROGRESS-1** (`verify` prints nothing while the solver runs, so a long run looks like a stalled one) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-01

#### Status

**OPEN.** Filed 2026-11-01, split from `VERIFY-BUDGET-1` when its limits shipped (merge `fe39c85c`). The limits stop a run that is too long; nothing yet says how far a run that is still going has got. One solver run covers a whole file (`compiler/app/Main.hs`, the `runFQSolver` call in `doVerify`), so a per-function line needs per-function solving or progress from liquid-fixpoint. **2026-11-01:** `VERIFY-MEMORY-1` closed through `FQ-FLAT-NEST-1` without per-function solving, which was not measured; the heartbleed flagship now verifies in 2 s, so the measurement named in this row's PLAN is no longer owed by `VERIFY-MEMORY-1`.

#### Next action

**PLAN:** Measure per-function solving under `VERIFY-MEMORY-1` first. If it lands, print one line per function as each solve finishes (text only; `--json` stays one document).

### REPLAY-CODEGEN-VERSION-1

**REPLAY-CODEGEN-VERSION-1** (proof-artifact replay never compares `codegen_semantics_version`) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-04

#### Status

**OPEN.** Filed 2026-11-04 from the second professor review of [`design/clause-welldef-proposal.md`](../design/clause-welldef-proposal.md). The schema says replay fails closed on a `codegen_semantics_version` mismatch, but `classifyReplay` (`ProofArtifact.hs:283-295`) compares the source hash and the solver metadata only (the schema text: `docs/proof-artifact.schema.json:41`), so an artifact from a different codegen replays as current.

**Merged 2026-12-23 from `REPLAY-VC-BIND-1`.** **OPEN.** Filed 2026-11-07 from the `FQ-OUT-SPECIAL-1` plan. `classifyReplay` (`compiler/src/LLMLL/ProofArtifact.hs:304-319`) compares the soundness epoch, the source hash, the solver metadata and the verdict, but not `paVc` against what this source emits. From reading the code, not run: an artifact whose `vc` is replaced by one with no constraints and whose `solver_result` is `safe` replays as reproduced. The constraint-count check planned in `FQ-OUT-SPECIAL-1` does not catch it, because the expected count comes from the same stored text.

**Next action was:**

**PLAN:** Re-emit the VC from the source at replay and compare, or put a hash of the VC in the evidence key. Add the edited-artifact case as a test. State the effect on `proof_artifact_version`.

**Merged 2026-12-23 from `FIXPOINT-VERSION-1`.** **OPEN.** Filed 2026-11-01. `captureSolverMeta` in `compiler/app/Main.hs` runs `fixpoint --numeric-version`. The installed liquid-fixpoint 0.9.6.3.1 prints `2009-15`, the copyright years, for that flag. The binary contains the string `liquid-fixpoint-0.9.6.3.1`. So `fixpoint_version` in every artifact is the same value whatever version ran, and replay cannot detect a solver change through it. **2026-11-02:** 0.9.6.3.7 prints `0.9.6.3.7` for `--numeric-version` (measured). 0.9.6.3.1 to 0.9.6.3.6 use cmdargs for options, so they are expected to print the copyright string as 0.9.6.3.1 does (not measured).

**Next action was:**

**PLAN:** Probe a field that names the version (check what 0.9.6.3.7 prints after its GetOpt migration), and fail closed on replay when the recorded value is the copyright string. A changed value makes old artifacts fail closed on replay; say so in the release note.

#### Next action

**PLAN:** `classifyReplay` compares `codegen_semantics_version` with `/=` and fails closed on a mismatch, as the schema says. Acceptance: an artifact with a changed value replays as stale.

### FQ-DEBUG-SYMLINK-1

**FQ-DEBUG-SYMLINK-1** (the default `/tmp` copy of the `.fq` text is written through a symlink that another user can plant) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-07

#### Status

**OPEN.** Filed 2026-11-07 from the `FQ-OUT-SPECIAL-1` plan. With no `--fq-out`, `fqPathFor` (`compiler/src/LLMLL/DiagnosticFQ.hs:233-238`) names `/tmp/llmll-<base>-<tag>.fq`, where the tag is a public function of the absolute source path, and the text is written to that path as it stands. Measured with one uid on 0.37.0: a symlink to `/dev/null` planted there before the run is written through, and today it also proves a false program. After `FQ-OUT-SPECIAL-1` the solver reads a private temporary file, so the plant can no longer change a verdict, but it can still overwrite a file the victim can write. Not measured: a plant by another user. macOS has no `protected_symlinks`; Linux with that sysctl on blocks the cross-user form.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (C4) The default copies are never removed: 44,029 `/tmp/llmll-*.fq` files on one machine filled the volume during the reproduction. A cleanup or a size cap belongs with this fix.

**Evidence 2026-12-07** (llmll-raster IMAGE-LIB-2 build, 0.45.0): `fqPathFor` (`DiagnosticFQ.hs:386`) hard-codes `/tmp` rather than `getTemporaryDirectory`, so a caller that sets `TMPDIR` to a larger volume cannot move these copies. About 50,000 `/tmp/llmll-*.fq` accumulated in one day of test runs over many copied trees (one per distinct source path), on a 228 GB system volume that filled. The fix should honour `TMPDIR` as well as clean up. **`TMPDIR` part done 2026-12-08** (`TMPDIR-HONOUR-1`, branch `tmpdir-honour-1/step-1`, unreleased): `fqPathFor` and `runDirFor` take a root from `llmllTempRoot` (`$TMPDIR`, else `/tmp`; an empty `TMPDIR` also means `/tmp`); hspec `TH-1` to `TH-5`. The symlink-safe write and the cleanup are still open.

#### Next action

**PLAN:** Write the default copy to a fresh `openTempFile` in `/tmp` and `rename` it into place, so a planted link is replaced, not followed. Add a planted-symlink test that checks the link's target is unchanged. Security, not verdict.

### FALLBACK-ASSUME-MSG-1

**FALLBACK-ASSUME-MSG-1** (`W-BODY-FALLBACK` says "callers do not assume it" for a contract-post fallback, but the caller's constraints assume the post) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the BYTE-IO step-3 implementation; pre-existing on v0.39.0. Measured on a build of `7c1a02fb`: `(def-shell f [a: bytes[4] b: bytes[4]] -> bytes[4] (post (= result b)) a)` falls back with `contract-post-outside-fragment`, `Refused by: guard:whole-structure-eq`, and the warning reads "so its post is not proved, and callers do not assume it". The caller `(def-shell g [a: bytes[4] b: bytes[4]] -> int (pre (and (= (bytes-get a 0) 1) (= (bytes-get b 0) 2))) (post (= result 2)) (bytes-get (f a b) 0))` has a false post (it returns 1), and it verifies body-faithfully: `g: post: verified (liquid-fixpoint)`, `↳ calls f (pre: —, post: asserted)`, exit 0. So the caller's `.fq` assumes `f`'s post. The trust report discloses the dependency; the warning text contradicts it.

#### Next action

**DECIDE:** Whether the warning text changes to say callers assume the post (the trust-report reading), or callers stop assuming a post that fell back for this cause. Measure first which fallback causes print the "do not assume" text.

### EFFECT-NULLARY-1

**EFFECT-NULLARY-1** (`effect_summary` reports `[]` for a function whose body is a bare nullary command value) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the BYTE-IO step-3 implementation; pre-existing for `wasi.proc.args` and `wasi.clock.monotonic`. `LLMLL.md` §11.2 calls `effect_summary` a sound over-approximation. Measured on a build of `7c1a02fb` with `verify --obligation-report --json`: `(def-shell a [x: int] -> Command wasi.io.stdin-bytes)` reports `[]`, and `(def-shell c [x: int] -> Command (wasi.io.stdin-bytes))` reports `["stdin"]`; the bare `wasi.clock.monotonic` and `wasi.proc.args` report `[]` where the applied forms report `["nondet"]`. `docs/getting-started.md` §4.30 recommends the bare form.

#### Next action

**PLAN:** Give a bare reference to a nullary command constructor the label of its applied form in `ObligationAssembly.hs`, and pin the three constructors in both forms.

### LEAN-STMT-BIND-1

**LEAN-STMT-BIND-1** (`--leanstral` records `verified-lean` for whatever Lean file the model returns: the checked theorem is never compared with the emitted obligation, and axioms are screened by substring only) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from a read of the working copy at v0.40.0. `MCPClient.kernelCheck` runs `lake env lean` on the model's reply as returned and accepts on exit 0 with no `error:`, `sorry` or `admit` in the output; nothing checks that the file proves the theorem `LeanTranslate.translateObligation` emitted. `Main.runLeanstralPipeline` stores the SHA-256 of the EMITTED theorem as `obligation_hash` beside the RETURNED file, and `ProofCache.upgradeLeanstralPosts` raises the post to `verified-lean` (a peer of SMT `verified`) on hash match, prover `leanstral` and `isTaintedProof` false, without re-checking the certificate. So a reply such as `theorem foo : True := trivial`, or one that weakens a hypothesis, would be recorded as `verified-lean`. Axioms: there is no `#print axioms`; `isTaintedProof` rejects the substrings `sorry`, `axiom`, `mock`, `admit`, which misses `native_decide` (`Lean.ofReduceBool`) and `implemented_by`/`extern`, and rejects a valid proof whose comment says "axiomatic". Also: `kernelCheck` ignores its timeout argument (`_timeoutSecs`), so a hanging Lean run blocks `verify`. `LLMLL.md` §5.3.3 says the proof is kernel-checked for a faithfully-translatable obligation; the check does not bind the two. Demo tier only (opt-in, needs an API key and a Lean project), so no corpus result is affected.

#### Next action

**PLAN:** In `kernelCheck`, append `example : <emitted statement> := @<name>` (or compare the elaborated type) so a changed statement fails; run `#print axioms <name>` and accept only `propext`, `Classical.choice`, `Quot.sound`; replace the substring taint with that result; honour the timeout. Hermetic tests on canned Lean output; one live witness where a restated theorem is refused.

### QUAL-PROBE-STOP-1

**QUAL-PROBE-STOP-1** (a stopped qualifier-syntax probe picks the colon syntax, and a correct program fails to verify) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-11-28

#### Status

**OPEN.** Filed 2026-11-28 from the `DIV-VAR-1` step 0 and step 1b runs. `SolverGuard.qualSyntaxFor` probes which qualifier syntax the installed liquid-fixpoint accepts; when the probe is stopped (its time limit, a loaded machine, or Mac sleep) it falls back to the colon syntax of releases before 0.9.6.3.4. liquid-fixpoint 0.9.6.3.7 rejects that file with `unexpected ':' expecting '{'`, so `verify` gives `solver_verdict: error`, exit 1, on a program that verifies on a rerun. It fails closed: no false proof. Seen in the DIV-VAR-1 runs during sleep (`pmset` "Maintenance Sleep"), and the likely cause of a one-off `test_e1_ill_defined` failure.

#### Next action

**PLAN:** A stopped probe decides no syntax: retry it once, then report that the solver probe did not answer, with the guard's limit.

### NOPOST-BODY-VC-1

**NOPOST-BODY-VC-1** (a function with no `post` gets no body VC, so its callee pres, its `decreases` and its core admission are all lost) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items G6, A7, F8, G5), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. One cause, three symptoms. (1) `NOPOST-CALLPRE-HEADLINE-1`. (2) `(def-shell down [n: int] -> int (decreases n) (if (<= n 0) 0 (down n)))` reports `W-DECREASES-UNDISCHARGED … (no-post)` and `SAFE, nothing proved`, exit 0 under `--strict-verify`; with any post the same body is refuted (`descent-condition of 'down' not verified`). (3) `--strict-verified-core` fails every lambda-free no-post shell as `(no-post)`, called or not. The workaround all three report agents found is a trivial post such as `(post (>= result 0))`. Under `--strict-verified-core`, three of the report's six solutions fail on no-post helpers and `list-fold` lambdas. `SHELL-CALL-PRE-1` Part 2 (parked) proves the call-pres of a fallen-back shell in a side query.

#### Next action

**PLAN:** Decided by the user on 2026-12-20: a function with no `post` gets a body VC with `post true`, so its calls and its descent condition are checked. The plan must also settle the report format (the sidecar needs a body-proof flag, `ProgramGraph.hs`) and the census change, because programs that pass today can be refuted. Original question: whether a lambda-free function with no `post` gets a body VC with post `true`, so that call-site pres and the descent condition are checked, and how `--strict-verified-core` then treats it.

### ABSTRACTION-CTRL-DEP-1

**ABSTRACTION-CTRL-DEP-1** (a bug that holds for every value of an abstracted read is reported assumed when the read reaches an `if` guard) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items F1), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. Witness: `(def f [s: string i: int k: int] -> int (pre (and (<= 0 i) (< i (string-length s)))) (post (> result k)) (let [[c (string-code-at s i)]] (if (= c 114) (- k 1) (- k 2))))`. Both branches break the post for every `c`, yet `verify` reports `abstraction-unsafe` (`Refused by: abstraction:app:string-code-at`) and `SAFE … partial`, exit 0 under default `verify` and `--strict-verify`; `--strict-verified-core` exits 1. Without the `if`, or with `c` unused, the bug is refuted. A broken callee pre in the same function is swallowed the same way. The `CALL-RESULT-MARK-1` cone follows control dependence, so the marked `c` reaches every goal under the guard. Precision, not soundness. Workaround: read in one function and update state in another.

**Evidence 2026-12-03** (Day 3 of the external Advent of Code 2026 report, reproduced on `c019d1b4`): (I6) a second shape, reported and not reproduced: a planted bounds bug in a recursive shell with four calls to an enum-returning `def` (`cell-of`) was reported `abstraction-unsafe (abstraction:app:cell-of)`; moving the decoding into a shell with an exact post gave the refutation.

**Evidence 2026-12-09** (Day 9 of the Advent of Code 2026 report, item I48; reproduced on v0.46.1, 9 s). A function whose only failing obligation is a descent condition (a measure built from a helper result whose post leaves one case open) is reported as an `abstraction-unsafe` fallback on an unrelated callee, not refuted; `--strict-verified-core` still fails it. Message side: `FALLBACK-ATTRIB-2`.

**Merged 2026-12-23 from `CONE-DEF-DIRECTION-1`.** **OPEN.** Filed 2026-11-17 from the revised `CALL-RESULT-MARK-1` plan (its Risk 2), before implementation. Under Amendment Rev 2b, a recorded fact `r = Map_select(x, k)` links its symbols in both directions, so a read through a slice in D adds the let-bound index `k` to D, and a later goal over `k` keeps the mark. Witness G1 (`x = w − 1` bound by `let`, read twice from a slice) stays a fallback with exit 0; G1-P, the same program with the index a parameter, is refuted. Confirmed on the implementation (`7c2ee131`, shipped in v0.41.0): `g1_two_reads` stays a fallback and `g1_two_reads_param` is refuted. Precision, not soundness: the run-time check still stops the program with a named error. It mattered for `EXAMPLES-BYTES-1` (closed 2026-11-18), whose new modules avoid the shape: every index is a parameter or a linear term over parameters. `ABSTRACTION-RESULT-LEN-1` is the same question at the return position.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (F1) The control-dependence direction has its own row: `ABSTRACTION-CTRL-DEP-1`.

**Evidence 2026-12-14** (professor consult [`../design/b5-strlit-cone-consult.md`](../design/b5-strlit-cone-consult.md), F3, during AoC batch B5 step 6). Reading a definition `r = f(t1, t2)` of a fresh `r` in one direction only is a definitional extension only while `f` has a single application in the constraint. With two applications `r1 = f(a, b)` and `r2 = f(c, d)`, congruence gives `(a = c ∧ b = d) ⇒ r1 = r2`, so a model that forces `r1 ≠ r2` constrains the arguments, which may lie outside D: the reverse flow this row describes (Ackermann reduction; Bryant, German and Velev, TOCL 2001). A one-direction rule therefore needs the condition "exactly one application of the seed function in the scanned predicates of the constraint". B5 did not need it: a string literal's length became an exact length symbol instead (option (a′)), and the alias rule that closed `ABSTRACTION-RESULT-LEN-1` covers a returned result, not this row's `let`-bound index, which is a `Map_select` definition and not an alias ([`../design/b5-result-alias-consult.md`](../design/b5-result-alias-consult.md), F7).

**Next action was:**

**DECIDE:** language-team. Decide whether a definition `r = t` of a fresh binder links only in the direction `t → r`, so that `k` stays outside D; the realization rule of Rev 2b item 5 covers the byte-range fact on a D array. Witness pair G1 / G1-P. Until it ships, index a slice with a parameter or use the §13.12 callee pattern.

**Merged 2026-12-23 from `ABSTRACTION-RESULT-LEN-1 residue (1)`.** **OPEN.** Filed 2026-12-14 as the residue of `ABSTRACTION-RESULT-LEN-1`, which AoC batch B5 closed for variable results (v0.49.0; [`design/b5-result-alias-consult.md`](../design/b5-result-alias-consult.md), F5, open question 1). Three shapes still fall back, exit 0, with `abstraction:app:<builtin>`: (1) a result that is an `ite` term (B4, `IF-ARG-1`) is not a variable, so it gets no alias; (2) a slice whose bound is a product, such as `(* w (- h 1))` in the Y4M `luma-plane` mutant M3, gets its length lemma rewritten by `MUL-VAR-1`, so there is no exact length definition to carry (cell M3 of `scripts/tests/test_examples_bytes_1.py`, operator amendment 4); (3) a `let` copy of a container is outside the fragment (B5-ALIAS N3 is tested on hand-built constraints). Each is a completeness gap, not a soundness gap.

**Next action was:**

**DECIDE:** language-team: whether an `ite` result gets a per-arm alias (each arm's constraint already holds its own `result = r`), and whether a lemma rewritten by `MUL-VAR-1` keeps an exact length symbol.

**Merged 2026-12-23 from `TABULATE-RESULT-LEN-1`.** **OPEN.** Filed 2026-12-05 from the `IMAGE-LIB-1` plan (amendment 2026-12-01 (b), step 4 finding F-A), measured on llmll 0.43.0. In `ops.llmll` of [llmll-raster](https://github.com/machunter/llmll-raster), `invert` with `(bytes-tabulate (- (bytes-length buf) 1) at-px.invert-at buf w h c)` under `(post (= (bytes-length result) (bytes-length buf)))` exits 0, `asserted`, with `abstraction:app:bytes-tabulate`. `LLMLL.md` §5.3.4 says the length of a `bytes-tabulate` result is exact (`n`), so a failing check that reads only that length should be `refuted` (`ABSTRACTION-LEN-EXACT-1`). The L16 cell notes that `bytes-make` and `bytes-slice` do the same with a wrong result-length post; for `bytes-slice` that is `ABSTRACTION-RESULT-LEN-1` (the post goal is over the result binder, which equals the seed). The cause here is not measured. Fail-safe: the post is assumed, never `verified`. Pinned by cell L16 of `test_image_lib_1.py` in llmll-raster, which accepts `refuted_fns` of `[]` or `["invert"]`.

**Next action was:**

**MEASURE:** Find whether the result-binder link of `ABSTRACTION-RESULT-LEN-1` keeps the mark here; if it does, this row closes with that row's decision. Done when the L16 mutant is `refuted` (exit 1, `refuted_fns == ["invert"]`) and L16 asserts that.

#### Next action

**DECIDE:** language-team, with `CONE-DEF-DIRECTION-1`. Whether a goal that is UNSAFE on both branches of a guard over a marked binder, so that its counterexample does not depend on the binder, is reported `refuted`.

### STRICT-VERIFY-GATE-1

**STRICT-VERIFY-GATE-1** (`--strict-verify` is called "the recommended serious-verify path" but exits 0 and prints `Effective coverage: 100%` when every post is assumed) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items F1, and a finding of the reproduction), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. `verify --help`: "Sugar for --trust-report --weakness-check --spec-coverage --cdp — the recommended serious-verify path". On a function whose post is assumed it prints `Verified: 0`, `Asserted: 1`, `Effective coverage: 100% (1/1)`, exit 0. Wrong programs for `ABSTRACTION-CTRL-DEP-1`, `FREEVAR-PARAM-1`, `ALIAS-TUPLE-RET-1`, `PATH-CAP-TERM-1` and `NOPOST-BODY-VC-1` all pass it; only `--strict-verified-core` fails them. The report's own agent guide told agents that `--strict-verify` proves helpers.

**Marker corrected 2026-12-23.** Settled 2026-12-09 in [`design/verdict-promise-proposal.md`](../design/verdict-promise-proposal.md) Rev 1, section 2.

#### Next action

**PLAN:** Report specified and proved coverage separately and say that the flag is not a gate; settle the exit status with `VERIFY-ASSUMED-EXIT-1` first.

### ALIAS-TUPLE-RET-1

**ALIAS-TUPLE-RET-1** (a refinement alias inside a tuple return type makes a caller's use of the callee's post unassumed) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items A6), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. With `Pos` a refinement alias, a callee returning `(Pos, int)` gives its caller `callee-post fallback: use (post-unassumed:app:step)` and `SAFE partial`; the same code returning `(int, int)` or a bare `Pos` is ✅. A wrong caller post (`>= 1` where the result can be 0) exits 0 under `--strict-verify`.

**Evidence 2026-12-19** (measured on v0.49.0). The same fallback occurs with a nullary sum type in the pair. With `(type St (| Open) (| Closed))`, a callee that returns the unnamed type `(int, St)` gives its caller `Refused by: post-unassumed:app:op`. With `(type P (int, St))` or a refined alias of the pair as the return type, the same code is ✅ (8 of 8 combinations of constructor order, return type and parameter type; 4 of 4 fall back without a name). `(int, int)` and `(int, bool)` are ✅ without a name. Workaround: give the pair type a name.

#### Next action

**MEASURE:** Locate where an alias in a pair component loses its sort or its fact; check the same alias as a sum payload.

### VERIFY-DROPS-PBT-1

**VERIFY-DROPS-PBT-1** (`verify` removes the PBT witness that `llmll test` recorded, and a property over a no-post subject records nothing) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items B8, F7), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. After `llmll test`, the trust report shows `g` as `tested (100 samples)`; after `verify` proves `g` it shows `verified` and `tested: 0`, and the sidecar no longer holds the witness. A property whose subject has no post prints `declares subject "f" which has no postcondition; no slot to lift` once per property and records nothing. Adjacent: `TRUST-SUMMARY-1`, `PBT-SUBJECT-1`.

#### Next action

**DECIDE:** language-team. Whether the sidecar keeps both levels, and whether a property over a no-post subject records evidence (`tested (no spec)`). Print the no-slot diagnostic once per subject (engineer, no decision needed).

### LEMMA-WEAKNESS-1

**LEMMA-WEAKNESS-1** (the weakness check flags a lemma-style function, and CDP marks every recursive `def-shell` out of scope) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items B7, F5), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. A function whose body is the claim and whose post is `(= result true)` gets `Trivial valid implementation: (lambda [...] true)`; a per-argument lemma with post `p < result <= q` and `result mod 6 = t` gets `(lambda [q] q)`, which is its real body. The warning prints the contract as a Haskell value (`Your contract: EOp "=" [EVar "result",ELit (LitBool True)]`). `--cdp` reports `[def-shell-out-of-scope] 0/0` for a fully proved recursive shell. `WEAKNESS-MUTANT-1` is the opposite direction.

#### Next action

**DECIDE:** language-team. A `lemma` form, or a weakness-check exemption for that shape, and the CDP scope for proved recursive shells. Rendering the contract in LLMLL syntax needs no decision.

### REFUTE-ONLY-TEXT-1

**REFUTE-ONLY-TEXT-1** (a function refuted through a refute-only call-pre copy also prints that its post is not proved and that the call is unchecked) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from the `DIV-WD-REFUTE-LOST-1` doc pass (`b0939ef2`, shipped in v0.44.0). Measured on the v0.44.0 compiler with `scripts/tests/fixtures/div_wd_1/vf.llmll` and `vg.llmll`: `g` is refuted, exit 1, with `error: call-site precondition of 'vf.f' not satisfied in 'g'`, and the same output also prints `body-fallback: g`, `W-BODY-FALLBACK g: the post is not proved. … The post stays a run-time check. A strict-core def that calls g will be refused.` and `call-pre unchecked: g -> vf.f`. Each line is true of the copy's design (a SAFE copy proves nothing, so the call stays unchecked), but together they read as if `g` were not refuted. `test_dw_w2a_call_breaking_a_pre_prefix_is_refuted` pins `call-pre unchecked: g -> vf.f`. No wrong verdict.

#### Next action

**PLAN:** When a refute-only copy refutes a function, say so in the `W-BODY-FALLBACK` text (the refutation was found through the callee pre's prefix) and mark the `call-pre unchecked` line `(refuted)`; update the W2-a cell.

### PBT-REFINE-ARG-1

**PBT-REFINE-ARG-1** (`llmll test` passes and records evidence when a call breaks a refined parameter or return type) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-19

#### Status

**OPEN.** Filed 2026-12-19 from the probes of [`design/value-param-types-proposal.md`](../design/value-param-types-proposal.md), measured on a clean build of `ee9f1266` (v0.49.0). With `(type Small (where [i: int] (and (>= i 0) (<= i 9))))`, `(def-shell by-type [i: Small] -> int (post (>= result 0)) i)` and `(def-shell ret-type [i: int] -> Small (post (= result i)) i)`, the properties `(= (by-type 50) 50)` and `(= (ret-type 50) 50)` both pass, and two witnesses are recorded. The twin of `by-type` with the same condition as an explicit `pre` is skipped: `1000 of 1000 samples outside the pre of by-pre`. Refined types are erased at run time (`LLMLL.md` §3.4.5, verify-or-trust), so a built program does not stop either. Related: `REFINED-PARAM-UNCHECKED-1` (the same difference in `verify`), `PBT-CALLEE-POST-1` (explicit posts) and `PBT-CODEGEN-REFINE-1` (generated values only).

**Merged 2026-12-23 from `PBT-CALLEE-POST-1`.** **OPEN.** Filed 2026-12-02 from `PBT-CALLEE-PRE-1`: Part B of [`design/pbt-callee-pre-proposal.md`](../design/pbt-callee-pre-proposal.md), recommended there, was cut by the user for cost. Pre checking alone made `llmll test` over the 121-property census about 1.8× slower (alternating runs: 16–17 s to 29.5–30 s; `day02-c` 5 s to 13 s), past the plan's 50% cut line. Under `--contracts=full` a callee post that fails stops the built program (§4.4.2), so today a property can pass on such a run.

**Next action was:**

**DECIDE:** whether the parity is worth the cost. Measure first: post evaluation cost per call on the same census, and whether caching a callee's pre/post per argument tuple recovers the step-2 slowdown.

#### Next action

**DECIDE:** Whether `llmll test` treats a refined parameter type as a callee `pre` and a refined return type as a callee `post`, or whether the report says that it does not check them. Decide it together with `PBT-CALLEE-POST-1`.

### PBT-GEN-MAP-1

**PBT-GEN-MAP-1** (the PBT generator draws a `map[int,int]` parameter as the int `0`) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from the `PBT-CALLEE-PRE-1` soundness-adversary pass (mutant M13b). A property over a `map[int,int]` parameter receives `0`, so a `map-get` on it reaches the unknown-base arm instead of a map. Samples of the wrong type make every such property vacuous or Stuck.

#### Next action

**PLAN:** draw map parameters as `map-put` chains over `map-empty` (sizes 0..n), with a cell that a `map[int,int]` sample is a map.

### VERIFY-REFUTED-SIBLING-1

**VERIFY-REFUTED-SIBLING-1** (a refuted run reports every proved sibling of the refuted function `asserted`, and writes no sidecar) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-04

#### Status

**OPEN.** Filed 2026-12-04 from the `VERIFY-NOVERDICT-HEADLINE-1` plan, which cut this half of that row (items A4 and F2 of the external Advent of Code 2026 report on v0.43.1). Reproduced on `99b3caa4`: with `(def bad [x: int] -> int (post (> result x)) x)` and `(def good [x: int] -> int (post (>= result x)) x)` in one file, `verify --trust-report` prints `❌ … REFUTED (liquid-fixpoint): bad`, both functions `post: asserted` and `verified: 0`, and no `.verified.json` is written. Measured in the plan (M3): no emitted `.fq` holds a kvar, so liquid-fixpoint's Unsafe constraint-id list separates the proved constraints from the failed ones. No test yet.

#### Next action

**DECIDE:** Keep `verified` for a function whose constraints are all absent from liquid-fixpoint's Unsafe list in a refuted run. The decision is whether a refuted run may write sidecar evidence, and how `refutedClosure` excludes callers of the refuted function.

### BLUR-PRODUCT-LIMIT-1

**BLUR-PRODUCT-LIMIT-1** (the 3×3 blur generator's exact contract falls back, because the product check refuses it) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-12-05

#### Status

**OPEN.** Filed 2026-12-05 from the `IMAGE-LIB-1` plan (amendment 2026-11-30, item 1), measured in its step 3 on llmll 0.43.0. `blur-at` in `at-blur.llmll` in [llmll-raster](https://github.com/machunter/llmll-raster) reads nine clamped neighbours and divides their sum by 9; its post restates all nine source indices from `i`. `verify` falls back with `contract-post-outside-fragment; nonlinear:*` and `W-BODY-FALLBACK` "This constraint is over the limit for products after its equations are applied." (`ProductOverLimit`), effective level `asserted`. `ProductNF` names the limit internally (`refWhy`), but the diagnostic does not print it, and the step did not attribute it: one of `maxDegree` (6), `maxClosure` (256), `maxPolySize` (256) or `maxForms` (32) in `compiler/src/LLMLL/ProductNF.hs`. Fail-safe: the post is assumed, never `verified`. Effect: `blur-at` is exempt from the covered set and from the mutant run, and `ops.blur` is not written.

#### Next action

**MEASURE:** Name the limit that refuses `blur-at`. Then measure whether raising it changes any verdict in the `MUL-VAR-1` and `DIV-VAR-1` witness tables or the fallback census, and what it costs in time and memory on `at-blur`. Done when `blur-at` is `covered` under the default solver limits, or this row records the limit and why raising it is unsafe or too costly.

### IMAGE-SOLVER-MEM-1

**IMAGE-SOLVER-MEM-1** (verifying and refuting the image library's `at` generators needs more than the default 2048 MB of solver memory) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-12-05

#### Status

**OPEN.** Filed 2026-12-05 from the `IMAGE-LIB-1` plan (amendments 2026-11-30, item 2, and 2026-12-02), measured on z3 4.15.4. (1) The seven `at` generators that verify did not fit as one module: six of them stopped at the default (peak 2087 MB after 91 s), and all seven needed `--solver-mem-mb 12288` and 230 s. Each verifies alone, so the library splits them into five modules. (2) `resize-at` alone peaks at 1.90 to 2.06 GB, so `solver-limits.txt` in [llmll-raster](https://github.com/machunter/llmll-raster) raises its limit to 4096 MB. (3) A wrong `crop-at` body that changes only the row stride peaks at 2.05 to 2.48 GB before it is refuted; at the default it stops with exit 5 and nothing proved. Cell L9 of `test_image_lib_1.py` in llmll-raster runs it with `--solver-mem-mb 4096` (`L9_TEST_LIMITS`). Fail-safe: a stopped run proves nothing. In the sampled mutant run, 10 of the 176 covered-function mutants stopped at a resource limit and count against the refutation rate (`RATE.json` in llmll-raster). (4) PNG-FILTER-1 (llmll-raster, 2026-12-15, llmll 0.48.0, z3 4.15.4): the Paeth filter generator `paeth-at` in `at-paeth.llmll` does not verify at the default limits. Four fills in two sandboxes each stopped at liquid-fixpoint's memory limit (about 2.2 GB after 87 to 93 s), and so does the constant body `4`, so the cost comes from the post (its well-definedness obligations dominate the constraint file), not from a body. With `--solver-mem-mb 16384 --time-limit 1500` the same contract verifies exact in 791 s at 6.27 GB; three splits of the body each stopped at the default. A `bytes-tabulate` over `paeth-at` in `pngfilt.filter` gave no verdict in 900 s (417 to 545 MB), a time cost rather than a memory one. The four other PNG generators, with smaller posts of the same index arithmetic, verify in 15 s or less. Evidence: `fills/hole-log.jsonl` and `fills/HOLES.md` in llmll-raster; `paeth-at` stays a typed hole.

**Merged 2026-12-23 from `TABULATE-GEN-COST-1`.** **OPEN.** Filed 2026-12-15 from llmll-raster PNG-FILTER-1 step 5 (llmll 0.48.0, z3 4.15.4), split out of [IMAGE-SOLVER-MEM-1](#image-solver-mem-1) item (4), which records the memory side. `pngfilt.filter` builds its output with a `bytes-tabulate` over the Paeth generator `paeth-at`. Measured while planning, `filter` gave no verdict in 900 s at 417 to 545 MB: a time cost, not a memory one. `paeth-at` alone verifies exact at raised limits (791 s, 6.27 GB at `--solver-mem-mb 16384`). The four other PNG generators, whose posts are smaller, verify inside tabulates in 15 s or less. Fail-safe: a stopped run proves nothing. Evidence: `loop-runs/png-filter-1` plan table and step-5 report (outside the repository); `fills/hole-log.jsonl` in llmll-raster.

**Next action was:**

**MEASURE:** Profile the `.fq` of `pngfilt.filter` with `paeth-at` verified: whether the tabulate site re-expands the generator's `post` per index instead of citing it once, and how the time grows with the post's size. Done when `filter` over `paeth-at` gets a verdict within its module's limits, or this row records why the cost is inherent.

#### Next action

**MEASURE:** Profile the `.fq` of `at-resize`, of `at-crop` with the L9 mutant, and of `at-paeth` with the body `4`: which constraints, and which product or division facts, drive the peak, and whether the cost grows with the number of functions in one file or the size of one post. Done when L9 passes at the default limit, `solver-limits.txt` lists no module and `paeth-at` verifies at the default, or this row records why the cost is inherent.

### IMPORT-CONTRACT-ROOT-1

**IMPORT-CONTRACT-ROOT-1** (a call inside an entry function's `pre` or `post` is not a root when the unchecked edges of reached imports are listed) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the soundness-adversary pass on AoC batch B1 (step 2, LOW-1). `importUncheckedCallPres` seeds its roots from `defsOf entryStmts` (bodies only) and `defMainRefs`; a call in a contract clause, which the run-time contract check executes, is not a root, so the import edges below it are not listed. No false `✅` was found through this path: clause translation sends the function to fallback first. Proposed test: `test_b1adv_contract_reach_not_checkmark` in the step-2 report.

#### Next action

**PLAN:** Seed the import reachability roots with the calls in entry `pre` and `post` clauses, and adopt the adversary's proposed cell.

### SCRUT-RESULT-LET-1

**SCRUT-RESULT-LET-1** (a `match` on a `let`-bound `Result` constructor is refuted when the body relies on the payload: a false refutation) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the AoC batch B2a plan (open question 2) and the step-2 adversary pass (`n5`, `n5top`). `(def-shell f [n: int] -> int (post (>= result 0)) (let [[r (ok 5)]] (match r ((Success a) a) ((Error e) 0))))` is REFUTED on v0.45.2, v0.46.0 and the B2a build, and `llmll test` passes it. The let binder is declared `int` (`_bv_r_0 : { v : int | v = (ok n) }`) and the `Success` payload binder is linked to nothing. It is the `Result` twin of `SCRUT-UNLINKED-REFUTE-1`.

**Evidence 2026-12-27** (loop run `verdict-fixes-1`, step 3). A fix was built and then taken out of the release (`91ef39ee`, reverted by `b5195ee4`): it resolved a `match` on a known `ok` or `err` before emission, and each adversary pass found another correct program that it refuted or that stopped the solver. The defect does not need a `let`: `(match (ok 5) …)` is refuted too, and an alias or a string payload stops the solver. The attempt is on the local branch `wip/scrut-result-let-1` (not pushed). Open there: finding R1 (a safety net refutes a correct body) with a reviewer's trial fix, and R2 (one gate has no test).

#### Next action

**PLAN:** Declare a `let`-bound `Result` value at its datatype sort and link each arm's payload to it, as `SCRUT-UNLINKED-REFUTE-1` does for a user sum; the witness then verifies and its flipped twin stays refuted.

### SCRUT-RECURSIVE-REMATCH-1

**SCRUT-RECURSIVE-REMATCH-1** (a parameter of a recursive sum matched twice is refuted when the body relies on both payloads being equal: a false refutation) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the soundness-adversary pass on AoC batch B2a (step 3, residue older than B2a). With `(type L (| Lf int) (| Nd L))`, `(match s ((Lf a) (match s ((Lf b) (if (= a b) 0 (- 0 1))) (_ (- 0 1)))) (_ 0))` under `(post (>= result 0))` is REFUTED, exit 1; the body is correct. `LLMLL.md §5.3.4` says a match on a sum that reaches a recursive type falls back, so the refutation also disagrees with the spec. `SCRUT-SEEDED-ALIAS-1` gives a value binder only to a non-recursive declared sum.

#### Next action

**MEASURE:** Find why this match is translated instead of falling back as a recursive sum, then decide between the fallback the spec names and a value binder for the recursive case.

### ADT-CARRIER-SORT-1

**ADT-CARRIER-SORT-1** (a sum recursive through a pair or `Result` carrier gets a collapsed field sort, so a function that builds its recursive arm cannot verify) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-09

#### Status

**OPEN.** Filed 2026-12-09 from AoC batch B2b step 3. The latent collapse of ADT-CARRIER-COLLAPSE-1 (closed v0.23.14) became reachable when B2b step 1 (UPPER-BINDER-VERIFY-1) stopped printing a nullary constructor as a free symbol: the FQ-FREEVAR-GUARD-1 fallback that kept the collapsed sort unread was an accident, and hspec ACR-7 and ACR-10 were its tripwires. Measured on the step-3 tree: `collapse-pair.llmll` and `build-result.llmll` became body-faithful and the solver stopped with "Cannot unify int with Tree in `ctor_node (pair2 n ctor_leaf)`" (fails closed; no `examples/` file hits it). The user chose a designed firewall for B2b (constructing a carrier-collapsed sum falls back with a named cause, as matching already does on `admissiblePayload`), which restores the v0.46.1 population. This row is the real fix.

#### Next action

**PLAN:** Compute the carrier field sort alias-aware, so `(| Node (int, Tree))` emits `(Pair2 int Tree)` and `(| Node Result[Tree, string])` a sort that carries `Tree`, then remove the B2b step-3 firewall and flip ACR-7 and ACR-10 to body-faithful. Must-fail twins for each carrier; the soundness adversary checks that a reflected constructor term and the field sort agree.

### PAYLOAD-INTRO-PATH-1

**PAYLOAD-INTRO-PATH-1** (a refined-payload obligation where a sum is built is emitted outside the body VC, so it cannot use the path or the pre, and every non-reflexive case falls back) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-10

#### Status

**OPEN.** Filed 2026-12-10 from AoC batch B2b (step 9, adversary runs 5 and 6). The construction-side obligation of a refined payload (`payload-sub:<callee>`) is emitted with the environment identifiers only, so it is path-blind: v0.46.1 refuted correct calls such as `(g (B 5))` and a forwarded `Result` parameter used only under a guard. v0.47.0 routes every obligation that is not a forwarded parameter with the same declared refinement to fallback (`payload-sub-blind:<callee>`, `Refused by: payload-sub`), so no correct call is refuted, and correct constructions are assumed rather than proved. Cost: `examples/refined-payload/refined-payload-bad-forward.llmll` `forward-bad` went from a true REFUTED to a fallback.

#### Next action

**PLAN:** Emit the payload obligation inside the caller's body VC, under the call's path condition and pre, so a correct construction verifies and a wrong one is refuted; then drop the `payload-sub-blind` routing and restore `forward-bad` to REFUTED.

### NULLARY-UPPER-CALL-1

**NULLARY-UPPER-CALL-1** (a zero-argument call `(K)` to an uppercase function in a contract prints as a constructor symbol and stops the solver) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-10

#### Status

**OPEN, low.** Filed 2026-12-10 from the soundness-adversary pass on AoC batch B2b (step 9, run 2, L4), pre-existing; fails closed. `(def-shell K [] -> int (post (= result 5)) 5)` with `(def-shell g [n: int] -> int (post (= result (K))) (K))`: liquid-fixpoint stops ("The sort func(0 ...) is not numeric"). `markCtorRefs` encodes a constructor reference as `EApp c []`, the same term as a zero-argument call. Pinned as a strict `xfail` in `scripts/tests/test_aoc_b2b_adv_s9_nullary_call.py`.

#### Next action

**PLAN:** Give a constructor reference its own marker term, so an uppercase zero-argument head that is not a constructor takes the ordinary call path; the strict `xfail` then passes.

### CALLEE-POST-CTOR-TERM-1

**CALLEE-POST-CTOR-TERM-1** (a callee post that compares a payload-sum parameter with a payload constructor term `(= p (C e…))` is not assumed at the call) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-10

#### Status

**OPEN, low.** Filed 2026-12-10 from the AoC batch B2b plan (D1, review B1). Step 6 assumes `(= p C)` for a nullary `C` only; `(= bt (Append 3))` stays `callee-post-unassumed` (fails safe).

**Evidence 2026-12-11** (measured on v0.47.1). The `match` form of such a post is not assumed at the call either: with `(post (match op ((Add v) (= result (+ acc v))) ((Sub v) (= result (- v acc)))))` on `apply-op`, the caller `use-plain` falls back with `Refused by: post-unassumed:app:apply-op`. Workaround: match on the operation in the caller and call per arm.

#### Next action

**DECIDE:** Whether to reflect payload constructor terms in an assumed callee post (needs the argument's payload link), or keep it unassumed.

### FQ-TYPE-DASH-SORT-1

**FQ-TYPE-DASH-SORT-1** (a local type whose name holds `-` stops the solver) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-10

#### Status

**OPEN, low.** Filed 2026-12-10 from the AoC batch B2b plan (M8); fails closed. `(type B-t (| Ga int) (| Gb))` with `(def-shell g [a: B-t] -> B-t (post (= result Gb)) Gb)` gives `❌ SOLVER ERROR` on v0.47.0 (re-measured 2026-12-10): the sort name is printed with the `-`, which the `.fq` parser refuses. Two imported types `B-t` and `B_t` collide and fall back (`cx_type_dash`).

#### Next action

**PLAN:** Print a type name through the same mangling as other names, so a dashed local type sorts; keep the collision check for `B-t` beside `B_t`.

### BUILTIN-REFINED-SIG-1

**BUILTIN-REFINED-SIG-1** (each builtin's length fact is written twice, in the body translation and in the clause injector, and only a test keeps the two equal) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-14

#### Status

**OPEN.** Filed 2026-12-14 by user decision of 2026-12-12 (AoC batch B5). B5 put the container length lemmas in one module (`LLMLL.ContainerLength`), which the body arms, the clause injector and the parity check all call. The other builtin facts (the bytes, map and `string-code-at` rows of `LLMLL.md` §13.12) are still read at two sites, and the hspec cell BSL-9 checks that they agree. This row would make that agreement structural. It is not a dependent-type change: the trust channel (run-time axioms, parity cells) and the refutation and fallback rules stay as they are.

#### Next action

**DECIDE:** language-team: a record for one table of builtin refined signatures (length and refinement facts, in the style of Liquid Haskell measures) that `bodyToPredM` and `exprToPredWD`/`injectRangeFactsLabeled` both read, so that BSL-9 body/clause parity holds by construction.

### SMT-STR-SORT-1

**SMT-STR-SORT-1** (no record says why a SAFE answer stays sound now that `Str` is the SMT `String` sort, and no check keeps interpreted string operations out of emitted constraints) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-14

#### Status

**OPEN, low.** Filed 2026-12-14 from the professor consult [`design/b5-strlit-cone-consult.md`](../design/b5-strlit-cone-consult.md) (F4, F5), during AoC batch B5 step 6. On liquid-fixpoint 0.9.6.3.7 the preamble declares `(define-sort Str () String)` and `strLen` as `str.len`, so `Str` is the SMT-LIB string theory, whose alphabet is `0 … 0x2FFFF`; LLMLL strings may hold any code point and lone surrogates. A SAFE answer stays sound because string content reaches the solver only through equality, `str.len` and opaque functions (`strCode`, `llmllStrCat`): an injective renaming of the characters of one run maps it into the alphabet. The argument fails if an emitted constraint ever uses an interpreted content operation. B5 step 6 checked by hand that `llmllStrCat` stays an opaque declared function; the preamble's own `concatString` uses `str.++` in every program, so a check must exclude it.

#### Next action

**PLAN:** Write the argument into `LLMLL.md` §5.3.3, and add a check (a test over the emitted `.fq` and the declarations LLMLL writes, not the liquid-fixpoint preamble) that no emitted constraint uses `str.at`, `str.to_code`, `str.++` or another interpreted content operation.

### NAME-RESOLVE-1

**NAME-RESOLVE-1** (the compiler reads builtins by comparing spellings in about 290 places, so each stage can mistake a user name for a builtin) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-19

#### Status

**OPEN.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`). Nine findings of that batch were one class, a name read by its spelling after a user binder took it: F1, `F8-PARAM-MOD`, `ADV9S1-JSON-BOOLOP`, `ADV10S1-JSON-OP-UNARY`, `ADV10B-FIRST-PARAM`, `ADV11-RESPFACT-SECOND`, `ADV11-MAP-PARAM`, `ADV12-IMPLICIT-CAPTURE` and H4 (a qualified name captured by a local binder). The batch closed each one and refused the shape at `check`, which stops the known cases and does not remove the cause. Design: [`design/name-resolve-proposal.md`](../design/name-resolve-proposal.md) Rev 1 DRAFT (resolve every name once after parsing; a closed `Builtin` sum), with the professor review [`design/name-resolve-review.md`](../design/name-resolve-review.md), "accept with changes".

**Release 1 landed 2026-12-23** in v0.52.0 (merge `b6d7ab3e`; loop run `name-resolve-1`). Design [`design/name-resolve-proposal.md`](../design/name-resolve-proposal.md) Rev 3 SETTLED 2026-12-20 (D1 to D9). A0 `fe9253f4`: one builtin table, `LLMLL.Builtin`, and the spelling lint. A1 `e3c64d0d`, `4d39de14`, `4bb3cb5d`: the typed builtin node `EPrim`, the D4 refusal of a JSON `op` node outside the schema (closes `JSON-OP-LOWER-1`), the D7 refusal of an interface method named like a builtin, the resolver, and canonical type printing (`pbtGeneratorTag` `gen6`). A2 `df04fb96`: the verifier reads resolved nodes, so a user function `rem` is proved. Closure `63319109`: `checker_soundness_version` 23, with adversary fixes `KEY-NAME-QUOTE`, `PAYLOAD-REFL-DEPENDENT` (both false proofs present in earlier releases), the parameter-predicate head scope and the unread-payload fallback. Filed from it: `PAYLOAD-FACT-DROP-1`, `PAYLOAD-MATCH-UNUSED-1`, `WASI-IFACE-BUILTIN-1`, `SPELLING-LINT-SCOPE-1`, `TIMING-TEST-FLAKE-1`.

**Evidence 2026-12-19** (review H9, the solver boundary, which the first phase leaves open). `sanitizeFQId` is not injective, so two names that print alike withdraw a constraint. The constraint value variable is `v` at many sites, and the emitter comments that a parameter `v` would be captured; no witness has been run. The emitter says `result` is reserved, and no rule refuses a parameter of that name outside a `pre`. And `.fq` keywords are not escaped: a value parameter named `mod`, `not`, `data`, `define`, `func`, `forall`, `exists`, `qualif`, `coerce`, `rewrite` or `autorewrite` stops the solver for the whole file (measured on `ccfc037c`).

#### Next action

**PLAN:** Release 2: stages A3 (`Contracts`, `PBT`: the test evaluator, guarded clauses, list cells, `bytes#`) and A4 (`GuardClassifier`, `ObligationAssembly`, `HoleAnalysis`, `LeanTranslate`), and D6 (a parameter named `result`), each with its own plan.

### WEAKNESS-CAPTURE-1

**WEAKNESS-CAPTURE-1** (`--weakness-check` and `--cdp` miss a weak contract when a parameter is named `list-empty`, `list-prepend`, `ok` or `err`) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`), step 13 adversary (`ADV13-WEAKNESS-CAPTURE`, MEDIUM); pre-existing on v0.49.0. `WeaknessCheck.trivialExpr` builds candidate bodies from those heads, and `tryCandidate` type-checks them under the function's parameters, so a parameter of that name makes the candidate fail and it is dropped with no message. Measured on `ccfc037c`: `(def-shell g [list-empty: string] -> list[string] (pre (> (string-length list-empty) 0)) (post (>= (list-length result) 0)) (string-split list-empty ","))` prints `No spec weaknesses detected.`, and the same function with the parameter `zzq` prints `Spec weakness detected`. Step 13's helper marks heads in clauses, and the type checker does not know the marked names, so it does not apply here. No verdict is wrong.

#### Next action

**PLAN:** Build the candidates with heads no parameter can capture, or rename the parameters first, and report a candidate that does not type-check. Adopt `test_adv13_weakness_capture.py` from the step 13 adversary folder.

### FNPARAM-RESULT-MATCH-1

**FNPARAM-RESULT-MATCH-1** (a `match` on the result of a call through a function-typed parameter that returns `Result` stops the solver) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN, low.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`) plan; pre-existing on v0.48.0 and v0.49.0, measured again on `ccfc037c`. `(def-shell g [hd: (fn [list[int]] -> Result[int, string]) xs: list[int]] -> int (post (>= result 0)) (match (hd xs) ((Success v) v) ((Error e) 0)))` gives SOLVER ERROR, exit 1, whatever the parameter's name. It fails closed, and the whole file loses its verdicts.

#### Next action

**PLAN:** Declare the opaque result of such a call at its `Result` sort, or make the function fall back.

### PAYLOAD-MATCH-UNUSED-1

**PAYLOAD-MATCH-UNUSED-1** (a function whose match does not use an unreadable payload falls back anyway) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-23

#### Status

**OPEN, low.** Filed 2026-12-23 from NAME-RESOLVE-1 release 1, step 6 recheck (L1; loop run `name-resolve-1`). Since release 1, `(match (mk (+ cap 7)) ((Success k) 1) ((Error e) 0))` with `post (>= result 0)` falls back (`payload-sub`) where v0.51.0 proved it, because the whole function falls back when a payload fact cannot be read. A true refutation elsewhere in the function is then lost too, reported with exit 0 and a warning. Sound; a completeness loss.

#### Next action

**PLAN:** Fall back only when an arm reads the payload binder, or mark only the arms that need the fact.

## G2 (P1) — Crash-freedom of built programs

**Four open rows since 2026-12-29**, when `FFI-CALLBACK-LAZY-1` was filed from the `REPEAT-CALL-COST-1` adversary pass. Before that, three open rows since 2026-12-14, when `RESULT-LIT-ARM-EXHAUST-1` was filed from AoC batch B5 (step 9). Before that, two open rows since 2026-11-16, when `DELEGATE-RUN-1` was filed from the PL-claims documentation audit. Before that, one open row since 2026-11-03, when `PRE-FAIL-EXIT-1` was filed from the FFI buffer record. Before that, no open rows since 2026-10-31, when `XMOD-POST-RT-1` closed (see [Closed `[CT]` rows](../compiler-team-roadmap.md#closed-ct-rows-moved-out-of-active-items-2026-08-09)). Earlier that day there was one, when `XMOD-POST-RT-1` was filed from the Netpbm codec builds. Before that there were none from 2026-10-24, when `INT-INDEX-WRAP-1` and `EXIT-STATUS-DOC-1` closed (see [Closed `[CT]` rows](../compiler-team-roadmap.md#closed-ct-rows-moved-out-of-active-items-2026-08-09)), and none from 2026-10-13, when `RESULT-CTOR-RRW` closed by design, until `INT-INDEX-WRAP-1` was filed on 2026-10-22. A new row enters when `check` passes and a built program crashes, hangs, or runs with a state it did not declare.

### PRE-FAIL-EXIT-1

**PRE-FAIL-EXIT-1** (a failed run-time `pre` can become a value instead of stopping the program) `[CT][SPEC]`

**Group:** G2 (P1) — Crash-freedom of built programs · **Marker:** DECIDE · **Filed:** 2026-11-03

#### Status

**OPEN.** Filed 2026-11-03 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 2 (DR3, professor H4). `LLMLL.md` says a failed run-time `pre` stops the program. The generated code raises `error`, and two handlers catch it: `llmll_rxTotal` (`CodegenHs.hs:730-736`) turns it into the regex fallback value, and the `EAwait` code (`CodegenHs.hs` near 2346-2349) turns it into `Left (show e)`. So a program can continue with a value its contract excluded. Not reproduced separately at filing.

#### Next action

**DECIDE:** Whether a failed run-time `pre` ends the process (flush, then `_exit(1)`, as the FFI buffer record specifies for a kernel), or the two handlers stop catching contract failures only, and how an awaited task reports one.

### DELEGATE-RUN-1

**DELEGATE-RUN-1** (no component dispatches a `?delegate` or `?delegate-async` hole to the named agent; `LLMLL.md` §11.2 describes one) `[CT][SPEC]`

**Group:** G2 (P1) — Crash-freedom of built programs · **Marker:** DECIDE · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the PL-claims documentation audit, read on `f0aef79c`. `CodegenHs.emitHole` emits `error "delegate: <agent>"` for a `?delegate` with no `on-failure`, the fallback expression itself when `on-failure` is present, and `error "delegate-async: <agent>"` for every `?delegate-async`; `EAwait` wraps `Async.wait` in `try`, so `await` returns `Error` on every run. So `check` and `build` accept a program whose delegation aborts or silently takes the fallback, and the §11.2 outcome table rows "Delegation succeeds" and "Agent unavailable" describe a dispatcher that does not exist. The agent identifier is recorded by `HoleAnalysis` and printed by `llmll holes`; checkout/patch is the only path by which an agent fills the hole.

#### Next action

**DECIDE:** Choose between a run-time dispatcher (a transport, a timeout, a type check of the reply) and narrowing §11.2 to compile-time delegation through checkout/patch, with `?delegate-async` refused at `build`. The documentation pass of 2026-11-16 states the current behaviour and cites this row.

### RESULT-LIT-ARM-EXHAUST-1

**RESULT-LIT-ARM-EXHAUST-1** (a `Result` match with `Success` and `Error` arms whose payloads are literals gets no catch-all in the built program, which can stop with a pattern-match failure) `[CT]`

**Group:** G2 (P1) — Crash-freedom of built programs · **Marker:** MEASURE · **Filed:** 2026-12-14

#### Status

**OPEN.** Filed 2026-12-14 from AoC batch B5, step 9, attempt 3 (implementer report, outside the step's scope). `CodegenHs.isResultExhaustive` treats `Success` and `Error` arms as exhaustive by constructor name alone, so `((Success 0) …) ((Error e) …)` is emitted with no catch-all, and GHC raises a pattern-match failure when the payload is not 0. The verifier does not trust this shape: since v0.49.0 a lambda's `match` counts as covering only with irrefutable payloads (`LAMBDA-MATCH-1`). Not reproduced by this doc pass.

#### Next action

**MEASURE:** Reproduce on v0.49.0 (does `check` accept the shape, and does the built program stop), then make `isResultExhaustive` require irrefutable payloads or emit the catch-all.

### FFI-CALLBACK-LAZY-1

**FFI-CALLBACK-LAZY-1** (a `haskell.*` library can call an LLMLL function with an argument that is not evaluated yet, so a failure in that argument is lost) `[CT]`

**Group:** G2 (P1) — Crash-freedom of built programs · **Marker:** PLAN · **Filed:** 2026-12-29

#### Status

**OPEN.** Filed 2026-12-29, MEDIUM, from the `REPEAT-CALL-COST-1` adversary pass (P1); the same on `b972c682`, before that change. `foldr` is imported from `haskell.containers`, and `use` calls `(foldr (fn [v: string acc: string] (if (= v "b") (need k) "wrong")) "z" m)`, where `m` holds "a" and "b". With a `k` that breaks the `pre` of `need`, the built program prints `wrong` and exits 0. `LLMLL.md` §4.7 says that an argument is evaluated before the call, so it must stop with `Precondition violated in need`. Cause, by reading: `emitFfiBindings` in `CodegenHs.hs` forces the result of an export, and not the arguments that the library gives to a function that it receives. `verify` does not claim a proof here: `use` falls back, and the headline says `partial` and lists `use -> need` as an unchecked call. Only `foldr` was run; every interface entry with a function-typed parameter has the same binding. The comment on `esLengths` in `CodegenHs.hs` relies on arguments being full values; 280 generated callbacks showed no regression from it.

#### Next action

**PLAN:** In `emitFfiBindings`, wrap each function-typed argument so that it forces its own arguments, with the forcer for each type, before it calls the LLMLL function. Adopt `test_ffi_lazy_callback_arg.py` and its fixture from the adversary folder of loop run `repeat-call-cost-1`. Measure the cost on the programs that use `haskell.*`.

## G3 (P2) — One verdict across `check`, `build` and diagnostics

### INPUT-CONTRACT-1

**INPUT-CONTRACT-1** (a program cannot state and check what it assumes about its input, and proofs do not show a wrong assumption) `[SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** MEASURE · **Filed:** 2026-12-23

#### Status

**OPEN.** Filed 2026-12-23 from a proposal written by the Advent of Code 2026 project (`LLMLL-PROPOSAL-INPUT-CONTRACTS.md` in that project), which had not been triaged. It reports that the errors that threatened an answer came from shared assumptions about the input, which neither proofs nor agreement tests caught.

#### Next action

**MEASURE:** Count which of its cases a run-time check of a parsed input would have caught, before any design. Triage after the verifier on/off test.

### RESERVED-NAME-1 residue (2)

**RESERVED-NAME-1 residue (2)** (a `Main.hs` harness local can capture a top-level function of the same name) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** MEASURE · **Filed:** 2026-10-14

#### Status

**OPEN.** Filed 2026-10-14 from `RESERVED-NAME-1` (`0691e19a`). The harness that `emitMainBody` writes binds locals such as `s`, `r`, `line` and `cmd`. `RESERVED-NAME-1` reserves the harness's top-level names and its `where`-bound `loop` and `settle`, but not these locals. A `def-main` field that refers to a top-level function named like one of them may resolve to the local instead. Unmeasured: it is not known whether any field reference sits inside the scope of such a local.

#### Next action

**MEASURE:** For each harness local and each `def-main` field (`:init`, `:step`, `:done?`, `:on-done`, `:status`) in each mode, build a program whose referenced function has the local's name, and record whether GHC rejects it, accepts it with the wrong binding, or accepts it correctly. Add the names that capture to `hsHarnessNames`.

### PROC-BOUNDARY-1 residue (1)

**PROC-BOUNDARY-1 residue (1)** (the proposal's §6.3 `tcWarn` is not built: `:status` names a function with no range postcondition and nothing warns) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN

#### Status

**OPEN.** Residue of `PROC-BOUNDARY-1` (SHIPPED v0.14.85, commit `4e5ff29`; the full record moved to [Closed `[CT]` rows](../compiler-team-roadmap.md#closed-ct-rows-moved-out-of-active-items-2026-08-09) on 2026-09-07). Until the warning exists the `0..255` range binds only where the program writes it, the compiler injecting nothing: an undeclared `:status` outside `0..255` exits 255, or, for a value in `-127..-1`, ends the process with signal `-n` where the host has a signal of that number that ends a process (corrected 2026-10-24 by `EXIT-STATUS-DOC-1`; this cell said 300 truncates to 44 and 256 exits 0, which no build did). The sibling defect `DONE-TYPE-1` has its own row.

#### Next action

**PLAN:** build the §6.3 `tcWarn` of [`design/proc-boundary-1-proposal.md`](../design/proc-boundary-1-proposal.md) Rev 4: fire when `:status` names a function carrying no range postcondition, which needs `checkStatusField` to look up the named function's contract.

### AST-STRICT-KEYS-1

**AST-STRICT-KEYS-1** (a JSON node type the schema closes may drop an unknown key without a message) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** MEASURE · **Filed:** 2026-10-11

#### Status

**OPEN.** Filed 2026-10-11 at the v0.28.1 ceremony from the `AST-RETURNS-KEY-1` fix (`83eaf99`). The schema declares 68 objects `additionalProperties: false`. The reader enforces that for two of them, the `def` / `def-shell` heads and the `let` binding, through `rejectUnknownKeys` in `ParserJSON.hs`; every other object reader takes the keys it knows and ignores the rest. Not measured: which of those readers drop a key that changes meaning (a contract clause or a type annotation, as on the definition head) and which drop only noise. Known keys outside the schema in the committed corpus are all at the document root: `_fixture_note` on three scaffold templates and `module` / `types` on the two ERC-20 benchmark documents ([`design/schema-truth-proposal.md`](../design/schema-truth-proposal.md) §5.4).

#### Next action

**MEASURE:** For each closed object, build a witness with one misspelled key and record whether `check` or `verify` output changes; census the committed corpus for undeclared keys by node type. A node whose dropped key changes a verdict is the next to reject. The document root waits on the `_`-prefixed extension-namespace decision in that proposal's §5.4.

### FFI-XMOD-DUP-1

**FFI-XMOD-DUP-1** (an interface entry and another top-level name of the same name in two modules pass `check`; GHC fails at `build`) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the FFI-TIER1-1 documentation pass, measured on the build of `0c004142`. [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 3 D6 makes the same entry name at two types, or from two packages, `duplicate-definition`. `check` enforces that inside one module only. Module `ma` declares `[take-extension (fn [p: string] -> string)]` from `haskell.filepath`, module `mb` declares `[take-extension (fn [m: map[string, int]] -> hs-int)]` from `haskell.containers`, and the entry module imports both: all three pass `check`, and `build` fails with `Multiple declarations of ‘take_extension’` at `mb.llmll:1:1`. An entry in one module and a `def-shell` of the same name in another fail the same way. Identical entries in two modules build, as D6 says. `checkBuildScope` (XMOD-SCOPE's R1, in [`BuildScope.hs`](../../compiler/src/LLMLL/BuildScope.hs)) reads `moduleDecls`, which lists no interface entry.

#### Next action

**PLAN:** Add each module's interface entries to the R1 declaration table as value names, counting identical entries (same name, package and type) once, as `checkDuplicateTopLevel` does inside one module. Acceptance: both builds above fail `check` with `duplicate-definition`, and two identical entries in two modules still build.

### UNKNOWN-TYPE-1

**UNKNOWN-TYPE-1** (a type name that names no type passes `check`; GHC rejects it at `build`) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** MEASURE · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the FFI-CONV-1 documentation pass, measured on the build of `0c004142`. `(def-shell f [x: Foo] -> int 1)` passes `check`, and `build` fails with `Not in scope: type constructor or class ‘Foo’` in `Lib.hs`. A lowercase name (`foo`) and a qualified name whose module is not imported (`lib.Foo`) also pass. The S-expression parser reads every unknown type name as `TCustom` and never produces `TVar`, and nothing checks that the name resolves. FFI-CONV-1's E20 check refuses only the three `hs-*` names.

#### Next action

**MEASURE:** Census the tracked corpus for type names that resolve to no declaration, builtin type or import, by position (parameter, result, constructor field, alias body), and record whether any tracked program depends on one. Then choose the error kind and report each unresolved name at `check`.

### UNKNOWN-FN-1

**UNKNOWN-FN-1** (a call to a function that does not exist is a `check` warning and a `build` error) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); swarm F16). Swarm: `map-set`, a typo for `map-put`, got only a warning, and a property guarded around it passed and recorded `tested` (`PBT-NOREDUCE-PASS-1`). Minimal witness on 0.33.2: `(def-shell put1 [m: map[int,int]] -> map[int,int] (map-set m 1 2))` gives `✅ unk.llmll — OK ... warning: call to unknown function 'map-set'`, exit 0, while `llmll build` exits 1 with `error: call to unknown function 'map-set'`. Sibling of `UNKNOWN-TYPE-1`.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (B9) `check` prints `✅ … OK (… 1 warning)` and `test` skips, both exit 0, while `verify` treats the same call as an error, exit 1. In a `def` the first error is `callee 'string-index' is not body-faithful … suggestion: Verify 'string-index' with (llmll verify)`, which points away from the cause; a missing `open` gives the same text for an already-verified callee.

#### Next action

**PLAN:** Make an unknown callee a `check` error (holes and forward references aside), matching `build`, as `DUP-DEF-1` did.

### XMOD-PR-POST-1

**XMOD-PR-POST-1** (an imported function whose `post` is a predicate-carrying `?proof-required` fails to build) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the `XMOD-POST-RT-1` plan. `emitDefLogicWith` binds `_result_` and the predicate reads `result`, so GHC reports `Variable not in scope: result :: Integer`. `check` passes. Measured 2026-10-31 on 0.33.3: under `full` and `unproven` an imported `def` and `def-shell` with a carrying-form `post` build and run; under `--contracts none` the imported `def` still fails with `Variable not in scope: result :: Integer` (the `_ppost_` guard reads `result` while the binder is `_result_`).

**Evidence 2026-12-29** (v0.54.0, emitted text read, program not run): in the entry module, `--contracts none` also emits the guard, and before the body. `(def-shell bad [n: int] -> int (post (?proof-required :reason "x" (> n 5))) (spin n))` becomes `(let { _result_ = (spin (n)); _ppost_ = if … } in _ppost_ `seq` _result_)`, so the failed `post` is reported although `spin` never ends. `LLMLL.md` §4.7 says that the body comes first. `EVAL-ORDER-1` does not change this path.

#### Next action

**PLAN:** Bind the name the predicate reads, or route the imported post through the same `wrapPost` the entry module uses after `XMOD-POST-RT-1`. Fixture: an imported `(post (?proof-required :reason "nl" (= result (* x x))))` builds and runs.

### CONTRACTS-NONE-1

**CONTRACTS-NONE-1** (`--contracts none` keeps every `pre` check) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the `XMOD-POST-RT-1` plan. `instrumentStatement ContractsNone` passes the statement through, so `emitDefLogicWith` still emits the native `pre` guard, for the entry module and every import. `LLMLL.md` §4.4.2 says `none` means "No runtime assertions".

**Evidence 2026-12-03** (Day 3 of the external Advent of Code 2026 report, reproduced on `c019d1b4`): (I2, I11) the cost of the kept `pre`: the guide's `(pre (= n (string-length s)))` makes each call O(n), and an index walk quadratic. Agents asked for a flag that drops checks `verify` proved; `--contracts unproven` exists but keeps every `pre` (this row) and an entry-module `post` (`CONTRACTS-ENTRY-STRIP-1`). Merging contracted helpers took one Part 2 from 28.9 s to 18.5 s and another from 4.1 s to 1.3 s.

**Evidence 2026-12-04** (Day 4 section of an external Advent of Code 2026 report (llmll 0.44.0), reproduced on `main` `2ff427e1` with liquid-fixpoint 0.9.6.3.7; I17): a contracted pair check in a byte loop costs about 70 ns (boxed `Integer` plus the `bytes-get` bound check); unrolling 8 ways halved it. One scan took 17.5 s on 1000×1000 synthetic lines.

**Evidence 2026-12-29** (v0.54.0, emitted text): still so in the entry module; `(pre (> n 0))` gives `_pre_ = if (n > (0 :: Integer)) then () else error "pre-condition failed"` under `--contracts none`.

#### Next action

**DECIDE:** Either `none` strips `pre` checks too, as the spec says, or the spec says `none` keeps them. The language-team decides; then one side moves.

### UNPROVEN-ENTRY-1

**UNPROVEN-ENTRY-1** (`--contracts unproven` never strips an entry function's verified `post`) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the `XMOD-POST-RT-1` plan. No build path loads the entry module's `.verified.json`; the stripped set is the union of imported statuses only (`Main.hs`). A `verified`, body-faithful entry function keeps its `post` guard under `unproven`. This errs in the safe direction: the cost is speed, not trust.

**Merged 2026-12-23 from `CONTRACTS-ENTRY-STRIP-1`.** **OPEN.** Filed 2026-11-03 from [`design/clause-welldef-proposal.md`](../design/clause-welldef-proposal.md) Rev 1 (D1). `LLMLL.md:637` says the rule is the same for every module in the closure. Measured: `inc`, with post `(= result (+ n 1))`, is verified and body-faithful, and its post check stays in the generated code of a one-module program. The same function in an imported module is stripped. `instrumentClosure` (`Contracts.hs:182`) builds its status map from the imported environments only.

**Evidence 2026-12-03** (Day 3 of the external Advent of Code 2026 report, reproduced on `c019d1b4`): (I11) the post check after a proved recursive call keeps every proved loop from being a tail call; measured cost and the related `pre` cost are on `CONTRACTS-NONE-1`.

**Next action was:**

**PLAN:** Build the status map from the entry module too, so a verified entry-module `post` is stripped as an imported one is. Ships after `CLAUSE-WELLDEF-1`: today this drift keeps the run-time check of an ill-defined entry-module post, so such a program at least stops; this fix alone would strip that post silently.

#### Next action

**PLAN:** Load the entry module's sidecar behind the same staleness gate `verify` uses, and strip only posts whose evidence passes it.

### TRUST-GAP-PRE-1

**TRUST-GAP-PRE-1** (`check` warns "unproven contract (level: asserted)" at every call to a callee that has a `pre`, even when its post is verified) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F12, swarm F8). Counts: netpbm `geom` 10, `main` 25; swarm `kernel` 14, `codec` 16, `image` 19, `main` 17; every swarm agent grepped them out. `emitTrustGap` runs on `csPre` (`compiler/src/LLMLL/TypeCheck.hs:3225`), and a `pre` is always `asserted`. Following the suggested `(trust f :level asserted)` would understate the evidence. Minimal witness on 0.33.2: `base.row-len` with a `pre` and a verified post (trust report: `pre: asserted \| post: verified`); an importer calling it twice gets two copies of `Function row-len has an unproven contract (level: asserted)`. Distinct from `TRUST-GAP-KEY-1` and `TRUST-LEVEL-FLOOR-1` (closed).

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (F6) The same cause on `verify`'s drift line: `⚠ run is verified (liquid-fixpoint), but depends on dist which is asserted` on a fully SAFE run, only when the caller has no `pre` (one solution shows 17 drifts).

#### Next action

**PLAN:** Drop the `pre` channel from the trust-gap warning (a callee's `pre` is the caller's obligation, discharged or reported by `call-pre` / `SHELL-CALL-PRE-1`), and report the gap once per callee rather than per call site.

### BUILD-EXE-REPORT-1

**BUILD-EXE-REPORT-1** (`llmll build` does not say what the executable is called or where it is) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). On v0.30.10 text output ends `OK Generated Haskell package: DIR`, and `--json build` gives `{"file", "out_dir", "success", "warnings"}`. The executable is named after the module and sits under the output directory's `stack path --local-install-root`, in `bin`; `README.md` shows it only as `stack exec hangman`.

#### Next action

**PLAN:** Print the executable's name and absolute path on the success line, and add an `exe` key to `--json build`.

### JSON-INT-UNBOUNDED-1

**JSON-INT-UNBOUNDED-1** (a JSON-AST `lit-int` above `Int64` is refused although `int` is unbounded) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-23

#### Status

**OPEN.** Filed 2026-10-23 from [`design/decimal-numbers-proposal.md`](../design/decimal-numbers-proposal.md) Rev 1 R1-4, following the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). Measured on `main` `43c8404c`: `{"kind": "lit-int", "value": 9223372036854775808}` is `json-decode-error` (`parsing Int failed, value is either floating or will cause over or underflow`), while the S-expression `9223372036854775808` is a valid `int`. An integral JSON literal pattern above `Int64` also still reads through `Double`. G3: the two front ends disagree.

#### Next action

**PLAN**, after a language-team decision on the bound: read a JSON integer as an unbounded `Integer`, sharing `FLOAT-LIT-1`'s raw-byte number pre-scan. A digit or exponent bound must be decided before this is built, because a `Scientific` exponent of up to 18 digits can build an `Integer` of about 10¹⁸ digits.

### PATCH-EXP-WRAP-1

**PATCH-EXP-WRAP-1** (`llmll patch` still reads a wrapped JSON exponent) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-23

#### Status

**OPEN.** Filed 2026-10-23 from the `FLOAT-LIT-1` hand-off, following the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). `llmll patch` hands `parseJSONASTValue` an already-decoded aeson `Value`, so `FLOAT-LIT-1`'s exponent pre-scan over the raw bytes does not run: a patch op whose value is `1e18446744073709551617` still reads as `10`, where a whole `.ast.json` file gives `float-literal-range` (measured by the engineer). G3: the patch path and the file path disagree.

#### Next action

**PLAN:** Run the pre-scan on the patch document's raw bytes before decoding, or carry the original number text to `parseJSONASTValue`, so both paths give `float-literal-range`. Add a patch-op regression case.

### PATCH-SEXP-1

**PATCH-SEXP-1** (the hole protocol takes only JSON-AST, and a contract fix restarts it) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-11-02

#### Status

**OPEN.** Filed 2026-11-02 from the Y4M probe ([`examples/y4m/FRICTION.md`](../../examples/y4m/FRICTION.md) F6). `llmll checkout` and `llmll patch` work on `.ast.json` only, and a patch value is a JSON-AST node, while an agent writes S-expressions: the probe needed a 160-line driver (`examples/y4m/tools/fill.py`) that emits a copy of the source with one hole filled and sends the node at the hole's pointer. A patch can only fill a hole, so one contract change (F4) meant a new `.ast.json` and a refill of all 8 holes of the module. Nothing prints a patched `.ast.json` back to `.llmll`.

#### Next action

**DECIDE:** Whether `patch` and `refine` accept an S-expression fill value, whether a `.ast.json` to `.llmll` printer ships (and must round-trip), and whether a contract edit can keep the fills of holes whose contracts did not change.

### PATCH-LOCK-1

**PATCH-LOCK-1** (two `llmll patch` runs on one module lose a fill and both report `PatchSuccess`; sibling holes cannot be patched in turn without a new checkout) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-05

#### Status

**OPEN.** Filed 2026-12-05 from the llmll-raster `IMAGE-LIB-2` plan, which needs a swarm that fills one module's holes in parallel. The header of [`../compiler/src/LLMLL/PatchApply.hs`](../../compiler/src/LLMLL/PatchApply.hs) says an advisory flock is held for the whole read, verify and write cycle, but `applyPatchWithMode` takes no lock: it checks the token's source hash (`checkStaleness`), reads the whole `.ast.json`, re-verifies (seconds to minutes), then writes the whole file (`BL.writeFile`) and the lock file (`saveLock`). The flock in `Checkout.hs` covers `checkout` only. Measured on v0.45.0 with a module of two `def`s, each body a hole (`?a`, `?b`), both checked out first. (1) **Concurrent:** two `patch` runs started together both returned `PatchSuccess` with `body_faithful: true`, and the file afterwards still held one of the two holes (three of three runs; which hole survived varied). A reported success whose fill is not in the file. (2) **In turn:** after `?a` was patched, the patch of `?b` with its own token got `PatchAuthError` "obligation context is stale — re-checkout required (source file changed)": the staleness hash covers the whole file, so any fill invalidates every other open token of the module. A checkout locks one hole, but in effect only one hole per module can be in flight. Not a wrong verdict: `holes` and `verify` see the lost fill as a hole.

#### Next action

**PLAN:** (a) Hold an exclusive flock on the module (the same lock file `checkout` uses) from the staleness check to the end of the write and the `saveLock`, in `patch` and `refine`, as the header says; a patch that waits gets the file as the earlier patch left it. Witness: the two-hole race above fills both holes, or the second patch fails with a stated error, never a lost fill with `PatchSuccess`. (b) Decide whether a token stays valid across a sibling fill: scope the staleness hash to what the hole's obligation reads (its own `def`, the contracts in scope, the imports' sidecars) instead of the whole file, so a swarm can patch sibling holes in turn without re-checkout. (b) is a design question for the language team; (a) does not wait on it.

### HOLE-CONTRACT-RENDER-1

**HOLE-CONTRACT-RENDER-1** (a contract with a `match` reaches the agent in the compiler's internal form, in the `checkout` brief and the obligation report) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-20

#### Status

**OPEN.** Filed 2026-12-20 from [`design/impossible-cases-note.md`](../design/impossible-cases-note.md) §6, measured on v0.49.0. For a `pre` `(match c ((OpenConn s) true) ((ClosedConn) false))`, the `checkout` field `contract_pre` is `EMatch (EVar "c") [(PConstructor "OpenConn" [PVar "s"],ELit (LitBool True)),(PConstructor "ClosedConn" [],ELit (LitBool False))]`. `postcondition_goal` has the same form. `LLMLL.md` §11.2 says both are S-expressions. **Cause:** `exprToSExpr` (`FixpointEmit.hs`) has cases for variables, literals, applications, operators and holes, and ends with `exprToSExpr e = T.pack (show e)`. That line is unchanged in v0.50.0, which was read and not run. `checkout`, the obligation report and the available-function list all use this function. Not a wrong verdict. Witnesses: `c_hole.llmll` and `r_hole.llmll` in `experiments/value-types-1/impossible-cases/`.

#### Next action

**PLAN:** Give `exprToSExpr` a case for every constructor that a contract can hold (`match` and `let` first), and remove the `show` fallback or make it visible. Test: the text of each contract form parses back to the same expression. Obligation ids hash this text (`ObligationAssembly.hs`), so the ids of contracts with a `match` change once; say so in the release notes.

### HOLE-IF-POINTER-1

**HOLE-IF-POINTER-1** (`checkout` of a hole inside an `if` gives no scope, no functions, no type definitions and no type, because two modules spell the branch differently) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-20

#### Status

**OPEN.** Filed 2026-12-20, found while filing `HOLE-BRANCH-TYPE-1`. Measured on v0.49.0 with `(if (> n 0) ?a 0)` in a function that returns `int`. `typecheck --sketch` gives the hole the type `int`, its scope, and the pointer `/statements/1/body/then`. The JSON-AST names that position `/statements/1/body/then_branch` (`AstEmit.hs`, `ParserJSON.hs`, `HoleAnalysis.hs`), and `checkout` is called with that pointer. It finds no sketch entry, so `in_scope`, `available_functions`, `type_definitions` and `expected_return_type` are all absent, with no warning. A hole after a `let` in the same file has its scope. **Cause:** `TypeCheck.hs` uses `withSegment "then"` and `withSegment "else"` in its `if` cases; the v0.50.0 source still does. An agent that fills such a hole works without the names that it may use. Not a wrong verdict.

#### Next action

**PLAN:** Use `then_branch` and `else_branch` in those segments. Test: for a program with a hole in every expression position, each pointer that the sketch reports exists in the JSON-AST, and `checkout` at that pointer returns a scope. Make `checkout` say so when the sketch has no entry for a hole.

### HOLE-BRANCH-TYPE-1

**HOLE-BRANCH-TYPE-1** (`checkout` gives no `expected_return_type` for a hole inside an `if`, after a `let`, or in a `match` whose branches are all holes) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-20

#### Status

**OPEN.** Filed 2026-12-20 from [`design/impossible-cases-note.md`](../design/impossible-cases-note.md) §6, measured on v0.49.0 with nine functions of declared return type `int` or `Conn`. The field is present when the hole is the whole body, and for a `match` branch when another branch is not a hole. It is absent for a `match` whose branches are all holes, for a hole in an `if`, and for a hole after a `let`. The declared return type fixes the answer in each case. **Cause (read, not traced):** `TypeCheck.hs` checks a body against the declared type only when the body itself is a named hole; every other body is inferred, so the declared type does not reach the hole. A hole in an `if` has a second cause, `HOLE-IF-POINTER-1`, which must be fixed too. An agent loses the type in exactly the case where a function is sketched as branches first. Not a wrong verdict.

#### Next action

**PLAN:** Pass the declared return type down through `let`, `if` and `match` to a hole in tail position, for the sketch only, so that inference and its messages do not change for a program without holes. Test: the nine functions of this record each give the declared type, and a hole that is not in tail position gives none that is wrong.

### MOD-SPELLING-1

**MOD-SPELLING-1** (`mod` parses as an application, so a refused `mod` in a `def` passes `check`, while a refused `*` or `/` is a core-grammar error) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-10-24

#### Status

**OPEN.** Filed 2026-10-24 from `SIGMA-CONST-ARITH-1`'s risk 3, re-measured at its close. Measured on a build of `c61486f7`: `(def f [x: int y: int] -> int (mod x y))` passes `check` and falls back silently (`body-fallback: f`, no warning); `(def f [x: int y: int] -> int (* x y))` fails `check` with "body contains non-core syntax". `isOperator` in `Parser.hs` lists `*` and `/` but not `mod`. **Noted 2026-10-31** by the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md)): a variable-divisor `mod` passes `check` and falls back at `verify`, while `(* c w)` is a core-grammar error in a body and accepted in a contract.

#### Next action

**DECIDE:** Make `mod` an operator (a refused `mod` in a `def` becomes a core-grammar error, which breaks programs that build), or keep the two spellings and make the refused-`mod` fallback in a `def` warn.

### NEWTYPE-MATCH-1

**NEWTYPE-MATCH-1** (a `match` over a one-constructor sum is rejected in a `def` as non-core syntax) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-24

#### Status

**OPEN.** Filed 2026-10-24 from the type-classes value probe of 2026-10-24 (witnesses w10 to w12). Measured on a build of `c61486f7`: `(type Dec (\| Dec int))` with `(def dec-raw [d: Dec] -> int (match d ((Dec n) n)))` fails `check` with "body contains non-core syntax"; `(type Dek (\| MkDek int))` fails the same way; a two-constructor `Box` matched the same way passes. `LLMLL.md` §4.1 admits an n-arm sum `EMatch` over an admissible user ADT "of any arity". Affects a `def`-level decimal wrapper (`DECIMAL-1`).

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (B10) A second consumer, with a pair payload: `(type Slot (\| Slot (int,int)))`. Separately, a pair payload in a two-constructor sum falls back in `verify` with `Refused by: match-payload-sort`.

#### Next action

**PLAN:** Admit a one-arm match over an admissible single-constructor sum in `isCoreBodySyntactic`, with the body VC the n-arm path already emits; keep w11 as the control.

### CORE-SYNTAX-MSG-1

**CORE-SYNTAX-MSG-1** (the non-core-syntax error does not name the construct, and the callee-admissibility error repeats for each call site) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-24

#### Status

**OPEN.** Filed 2026-10-24 from the type-classes value probe of 2026-10-24. Measured on a build of `c61486f7`: every `def` refusal prints the fixed list "lambda, do, await, non-linear arithmetic, or unrestricted match" without saying which one (w10: it was a one-arm match); `(def f [x: int] -> int (+ (h x) (h x)))` with `h` a local `def-shell` prints the callee-admissibility error twice, once per call. Minor. **Noted 2026-10-31** by the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md)): about 60 copies of the callee-admissibility error in one netpbm file (reproduced on 0.33.2: two call sites, two copies), and the swarm's `(* c w)` / `(/ i c)` refusals name no term.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (B1) A second consumer: three call sites gave three copies of the callee-admissibility error.

#### Next action

**PLAN:** Name the refused construct and its position in the non-core-syntax error, and report a callee-admissibility error once per callee.

### REFUTE-LOC-1

**REFUTE-LOC-1** (a refuted body names neither the clause, the arm nor a counterexample) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); swarm F10). Rediscovered by 3 to 6 swarm agents; with 9- to 15-clause posts, finding the failure meant bisecting the post by hand. Minimal witness on 0.33.2: `(type T (\| A) (\| B) (\| C))`, `(def code [t: T] -> int (post (and (>= result 0) (<= result 1))) (match t ((A) 0) ((B) 1) ((C) 2)))` gives `body verification of 'code' failed (else-branch does not satisfy postcondition) (constraint #2)`: a `match` arm reported as "else-branch", no failing conjunct, and `#2` maps to nothing in the source.

#### Next action

**PLAN:** Carry the source position of each constraint's branch (naming `match` arms by constructor) and the post conjunct into the constraint tag, print them, and print the solver's model for the refuted constraint when it has one.

### FALLBACK-ATTRIB-2

**FALLBACK-ATTRIB-2** (`Refused by:` names desugared or container terms, a verified callee, or one cause of several) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F6 and F16, swarm F17). Follow-up to `FALLBACK-ATTRIB-1` (closed 2026-10-30; its `if`-container case is fixed and is not regressed). Witnesses: `parse-nat` and `problem-message` list `app:list-empty, app:list-prepend`, which come from the desugared list literal `[what " is not ..." tok "'"]`; a nested projection is reported as `pair` (swarm) or `app:first`; a whole family of shell functions shows only `guard:signature` with no type named; `Refused by: app:image-ok?, app:img-header` names the verified `img-header`; only the first cause is listed, so a body's own `list-map`, `lambda` are hidden behind a contract cause. Reproduced on 0.33.2: `(def hw3 [h: (int, (int, int))] -> int (post (>= result 0)) (max (first (second h)) 0))` reports `Refused by: app:max`, while `max` is admitted in the let form of the same body.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (A3, G2, F3) New shapes: `(+ 1 (sm r))` over `list-tail` blames `app:+, app:list-tail`; a nested projection in an argument blames `app:+`, or the whole call (`Refused by: app:e1`, where `e1` is the callee and the refused term is its argument `(first (second t))`); a let-bound nested projection blames `let`; a `string-length` guard blames `if`, and with a `string-code-at` read in the body the blame moves to `app:string-code-at`, which is not the term to change.

**Evidence 2026-12-09** (Days 6-9 of the Advent of Code 2026 report, items I31, I44, I48; reproduced on v0.46.1). A `map-has` refusal inside an `and` is blamed on `app:and`. A post with `mod` by a variable and no `/` falls back with `abstraction:nonlinear:/` (the text says "A division is in the failing constraint"). A failed descent obligation in `prop2` (Day 9, a helper post left one case open) is reported as `(abstraction-unsafe) Refused by: abstraction:app:and-bit` with the hint to let-bind equal calls to `and-bit`; following the hint changes nothing. The message should name the failing descent constraint and give the let hint only when two equal calls exist.

**Evidence 2026-12-11** (AoC batch B4, step 6, attempt 2). The label walker (`bodyRefusalLabels` / `innerRefusals`) reports a construct that did not refuse. On v0.47.1, `cr` in `scripts/tests/fixtures/aoc2026/frontend/g2b.llmll` falls back with `Refused by: app:string-code-at`, but the refusing term was the guard `(>= i (string-length s))`: `strArgTerm` translates `string-code-at` on a string parameter, and `cr2`, the same read under an int guard, is body-faithful on v0.47.1. On v0.48.0 the guard is exact and `cr` verifies, so this witness no longer shows the defect; the walker itself is unchanged. A second B4 finding: a map-parameter leaf beside a call to a contract-less map callee now falls back with `mixed-map-tail` and `Refused by: unclassified` (`B4-ADV-RESIDUE-1`).

#### Next action

**PLAN:** Map labels from desugared terms back to the source form, name the refused type in `guard:signature`, leave admitted callees out of the list, and list body causes alongside contract causes.

### PARSE-NEST-MSG-1

**PARSE-NEST-MSG-1** (an unbalanced parenthesis or a misplaced clause is reported far from its cause, with a hint about top-level forms) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F8, swarm F9). Swarm agents saw three misleading messages for one missing paren deep in a long post: `reserved word post used as identifier`, `unexpected '('` at the next top-level form, and `unexpected ")"` past the mistake; every agent ran a Python paren counter before `check`. The hint "use def, def-shell, type, import, or check at the top level" never helped. Reproduced on 0.33.2: a `post` with one `)` missing, followed by `(pre ...)`, gives `reserved word post used as identifier` at the `post` keyword; `(post ...)` written before `(pre ...)` gives `reserved word pre used as identifier`.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (F8) A paren mismatch inside a `post` gives `reserved word post used as identifier` and the top-level-forms hint.

#### Next action

**PLAN:** When a clause keyword appears where an expression is expected, report the unclosed form that swallowed it (its opening position) and, for clause order, say that `pre` precedes `post`; drop the top-level hint inside a definition.

### FFI-BYTES-1

**FFI-BYTES-1** (the Tier 1 boundary has no type for `ByteString`) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Rev 2, "FFI boundary". `bytes[n]` cannot type a `ByteString` result, so `Data.ByteString` exports are unreachable ([`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 3, D10).

#### Next action

**PLAN:** Step 4 of the BYTE-IO ship order, in either order with `BITWISE-WIDTH-1`. `bytes` crosses the Tier 1 boundary as strict `ByteString` with no converter, in parameters and results; `bytes[n]` stays refused in a result. Update the reach table: `reverse`, `append`, `isPrefixOf`, `isSuffixOf`, `isInfixOf`, `null`, `length` through `hs-int`. Depends on `BYTES-UNSIZED-1`. Amended by [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3, Part 2: a `bytes` result from a Tier 1 export carries no length fact other than the target-width bound; the caller gets a length only from `bytes-length` at run time, or from `FFI-CONTRACT-1` when that row ships.

### CORE-ADMIT-CAUSE-1

**CORE-ADMIT-CAUSE-1** (the strict-core refusal of a caller names the callee's product, not the cause of the callee's fallback) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-11-14

#### Status

**OPEN.** Filed 2026-11-14 from the `MUL-VAR-1` implementation ([`design/mul-var-proposal.md`](../design/mul-var-proposal.md) Rev 3a, "Caller, at core admission"). A `def` that calls an imported callee with a sidecar entry that is not admissible and a product in its body or contract gets `core-membership-violation`: `def 'c': callee 'm.f' was verified but is not body-faithful. Its body holds a product of two non-constant terms at (* x (* x x)); verify may fall back on such a product.` (`mkCoreMembershipNonlinear`, `compiler/src/LLMLL/Diagnostic.hs`; pinned in `compiler/test/RecheckSpec.hs`). The text says "may", because `check` cannot know the cause: `EvidenceRecord` and `ContractStatus` (`compiler/src/LLMLL/Syntax.hs`) have no cause field, and `csToJSON` (`compiler/src/LLMLL/VerifiedCache.hs`) writes only `pre`, `post` and `assumptions`. A callee that fell back for another reason but holds a product gets the same text, and the agent must run `verify` on the callee's module to learn the cause.

#### Next action

**DECIDE:** Whether to add the fallback cause and construct to the sidecar `EvidenceRecord` now, or with the next change to the sidecar format, as the design record proposes. With the field, the text names the cause (`abstraction:nonlinear:*` or another) instead of "may fall back".

### JSON-ENVELOPE-1

**JSON-ENVELOPE-1** (two `--json` outputs disagree with the process exit) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** MEASURE · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the BYTE-IO step-3 implementation; both pre-existing on v0.39.0. (1) Measured on a build of `7c1a02fb`: `llmll --json trust-report main.llmll`, where `main` imports a module that fails `check`, exits 1 and prints a bare diagnostic object (`{"kind":"type-mismatch",…}`) with no `success` key and no envelope. (2) Reported by the implementation, not reproduced in this pass: under `--strict-verified-core` the process exits 1 while the JSON says `"success": true`. `llmll --json verify --strict-verified-core` on a partial file prints `"exit_code": 1` with `strict_errors` and no `success` key, so the reported case is another subcommand or flag combination.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (C6) A request for a short summary mode (headline plus fallbacks) for scripts.

**Evidence 2026-12-06** (llmll-raster `IMAGE-LIB-2` step 2, reproduced on v0.45.0): `llmll --json checkout F P` on a pointer that is already checked out exits 1 with plain text on stderr (`hole at /statements/0/body is already checked out`) and nothing on stdout, so a driver that parses stdout as JSON sees no document.

#### Next action

**MEASURE:** Find the command that prints `"success": true` with exit 1, then list every `--json` subcommand whose document has no `success` or `exit_code` key on a failure path.

### CEX-BYTES-SHOW-1

**CEX-BYTES-SHOW-1** (a property-test counterexample over a byte value prints the evaluator's Haskell term) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the BYTE-IO step-3 implementation. Measured on a build of `7c1a02fb`: `(check "len" (for-all [b: bytes] (< (f b) 3)))` fails with `counterexample: b = EApp "bytes#" [EApp "cons" [ELit (LitInt 36),EApp "cons" [ELit (LitInt 202),EApp "cons" [ELit (LitInt 108),EApp "nil" []]]]]`. An `int` counterexample prints as `x = -1`.

#### Next action

**PLAN:** Print a byte value in a counterexample as its list of byte values, in the notation the other values use, and pin `bytes` and `bytes[n]`.

### MATCH-PAT-TYPE-1

**MATCH-PAT-TYPE-1** (a constructor pattern whose type differs from the scrutinee's passes `check`) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the PL-claims documentation audit, measured on a stack build of `f0aef79c`. `(def-shell k [x: int] -> int (match x ((Success v) v) ((Error e) 0)))` and, with `(type Color (\| Red) (\| Green))`, `(def-shell f [x: int] -> int (match x ((Red) 1) (_ 2)))` both print `OK`; `verify` reports SAFE for `k`, and `build --emit-only` emits `case x of { (Right v) -> …}` over an `Integer`, which GHC rejects. `LLMLL.md` NC-017 says the type system prevents type mismatches.

#### Next action

**PLAN:** In `TypeCheck`, unify each constructor pattern's result type with the scrutinee type and report `type-mismatch` with the arm's pointer; pin the two witnesses above as `check` failures.

### ALIAS-WF-1

**ALIAS-WF-1** (the alias well-formedness judgment of `LLMLL.md` §3.4 (W-Catalog) is not run) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** MEASURE · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the PL-claims documentation audit, measured on a stack build of `f0aef79c`. §3.4 says `(where [n: int] (> (factorial n) 0))` is ill-formed and that the decidable judgment runs at alias-definition time. With a recursive user `factorial`, `(type Pos (where [n: int] (> (factorial n) 0)))` passes `check`, and `verify` reports the carrying function as body-fallback. Nothing in `TypeCheck.hs` implements the catalog check. Soundness is not affected: the predicate does not translate, so the function falls back.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (A5) The inverse case: `(where [p: (int,int)] (<= (first p) (second p)))` passes `check`, a correct function proves and a wrong one is refuted, so `first` and `second` translate although the §3.4.4 Σ_ref table omits them and its W-Catalog sentence says such predicates do not translate.

#### Next action

**MEASURE:** Count tracked aliases whose predicate leaves `Σ_ref`, then choose between a `check` error and narrowing §3.4 to the fallback the verifier already performs.

### CHECK-FRAGMENT-1

**CHECK-FRAGMENT-1** (a lambda-free `def` passes `check` and then falls back in `verify`) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items B11), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. `check` exits 0, then `verify` falls back for nested projections, bool-valued bodies, `if` guards over `string-length` and pair-payload matches; `--strict-verified-core` exits 1. Users read `def` as the verified core and expect `check` to refuse anything outside it. Cousin: `MOD-SPELLING-1`.

**Marker corrected 2026-12-23.** Settled 2026-12-09 in [`design/verdict-promise-proposal.md`](../design/verdict-promise-proposal.md) Rev 1, section 3.

#### Next action

**PLAN:** `check` prints the warning `W-DEF-FALLBACK` when a `def` will fall back.

### REPL-EVAL-1

**REPL-EVAL-1** (`llmll repl` parses and does not evaluate, and its `--help` does not say so) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items C3), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. The banner says "Parse expressions and see their AST representation"; `repl --help` says "Start an interactive LLMLL REPL". The output is the Haskell AST (`SExpr (EOp "+" …)`), and a `def` entered earlier is unknown on a later line. Agents assumed it evaluates.

#### Next action

**PLAN:** Say "parse-only" in `repl --help`. Evaluation is a separate request.

### GS-SUCCESS-VALUE-1

**GS-SUCCESS-VALUE-1** (`docs/getting-started.md` does not say that `Success` and `Error` are patterns, not values) `[SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DOC · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items C1), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. Using them as values gives a good message (`… usable only as a match pattern … build the value with (ok x)`), but agents hit it first, and the common-mistakes section does not list it.

#### Next action

**DOC:** Add the case to the getting-started common mistakes, with `(ok x)` and `(err e)` as the fix.

### AST-NAME-DOT-1 residue (1)

**AST-NAME-DOT-1 residue (1)** (the JSON-AST schema still accepts a dotted name in binder positions that both parsers now refuse) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from the `AST-NAME-DOT-1` doc pass (`25f73654`, shipped in v0.44.0). The parsers refuse a `.` in every binder name; `docs/llmll-ast.schema.json` (schemaVer 0.16.0) has the no-dot pattern `^[A-Za-z_][A-Za-z0-9_?-]*$` only on `DefCore.name`, `DefShell.name` and `TypedParam.name` (and `^[A-Z][a-zA-Z0-9_]*$` on `DefInterface.name` and `TypeDecl.name`). It has no pattern on `IfaceMethod.name`, `DefInvariant.name`, `FnTypeParam.name`, `TypeWhere.binding`, `TypeParam.name`, `DoStep.name`, or the `let` binding and pattern-variable names, so a document the schema validates can be refused by the reader with `invalid-name`. Not a node-shape change.

**Evidence 2026-12-08** (v0.45.2): the readers also refuse a binder name that starts with `_bv` followed by `_`, `-`, `?` or `.` (`BV-NAME-RESERVE-1`), and no schema pattern excludes it, `^[A-Za-z_][A-Za-z0-9_?-]*$` included.

#### Next action

**DECIDE:** Whether adding the patterns raises the schema version (0.16.0 → 0.16.1 or 0.17.0), then add them and a `test_schema_valid_1` cell per binder position.

### INVALID-NAME-JSON-1

**INVALID-NAME-JSON-1** (the `invalid-name` refusal differs between the two front ends: code, hint and location) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from the `AST-NAME-DOT-1` doc pass (`25f73654`, shipped in v0.44.0). Measured on the v0.44.0 compiler with `--json check`: S-expression source `(def-shell cq.cq [x: int] -> int x)` gives `code` `E001`, `line` and `col`, and the `suggestion` `rename the binder without a dot; refer to another module's function as module.name`. The same function in JSON-AST input gives `code` `E011`, no location, no suggestion, and a message prefixed `Error in $: `. The kind (`invalid-name`) and the text after the prefix agree.

**Evidence 2026-12-08** (v0.45.2 soundness-adversary pass): the `BV-NAME-RESERVE-1` refusal has the same gap; the S-expression form carries its own hint and the JSON-AST form none. The JSON-AST reader also accepts binder names that the S-expression lexer cannot spell, with a space or a `+` (`_bv y_0`); they print as colliding `.fq` symbols and fall back with `W-FQ-NAME-COLLIDE` (the same on v0.45.1), so no verdict is wrong.

#### Next action

**PLAN:** Give the JSON-AST refusal the S-expression code and hint, drop the aeson `Error in $:` prefix, and report the JSON pointer of the refused name; pin both front ends in one cell.

### PBT-BLAME-RENDER-1

**PBT-BLAME-RENDER-1** (a blame counterexample prints a bytes, map or `Result` argument as raw AST) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from the `PBT-CALLEE-PRE-1` soundness-adversary pass (LOW). `precondition of bytes-get violated in safe-at: EApp "bytes#" [EApp "cons" [...]], 3`: `renderValue` in `Contracts.hs` covers literals only.

#### Next action

**PLAN:** render bytes, maps, lists and `Result` the way `PBT.formatExpr` renders a sample.

### MAP-IF-1

**MAP-IF-1** (an `if` whose two branches are map variables falls back) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-12-03

#### Status

**OPEN.** Filed 2026-12-03 from the Day 3 section of an external Advent of Code 2026 report on v0.43.1, reproduced on `main` `c019d1b4` (v0.44.0 plus `PBT-CALLEE-PRE-1`) with liquid-fixpoint 0.9.6.3.7; witnesses in `scripts/tests/fixtures/aoc2026/verifier/`. (I4.) `i4_if_map.llmll`: `(if b m m2)` over two map parameters is `body-outside-fragment`, `Refused by: if`; `(if b m (map-put m k 1))` in the same file is body-faithful. The report's other claim, that a `(map-empty)` call in a shell body falls back, did not reproduce.

**Evidence 2026-12-04** (Day 4 section of an external Advent of Code 2026 report (llmll 0.44.0), reproduced on `main` `2ff427e1` with liquid-fixpoint 0.9.6.3.7; I15): the same holds for `bytes`. `(if (>= i (bytes-length b)) b (fill (bytes-set b i 1) (+ i 1)))` in a measured shell is `Refused by: if`, so the measure is `W-DECREASES-UNDISCHARGED` and a table fill that returns its table cannot be proved. Agents kept the table inside the loop and called the consumer from the base case.

**Evidence 2026-12-06** (Day 5 of the Advent of Code 2026 report, llmll 0.44.2; I27; reproduced on the batch-4 tip `51e5bec1`): narrower than the Day 3 note. In `2026/day05/scratch-c/t1.llmll` of the report, the non-recursive `pick`, an `if` that returns a map, is body-faithful, and the recursive `walk` is `Refused by: if`. The AoC batch 4 plan measured an `if` arm that calls a map-returning user function as `Refused by: if` too, while the same call as the whole body is body-faithful.

**Evidence 2026-12-09** (Days 6-8 of the Advent of Code 2026 report, items I34, I39, I46; reproduced on v0.46.1). `(if c g (put1 g k d))` returning a map gives `Refused by: if`, and an `if` choosing between let-bound maps gives `Refused by: let`. A recursive shell returning a map (a memo) falls back however it branches: `if` arms give `Refused by: if`, and a `match` whose arms return maps gives `Refused by: match`, which B4's scope should state it covers. A `bytes` arm `(if c o (put-out o t 65))` gives `Refused by: if`.

**Shipped in part 2026-12-12 in v0.48.0** (`1fd7ceaf` maps, `ab6a5c7f` bytes, stamp 18 in `bb69cffd`, AoC batch B4, loop run `aoc-b4`, steps 4 and 5; [`design/if-term-proposal.md`](../design/if-term-proposal.md) Rev 1). The array encoding now also switches on from a map or bytes parameter or return type (`arrTypeRelevant`), and a map or bytes parameter returned at a tail position is a body leaf pinned to `result` under its own path condition (`markTailArrLeaves`). Verified, each with a refuted twin and a failing `llmll test`: I4 `pick` (`(if b m m2)`), I34 `up`, I27 `walk` (with its `decreases`), I15 `fill` (with its `decreases`), I46 `w`. A map-typed function with no map operation, which fell back with `Refused by: var`, verifies. Still falling back: I39 (an `if` between two `let`-bound map call results, `Refused by: let`), a `match` whose arms return maps, a `let`-bound map or bytes leaf, whole-map `=` (`eqm`, `Refused by: app:=`), a `let` alias of a map parameter (`la_alias`), and a call leaf whose callee contract names no map operation (`CALLEE-MAP-RET-SORT-1`). Witnesses: `test_aoc_b4.py` (`test_mapif_*`, `test_mapifb_*`), hspec M-1..M-5, B-1, B-2.

#### Next action

**DECIDE:** Whether an `if` between two `let`-bound map call results (I39) and a `match` whose arms return maps are in the fragment (§5.3.3), and how a `let`-bound map or bytes leaf is pinned.

**Evidence 2026-12-12** (Advent of Code 2026 report, Day 12, item I51; v0.48.0 build). A builtin `map-put` as the base arm of a recursive map shell, `(if (>= i n) (map-put m -1 0) (fill (put1 m i i) (+ i 1) n))` (`2026/day12/scratch-a/p3.llmll`), falls back with `Refused by: app:map-put` on v0.47.1 and v0.48.0, and still does when `fill`'s post names a map operation, so it is not `CALLEE-MAP-RET-SORT-1`. A user writer call in the same arm is body-faithful. The bare-parameter base arm of the same report is `CALLEE-MAP-RET-SORT-1`.

### CALLEE-MAP-RET-SORT-1

**CALLEE-MAP-RET-SORT-1** (a map-returning callee's result is split into array components only when the callee's contract names a map operation, so an `if` over such calls falls back) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-11

#### Status

**OPEN.** Filed 2026-12-11 from AoC batch B4, step 4 (loop run `aoc-b4`, attempt 1). `calleeRetSort` (`FixpointEmit.hs`, about line 6750) gives a map-returning callee's result the split map sort only when `contractMentionsMapOp` holds for the callee's contract; otherwise the call-result binder is sorted `int` and the tail-leaf pin refuses it. With `(def-shell put0 [g: map[int,int] k: int d: int] -> map[int,int] (pre (>= k 0)) (post (>= k 0)) (map-put g k d))`, the function `ue2`, `(if c (put0 g k 1) (put0 g k d))` with a `map-has` post, falls back with `map-result-components-unbound` (SAFE, partial) on v0.47.1 and on v0.48.0. The step-4 witness `up_else_bug.llmll` was changed to give `put0` the post `(map-has result (+ k 1))` (operator decision). The same rule probably applies to a bytes-returning callee whose contract names no bytes operation; that case was not probed.

#### Next action

**PLAN:** Split a map-returning call result from the callee's declared return type alone (`calleeRetSort`), as AoC B4 does for map parameters, with a refuted twin for each leaf. It moves every caller of such a callee, so it needs its own census run.

**Evidence 2026-12-12** (Advent of Code 2026 report, Day 12, item I51; measured on v0.47.1 and on the v0.48.0 build). The recursive form: `(def-shell fill [m: map[int,int] i: int n: int] -> map[int,int] (pre (<= i n)) (post (>= n i)) (decreases (- n i)) (if (>= i n) m (fill (put1 m i i) (+ i 1) n)))` (`2026/day12/scratch-a/p2.llmll`, `put1` a one-line `map-put` writer) falls back on v0.47.1 with `Refused by: if` and on v0.48.0 with cause `mixed-map-tail`, `Refused by: unclassified` (the label is `B4-ADV-RESIDUE-1` item 3): the self-call is a callee whose contract names no map operation, beside a parameter leaf. Give `fill` the post `(or (map-has result 0) (not (map-has result 0)))` and the same body is body-faithful with its `decreases` (SAFE); with the post `(map-has result 0)` it is refuted, as it should be. The report's own workaround, a user writer call as the base arm, `(if (>= i n) (put1 m -1 0) (fill (put1 m i i) (+ i 1) n))`, is body-faithful on v0.47.1 and v0.48.0. A base arm `(keepm m 0)` with `keepm` returning `m` also works; `keepm` falls back on v0.47.1 (`Refused by: var`) and verifies on v0.48.0.

### SPEC-PRE-RUNTIME-1

**SPEC-PRE-RUNTIME-1** (four pres printed by `llmll spec` differ from the run-time check) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-12-04

#### Status

**OPEN, low.** Filed 2026-12-04 from the soundness-adversary pass on the AoC batch 3 fixes (merge `417d976c`), on the `SPEC-PRE-1` table (`AgentSpec.builtinPreTable`). (1) `/` and `mod` print `(>= d 1)`, the verifier's obligation (Haskell `div` and `mod` match SMT-LIB only for a positive divisor, §5.3.3); at run time only `d = 0` stops. (2) `bit-shl` prints `(and (>= a 0) (>= k 0))`, and the built program also stops on `k` above `maxBound :: Int` (`bit-shl: shift … is too large to represent the result`). (3) `bytes-make` and `bytes-tabulate` also stop on a length above `maxBound :: Int`. Repro: `llmll spec`, and a built program calling `(bit-shl 1 k)` with `k` above `maxBound :: Int`. No test yet.

#### Next action

**DECIDE:** Whether `llmll spec` prints the verifier's obligation (and says so), the run-time stop condition, or both; and whether the size limits of `bit-shl`, `bytes-make` and `bytes-tabulate` join their pres or stay documented in §13 only.

### TEST-FUEL-1

**TEST-FUEL-1** (`llmll test` stops a property at 256 nested calls, and the limit cannot be raised) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-06

#### Status

**OPEN.** Filed 2026-12-06 from Day 5 I26 and I29 of the Advent of Code 2026 report (I26 agent B, I29 all three agents), through the AoC batch 4 plan. A loop that builds a map must pass it down (`MAP-IF-1`), so each step is one nested call, and the evaluator's `maxFuel` (256, `Contracts.hs`) skips the property with the limit named (`PBT-FUEL-MSG-1`). The published Part 1 example (259 steps) was skipped, and the Part 2 closure needs about 40000 steps. The agents unrolled four steps per call, or made the space size a parameter, and left the real input to the built binary and a differential test. `llmll test --help` on the batch-4 tip has no such option.

#### Next action

**PLAN:** A `--fuel N` flag on `llmll test`, recorded in the sidecar's `tested` evidence so that the bound a sample ran under is reproducible.

### QUAL-CTOR-PAT-1

**QUAL-CTOR-PAT-1** (a qualified constructor pattern fails `check`) `[CT][SPEC]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-12-06

#### Status

**OPEN.** Filed 2026-12-06 from the AoC batch 4 plan (step 2 fixtures), measured on `62cc7400` and reproduced on the batch-4 tip (`51e5bec1`). With `(import core)` and `core` declaring `(type Button (\| Append int) (\| Oct))`, `(match (core.mk 4) ((core.Append a) a) ((core.Oct) 0))` gives `error: non-exhaustive match … (covered: core.Append, core.Oct)` and `warning: unknown constructor 'core.Append' for sum type`, exit 1. The qualified value `(core.Append 4)` checks, and so does the unqualified pattern `((Append a) …)` without `open`. `LLMLL.md` §8.5.1 says `M.C` resolves with `import` alone (`XMOD-QUAL-CTOR-1`, v0.28.0) and does not say whether that covers patterns; §8.5 makes a declared name that is not in scope an error, yet the unqualified pattern passes.

#### Next action

**DECIDE:** Whether §8.5.1 covers constructor patterns, so that `check` (`TypeCheck.checkExhaustive`) resolves `core.Append` in a pattern, and whether an unqualified pattern of an imported constructor needs `open`.

### TEST-BUILD-SCOPE-1

**TEST-BUILD-SCOPE-1** (`llmll test` does not run the build-scope check, so a module closure that `check` rejects still runs its properties) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-06

#### Status

**OPEN.** Filed 2026-12-06 from the AoC batch 4 plan (M2), measured on `62cc7400` and reproduced on the batch-4 tip (`51e5bec1`). Two modules that each declare a constructor `Red`, imported together: `check` exits 1 (`duplicate top-level definition 'Red': constructor declared in ma and in mb`), and `test` runs the property, passes it and exits 0. Since `PBT-XMOD-CTOR-1` the evaluator receives both declarations and matches constructors by name, so such a closure evaluates. It cannot build, so no built program disagrees with it.

**Merged 2026-12-23 from `TEST-TYPECHECK-1`.** **OPEN, low.** Filed 2026-12-10 from the soundness-adversary pass on AoC batch B2b (step 2, LOW-1), pre-existing. `(check "c" (for-all [Oct: int] …))` beside a constructor `Oct`, and a plainly ill-typed body, both pass `llmll test` (exit 0, a PBT witness recorded) while `check`, `verify` and `build` refuse them. No wrong `verified` was found: `verify` refuses at check before it reads the sidecar. Related: `TEST-BUILD-SCOPE-1`.

**Evidence 2026-12-19** (AoC soundness batch S1). The new `builtin-redefinition` rule is bypassed the same way: a file whose function takes `[first: (fn [int] -> int)]` is refused by `check`, and `llmll test` runs its property and passes it (measured on `ccfc037c`).

**Next action was:**

**PLAN:** Run `checkStatements` on the `test` path before properties run, as `TEST-BUILD-SCOPE-1` plans for the build-scope check.

#### Next action

**PLAN:** Run R1 (`BuildScope.checkBuildScope`) in `llmll test` before any property, and fail as `check` does.

### LETREC-CAUSE-1

**LETREC-CAUSE-1** (a `letrec` body fallback is reported with the `no-post` or body cause and its patch advice, which does not say that recursion is the reason) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the soundness-adversary pass on AoC batch B1 (ADV-B1-2). `STRICT-LETREC-1` records each `letrec` in `erBodyFallback` with the cause the step contract named (`FallbackBody` over the body: unfilled hole, then absent post, then body-outside-fragment). The gate and the verdict are right; the label and the advice to add a post or rewrite the body are wrong for a `letrec` that has a post. The census key `body_fallback_constructs` is not affected.

#### Next action

**DECIDE:** Decide whether a `letrec` gets its own cause (`recursive` or `letrec`) with advice to rewrite it as a `def-shell` with `(decreases …)`.

### CALLPRE-HINT-TEXT-1

**CALLPRE-HINT-TEXT-1** (the hint line after a `call-pre unchecked` headline names three causes and not the `def-main` and import edges the list now holds) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the AoC batch B1 doc pass. Since v0.46.0 the unchecked list holds `def-main -> f` and `M.f -> M.g` edges, but the hint still reads `(an unchecked call is not checked against the callee's pre: the caller has no body VC, or the call is in a lambda or passes the function as a value)`. Reproduced on the branch build with `def-main -> need` and `lib.wrapi -> lib.need`.

#### Next action

**PLAN:** Extend the hint to name a call in `def-main` and a call inside a reached import, and pin the text in `scripts/tests/test_aoc_b1.py`.

### CHECK-PROP-NAME-1

**CHECK-PROP-NAME-1** (two `check` descriptions that sanitise to one name pass `check` and `test` and then fail `llmll build` with a GHC duplicate declaration) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-09

#### Status

**OPEN.** Filed 2026-12-09 from the Advent of Code 2026 report (Days 6-9, `LLMLL-FEEDBACK.md` section L), reproduced on v0.46.1 (`b5747717`) on 2026-12-09; item I38. The same description in a core module and its harness gives `Multiple declarations of 'prop_published_example_10185_13797'`; inside one module `check "ex 3,6"` and `check "ex 3;6"` both become `prop_ex_3_6`. `CodegenHs.hs` (~2634, ~2636, ~4056) names the property `prop_ <> sanitizeCheckLabel`, with no module prefix and no de-duplication. A sibling of `FFI-XMOD-DUP-1`.

#### Next action

**PLAN:** Prefix generated property names with the module and de-duplicate within a module, or refuse a duplicate sanitised name at `check`; add a two-module and a one-module cell.

### QUAL-CTOR-DEF-1

**QUAL-CTOR-DEF-1** (a plain `def` whose body is a qualified payload constructor `(m.C e)` is refused at check) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-10

#### Status

**OPEN, low.** Filed 2026-12-10 from the AoC batch B2b plan (M2). `XMOD-CTOR-POST-1` makes `(lib2.Mu n)` the constructor in contracts and `def-shell` bodies; a plain `def` with that body is still refused by the checker's callee-admissibility rule, which reads the qualified head as a call.

#### Next action

**PLAN:** Let the `def` admissibility check treat a qualified constructor of an imported sum as a constructor, as the verifier now does.

### CTOR-NAME-CASE-1

**CTOR-NAME-CASE-1** (both front ends accept a lowercase constructor name that the JSON-AST schema refuses) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-12-10

#### Status

**OPEN, low.** Filed 2026-12-10 from AoC batch B2b (step 9 gate). The schema's constructor pattern is `^[A-Z][a-zA-Z0-9_]*$`, but `check` accepts `(| v int)` and `(| result)` in either front end. Two adopted adversary fixtures (`aoc_b2b_adv9/respfact_ctor_v.llmll`, `result_ctor.src.llmll`) use such names and are listed in `KNOWN_INVALID` of `scripts/tests/test_schema_valid_1.py` under this row.

#### Next action

**DECIDE:** Refuse a lowercase constructor in both front ends (the schema's rule), or widen the schema pattern.

### LET-REBIND-TYPE-1

**LET-REBIND-TYPE-1** (a name bound twice at different types in one `let` keeps its first type at `check`) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN, low.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`), step 14 adversary; pre-existing on v0.49.0, measured again on `ccfc037c`. `(let [[f true] [f 3]] (+ f x))` is refused (`type mismatch in '+': expected int, got bool`) although the second `f` is an int, and `(let [[f 2] [f true]] (+ f x))` passes `check`. With `(post (= result 5))`, `(let [[f 5] [f true]] f)` passes `check` and gives SOLVER ERROR in `verify`. A nested `let` types correctly.

**Evidence 2026-12-27** (`verdict-fixes-1`, branch adversary, P6). `(let [[w 1] [w y]] (second w))` with `y` a pair is refused: `type mismatch in 'second'`. Same on v0.52.0.

#### Next action

**PLAN:** Give each binding of a `let` the type of the latest earlier binding of that name, or refuse a name bound twice in one `let`.

### RUN-AST-JSON-NAME-1

**RUN-AST-JSON-NAME-1** (`llmll run` fails on a file named `*.ast.json`) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN, low.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`), step 14; not caused by it. `llmll run hangman.ast.json` fails in Stack with `invalid dependency "llmll-hangman.ast"` (measured on `ccfc037c`), because the package name keeps `.ast`. A file named `q.json` runs.

#### Next action

**PLAN:** Remove `.ast.json` as one extension when the package name is made.

### PBT-QUAL-STALE-1

**PBT-QUAL-STALE-1** (a test record from a property that writes a qualified name is always stale, and a lambda parameter `cons` makes `llmll test` skip a property) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** PLAN · **Filed:** 2026-12-19

#### Status

**OPEN, low.** Filed 2026-12-19 from the AoC soundness batch S1 (loop run `aoc-sound1`), steps 13 and 14; both fail closed and are not caused by the batch. (1) The witness hash is taken after `M.` is removed and the trust report hashes the source form, so evidence from a property that calls `lib.f` is downgraded to `asserted`; observed on an interface law, and `check` blocks use the same two hash functions. (2) `PBT-CONS-CAPTURE`: `(list-map xs (fn [cons: int] (+ cons (list-length ys))))` in a property is skipped with `property body did not reduce`, and runs with the parameter renamed (measured on `ccfc037c`); the evaluator writes its own lists with the head `cons`.

#### Next action

**PLAN:** Hash the same form in both places, and give the evaluator's list cells a head no program can bind.

## G4 (P2) — Command, Response and replay

## G5 (P2) — Capability enforcement

### CAP-1-REAL

**CAP-1-REAL** (the `capability` clause is declarative; four spec sentences claimed enforcement) `[CT][SPEC]`

**Group:** G5 (P2) — Capability enforcement · **Marker:** PLAN

#### Status

**OPEN — design question, not a bug fix.** **A NEW SURFACE ARRIVED AT v0.14.98 and it is recorded here rather than in its own row.** `PROC-STDIN-1` gave `wasi.proc.run` a stdin path, so the `wasi.proc` namespace now performs a FILESYSTEM READ. Nothing breaks today, because the clause is declarative. When `CAP-1` enforces, a program holding `exec` and no `fs.read` can name a file, spawn `cat`, and collect the bytes from the stdout path it does own. The stdin path is the first parameter of this builtin that reads the filesystem, so the hole is new even though the enforcement gap is old. **A SIXTH WITNESS ARRIVED AT v0.21.0:** `HTTP-GET-1` gave the `wasi.http` namespace an outbound GET, so a module holding only `(capability serve PORT)` or `(capability post URL)` can fetch to a file, because the check matches the namespace and not the verb. Docs corrected at v0.14.80; the code is unchanged. Absorbs **WASI-RT residue (ii)**, which is the same finding seen from one operation. Measured at HEAD with four witnesses: a bare `(import wasi.fs)` with no clause authorizes every `wasi.fs.*` call; `(capability read "/tmp")` authorizes `wasi.fs.delete` and a write to any path; an invented verb parses and is ignored; and a wholly absent namespace import errors **only for a builtin in APPLICATION position**. That last clause read "only a wholly absent namespace import errors" until the DRIFT-CI-1 LLMLL port refuted it by tripping over it. **CAP-NULLARY-1, a fifth witness and the first that reaches an effect with NO import at all:** `checkWasiCapability` is invoked from exactly one site, `inferExpr (EApp func args)` ([`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs)), so a builtin used as a bare value is an `EVar` that never reaches the check. Measured at v0.14.87 with a control: a module importing only `wasi.io` and evaluating `wasi.proc.args` passes `llmll check` clean, and so does the same module with `wasi.clock.monotonic`, while the same module calling `(wasi.fs.read p)` is correctly rejected with the capability error. Both nullary `wasi.*` builtins are affected and they are the whole population, so **argv and the wall clock are reachable today with no capability import naming them**. `crux-shell-undeclared-authority.llmll` does not cover this: it writes the filesystem, which is an application. The site's own comment explains the placement as covering every nesting context an `EApp` can appear in, which is exactly the reasoning that misses the form that is not an application. `checkWasiCapability` ([`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs)) tests `importPath imp == ns`; `importCapability` has no consumer outside JSON re-emission. `CodegenHs` has zero capability references, so `LLMLL.md`'s former runtime-`CapabilityError` claim had no implementation

#### Next action

**PLAN:** Split into three, per the language-team proposal. **CAP-1-WF** (an import reaching `wasi.*` must carry a clause) is well-formedness with **zero in-tree migration cost**, measured. **CAP-1-VERB** (the granted verb names an operation set, checked by membership) is a *total* static check with no silent region, because a called builtin is a name and never a computed value; migration is one file (`smoke.llmll` needs `stderr`, `delete`, `response`) plus dropping a caveat from `crux-shell-undeclared-authority.llmll`, which today passes for a coarser reason than its comment claims. **CAP-1-TARGET** is the open design question: a path is a value-level property with a silent region wherever it is computed, so a literal-only static check is worse than none. Recommended shape is to stratify it as `LLMLL.md §5.3.3` already stratifies contracts, since the target *is* a precondition on a builtin's argument; note that a prefix predicate over strings is outside Σ_auto today. **Do not ship CAP-1-VERB as "capabilities are enforced"** without saying the target is not. Blocks the driver-spec §15.2 conformance wording at DRIVER-LL Phase 5; blocks nothing before it

### SAFE-HASKELL-CLAIM-1

**SAFE-HASKELL-CLAIM-1** (the spec claims a sandbox that no built program runs in) `[SPEC]`

**Group:** G5 (P2) — Capability enforcement · **Marker:** DOC · **Filed:** 2026-10-20

#### Status

**OPEN.** Filed 2026-10-20 from [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 2. `LLMLL.md` §7 claims Docker, `seccomp-bpf` and `{-# LANGUAGE Safe #-}`; §10 step 4 repeats the Safe claim and step 7 the Docker and `seccomp-bpf` claims. The `Dockerfile` builds the toolchain image and runs no generated program; no tracked file has a seccomp profile; the generated runtime uses `unsafePerformIO` and `NOINLINE`, so `Safe` cannot compile it. CAP-1-REAL corrected the capability sentences at v0.14.80 and not these. **Noted 2026-11-15** by [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Amendment Rev 2a, item 6 (F7): the design's "must not break" item 10 (generated modules stay `{-# LANGUAGE Safe #-}`) is withdrawn, because no generated module carries the pragma and the preamble imports `System.IO.Unsafe`. No new row; the claim stays here.

#### Next action

**DOC:** Replace the three sentences with what holds today; language-team approves the wording.

## G6 (P3) — Module system

### IFACE-CONFORM

**IFACE-CONFORM** (enforce the `def-interface` conformance check `§8.8` already specifies) `[CT]`

**Group:** G6 (P3) — Module system · **Marker:** PLAN

#### Status

**OPEN** — spec drift, surfaced by ADMIT-SHARED review **Absorbs `MOD-5` (2026-09-07)** from the Future Module System table: the same `checkInterfaceMismatch` wiring (add `interfaceName` to `Import`, parse the `(interface ...)` clause, expand `meAliasMap` types before comparison; also motivated by XMOD-AG's nominal-by-name ADT identity, v0.14.17). MOD-5 listed `MOD-2` as a prerequisite; §8.8's lookup runs against `ModuleEnv` at type-check time, so per-module emission is not needed.

#### Next action

**PLAN:** `LLMLL.md §8.8` specifies that the compiler looks up the interface shape in the implementing module's `ModuleEnv`, checks structural compatibility per method, and emits `interface-mismatch` — down to a documented JSON shape with a `bytes[64]` example. **No production path performs it.** `Module.checkInterfaceMismatch` implements it and is reachable only from the `M-07: checkInterfaceMismatch` tests in `ModuleSpec.hs`; the live path, `checkStatement (SImport imp)`'s `importInterface` registration in `TypeCheck.hs`, inserts each declared interface method type into `tcEnv` unconditionally and compares it against nothing. Measured on `llmll 0.14.74`: an interface declaring `-> bytes[64]` against an implementation exporting `bytes[32]` reports `OK (2 statements)`. **The drifting side is the compiler**; §8.8's contract is the right one. Scope to non-FFI prefixes — the same surface carries `haskell.*` / `c.*` declarations where no conformance check is possible and the declaration is necessarily the sole type source (`LLMLL.md §7`), and that split is currently stated in no spec section. Worded as a **missing enforcement and an undeclared trust boundary, not a second SAFE-ARG instance**: a false SAFE through this channel was **not** reproduced in three attempted shapes (the caller falls back or is refused at strict-core admissibility). Blast radius unmeasured — the check has never run, so a corpus sweep with it enabled is the first step.

### XMOD-TYPE-QUAL-1

**XMOD-TYPE-QUAL-1** (a qualified type name in a constructor field is printed `lib_Ops` and cannot build) `[CT]`

**Group:** G6 (P3) — Module system · **Marker:** PLAN · **Filed:** 2026-10-20

#### Status

**OPEN.** Filed 2026-10-20 from the CTOR-FN-FIELD-1 implementation. A field typed `lib.Ops` in a multi-module build reaches codegen as `TCustom "lib.Ops"`, and the generated Haskell names it `lib_Ops`, because `stripModuleQualifiers` in [`CodegenHs.hs`](../../compiler/src/LLMLL/CodegenHs.hs) strips qualifiers from expressions only, not from types. Such a field cannot build, with or without `CTOR-FN-FIELD-1`; the CTOR-FN-FIELD-1 multi-module test asserts only that the declaration derives nothing. Not yet built end to end.

#### Next action

**PLAN:** Strip (or resolve) module qualifiers in type positions as `stripModuleQualifiers` does for expressions. Acceptance: a constructor field typed with a qualified imported type builds and runs across a module boundary.

### IFACE-LAWS-1

**IFACE-LAWS-1** (`def-interface :laws` binds no implementation: `llmll test` skips every law and the emitted `prop_` does not compile) `[CT][SPEC]`

**Group:** G6 (P3) — Module system · **Marker:** DECIDE · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from the PL-claims documentation audit, measured on a stack build of `f0aef79c`. `LLMLL.md` §8.8.1 says laws are properties any conforming implementation must satisfy and that QuickCheck `prop_` functions enforce them. `llmll test` on the §8.8.1 `Normalizer` law plus a false law `(= (f x) (+ (f x) 1))` reports both `skip` ("calls normalize, which the test evaluator does not model") and exits 0, because an interface method has no body to evaluate. `build` of the `Normalizer` example with one `def-shell` fails in GHC on `prop_Normalizer_law_1`: `CodegenHs.emitInterface` emits each method as `name :: t -> …`, with a leading class-witness argument, and `emitLaw` applies it without one. `verify --spec-coverage` prints `Interface laws: N / N tested` whatever `test` reported (`SpecCoverage.hs`, `lawLines`). Depends on `IFACE-CONFORM`, which binds an implementation to an interface.

#### Next action

**DECIDE:** After `IFACE-CONFORM`, choose how a law binds to an implementation (per importing module, per `open`), or narrow §8.8.1 to laws as documentation. Until then, fix or suppress the `prop_` emission so a program with `:laws` builds.

### SAME-FILE-DEF-1

**SAME-FILE-DEF-1** (a `def` cannot call another `def` from the same file until a `verify` run has recorded it) `[CT][SPEC]`

**Group:** G6 (P3) — Module system · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items B1), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. The STRICT-SIBLING disposition (settled 2026-07-12, [`strict-sibling-disposition.md`](../archive/shipped-design-specs/strict-sibling-disposition.md)) declined same-run admission with a reopening trigger. Evidence: three of three report agents made the caller a `def-shell` instead; `check` passes or fails by command history (after a `verify` of the callee the same file passes, and the sidecar is hash-aware); the suggestion "Move 'lt' to its own module" does not fit a single-file program; the error repeats once per call site (`CORE-SYNTAX-MSG-1`).

**Marker corrected 2026-12-23.** Settled 2026-12-09 in [`design/verdict-promise-proposal.md`](../design/verdict-promise-proposal.md) Rev 1, section 4.

#### Next action

**PLAN:** Let a `def` call a `def` of the same file, as the settled design says.

### VERIFY-BASENAME-RESOLVE-1

**VERIFY-BASENAME-RESOLVE-1** (`verify util/lib2.llmll` run alone resolves `(import lib)` to `util/lib`, where the built program resolves it to the top-level `lib`) `[CT]`

**Group:** G6 (P3) — Module system · **Marker:** MEASURE · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the soundness-adversary pass on AoC batch B1 (step 3, noted as older than B1). With a `lib` module at the top level and one in `util/`, the entry and the built program resolve `lib` to the top-level module, so their verdict matches what runs; a standalone `verify` of a module in `util/` resolves it to `util/lib`. The sidecar of that standalone run then describes a module the program does not import.

#### Next action

**MEASURE:** Measure whether a sidecar written by the standalone run can be read by the importer of the program (a verdict about the wrong `lib`), before deciding which resolution is the rule.

## G7 (P3) — WASI and builtin surface

### BITWISE-WIDTH-1

**BITWISE-WIDTH-1** (a range post over a non-exact bitwise form cannot be proved) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Rev 2, "Part 6"; moved out of the parking lot by professor P7. After `BITWISE-1`, a `bit-and` with a mask that is not `2^w − 1`, and every `bit-or` and `bit-xor`, makes the caller fall back.

#### Next action

**PLAN:** Step 4 of the BYTE-IO ship order, in either order with `FFI-BYTES-1`. `bit-and` becomes one uninterpreted function `band` with the facts `0 ≤ band ≤ a` and `band ≤ b`, and one width fact for each `w` whose `2^w` or `2^w − 1` is a ground constant in the function's contract; `bit-or` and `bit-xor` become exact linear terms over `band`. QF-LIA + UF. Depends on `BITWISE-1` and `ABSTRACTION-VERDICT-1`.

### DECIMAL-1

**DECIMAL-1** (no non-integer number with operations: decimal values need hand-written fixed point) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** PLAN · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). The CSV reporter parsed `"12.50"`, `"+3.10"` and `"1e3"` and wrote about 35 lines of fixed-point arithmetic in millionths over `int`, against a Python reference that used `Decimal`. `float` has literals and `=` only (`FLOAT-LIT-1`, `FLOAT-OPS-1`). Design: [`design/decimal-numbers-proposal.md`](../design/decimal-numbers-proposal.md) Rev 0, option (c). **Noted 2026-10-24:** the prerequisite `SIGMA-CONST-ARITH-1` is settled and at PLAN ([`design/sigma-const-arith-1-proposal.md`](../design/sigma-const-arith-1-proposal.md) Rev 0). It admits `(* c e)`, `(/ e c)` and `(mod e c)` with a ground constant, including in a `def`, where `*` and `/` are refused at `check` today; that is the scaling `DECIMAL-1`'s callers need. **Noted 2026-10-24:** the prerequisite `SIGMA-CONST-ARITH-1` has shipped on `main`. A single-constructor wrapper such as `(type Dec (\| Dec int))` cannot be matched in a `def` today (`NEWTYPE-MATCH-1`), which affects a `def`-level decimal type.

#### Next action

**PLAN**, after `SIGMA-CONST-ARITH-1`: four pure builtins over `Integer`: `decimal-parse : string int -> Result[int, string]` (exact; `err` when the scaled value is not an integer), `decimal-format : int int -> string`, `div-half-even : int int -> int` (`pre (!= d 0)`; reflected by unfolding when the divisor is a numeral) and `json-of-number : string -> Result[Json, string]`. Three are `def-shell`-only and `asserted`, with an oracle battery. No schema or version-stamp change.

### STR-TO-INT-STRICT-1

**STR-TO-INT-STRICT-1** (`string-to-int` accepts text that is not a decimal integer) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-10-21

#### Status

**OPEN.** Filed 2026-10-21 from the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). Design: [`design/decimal-numbers-proposal.md`](../design/decimal-numbers-proposal.md) Rev 0, drift D5. Measured on v0.30.10 through `reads`: `" 42"` and `"(42)"` parse. `LLMLL.md` §13.7 says only "Parse; `Error` on failure", and the strict `decimal-parse` of `DECIMAL-1` would disagree with it. **Noted 2026-10-31** by the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md)): a second consumer. Netpbm's `parse-nat` gates each of 196,608 tokens with `(regex-match "^[0-9]+$" tok)` because `string-to-int` accepts signs (see `PERF-TEXT-1`).

#### Next action

**DECIDE:** Make `string-to-int` strict (ASCII `[+-]?[0-9]+`, which changes behaviour for existing programs) or keep it and state its accepted forms in §13.7.

### PROC-RUN-TIMEOUT-1

**PROC-RUN-TIMEOUT-1** (`wasi.proc.run` has no stated meaning for a timeout `secs ≤ 0`) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-10-24

#### Status

**OPEN.** Filed 2026-10-24 from [`design/int-index-wrap-1-proposal.md`](../design/int-index-wrap-1-proposal.md) Rev 0, risk 4, following the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder). `System.Timeout.timeout` with 0 times out at once after the child starts, and a negative count never times out, so `wasi.proc.run` with `secs = 0` kills the child immediately and a negative `secs` waits without limit. `wasi.proc.exec` refuses `secs < 1` before the child starts. `LLMLL.md` §13.9 says nothing for `run`. Not a narrowing, so `INT-INDEX-WRAP-1` D2 does not change it.

#### Next action

**DECIDE:** Refuse `secs < 1` as `wasi.proc.exec` does, or state in §13.9 that 0 times out at once and a negative timeout is unbounded.

### PROC-OUTPUT-1

**PROC-OUTPUT-1** (`wasi.proc.exec` sends child output only to a fixed path) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-11-02

#### Status

**OPEN.** Filed 2026-11-02 from the Y4M probe ([`examples/y4m/FRICTION.md`](../../examples/y4m/FRICTION.md) F9). A child's stdout goes only to a named file, and no builtin makes a unique temporary file, so the probe writes two fixed files in the system temporary directory, and two runs at once overwrite each other's files. The probe also ran `/usr/bin/xxd` under `(capability exec "/usr/bin/od")` without objection; that part is `CAP-1-REAL`.

#### Next action

**DECIDE:** Whether child output can return as a value (a `Response` carrying the text, or bytes once `BYTES-UNSIZED-1` ships), or whether a temporary-file builtin ships, and how either is replayed.

### AND-NARY-1

**AND-NARY-1** (`and` and `or` take exactly two arguments and there is no `cond`) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F8, swarm F9). Two consumers: every netpbm contract is a right-nested `and` chain (`op-code`'s post nests ten deep; `apply-op` is eight nested `if`s), and a swarm 16-row table is 15 nested `and`s; both builds lost time to paren depth (`PARSE-NEST-MSG-1`). Reproduced on 0.33.2: `(and (> x 0) (< x 9) (> x 2))` is `operator 'and' expects 2 args, got 3`.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (B4) A second consumer; it asks for `+` and `*` as well, and for the arity error to suggest nesting.

#### Next action

**DECIDE:** Whether `and`/`or` become n-ary (desugared to the binary chain, so the verifier is unchanged) and whether a `cond` form desugaring to nested `if` is added, with its JSON-AST shape.

### LIST-SLICE-1

**LIST-SLICE-1** (no `list-take`, `list-drop`, `list-slice` or `zip`, and `list-nth` is O(n)) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F7). Netpbm hand-wrote `chunk`, `flatten`, `slice-list`, `slice-rows`, `slice-strings` and `row-map` as left folds over accumulator pairs (about 60 lines), each with a runtime post; per-pixel `list-nth` was ruled out (about 10^10 list steps for a 256x256 P3 blur), so rows are keyed as `map[int,int]`. One consumer so far (the swarm used other idioms), so by the group rule it waits for a second. **Second consumer, 2026-11-02:** the Y4M probe ([`examples/y4m/FRICTION.md`](../../examples/y4m/FRICTION.md) F3) wrote take-while to the first LF, `drop-bytes`, `split-on` and four enumerate folds by hand (about 45 lines). A fold cannot stop early, so the header split walks all 3.4 M bytes. It did not need O(1) indexing for correctness: `map[int,int]` rows stood in for it, and `frame N` gave up seeking.

**Evidence 2026-12-02** (external Advent of Code 2026 report on v0.43.1, reproduced on `562c5c7b`): (B9) Another consumer for `list-take`.

**Evidence 2026-12-14** (AoC batch B5, v0.49.0). [`../design/container-length-proposal.md`](../design/container-length-proposal.md) lists exact length lemmas for `list-take`, `list-drop` and `list-split-at`, but B5 added no builtin, so the lemma table (`LLMLL.ContainerLength`) has no row for them. When this row ships the builtins, each needs its lemma row and the parity cells of the B5 admission rule.

#### Next action

**PLAN:** Decided 2026-11-02 by the user: add `list-take`, `list-drop` and `list-split-at`, with Haskell `take`/`drop` semantics for an out-of-range `n` (a negative `n` takes nothing and drops nothing; an `n` past the end takes all and drops all), and length facts `listLen(take n xs) = max(0, min(n, listLen xs))` and `listLen(drop n xs) = max(0, listLen xs - max(0, n))`; `list-split-at` returns the pair of both. The length facts go through the same path as `LIST-LEN-AXIOM-1`. Out of scope: `zip`, enumerate and take-while (no consumer needs them as builtins yet), and O(1) indexing, which belongs to `BYTES-UNSIZED-1` for byte data. Acceptance: the three builtins in `LLMLL.md` §13 and the builtin table, a contract over each length fact verifies, PBT parity, and the Y4M `drop-bytes` helper replaced by `list-drop` with its post still proved.

### CONCAT-MANY-BUILD-1

**CONCAT-MANY-BUILD-1** (build time on one `string-concat-many` literal climbs steeply with its length) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** MEASURE · **Filed:** 2026-11-07

#### Status

**OPEN.** Filed 2026-11-07 from the `CHAR-CODE-1` implementation, which reports on 0.37.0: 10 elements took 21 s, and 20 elements exceeded 280 s. This was measured on a heavily loaded machine and not reproduced independently. An end-to-end test first timed out at 600 s for this reason, and abandoned `ghc` builds from it ran for over two hours. Where the time goes is not known.

#### Next action

**MEASURE:** Reproduce on an idle machine with list length as the variable, and find out whether the cost is in the generated Haskell, `-O` settings or a class of list literals in general.

### CHAR-CODE-ARG-1

**CHAR-CODE-ARG-1** (a `string-code-at` call falls back, or names a construct it did not refuse, for some string arguments) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** MEASURE · **Filed:** 2026-11-08

#### Status

**OPEN.** Filed 2026-11-08 from the `CHAR-CODE-1` implementation, findings D and E. Reported there, not reproduced here: `(let [(t "abc")] (string-code-at t 0))` and `(let [(t s)] (string-code-at t 0))` fall back with `app:string-code-at`, because `strArgTerm` refuses a let-bound string whose recorded sort is wrong; and `(string-code-at (string-concat a "x") 0)` labels `app:string-code-at, app:string-concat`, because `innerRefusals` does not know the arm exists. Both are sound; only reach and the label are affected.

#### Next action

**MEASURE:** Reproduce both on a released binary, and find how often a let-bound string argument occurs in the tracked tree and the netpbm and Y4M examples. Then decide whether to admit the let-bound case and correct the label.


### STRING-TRIM-SPEC-1

**STRING-TRIM-SPEC-1** (`string-trim` strips every Unicode space at run time, but `LLMLL.md` lists four characters) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-12-08

#### Status

**OPEN.** Filed 2026-12-08 from the professor review of the AoC batch designs ([`../design/aoc-designs-review.md`](../design/aoc-designs-review.md)). `LLMLL.md` §13 says `string-trim` strips "`Space`, `\t`, `\n`, `\r`". Both runtimes define `string_trim = reverse . dropWhile isSpace . reverse . dropWhile isSpace` (`compiler/src/LLMLL/RuntimePure.hs:173`, `compiler/src/LLMLL/CodegenHs.hs:991`), and Haskell's `isSpace` is also true of `\v`, `\f` and Unicode spaces such as U+00A0. The two runtimes agree with each other, so `llmll test` and the built program match; the spec is what differs. The B5 length lemma for `string-trim` (a bound, `<=`) holds under either reading.

**Evidence 2026-12-14** (AoC batch B5; drift D3 of [`../design/container-length-proposal.md`](../design/container-length-proposal.md), professor finding H10.3). The B5 doc-pass notes asked for a row `STRING-TRIM-SPACE-1` for this drift; it is this row. v0.49.0 gives `string-trim` the bound `0 ≤ strLen(r) ≤ strLen(s)`, which holds under either reading, and a bound never refutes, so the drift moves no verdict.

#### Next action

**DECIDE:** Whether the spec widens to Haskell `isSpace` (what both runtimes do) or the runtimes narrow to the four listed characters. Widening the spec is the smaller change and moves no program.
### AOC-HELPERS-1

**AOC-HELPERS-1** (`string-join`, `string-index`, `list-all` and `list-nth-or` do not exist) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from an external Advent of Code 2026 report on v0.43.1 (items B9, F8, G6), reproduced on a stack build of `562c5c7b` with liquid-fixpoint 0.9.6.3.7. Agents reached for each one; a call is only a `check` warning (`UNKNOWN-FN-1`), and the property then "did not reduce". `list-take` is `LIST-SLICE-1`.

#### Next action

**DECIDE:** language-team. Which names ship, under the group rule (a second consumer, or a workaround that moves trust or correctness).

### MUL-DISTRIB-1

**MUL-DISTRIB-1** (a post that equals a linear multiple of the body's product, such as `2·result = k·(k-1)`, falls back with `abstraction:nonlinear:*`) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** MEASURE · **Filed:** 2026-12-09

#### Status

**OPEN.** Filed 2026-12-09 from the Advent of Code 2026 report (Days 6-9, `LLMLL-FEEDBACK.md` section L), reproduced on v0.46.1 (`b5747717`) on 2026-12-09; item I45. `(post (= (+ result result) (* k (- k 1))))` falls back, and so does an even/odd split whose post is a linear multiple of the body's own product; the product facts do not distribute a product over a variable plus a literal (`k*(k-1) = k*k - k`). Day 7's elimination identities verified because they matched the body's products term for term. Near `MUL-SLACK-1`.

**Marker corrected 2026-12-23.** Narrowed: on v0.52.0 the triangular forms of this row verify and a wrong one is refuted ([review](../design/assessment-2026-12/roadmap-and-language.md)); the even/odd split still falls back.

#### Next action

**MEASURE:** Measure why an even/odd split whose post is a linear multiple of the body's product still falls back.

### BYTES-ARRAY-DOC-1

**BYTES-ARRAY-DOC-1** (the guide does not say that `bytes` work as a proved bounded table: O(1) `bytes-get`, O(n) `bytes-set`, values 0..255, length posts carried through recursive fills) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DOC · **Filed:** 2026-12-09

#### Status

**OPEN.** Filed 2026-12-09 from the Advent of Code 2026 report (Days 6-9, `LLMLL-FEEDBACK.md` section L), reproduced on v0.46.1 (`b5747717`) on 2026-12-09; item I40 (agent B: 7 `Map Integer` lookups per visit at 12.8 s became O(1) `bytes-get` at 2.8 s). Length posts verify across `bytes-set` and `bytes-make`. The report also asks for a proved mutable or persistent int array; that is a design request, not part of this row.

#### Next action

**DOC:** Add a `docs/getting-started.md` paragraph on bytes as a bounded table, with the cost of `bytes-set` and the 0..255 range.

## G8 (P4) — Instruments over the repository

### WASI-IFACE-BUILTIN-1

**WASI-IFACE-BUILTIN-1** (a `wasi.*` import interface entry may take a builtin's name and a wrong type) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** PLAN · **Filed:** 2026-12-23

#### Status

**OPEN, low.** Filed 2026-12-23 from NAME-RESOLVE-1 release 1, step 4 adversary (F4, LOW, pre-existing; loop run `name-resolve-1`). `(import wasi.io (interface [[abs (fn [x: int] -> string)]]))` with `(def-shell f [x: int] -> string (post true) (abs x))` is `✅ SAFE` on v0.50.0 and on the branch: the wrong type for `abs` is accepted. The resolver and the verifier both read the builtin, so no false proof was found; the build was not tried. `Resolve.hs` states that no other top-level form can take a builtin's name, and this one can.

#### Next action

**PLAN:** Refuse a `wasi.*` interface entry named like a builtin (`builtin-redefinition`), as D7 does for `def-interface` methods.

### TOTP-CHECK-1

**TOTP-CHECK-1** (a shipped example does not typecheck, and no wired gate says so) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** DECIDE

#### Status

**OPEN; the example half was repaired in v0.26.0** (`14082f0`), the gate half is still owed. Both JSON-AST files spelled the return type `"returns"`, which the parser ignores (`AST-RETURNS-KEY-1`); the key is now `"return_type"`, and on v0.26.5 `llmll check` prints `OK` for [`examples/totp_rfc6238/totp_filled.ast.json`](../../examples/totp_rfc6238/totp_filled.ast.json) and `totp.ast.json`. `make benchmark-totp` passes 14 of 14 locally, but no workflow runs it, so nothing in CI would catch a regression. **As found:** found 2026-08-16 while measuring `BUILTIN-BODY-1`. `llmll check` on [`examples/totp_rfc6238/totp_filled.ast.json`](../../examples/totp_rfc6238/totp_filled.ast.json) FAILS: a type mismatch on `dynamic-truncate`, expected `bytes[20]`, got an unannotated return type, emitted from [`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs). This is upstream of codegen and unrelated to the `sha1` lowering. **A SECOND cause was measured and it is the one that matters**: the example's gate [`scripts/benchmark-totp.sh`](../../scripts/benchmark-totp.sh) runs only `llmll check` and `llmll verify`, never `llmll build`, **and no workflow and no test references it at all**. So nothing in CI has decided anything about this example. That is finding 6's shape in [`design/tool-ll-RESTART.md`](../design/tool-ll-RESTART.md): a gate that is not wired in decides nothing. **The example is cited by `LLMLL.md` §5.3 as the demonstration of mixed trust tiers**, so it is not inert documentation

#### Next action

**DECIDE:** Decide whether the example is repaired or retired, and separately decide whether its gate is wired into a workflow or recorded as grading nothing. **Do not fold the two**: one is an example defect and one is a gate that was never connected, the `ALIAS-LOWER-1` distinction. **Noted 2026-09-05:** [`totp_filled.ast.json.verified.json`](../../examples/totp_rfc6238/totp_filled.ast.json.verified.json) is one of five tracked sidecars, committed evidence for a program that fails `check` at HEAD; the load-time hash downgrade keeps it from being admitted, so it is an incorrect artifact and not a soundness hole

### SKIP-SILENT-1

**SKIP-SILENT-1** (DRIFT-CT-2 reports success when it cannot decide) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** DECIDE

#### Status

**OPEN**, filed by the TOOL-LL campaign's third port and deliberately NOT fixed there, on user adjudication 2026-08-08: a port reproduces its reference, it does not improve on it. [`tools/doc-claims/docclaims.llmll`](../../tools/doc-claims/docclaims.llmll) exits **0** having asserted nothing in two cases: no `llmll` binary can be resolved, and the fixture directory is empty. Both print `DRIFT-CT-2 SKIP:`. **This is finding 6's class inside a gate rather than around it**: a gate that is not wired in decides nothing, and a gate that cannot decide and says PASS is worse, because the board is green either way. The exposure is bounded today and stating the bound is the point: CI sets `LLMLL_BIN` to a freshly built compiler and the fixture directory is in the repo, so neither path fires there. It fires for a developer whose `llmll` is not on PATH, who gets a green gate that read nothing. **The port reproduced both SKIPs faithfully from the reference, which was DELETED on 2026-08-17** when TOOL-RFC-003 retired. Cells 10 and 11b of [`doc_claims_cover.py`](../../scripts/doc_claims_cover.py) ASSERTED THAT THE TWO IMPLEMENTATIONS AGREE ON SKIPPING; with one implementation left they assert only that the port skips, so **a passing cell now pins this open defect in place rather than comparing anything**. The cover says so at the cell. **THE RETIREMENT FORECLOSED ONE OF THE TWO CLOSING ROUTES.** This row previously offered "change the reference and let the port follow at retirement"; there is no reference to change. One route remains

#### Next action

**DECIDE:** Decide whether a gate that cannot decide should exit non-zero. If yes: the port refuses, cells 10 and 11b flip from pinning-the-skip to asserting-the-refusal, and CI behaviour changes. **Only the port changes now**, which is simpler than when this row was filed and is the one benefit the retirement gave it for anyone whose compiler is missing. Related: the refute-crux gate already chose refusal for the solver preflight (finding 12), so the repository is currently inconsistent between two gates about what an undecidable run reports. That precedent got STRONGER when TOOL-RFC-002 retired on 2026-08-17: the refusal now lives in [`tools/refute-crux/refutecrux.llmll`](../../tools/refute-crux/refutecrux.llmll) and [`scripts/tests/test_refute_crux_solver_preflight.py`](../../scripts/tests/test_refute_crux_solver_preflight.py) asserts it against the PORT, four cases, so one LLMLL gate is now tested for refusing an undecidable run while its sibling LLMLL gate is tested for pinning a silent skip

### READ-SILENT-1

**READ-SILENT-1** (`HubQuery` reports "cannot read" as empty success) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** DECIDE

#### Status

**OPEN**, filed at v0.14.93. `HubQuery.hs` answers a failed read with an empty success-shaped result, so a caller cannot distinguish "the hub holds nothing" from "I could not read the hub".

**Filed separately from `SKIP-SILENT-1` rather than folded into it, on the user's adjudication**, and the reason is remediation and not taxonomy: that row is a CI gate exiting 0 having asserted nothing, and closing it changes two implementations in one commit; this one is a library function's return shape, and closing it changes a type. Both are finding 8's class, silent wrong answers, which argues for a shared **disposition** and not for a shared row

#### Next action

**DECIDE:** Decide the return shape: a `Result` over the read, or an explicit absent/empty distinction inside the existing shape. Then the gate, which needs an **unreadable** hub and not an empty one; those are different fixtures, and conflating them is how this class survives its own test

### JSON-TESTSUITE-1

**JSON-TESTSUITE-1** (differential-test the JSON parser against `nst/JSONTestSuite`) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**OPEN**, undelivered from JSON-1

#### Next action

**PLAN:** The parser ships at the `asserted` tier over agent-authored input and its only oracle is a ten-case hand-written battery in [`../scripts/build-smoke/capproc_exec.llmll`](../../scripts/build-smoke/capproc_exec.llmll). The standard ~318-case corpus needs a decision first: the parser exists only as codegen preamble **text**, so a differential run against `aeson` (already a compiler dependency, free to the generated closure) needs either a second copy of the parser inside the compiler or one GHC build per case.

### MARKER-STALE-1

**MARKER-STALE-1** (a closed row can keep a live Next Action marker, and no script reads column 3) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-09-14

#### Status

**OPEN**, filed 2026-09-14. [`UPDATE-PROTOCOL.md`](../UPDATE-PROTOCOL.md) requires a marker to move in the commit that records the decision, plan or measurement, and nothing enforces that. [`scripts/norm_claims_gate.py`](../../scripts/norm_claims_gate.py) is the only script that parses the Active Items table; it reads column 2 for `DRIFT-CT-3` and no script reads column 3.

**Measured 2026-09-14: two rows failed the rule.** `PROC-TIMEOUT-1` reads `CLOSED v0.23.5` and began its Next Action `**MEASURE:**`; the `DRIVER-LL` history row began its Next Action `**PLAN:**`. Both are corrected in the commit that files this row, so the row exists for the gate and not for the two edits

#### Next action

**PLAN:** add one Active Items invariant to the banner job: a row whose status cell does not begin `OPEN` must not begin its Next Action cell with `DECIDE:`, `PLAN:`, `MEASURE:` or `DOC:`, and carries a past-tense marker instead (`DECIDED`, `MEASURED`, `PLANNED`, `DOCUMENTED`). `CONSOLE-INIT-1` (v0.23.6) is the precedent for the past-tense form, and the rule needs no allowlist for history rows because a history row takes the past-tense form too. The table parse already exists in [`scripts/norm_claims_gate.py`](../../scripts/norm_claims_gate.py). **Sequenced after `FRONTMATTER-GATE-1`** (DRIFT-DOC-5) and beside `RECORD-FRESH-1` (DRIFT-DOC-6), which share that job. **A passing run proves nothing once the two rows above are corrected**, so the check needs a mutation cell on a deliberately stale marker, which is the requirement `FRONTMATTER-GATE-1` states for itself

### PERF-TEXT-1

**PERF-TEXT-1** (a built program spends about 10 µs per sample on text and integer plumbing, about 40 times Python) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** MEASURE · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the Netpbm codec builds ([`examples/netpbm/FRICTION.md`](../../examples/netpbm/FRICTION.md), [`examples/netpbm-swarm/FRICTION.md`](../../examples/netpbm-swarm/FRICTION.md); netpbm F11). Netpbm: a 256x256 P3 `copy` takes 2.2 s with `--contracts none` and 3.6 s by default (Python: 0.05 s); 512x512 P2 2.4 s and 169 MB RSS; linear in size. Read from the generated `Lib.hs`, not profiled: text is `String`, samples are `Integer`, each call result is deep-forced (`llmll_full`), and `parse-nat` runs a regex per token (`STR-TO-INT-STRICT-1`). The swarm's `string-split` + `regex-find-all "."` idiom ran any transform in 0.4-0.9 s at 106 MB, so the idiom accounts for part of the gap. Not reproduced at filing.

**Evidence 2026-12-03** (Day 3 of the external Advent of Code 2026 report, reproduced on `c019d1b4`): (I2) a proved `string-code-at` walk over a 141x141 grid took 84 s and 9 s in two solutions, and 0.06 to 0.19 s after `bytes-from-string` once and `bytes-get`.

#### Next action

**MEASURE:** Profile the netpbm `copy` (GHC `-prof`) and attribute time to `String` text, deep forcing and regex; commit the 256x256 inputs as a timing fixture; then decide between a `Text` representation and removing redundant forcing.

### SIDECAR-REGEN-2

**SIDECAR-REGEN-2** (the committed `.verified.json` files carry `checker_soundness_version` `"3"`, so every current binary discards them and one recorded verdict is out of date) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**OPEN.** Filed 2026-10-31 from the v0.33.4 doc pass. All six committed sidecars are stamped `"3"`; the stamp is `"6"` since v0.33.4 (`"7"` since v0.37.0, `"8"` since v0.37.1), so `verify` and `trust-report` discard each one and re-check. Measured on a build of `9dcbd9e9` against scratch copies: `examples/totp_rfc6238/totp_filled.ast.json.verified.json` moves `dynamic-truncate` `post` from `asserted` to `verified (liquid-fixpoint)`; `examples/banking_ledger/banking.llmll.verified.json`, `examples/erc20_token/erc20_filled.ast.json.verified.json` and both `examples/heartbleed/secure-channel` sidecars change only the stamp. `scripts/tests/fixtures/bytes_len_range_1/big.llmll.verified.json` is a deliberate v0.31.0 record (`test_bytes_len_range_1.py`): `verify big.llmll` exits 1 at `check` (`bytes-length-range`) and nothing rewrites it. `SIDECAR-REGEN-1` (SHIPPED v0.14.82) swept the same files once; no gate re-sweeps them when the stamp moves. **2026-11-01:** re-measured on a build of `350ba79e` (with `CALL-CONGRUENCE-1`) and of `ece61e0b` (without it): each binary writes the same six sidecars, and the `totp_filled` `dynamic-truncate` move is the only verdict change against the committed files in both.

#### Next action

**PLAN:** Re-verify the five example sidecars with the current binary and commit them; triage the `totp` move against `examples/totp_rfc6238/EXPECTED_RESULTS.json`, which freezes `verified: 0` and `asserted: 5` (`make benchmark-totp`). Keep the `bytes_len_range_1` fixture as it is. Then add a check that fails when a committed example sidecar's stamp is older than `checkerSoundnessVersion`.

### AWAIT-ASYNC-1

**AWAIT-ASYNC-1** (`await` turns Ctrl-C or another asynchronous exception into an `Error` value, so the program continues) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-11-01

#### Status

**OPEN.** Filed 2026-11-01 from the `FFI-TIER2-REFUSE-1` + `REGEX-ASYNC-1` plan (risk 4). `emitExpr (EAwait e)` in `CodegenHs.hs` wraps `Async.wait` in `try` and catches `SomeException`, so an interrupt delivered during the wait becomes `Left (show e)`, a `DelegationError`. The path is effectful and does not reach `CALL-CONGRUENCE-1`, which reasons about pure calls.

#### Next action

**PLAN:** Rethrow an exception for which `fromException e :: Maybe SomeAsyncException` is `Just`, as `REGEX-ASYNC-1` does, through the qualified `LExc` import. Fixture: a Haskell-level test that `UserInterrupt` from the awaited action is rethrown and an `ErrorCall` gives `Left`.

### VERSION-GATE-SCAN-1

**VERSION-GATE-SCAN-1** (the LLMLL version-gate port reads at most 24 characters of a version, and its cover tests one position) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-11-02

#### Status

**OPEN.** Filed 2026-11-02 after the v0.35.1 release. `leading-run` in `tools/version-gate/versiongate.llmll` folds over a literal list of indices 0 to 23, and `run-saturated?` discards a version that seems to run past that window. The window works around SPLIT-EMPTY-1 (an empty `string-split` separator did not terminate), which closed at v0.23.16. The file's own comment says a scan over `(range 0 (string-length s))` works and that the window stayed only to avoid parity work. The window caused a real failure: `run-saturated?` read only the character at index 24, so the v0.35.1 heading ("0.35.1: liquid-fixpoint 0.9.6.3.7 ...", a digit at index 24) read as cut off, the port took v0.35.0 from the next heading, and BUILD-GATE-1 failed on main while `scripts/version_gate.sh` passed. The narrow fix (`02e5d5a6`, merge `0147e386`) requires the run to fill all 24 characters as well. Its cover cell V15 places a dotted number at index 24 only, so it tests the boundary that broke and stops testing anything if the window size changes.

#### Next action

**PLAN:** Replace the bounded fold in `leading-run` with a scan over `(range 0 (string-length s))` that stops at the first character outside the alphabet, and delete `run-saturated?` and the 24-character bound. Rewrite V15 in `scripts/version_gate_cover.py` so it does not depend on a position: a second dotted number right after the colon, mid-title and at index 40 or later, each required to give the shell gate's answer. Update the scanner comments in `versiongate.llmll` (lines 44-57 and 80-116). Acceptance: the cover passes with the new port, the current port still passes it (the bug it pins is fixed), `test_version_gate_ll.py` passes, and BUILD-GATE-1 is green in CI.

### TEST-TIMEOUT-TREE-1

**TEST-TIMEOUT-TREE-1** (a timed-out Python test leaves its build or solver processes running) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-11-07

#### Status

**OPEN.** Filed 2026-11-07. `subprocess.run(timeout=...)` in `scripts/tests` kills only the direct child, so a timed-out test can leave `ghc`, `stack`, `fixpoint` or `z3` running for hours. In the 2026-11-07 session, abandoned builds and solvers did run for hours. A `_kill_tree` helper exists in test_bitwise_char.py on the unmerged branch char-code-bitwise/step-1, and it is not yet exercised.

#### Next action

**PLAN:** On timeout, kill the whole process tree, through one shared helper that every test in `scripts/tests` uses, starting from `_kill_tree`. Exercise it with a test whose child leaves a grandchild running past the timeout.

### BYTES-SMOKE-1

**BYTES-SMOKE-1** (build-smoke stage 5b still spawns `/usr/bin/printf` to write a byte the language can now write) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Amendment Rev 2a, item 8 (U5): the `printf` replacement left BYTE-IO step 3. `wasi.fs.write-bytes` can now write the fixture input `bin.dat` (`62 69 6e 61 72 79 20 ff fe 00 20 72 61 77 0a`) from [`buildsmoke.llmll`](../../tools/build-smoke/buildsmoke.llmll), and the step-3 pytest cells already pin the byte write. The edit was deferred because the port and [`build_smoke.sh`](../../scripts/build_smoke.sh) must print identical lines, so it is a CI risk with no new evidence. Folded in: the comment above `wasi.fs.sha256` in `builtinEnv` ([`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs)) still gives "the same reason there is no RBytes arm"; correct it in the same change.

#### Next action

**PLAN:** In the port's stage 5b, replace the `printf` spawn with `wasi.fs.write-bytes` of the same fifteen bytes, keep the printed lines identical to the reference, and run the full pytest suite.

### TFTP-BLOCK-BOUND-1

**TFTP-BLOCK-BOUND-1** (the TFTP example's verified `sender-next-block` requires block 65536 after block 65535, but the Block # field is 2 bytes) `[EXP]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** DECIDE · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from [`../experiments/vocab-agree-1/`](../../experiments/vocab-agree-1/README.md) finding F-4. `examples/tftp_rfc1350/roots/tftp.llmll` declares `(def-shell sender-next-block [acked: int] -> int)` with `(pre (>= acked 0))` and `(post (= result (+ acked 1)))` [T033, T063]. The wave sidecar records it `verified`, body-faithful. Nothing bounds `acked` or `result`, so at `acked = 65535` the verified post demands 65536, which a 2-byte field cannot carry (RFC 1350 lines 348-350). The TIDs in the same file carry a 0..65535 refinement (T027); the block numbers carry none. RFC 1350 does not say what follows block 65535, and the four VOCAB-AGREE-1 vocabularies gave four answers: wrap to 0, forbid the transfer, restrict the step's domain to `acked < 65535`, or leave it unbounded (the frozen roots). The verdict is sound for the model; the model is not the protocol.

#### Next action

**DECIDE:** the language-team picks the block-number semantics; the recommended reading is the domain restriction, which imports no wrap and no order. Then amend `examples/tftp_rfc1350/roots/FREEZE.md`, re-freeze the roots, re-run the wave, and add a mutant at the 65535 boundary so the change is visible in `examples/tftp_rfc1350/wave/EXPECTED_VERDICTS.json`.

### RFC-SWARM-ERRATA-1

**RFC-SWARM-ERRATA-1** (three statements in frozen RFC-SWARM artifacts are contradicted by the RFC text they cite) `[EXP]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** DOC · **Filed:** 2026-11-16

#### Status

**OPEN.** Filed 2026-11-16 from [`../experiments/vocab-agree-1/`](../../experiments/vocab-agree-1/README.md) finding F-4; each was checked against the pinned source bytes. (1) `examples/tftp_rfc1350/VERIFICATION_SCOPE.md` row T006 says an implementation "must not" implement mail mode and that RFC 1123 "forbids it"; RFC 1350 lines 80-81 say "should not be implemented or used" and RFC 1123 §4.2.2.1 says "SHOULD NOT be supported". The row is `Dispositioned out`, so no clause changes. (2) `experiments/rfc-swarm/runs/rfc826/scope.md` MD3 calls its reading of the reply's `ar$spa` "the only reading consistent with the example at 393-401". That example never states `ar$spa`, and clause A60 cites line 399, which is about `ar$sha`. The reading may stand as a decision; its justification does not. Whether a host may own several protocol addresses is open question 1 in `experiments/vocab-agree-1/arp/COMPARISON.md`. (3) The header of `experiments/rfc-swarm/runs/rfc826/roots.llmll` says the address and protocol-type sorts carry "no constants"; RFC 826 names the ether_type constants (lines 117-121) and the hardware broadcast address (lines 186-187).

#### Next action

**DOC:** add an errata note beside each frozen artifact rather than rewriting its bytes, since the frozen files are the record of the run. Restate MD3 as a recorded decision with its alternatives. Do not resolve MD3's underlying question here.

### CENSUS-BASELINE-2

**CENSUS-BASELINE-2** (the fallback census reports a file that newly passes `--strict-verified-core`, because the baseline predates it) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-12-02

#### Status

**OPEN.** Filed 2026-12-02 from the `DIV-WD` gate runs on v0.44.0. `python3 scripts/fallback_census.py` prints `fallback-census: 1 file(s) newly pass --strict-verified-core; refresh the baseline` (299 files, ratio 0.921, strict-pass 124). The file is `scripts/build-smoke/bytes_tabulate.llmll`, added by `BYTES-TABULATE-1` (`e284d74a`, v0.42.0); `scripts/fallback-census/BASELINE.json` (strict-pass 123, last written by `CENSUS-BASELINE-1`, `f154f262`) does not list it. The ratchet only warns on a gain, so nothing fails.

#### Next action

**PLAN:** Rerun the census with `--write-baseline` on a v0.44.0 build, check that the only strict-pass change is this file, and commit the new baseline.

### TEST-DISK-1

**TEST-DISK-1** (a full `pytest scripts/tests/` run needs about 7 GB of temporary space and fails with mass errors when the disk runs out) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-12-03

#### Status

**OPEN.** Filed 2026-12-03 from the `PBT-CALLEE-PRE-1` merge gate. Measured on `2c188831` (1110 passed, 10 skipped): 62 tests each leave a built program of about 106 MB under pytest's `tmp_path` (for example `test_indices_outside_int64_get0/bytes` and `/values`), 7.1 GB in all, held until the run ends; pytest also keeps the last three runs. `llmll run` adds one `/tmp/llmll-run-<name>-<tag>` build directory of about 105 MB per source (11 of them, 956 MB, after one run), which nothing removes. With 16 GB free, the first run hit `ENOSPC` at about 30% and every later test errored; the errors read as failures, not as a full disk. The 31-minute run passed only after the earlier runs' directories were removed.

**Evidence 2026-12-07** (llmll-raster IMAGE-LIB-2 build, 0.45.0): `runDirFor` (`DiagnosticFQ.hs:412`) hard-codes `/tmp` and ignores `TMPDIR`, so a test harness that moves its temp folder off the system volume still writes these trees there: 69 idle `/tmp/llmll-run-*` directories, 7.1 GB, contributed to a full system volume. Honour `TMPDIR` as part of the fix. **`TMPDIR` part done 2026-12-08** (`TMPDIR-HONOUR-1`, see `FQ-DEBUG-SYMLINK-1`): `llmll run` now builds under `$TMPDIR/llmll-run-<base>-<tag>`. Removing the build trees is still open.

#### Next action

**PLAN:** Remove each test's build directory when the test passes (a shared fixture, or `tmp_path_retention_policy = "failed"` in the pytest configuration), and decide whether `/tmp/llmll-run-*` is a cache to keep or a directory to delete after the run. Pin it: a full run's peak temporary use, measured before and after.

### TOTP-PAD-OTP-PRE-1

**TOTP-PAD-OTP-PRE-1** (the TOTP example's `pad-otp` has a post that is false for a negative width) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-12-14

#### Status

**OPEN, low.** Filed 2026-12-14 from AoC batch B5, step 5. With the string length lemmas, `pad-otp` in `examples/totp_rfc6238/totp_filled.ast.json` became body-faithful, and its verdict is `abstraction fallback (abstraction:app:int-to-string)`, exit 0. The post is false for a negative `d`: `otp = 5`, `d = -1` returns `""`. The fallback is correct, because `int-to-string`'s lemma is a bound and a bound never refutes; with a `pre` that excludes `d < 1` the function can verify.

#### Next action

**PLAN:** Add `(>= d 1)` to `pad-otp`'s `pre` in `examples/totp_rfc6238/totp_filled.ast.json` (and `totp.ast.json` if it carries the contract), then re-check the example's expected results.

### MUTANTS-FRESH-TREE-1

**MUTANTS-FRESH-TREE-1** (`examples/y4m/tools/mutants.py` fails in a fresh tree, and a strict-core error reads as an UNEXPECTED verdict) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-12-14

#### Status

**OPEN, low.** Filed 2026-12-14 from AoC batch B5, step 3 (Y4M mutants M3 and M4B; `ABSTRACTION-RESULT-LEN-1`). The script copies `.verified.json` sidecars that a fresh checkout does not have, so it fails before it runs a mutant, and a `--strict-verified-core` error in a mutant is printed as an UNEXPECTED verdict. B5 changed its M4B expectation to refuted; the pytest cells in `scripts/tests/test_examples_bytes_1.py` are the gated check.

#### Next action

**PLAN:** Make the script verify the imports first (or skip a missing `.verified.json`), and report a strict-core refusal as its own outcome, not as an UNEXPECTED verdict.

## Trigger-gated Parking Lot

### TIMING-TEST-FLAKE-1

**TIMING-TEST-FLAKE-1** (the hspec timing example "the decomposition idiom is linear" fails under load) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-12-23

#### Status

**OPEN, low.** Filed 2026-12-23 from NAME-RESOLVE-1 release 1, step 6 attempt 2 (loop run `name-resolve-1`). `compiler/test/Spec.hs:16697` takes one sample per input size; the full gate measured a ratio of 9.02 against its limit of 8 and passed in five targeted reruns. The branch does not change the timed function.

#### Next action

**PLAN:** Take the best of several samples per size, or widen the limit, so one slow moment does not fail a full run.

### LEAN-GA

**LEAN-GA** (subsumes TRUST-2b)

#### Description

Real (non-mock) Leanstral integration → `verified-lean` evidence. **Demo slice shipped v0.14.8:** `--leanstral` proves a faithfully-translatable nonlinear obligation in Lean 4 + Mathlib and records `verified-lean` (`DLVerifiedLean`, a peer of SMT `verified`, superseding the original `VLProvenLean`) + a re-checkable `.lean` certificate (`examples/leanstral-demo/`). **Deferred = the three-layer production rebuild:** `LeanTranslate.hs` faithful across all escape classes, full nonlinear/inductive worklist routing, and the retry-with-error loop + Lean-staleness revalidation. Design: [`leanstral-integration-scope.md`](../design/leanstral-integration-scope.md). **Scope additions, 2026-10-14** (item B of [`design/external-review-v0-29-0-triage.md`](../design/external-review-v0-29-0-triage.md)): (1) a `lean-crux` gate joins the rebuild's scope: a frozen set of FALSE obligations, so a faithful translation must never yield a provable theorem from a false contract (the `refute-crux` discipline applied to the Lean path); an earlier syntactic form can ship before LEAN-GA: each emitted theorem keeps every hypothesis and no `h_pre` is `True`. (2) A fixed Lean prelude of LLMLL's primitive semantics is recorded as a Layer 1 option, declined while the translation covers only `int` and `bool`.

#### Trigger

Production three-layer rebuild (external availability partly cleared by Leanstral 1.5)

### MCP

**MCP**

#### Description

MCP integration for the compiler CLI

#### Trigger

Concrete external integration request

### HUB-CONTRACT-1

**HUB-CONTRACT-1** (`hub query` by contract subsumption, not only by signature) `[CT][SPEC]`

#### Description

**OPEN — UNSCHEDULED**, filed 2026-10-14 from item E of [`design/external-review-v0-29-0-triage.md`](../design/external-review-v0-29-0-triage.md). `hub query --signature` matches types only (`HubQuery.hs`). `RefineReuse.hs` already tests contract subtyping (`pre_s ⟹ pre_D`, `post_D ⟹ post_s`) as two Horn constraints, but only over same-scope defs. The new design work is cross-scope free symbols: a hub contract that names a symbol unresolved in the query scope is listed as `unresolved`, never dropped, and a contract outside the fragment reports `unknown`, not `no match`. No measured demand.

#### Trigger

`READ-SILENT-1` closed (a contract query over a hub read that fails silently would report "no match"), and a reuse request from an experiment or an external user

### CMD-A

**CMD-A** (parameterize `Command[a]`) `[CT]`

#### Description

**RECORDED TARGET — not scheduled.** When it lands it retires `RESP-FACT-1`'s delivery rule (v0.17.0), because the producer then lives in the type of the response rather than in a syntactic surrogate ([`design/resp-fact-proposal.md`](../design/resp-fact-proposal.md) §5.5)

**Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** The free-monad-over-signature construction (Swierstra, *Data Types à la Carte*, JFP 2008; Kiselyov and Ishii, *Freer Monads, More Extensible Effects*, Haskell '15): each operation carries its own result type and the harness is the interpreter. Closes EFFECT-RESP's command-to-response pairing residue. Cheaper than the GADT framing suggests, because the effect constructors live in the sealed `builtinEnv` and never reach the user-facing `type` grammar. **Adds no verification surface**: a bind is an IO construct so it lands in `def-shell` by the existing `LLMLL.md §4.1` rule, and its continuation is a lambda, already outside `Σ_auto` per the `ELambda` row in `LLMLL.md §5.3.5`. **Declines algebraic-effect handlers** (Plotkin and Pretnar, ESOP 2009; Bauer and Pretnar, JLAMP 2015): delimited continuations would break the crash-freedom rule at `LLMLL.md §9.7` and make a linear event log an inadequate replay record. That exclusion belongs in the CMD-A proposal when written, rather than being rediscovered. **Amended 2026-11-14:** "adds no verification surface" holds only for a bind whose continuation is a lambda, and must not be cited for a bind surface that the compiler defunctionalizes into first-order segments; that design keeps every continuation verifiable and is parked separately as `EFFECT-BIND-1`. The language-team and professor reads of 2026-11-14 also note that moving response-handling code out of a `:step` arm into a lambda may remove surface rather than leave it unchanged; the CMD-A proposal settles that when written. `CMD-A` closes the command-to-response pairing cost and leaves the hand-written-continuation cost untouched.

#### Trigger

`RESP-FACT-2` reports that a second declared fact needs a new delivery rule

### EFFECT-BIND-1

**EFFECT-BIND-1** (a bind surface over effects, compiled to the `:step` machine) `[CT][SPEC]`

#### Description

**PARKED 2026-11-14**, filed from a Haskell Discourse exchange that placed the Command/Response model in the Haskell 1.2 lineage (`Dialogue`, then continuation I/O, then monads) and from parallel language-team and professor reads the same day. **Proposal:** a block such as `r <- (wasi.fs.read p)` followed by code that uses `r`, split by the compiler at each bind (CPS, then defunctionalization, as C# and Rust compile `async` to state machines): each continuation becomes a generated control tag plus its live variables in the state, so the checked program stays a Mealy step machine. Known continuations only; no first-class actions and no user combinators, so the semantics stay arrow-shaped rather than monadic. Lux, *Declarative Debugging Meets the World* (ENTCS 216, 2008) §4 is the nearest prior structure: evidence travels inside the effect's result and atomic primitives get trivial adaptors, here the builtin's declared fact (§13.9). **What it buys agent authors:** it removes hand-written continuations (`tools/build-smoke/buildsmoke.llmll` carries about 123 control-tag arms, and stage 2a needs five phases, line 205) and pairs each response with its command by construction (the `Anchor2aX1`/`Anchor2aX2` split at line 218 records a FAIL on a good tree from an unpaired check). No experiment yet shows that agents make fewer errors with it. **Why parked, not DECIDE:** the verification gain (a per-tag resume assertion, facts carried across commands) has almost nothing to quantify against while the fact table holds one declared fact, and `docs/design/driver-ll-campaign-close.md` counts 55 proved `def` against 581 `def-shell`. **Constraints a proposal must meet:** a keyword distinct from §9.6 `do` (whose `[s <- e]` binds state, not a response) and from `await` (§11.2); `cli` mode first, because console mode delivers an input line to a block suspended at a bind; no loops inside a block in v1, since a back-edge makes the resume assertion a loop invariant (Floyd cut point), with a κ per tag in a later version; reject or define a bind on `seq-commands` (discard-left, §9.3); a block must not span the terminating step (§9.5); a source map from every generated tag to its bind line, for `.fq` names, diagnostics, the trust report and the event log; a generated frame sealed from `:done?` and `:status`; a bind block is one checkout unit, coarser than today's phase-per-`def-shell`. **Experiment that gates it:** a pre-registered A/B in `experiments/minimal-agent/` with no compiler change, the bind surface lowered to today's code by a preprocessor outside `compiler/`. Arms: hand-written control tag; bind surface; a simulated `Command[a]`, to separate the pairing gain from the continuation gain. Tasks: read a config then the file it names; run a process then read its output; retry N times; read until EOF. Metrics: turns to `check`-clean, behaviour-test pass rate, hand-classified wrong-arm or wrong-tag defects, tokens per task. Decline it if the bind arm shows no gain beyond the `Command[a]` arm.

#### Trigger

A findings file under `experiments/` that names `EFFECT-BIND-1` reports a continuation-specific gain over the simulated `Command[a]` arm

### REPLAY-INJECT

**REPLAY-INJECT** (record each non-deterministic call's return and inject it on replay) `[CT]`

#### Description

**OPEN — UNSCHEDULED**; **not** blocking any DRIVER-LL phase **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** The mechanism `LLMLL.md §10a` specifies and EVENT-LOG-2 removes from the spec, preserved as work rather than deleted because **EFFECT-RESP degrades the shipped oracle**: once RC-1 lands, `:step` consumes a `Response` produced by performing the previous command, so on replay `replayOne` re-runs `wasi.fs.read` against the filesystem as it stands at replay time and reports "the world changed" as divergence, indistinguishable from "the program changed". Injection makes the trace self-contained again and is the named repair. **MEASURED at v0.14.83, and the prediction named the wrong failure first.** This row expected replay to break on `wasi.fs.read` re-reading a changed world; it broke upstream of that, in harness line framing, on programs that read no files at all (`REPLAY-FRAME-1`, fixed). The EFFECT-RESP degradation below still stands. **MEASURED at v0.28.1 (`EVENT-LOG-2` Rev 2):** a console program that reads `wasi.clock.monotonic` on one turn and prints the reading on the next, with `:deterministic true` on the clock import, replays at `2/4 events matched` with no change to its source; the two diverging events are the two that print a reading. A program whose `:init` prints `welcome` replays at `1/2`, `expected="a" actual="welcomea"`: the `:init` output is unlogged and also unframed, so it joins the first turn's output. This row additionally now owns **`:init` output logging**, deferred from `REPLAY-FRAME-1`: `:init`'s output is printed but not logged, so replay misaligns by `count('\n')` lines for any program with a printing `:init`, and the only correct repair reverses the deliberate decision at `CodegenHs.hs:1543-1546` and changes shipped programs' stdout bytes. Scope: per-call interception at the codegen boundary for every `wasi.*` builtin, a populated `captures` array, a `captures` field on `EventLogEntry`, and a replay mode that swaps effect implementations for log reads — larger than EFFECT-RESP. Sub-items: **W-REPLAY-INERT**, a declaration-site warning on `(capability … :deterministic true)` whose **in-tree firing population is zero** (first firing site would be the driver), and retiring `ReplayStatus` ([`Syntax.hs:74`](../../compiler/src/LLMLL/Syntax.hs), `:871-873`) once §10a's status table is withdrawn. Design record: [`design/event-log-scope-proposal.md`](../design/event-log-scope-proposal.md).  **Scope widened at v0.29.0 (`MODE-CLI-1`, settlement Rev 1 amendment 6):** a `:mode cli` program writes no log, and an input log would have nothing to record, because its only inputs are the `Response`s of its own commands and replay performs those commands again. A `cli` trace is meaningful only as a value log, which is this row. **Scope noted 2026-10-31** from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Rev 2: a value log must also encode an `RBytes` payload in JSON (base64 or hex), a deferred format decision. **Scope noted 2026-11-15** from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Amendment Rev 2a, item 4: this row also inherits the decision on capturing `wasi.io.stdin-bytes`, a read that consumes the whole stream, together with the `RBytes` value encoding. `:deterministic true` on `wasi.io` is accepted, not refused, so the flag is no guard against it.

#### Trigger

A consumer needs a self-contained trace (`EVENT-LOG-2` closed at v0.28.2 on shape (b), so its half of this trigger is spent)

### HTTP-SERVE-1

**HTTP-SERVE-1** (an HTTP server entry mode for a proved decision service) `[CT][SPEC]`

#### Description

**PARKED 2026-10-12** by Decision 2 of [`design/entry-mode-settlement-proposal.md`](../design/entry-mode-settlement-proposal.md), which retired the `http` stub at v0.29.0 (`MODE-HTTP-1`). **Use case:** deploy a verified core (the `withdraw-demo`, `payments-core`, `banking_ledger`, `token-revocation-emergent`, `totp_rfc6238`, `erc20_token` and auth-walkthrough family) so that the proved function answers each request. Agent tool servers do not need it: MCP's stdio transport is newline-delimited JSON-RPC, which `console` already serves. **Design questions it carries:** (1) a `Request` type (method, path, query, headers, body); (2) reply as data, `:step` returning `(State, Reply, Command)`, so the type gives exactly one reply per request (a reply issued as a `Command` cannot be counted until `CMD-A`). Limit: a reply cannot depend on a command issued for the same request; that needs multi-step requests or a deferred reply; (3) serial handling, because state threads from one request to the next; (4) runtime policy owned by the harness (body-size limit, timeouts, bind address), with capability enforcement still `CAP-1-REAL`; (5) a dependency tier (`warp`, `wai`, `http-types`) in each server program's generated package; (6) replay, where requests are inputs and replies outputs, which widens §10a's "only the console harness writes a log"; (7) no new proof obligations, request parsing being shell.

#### Trigger

A named consumer: a decision-service example someone wants to deploy, or a port of `llmll serve` to LLMLL

### LOOP-MEASURE-1

**LOOP-MEASURE-1** (a `(decreases …)` measure on a `cli` `def-main`) `[CT][SPEC]`

#### Description

**PARKED 2026-10-12** by the professor review folded into [`design/entry-mode-settlement-proposal.md`](../design/entry-mode-settlement-proposal.md) Rev 1 (amendment 5). A `(decreases …)` clause on a `:mode cli` `def-main`, discharged as strict descent of a measure over the state across `:step`, would remove the `unbounded_entry_loop` marker that v0.29.0 reports. Not filed as work now: the tools that would move to `cli` first keep their work queue in an untyped record, so a measure would always report "unverified". The supported bound until then is a counter in the state that `:done?` reads (`LLMLL.md §9.5`).

#### Trigger

A `cli` program with a typed state and a step whose body verifies

### FLOAT-OPS-1

**FLOAT-OPS-1** (arithmetic, ordering and conversions on `float`) `[DESIGN]`

#### Description

**OPEN, trigger-gated.** Filed 2026-10-21 from [`design/decimal-numbers-proposal.md`](../design/decimal-numbers-proposal.md) Rev 0, option (a), recorded rather than scheduled. `float` is a primitive type (`LLMLL.md` §3.1) with literals and `=` only; the real-program probe of 2026-10-21 needed decimal arithmetic and `DECIMAL-1` covers that case over `int`. Semantics fixed now so the row can be planned when it fires: finite only (a NaN or infinite result is the runtime error `FloatNonFinite`), negative zero canonicalized to positive zero.

**Note 2026-12-06** (soundness-adversary pass on `POST-SELF-EQ-1`, merge `664d7609`): the verifier now decides a comparison of a term with itself before the solver, so `(post (= x x))` on a `float` is `verified`. That is sound only while no `float` value can be NaN, as the semantics above require; a design that admits NaN must exclude `float` from that rule.

#### Trigger

A filed row or design doc that names a program needing IEEE arithmetic or IEEE storage

### GENERIC-TYPES-1

**GENERIC-TYPES-1** (generic `type` declarations) `[CT][SPEC]`

#### Description

**OPEN, trigger-gated.** Filed 2026-10-24 from [`design/generics-proposal.md`](../design/generics-proposal.md) Rev 1 (deferred from v1). Generic `type` declarations, `args` on `TypeNamed`, type application, the CTOR-FN-FIELD-1 extension to generic types (review witness G2: `data Box a = Box a (a -> a) deriving (Eq, Show)` fails GHC), and the regular-recursion rule for types. Depends on `GENERICS-1`, which shipped in v0.33.0.

#### Trigger

A program that needs `Opt[a]`, a generic tree or a generic queue type

### BYTES-SLICE-CONTENT-1

**BYTES-SLICE-CONTENT-1** (a `bytes-slice` result carries a length fact and no content fact) `[CT]`

#### Description

**OPEN, trigger-gated.** Filed 2026-10-31 from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Rev 2. The content would be ground instances `r[j] = b[s + j]` for a slice; v1 ships the length fact only.

#### Trigger

A real program whose post relates slice contents to the source

### BYTES-NARROW-1

**BYTES-NARROW-1** (no conversion from `bytes` to `bytes[n]`) `[CT]`

#### Description

**OPEN, trigger-gated.** Filed 2026-10-31 from [`design/byte-io-proposal.md`](../design/byte-io-proposal.md) Rev 2. When it ships it takes the professor's form: a `pre` `bytesLen(b) = n` (PROVE), `n` from the determining context as for `bytes-zero`, reflection as the identity, and no `Result` form.

#### Trigger

A consumer that feeds a file into `sha1` or `hmac-sha1`

### MOD-PROGLIB-1

**MOD-PROGLIB-1** (should a module that declares `def-main` be importable and openable?) `[DESIGN]`

#### Description

**OPEN, deferred by language-team 2026-09-05.** Routed from [`design/resp-fact-proposal.md`](../design/resp-fact-proposal.md) §16 item 11, cell c36, which measures that such a module imports and opens today. The question is normative and no measurement settles it. `RESP-FACT-1`'s export condition makes the answer irrelevant to that row's soundness, which is why it is deferred rather than blocking.

**Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** Decide it in a later revision of the module section of [`LLMLL.md`](../../LLMLL.md). Owner: language-team.

#### Trigger

the next revision of the module section of `LLMLL.md`

### SHA1-DOMAIN-1

**SHA1-DOMAIN-1** (the declared `sha1` domain is narrower than the standard it names) `[CT][SPEC]`

#### Description

**OPEN**, filed 2026-08-16 by the `BUILTIN-BODY-1` work and deliberately excluded from it. `sha1 : bytes[20] → bytes[20]` in `builtinEnv`, so it hashes exactly twenty bytes. FIPS 180-4 admits any length, and the preamble's own `sha1_hash :: [Word8] -> [Word8]` also takes any length and returns exactly 20 bytes via `take 20`. **So the declared domain is a narrowing the runtime does not need.** [`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs) records that a `bytes[n]` signature needs machinery this row does not have, in the comment that already anticipates this shape for a pure `sha256` **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** Widen to `bytes[n] → bytes[20]` when the real crypto backend that `LLMLL.md` §13.11 requires for distribution builds replaces the stub. **Not urgent while the backend is a stub**: the narrow domain and the stub are two independent defects, and fixing the type without the backend buys nothing

#### Trigger

the real crypto backend replaces the stub (`LLMLL.md` §13.11)

### PROC-PATH-LINT-1

**PROC-PATH-LINT-1** (nothing warns when a `wasi.proc.run` call names one literal path as both an input and an output) `[CT]`

#### Description

**OPEN**, proposed by professor review of TOOL-RFC-006 on 2026-08-11 and **deliberately not built**. `PROC-STDIN-1` defines what `in == out` does rather than rejecting it: the child reads an empty file, because `WriteMode` truncates first. That is correct and it matches the shell, and it is still almost certainly a defect when a writer does it. A **runtime** rejection was considered and dropped, because it shortens no repair distance for an agent, which is the governing criterion at the top of this file **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** `tcWarnOrError` ([`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs)), which warns normally and raises an error under `--strict`. Fire when the `stdin-path` argument and either output-path argument are **syntactically equal string literals** and the literal is not the null device. **It must not fire on `stdout-path == stderr-path`**, which is the merge idiom and is correct. **A positive witness is owed before this ships**: `(wasi.proc.run "cat" [] "." "log.txt" "err.txt" 30 "log.txt")` must fire and `(... "log.txt" "log.txt" 30 "/dev/null")` must not. **Nothing in the tree's 17 call sites trips it today**, so a guard built now would have no in-tree witness

#### Trigger

a second `wasi.proc.run` path is added, or a writer hits the `in == out` case

### CDP default-on

**CDP default-on** (promote `--cdp` / `--weakness-check` / `--spec-coverage` into the default serious-verify path)

#### Description

**DEFERRED (nice-to-have) — not pursued** **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** Available opt-in via `--strict-verify`. All preconditions closed by v0.14.4; wall-clock characterized (`experiments/cdp-perf-0/`: `--cdp` roughly 2–3× verify time on modules with candidates). Flipping the default was considered and deferred on cost/UX grounds (unprompted diagnostic surface on every `verify`; the `--strict-verify` opt-in is preferred). Revisit if a concrete need emerges.

#### Trigger

`--cdp` wall-clock under 1.5× verify time on the examples set

### INT-3

**INT-3** (`MachineInt` QF-BV alias)

#### Description

**P3 — open** **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** LT design when scheduled; promote to P1 if INT-PRE shows TOTP regression > 5× (cleared at 1.015×, so dormant)

#### Trigger

INT-PRE shows a TOTP regression over 5× (cleared at 1.015×)

### OBLIG-1-FOLLOWON

**OBLIG-1-FOLLOWON** (populate reserved obligation-report fields)

#### Description

**v1 + v2a + v2b SHIPPED — residual one province deferred** **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** The `assumptions` field carries: (v1, v0.14.29) refinement predicates of in-scope refinement-typed **params**, α-renamed to the binder; (v2a, v0.14.31) **let-definitional equalities `(= y e)`** for in-scope let-bindings with a QF-LIA RHS (`ScopeBinding.sbDef` + `tcDefs`); (v2b, v0.14.32) **match-scrutinee case hypotheses `(= s (Ctor x))`** (nullary: `(= s Ctor)`), accumulated per-path across nested/sequential matches, shadow-guarded (`SketchHole.shHyps` + `matchHypothesis`/`withHyp`). **Deferred province**: `def-invariant` axioms (needs provenance tagging → schema bump, an unverified invariant being a TCB assumption). All value paths (`expected_return_type`, `available_functions`, `assumptions`) populated.

#### Trigger

a consumer of def-invariant axioms appears

### RET-BRANCH-PREF

**RET-BRANCH-PREF** (prefer the concrete branch at an `if` join when the other synthesizes the `?` wildcard) `[CT]`

#### Description

**Stage 1 SHIPPED v0.14.72; Stage 2 recorded, not proposed** **Moved here 2026-09-07 (ROADMAP-REGROUP-1). Next Action, as filed:** `inferExpr (EIf ...)` returned `thenType` unconditionally, so a wildcard then-branch silently won over a concrete else-branch. That left the last member of the FQ-RESULT-SORT-1 trigger set crashing: an unannotated contracted **recursive** def whose recursive call sits in `then` position synthesized `TVar "?"`, which `sortA1` lowers to `FQInt`. Stage 1 (`preferConcreteOnSelfCall`) prefers the concrete branch **only when the other is a self-recursive call**, where the wildcard is the enclosing function's own return type and the concrete branch determines it, making the preference a least-fixpoint step rather than a guess. Conservative: only a bare `EApp` headed by the enclosing function matches, so a self-call under `let` or wrapped in an operator declines and pre-existing behaviour stands. **Stage 2** (dropping the side condition, which would also fire for a *foreign* unannotated callee) is recorded and gated on a corpus `.fq` byte-diff plus a typecheck-acceptance diff; a wildcard return is idiomatic, 104 unannotated def heads corpus-wide and 72 alongside another unannotated callee, so the general form must be measured before it ships. Design: [`design/ret-branch-pref-proposal.md`](../design/ret-branch-pref-proposal.md) (Rev 0) with its paired professor review. Tests RBP-1..3; corpus `.fq` byte-identical across 128 files.

#### Trigger

a crash shape that Stage 1 (v0.14.72) does not cover

### FALLBACK-CENSUS-1 residue (1)

**FALLBACK-CENSUS-1 residue (1)** (the per-CI-run body-faithful ratio is built and not wired in) `[CT]`

#### Description

**The decision this row waited on is MADE (2026-09-09): `--jobs 1`.** Deferred here from G1 the same day by decision, not by a block. The instrument, its baseline of 98 files and its 21-cell cover all ship, and `make fallback-census` runs it; the CI step that ran it every build was removed at v0.22.0 when the runner killed it twice. **The cap candidate is refuted rather than disfavoured.** Five isolated samples on 2026-09-09 span 4.68 to 6.83 GB over identical input, a second population file exceeds 5 GB ([`../examples/heartbleed/secure-channel/agent-fill/sc-channel-agentfilled.llmll`](../../examples/heartbleed/secure-channel/agent-fill/sc-channel-agentfilled.llmll) at 5.34 GB in 59.6 s), and a 16 GB `ubuntu-latest` runner cannot hold a cap above that tail plus a second worker. `--jobs 1` costs about 6 min of wall clock per run. **What is owed when the trigger fires:** wire the step back at `--jobs 1`, below the "Put fixpoint on PATH" step in `spec-roundtrip`, and record the ratio where a later run can diff it. Record: [`design/fallback-census-1-implementation-plan.md`](../design/fallback-census-1-implementation-plan.md) §12.2, corrected 2026-09-09. `VERIFY-MEMORY-1` carries the memory measurement and is parked. **2026-11-01: the memory figures in this cell predate `FQ-FLAT-NEST-1`, which closed `VERIFY-MEMORY-1`.** Measured after it: `sc-channel.llmll` verifies in 2.0 s and `sc-channel-agentfilled.llmll` in 0.9 s, each with a `fixpoint` peak of 78 MB, so the memory argument against a cap and for `--jobs 1` no longer holds. The trigger below is unchanged; whoever wires the step re-measures the population first.

#### Trigger

the Active Items census reports 45 rows or fewer (56 at v0.23.0, 55 after this move, **60 on 2026-09-10** after three instrument and schema rows plus `TYPE-SHADOW-1` and `HOLE-KIND-PIN-1` were filed), **or** `FRAGMENT-BASIS-1` and `VERDICT-UNSTABLE-1` have both left Active Items (**half met 2026-09-09**: `FRAGMENT-BASIS-1` was settled by decision and left for the Closed table, `VERDICT-UNSTABLE-1` has not, and `MUL-LIT-1` arrived in its place so the row count did not fall, and **this trigger has NOT fired**)

### FFI-KERNEL-REUSE-1

**FFI-KERNEL-REUSE-1** (output-buffer reuse across kernel calls) `[CT]`

#### Description

**OPEN, trigger-gated.** Filed 2026-11-04 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3. Needs a linearity discipline.

#### Trigger

Allocation and zero fill above 10% of frame time, measured.

### FFI-KERNEL-HS-1

**FFI-KERNEL-HS-1** (a developer-owned Haskell kernel with the kernel convention) `[CT]`

#### Description

**OPEN, trigger-gated.** Filed 2026-11-04 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3. It reopens the closed package set (D5) by a back door.

#### Trigger

A kernel that is simpler in Haskell than in C.

### FFI-KERNEL-POST-1

**FFI-KERNEL-POST-1** (content or value `post`s on a kernel, assumed under the row) `[CT]`

#### Description

**OPEN, trigger-gated.** Filed 2026-11-04 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3. Must keep invariant I2 (Part 4), or use the pointwise form.

#### Trigger

A caller post that needs a kernel fact other than length.

### FFI-KERNEL-LIB-1

**FFI-KERNEL-LIB-1** (link a named native library under the kernel convention) `[CT]`

#### Description

**OPEN, trigger-gated.** Filed 2026-11-04 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3. Through `extra-libraries`; the trust text names the library and its version.

#### Trigger

A kernel that needs a native library that cannot be copied into the source file.

### FFI-CONTRACT-1

**FFI-CONTRACT-1** (a Tier 1 interface entry carries no contract) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-20

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-20 from [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 2.

#### Next action

**DECIDE:** `pre` and `post` on interface entries, assumed at call sites and listed in `ffi_assumptions`. First example, from Rev 3 E24: `Data.Text.splitOn` calls `error` on an empty separator, so its entry wants `(pre (not (= sep "")))`.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FFI-UNINTERP-1

**FFI-UNINTERP-1** (a pure Tier 1 function keeps its caller out of the strict core) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-20

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-20 from [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 2. Under FFI-TIER1-1 a `def` that calls an interface function is refused by `check` (`core-membership-violation`, E9), with or without `--strict-verified-core`.

#### Next action

**DECIDE:** Admit a pure FFI function as an uninterpreted symbol under a disclosed totality assumption. **Noted 2026-10-31** ([`design/ffi-determinism-proposal.md`](../design/ffi-determinism-proposal.md) Rev 1, Part 6): admission keeps the binder-only Ackermann form of `CALL-CONGRUENCE-1`. An axiom form over a partial function brings a totality obligation that congruence does not need.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FFI-OPAQUE-1

**FFI-OPAQUE-1** (Tier 1 cannot hold a Haskell value that has no LLMLL type) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-10-20

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-20 from [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 3. `Day`, `Vector`, `Value` and lazy `ByteString` have no LLMLL counterpart, so `time`, `vector` and `aeson` reach nothing even with D10 (reach table, D8). **Noted 2026-10-21** by the v0.30.10 real-program probe of 2026-10-21 (three CLI tools written from the docs: a CSV reporter, a log analyser and a duplicate-file finder): `Data.Time.isLeapYear` (`Year = Integer`) builds and runs on v0.30.10, so `time` reaches one export; everything over `Day` still needs this row.

#### Next action

**DECIDE:** Sealed handle types: an LLMLL name for a Haskell type that a program can hold, pass and give back to interface functions, but not inspect. `FFI-DETERM-GATE-1` ships with or before this row: `Vector` makes the `Data.Vector.unsafe*` exports reachable.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FFI-NARROW-1

**FFI-NARROW-1** (an `int` cannot be passed where a Tier 1 export takes `Int`) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-10-20

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-20 from [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 3. Narrowing `Integer` to `Int` is partial, so Rev 3 D10 refuses `hs-int` in an argument (E18); `Data.Text.take` and `justifyLeft` stay unreachable.

#### Next action

**DECIDE:** A range `pre` derived from the boundary type, as `bytesLenParamPre` derives a length, discharged at a `def-shell` call site (needs `SHELL-CALL-PRE-1`); or a run-time range check that answers through `Result`. Does not depend on `FFI-CONTRACT-1`.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FFI-KERNEL-1

**FFI-KERNEL-1** (a native C kernel over byte buffers) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** PLAN · **Filed:** 2026-11-04

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-11-04 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3. The Y4M probe measured 1.8–2.5 µs per input byte for an LLMLL-native pixel loop (`examples/y4m/FRICTION.md` F2); Tier 1 `bytes` alone does not unblock the use case (Part 2).

**Merged 2026-12-23 from `FFI-TIER2-1`.** **OPEN.** Filed 2026-10-31 from [`design/ffi-determinism-proposal.md`](../design/ffi-determinism-proposal.md) Rev 1, Part 7. `FFI-TIER2-REFUSE-1` refuses `c.*` at `check`, because no `c.*` program builds. This row is the work that lifts the refusal. Workaround: a `haskell.*` Tier 1 import or a `wasi.*` builtin. No tracked program imports `c.*`.

**Next action was:**

**PLAN:** Answered 2026-11-04 by [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3: Tier 2 is built as the kernel convention, `FFI-KERNEL-1`, not as a general C type mapping, which is refused by design. This row closes when `FFI-KERNEL-1` ships, on the kernels-only scope.

#### Next action

**PLAN:** Parts 3–5 of the record, and Part 1 (the `bytesLen ≤ 2^63−1` bound, the upper half of `measure-nonneg`) if `BYTES-UNSIZED-1` does not ship it. A `c.*` import with `kernels` is lifted from `ffi-tier2-refused`. Inputs are pinned and read-only, the output is fresh, and every length relation is a checked `pre`. The `out-len ≤ 2^63−1` obligation falls back on failure. `#include` takes an allowlist of standard C headers. Depends on `BYTES-UNSIZED-1`, then `FFI-BYTES-1`. Closes `FFI-TIER2-1` at ship.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FFI-DETERM-GATE-1

**FFI-DETERM-GATE-1** (nothing stops Tier 1 growth from reaching a nondeterministic export at a pure type) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** PLAN · **Filed:** 2026-10-31

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-31 from [`design/ffi-determinism-proposal.md`](../design/ffi-determinism-proposal.md) Rev 1, Part 8. `CALL-CONGRUENCE-1` trusts every Tier 1 export as deterministic. A `ghc -e ':browse'` sweep over the nine D5 modules in `lts-22.43` finds no nondeterministic export that is reachable today. `Data.Vector` exports `unsafeIndex`, `unsafeHead`, `unsafeLast` and others, whose out-of-bounds use reads undefined memory. They become reachable when `FFI-OPAQUE-1` gives `Vector` a boundary type.

#### Next action

**PLAN:** Ships with or before `FFI-OPAQUE-1`, or before any change to the D5 module set. Add a per-export denylist in `Ffi.hs` that refuses `Data.Vector.unsafe*` by name at `check`; `ffi-name-unmappable` is the precedent for a refusal by name. Run the denylist before the type check, so the fixture works before `FFI-OPAQUE-1`. Add one sentence to D5 in [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md), by amendment note: a package or boundary type added to Tier 1 carries a determinism review of the exports it makes reachable. Fixture: a `haskell.vector` entry that maps to `unsafeIndex` is refused at `check` by name.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FFI-SIG-TABLE-1

**FFI-SIG-TABLE-1** (`check` cannot see whether a Tier 1 export exists or what its type is) `[CT]`

**Group:** G3 (P2) — One verdict across `check`, `build` and diagnostics · **Marker:** DECIDE · **Filed:** 2026-10-20

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-20 from [`design/ffi-tier1-proposal.md`](../design/ffi-tier1-proposal.md) Rev 2 (D7). Under FFI-TIER1-1 a misspelled export and a declared type the export does not instantiate pass `check` and fail `build`.

#### Next action

**DECIDE:** A pinned table of the nine modules' export types for resolver `lts-22.43`, read by `check`, so both gaps become `check` errors. Decide how the table is generated and kept in step with the resolver.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### RESP-FACT-2

**RESP-FACT-2** (a second and a third declared fact, to measure the marginal cost of the `RESP-FACT-1` mechanism) `[CT][SPEC]`

**Group:** G4 (P2) — Command, Response and replay · **Marker:** PLAN · **Filed:** 2026-09-05

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-09-05 by user adjudication of the language-team review of two outside readings. `RESP-FACT-1` shipped one fact for one builtin after six proposal revisions, five professor rounds, three syntactic rules and an export condition. `CMD-A` is the recorded target that retires its delivery rule. Whether to keep paying down the interim or move `CMD-A` up is decidable by one experiment: declare a second and a third fact and count what each needs. Candidate: `wasi.fs.sha256 : string -> Command` ([`TypeCheck.hs`](../../compiler/src/LLMLL/TypeCheck.hs) `builtinEnv`) answers an `RText` of length 64, a fact `FACT-AG-LEN` would consume.

#### Next action

**PLAN:** Declare the second fact. If it is one row in the fact table and no new delivery rule, declare the third and keep the interim. If it needs a new rule, stop and move `CMD-A` from recorded target to scheduled. Record the count in this row either way

#### Trigger

A filed row, design doc or findings file that names a program needing this

### RESP-FACT-OBLIG-1

**RESP-FACT-OBLIG-1** (a declared response fact is on the trust entry but not in the obligation trust channel) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-10-21

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-21 from the FFI-TRUST-OBLIG-1 documentation pass. `teAssumedFacts` (RESP-FACT-1; the trust report's `assumed_facts`) is set by `markAssumedFacts`, but `trustAssumptionRows` in [`TrustReport.hs`](../../compiler/src/LLMLL/TrustReport.hs) projects only builtin axioms, inherited axioms, ground facts and, since FFI-TRUST-OBLIG-1, `ffi_assumptions`. [`design/oblig-0-spec.md`](../design/oblig-0-spec.md) §4.3 does not say why `assumed_facts` is left out. Measured on the build of `3f8687da`: [`witness.llmll`](../../compiler/test/fixtures/resp-fact/witness.llmll) with a hole `?pad` added to `ran-step` gives a trust entry with one `assumed_facts` row and a hole obligation whose `trust_channel.assumptions` is `[]`.

#### Next action

**DECIDE:** Project `assumed_facts` into `trust_channel.assumptions` as a fifth kind, or state in §4.3 why the channel leaves it out and narrow what `[]` means.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### GENERICS-2

**GENERICS-2** (generic `def` and the generic-proof-first hybrid) `[CT][SPEC]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-10-24

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-10-24 from [`design/generics-proposal.md`](../design/generics-proposal.md) Rev 1 (deferred from v1) and its folded professor review, answer to question 1. `GENERICS-1` shipped in v0.33.0.

#### Next action

**DECIDE**, after `GENERICS-1`: generic `def` with a check-time admission gate keyed per instance; and the hybrid that tries the generic proof first, at an uninterpreted sort, specializing only where it fails, under the review's three side conditions (the emitter commutes with substitution; `compare` axioms hold at every `ord` type, kept quantifier-free as sealed axioms with TRUST-AXIOM rows; refinement aliases as type arguments covered by the abstract-refinement argument).

#### Trigger

A filed row, design doc or findings file that names a program needing this

### PLATFORM-1

**PLATFORM-1** (nothing reports the host platform or operating system name) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** DECIDE · **Filed:** 2026-08-16

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN**, filed 2026-08-16 by TOOL-RFC-006's port, which spawns `/usr/bin/uname` with `["-s"]` and tests the answer for `Darwin` because no name in the language reports the host. **Dispositioned SHAPES**: the port proceeds, and the language forced a design it would not otherwise have. [`build_smoke.sh`](../../scripts/build_smoke.sh) branches on `uname -s` in its FS-ENCODING-1 stage and prints NOT EXERCISED on Darwin, where GHC resolves UTF-8 whatever `LC_ALL` says, so the stage's encoding claim is untestable there; the port must reproduce that verdict, so it needs the platform. **THE NEGATIVE TEST WAS RUN BEFORE FILING, and two compositions were checked and rejected**, which is the correction at [`design/llmll-tooling-campaign.md`](../design/llmll-tooling-campaign.md) §5: read the builtin list, then check whether the operation COMPOSES from what is there, before filing an absence. (a) `wasi.env.get` shipped at v0.15.0 and READS a variable, but no exported environment variable names the platform portably. (b) `stack path --local-install-root` answers `aarch64-osx` on Darwin and `x86_64-linux` on Linux, and [`buildsmoke.llmll`](../../tools/build-smoke/buildsmoke.llmll) ALREADY holds that string for another reason, so this composition costs no new spawn. It is rejected because a test on it must default to NOT EXERCISED to fail in the safe direction, which INVERTS the subject's polarity (the subject treats Darwin as the exception and every other platform as honouring the locale) and so diverges from the reference on any platform that is neither Darwin nor Linux. **A probe of the fixture is not the answer, and the subject says so itself**: `build_smoke.sh` refuses to discriminate by probing, and gives the reason in its own comment, that after the encoding fix the program behaves identically under both locales by construction, so nothing the fixture can print distinguishes them

#### Next action

**DECIDE:** A language-level platform or host name, in the shape of the existing `wasi.env.get`; or a decision that spawning `uname` is the permanent answer for this class. **The spawn owes this row rather than passing unseen**: under the amended gap discipline at [`design/llmll-tooling-campaign.md`](../design/llmll-tooling-campaign.md) §5, "A spawned utility is a workaround, and the FFI bar does not catch it", a spawned program that does work the language should do owes a row, and a zero-FFI count cannot see it. Found by [`design/tool-rfc-006-build-smoke.md`](../design/tool-rfc-006-build-smoke.md) §5

#### Trigger

A filed row, design doc or findings file that names a program needing this

### BYTES-READ-RANGE-1

**BYTES-READ-RANGE-1** (no read of `len` bytes at an offset of a file) `[CT][SPEC]`

**Group:** G4 (P2) — Command, Response and replay · **Marker:** DECIDE · **Filed:** 2026-11-04

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-11-04 from [`design/ffi-buffer-proposal.md`](../design/ffi-buffer-proposal.md) Rev 3. A program reads a whole file as `RBytes`; random frame access in a clip larger than memory has no read primitive (`examples/y4m/FRICTION.md` F2, F3). Not needed for a clip that fits in memory once the kernel ships.

#### Next action

**DECIDE:** Whether to add a ranged read as `RBytes`. Trigger: the first program over a file larger than memory, or a measured cost of whole-file reads for random frame access.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### MUL-SLACK-1

**MUL-SLACK-1** (the product facts still cost more as `.fq` text grows at the pair limit, and a certificate schema that could prove more is unmeasured) `[CT]`

**Group:** G7 (P3) — WASI and builtin surface · **Marker:** MEASURE · **Filed:** 2026-11-07

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-11-07 at the settlement of [`design/mul-var-proposal.md`](../design/mul-var-proposal.md) Rev 3, which proposed it as a measurement only, outside the `MUL-VAR-1` release. The stall that gave this row most of its reason is explained by parenthesis depth (`FQ-ARITH-FLAT-1`). What remains: at the 64-pair limit one constraint costs 20.3 CPU s and 2.0 MB of `.fq` text, on script-built VCs. The slack schema with 186173 instances, from the MUL-VAR-1 Rev 2 review, proved W14, W20 and W25 in z3.

#### Next action

**MEASURE:** The cost of the slack schema under flat printing, on the MUL-VAR-1 witness table. If it is affordable, it gives a statable certificate class that could reach W14 and Y5, which the settled fact set does not prove.

#### Trigger

A filed row, design doc or findings file that names a program needing this

### FQ-IF-NEST-1

**FQ-IF-NEST-1** (solver cost doubles with each level of nested `if` in `.fq` text, and flat printing does not change it) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-11-07

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-11-07 from the `FQ-ARITH-FLAT-1` plan (engineer's measurement, liquid-fixpoint 0.9.6.3.7, one goal and no other content): a nested `(if c then x else 0)` costs 1.26 CPU s at depth 12, 4.92 at depth 14 and 20.02 at depth 16. The cause is the one `FQ-ARITH-FLAT-1` read in `Parse.hs`: `appliableExprP` parses each parenthesis level twice. That row's printing keeps these parentheses. Nested applications and nested `min` or `max` have the same cost. No tracked source is near it: the deepest nesting after P3 is 8.

#### Next action

**MEASURE:** Whether a printing change for `if` avoids the doubling. Otherwise the fix is upstream, in `appliableExprP` (read the expression once, then test for the comma); the plan recommends a liquid-fixpoint issue. The pin stays at 0.9.6.3.7 until a release carries a fix.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### FQ-QUAL-DUP-1

**FQ-QUAL-DUP-1** (an auto-generated qualifier names `v` twice) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-11-07

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-11-07 from the `FQ-NAME-COLLIDE-1` implementation, on branch `fq-name-collide-1/refuse-clash`, unreleased. The implementation reports a qualifier of the form `Q_f_post_43(v, result, v)`; this was not reproduced here. The `FQ-NAME-COLLIDE-1` plan treats qualifiers as inert, because the emitted files have no kvar, so no qualifier is instantiated and no verdict depends on one.

#### Next action

**MEASURE:** Reproduce the qualifier, find the emission site, and check whether the solver accepts, rejects or renames a repeated parameter. Fix it before any change that introduces a kvar.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### DISCLOSURE-BINDER-1

**DISCLOSURE-BINDER-1** (a trust-report axiom predicate names an internal binder when a builtin call is the argument of another) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-11-09

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-11-09 from the `FQ-ARITH-FLAT-1` trust-report decision; present on v0.38.0. `(def wr [b: bytes[8] i: int] -> int (pre (and (>= i 0) (< i 8))) (post (= result 0)) (- (bytes-get (bytes-set b i 1) i) (bytes-get (bytes-set b i 1) i)))` discloses `bytes-get` as `(result = (Map_select _bv_call_bytes_set_8 i))`. `collectBuiltinAxioms` (`compiler/src/LLMLL/FixpointEmit.hs`) renames the row's own result binder to `result` and no other, so the reader cannot connect `_bv_call_bytes_set_8` to the source. No verdict is affected.

#### Next action

**MEASURE:** How many corpus disclosures name an internal binder, and whether a rendering that names the source call (for example `(bytes-set b i 1)`) or a stable placeholder serves the reader.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### STR-PARAM-SORTENV-1

**STR-PARAM-SORTENV-1** (a `string` or `list` parameter is not in the body sort environment; only the `if` guard classifier sees its sort) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** MEASURE · **Filed:** 2026-12-11

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN, low.** Filed 2026-12-11 from AoC batch B4, step 6 (loop run `aoc-b4`, attempts 1 and 2). `buildSortEnv` admits scalar parameters only, so a `string` or `list` parameter has no sort in the body sort environment `se`. Attempt 1 seeded them into `se` (option (a)); the user chose option (b), which passes their sorts to the guard classifier only, and v0.48.0 ships (b). Attempt 2 measured that the main expected benefit of (a) does not exist: `strArgTerm` (`FixpointEmit.hs`) already translates a `string-code-at` read on a string variable that is absent from `se`, and `cr2` in `g2b.llmll` (the same read under an int guard) was body-faithful on v0.47.1. What else (a) would admit, and at what risk of a wrong sort, is not measured.

#### Next action

**MEASURE:** Re-measure what seeding `string` and `list` parameters into the body sort environment would admit, now that a `string-code-at` read translates without it, before any PLAN.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### PAYLOAD-NESTED-RETURN-1

**PAYLOAD-NESTED-RETURN-1** (a refined payload nested inside an unrefined payload arm is not checked at a sum or `Result` return) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** PLAN · **Filed:** 2026-12-11

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN, low.** Filed 2026-12-11 from the soundness-adversary quick pass on AoC batch B2c (step 1, F2), pre-existing. `PAYLOAD-RETURN-CHECK-1` (v0.47.1) checks the payload of the returned constructor only. With `Box = (| B Pos) (| E)`, `(type W (| W1 Box) (| W0))` and `(def-shell mw [n: int] -> W (post true) (W1 (B 0)))` is SAFE, and so is `(def-shell mo [n: int] -> Result[Box, int] (post true) (ok (B 0)))`. No consumer assumes the inner refinement today: a match that unwraps `W1` or `Success` and uses the inner `Box` falls back (`match-payload-sort`, `payload-return`, `payload-sub`), so no false `verified` follows. Proposed cell: `test_advq_nested_refined_payload_return_checked` (strict xfail), in `loop-runs/aoc-b2c/step-1/attempt-2/adversary-quick/tests/`.

#### Next action

**PLAN:** Extend the return check to constructors nested in a payload, before any consumer assumes the inner refinement.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### LEGACY-SHORTCIRCUIT-1

**LEGACY-SHORTCIRCUIT-1** (the legacy evaluator behind `evalContract` and `DivergenceCheck` evaluates both operands of `and`, `or` and `=>`) `[CT]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-12-02 from `PBT-CALLEE-PRE-1`. `4d6dc9d8` made `and`/`or`/`=>` short-circuit in PBT mode only; legacy mode stays eager so its output does not move. `LLMLL.md` §13.3 and the built program short-circuit. In legacy mode a guarded-out partial call makes the whole expression not reduce (`Nothing`) where the built program has a value.

#### Next action

**DECIDE:** short-circuit legacy mode too (measure `DivergenceCheck` and `evalContract` output before and after), or document the drift.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### PBT-PRE-NESTED-1

**PBT-PRE-NESTED-1** (a pre that halts while it is evaluated discards the sample, though the built program stops there) `[CT][SPEC]`

**Group:** G1 (P1) — The verdict: soundness and disclosure · **Marker:** DECIDE · **Filed:** 2026-12-02

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-12-02 from the `PBT-CALLEE-PRE-1` soundness-adversary pass (probe p08, LOW). A pre that calls a user function whose own pre fails is Stuck by the settled rule ("a pre is never blamed for its own partiality"), so the sample is a discard; the built program `(g8 2)` exits 1. The rule errs toward a discard, never toward false evidence, but the sample is lost silently.

#### Next action

**DECIDE:** blame the function whose pre called the failing callee, or keep the discard and count it in the skip reason.

#### Trigger

A filed row or findings file that names a program, not a constructed witness, that hits this

### DLTOJSON-PARTIAL-1

**DLTOJSON-PARTIAL-1** (`dlToJSON` is non-exhaustive and would crash rather than diagnose) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-09-09

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN, latent.** Filed 2026-09-09 when a new `TRUST-CC-1` test called `VerifiedCache.dlToJSON` over every `DisplayLevel` and hit `PatternMatchFail`. The function has no `DLTestedJoint` clause. Pre-existing on `main` and **currently unreachable**: `reclassifyJointOnly` sets `DLTestedJoint` inside `buildTrustReport` for the report only, and `pbtTrustWriteback` writes `DLTested n`, so no joint record reaches `saveVerified`. The test was scoped to the writable levels rather than made to pass over the partiality.

#### Next action

**PLAN:** decide the intended behaviour before adding a clause. Either joint evidence is persistable, and `dlToJSON` / `dlFromJSON` gain a `tested-joint` wire form plus a sidecar-schema note; or it is deliberately report-only, and the function should say so with an explicit error naming the reason instead of falling off the end of the pattern match. A `PatternMatchFail` is the one outcome neither reading wants

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### SPEC-LAYOUT-1

**SPEC-LAYOUT-1** (every hspec block appended after one describe reports under it) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN, cosmetic.** Found 2026-09-05 while adding `FALLBACK-REASON-CONST-1`'s block: hspec reports it, and `RESP-FACT-1`'s block before it, under "v0.3.3 Agent Orchestration". A `do` at the same indentation as its `describe` swallows every later block under NondecreasingIndentation. Verdicts are unaffected; the path in a failure message is wrong.

#### Next action

**PLAN:** Indent the swallowed tail or close the describe, a one-line layout fix. Count the top-level groups before and after

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### HOLE-KIND-PIN-1

**HOLE-KIND-PIN-1** (the sibling fill-status predicate has one exception arm and four constructors reaching its catch-all; the exception set is pinned by no test) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-09-10

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN, and this is a REGRESSION PIN rather than a live defect. Nothing is wrong today and the row says so.** Filed 2026-09-10 from [`design/driver-ll-phase4-RESTART.md`](../design/driver-ll-phase4-RESTART.md) §10, and **it supersedes that bullet, which overstates the gap in one direction and which an earlier refresh the same day understated in another.** `bodyUnfilled` in [`../compiler/src/LLMLL/Checkout.hs`](../../compiler/src/LLMLL/Checkout.hs) decides a SIBLING function's `feStatus` in the checkout brief, "filled" against "unfilled", as `any (isUnfilled . holeKind) (collectHolesExprPath "" "" body)` with `isUnfilled HProofRequired{} = False` and `isUnfilled _ = True`. **The catch-all is deliberate, documented, and fails SAFE.** The comment above it names `HProofRequired` as "the ONE exception", justifies it as a terminal annotation that is documented non-blocking and legal in pre/post position where there is no body, and then names all four other constructors as belonging on the other side: `HDelegate` and `HDelegateAsync` ("behaviour is an agent's, at runtime") and `HDelegatePending` and `HConflictResolution` ("mid-protocol states"). It further explains why the predicate is not phrased as a negation of `holeStatus'`, whose own catch-all would collapse `HNamed` in with `HProofRequired`. A `HoleKind` added later inherits "unfilled", which is the conservative answer. **The behaviour is CORRECT and was measured, not inferred**, for `HDelegate`: a three-function source emitted to JSON-AST and checked out at the named hole returns `really-filled -> filled`, `target -> hole`, `deleg-sib -> unfilled`, where `deleg-sib`'s body is `(?delegate @helper-agent "..." -> int)`, at `brief_version` 0.12.3. **What is missing is the pin, not the behaviour.** [`../compiler/test/Spec.hs`](../../compiler/test/Spec.hs) DC-8b, DC-8c and DC-8e pin `HNamed` as "unfilled", including holes nested under a `let` and in an `if` arm; DC-8d pins `HProofRequired` as "filled", the one non-catch-all arm. **No test pins any of the four others against this predicate.** `HDelegate` and `HDelegateAsync` do appear in `Spec.hs`, but only in tests of `emitExpr`, `EAwait` typing, hole pointers and `holeKindLabel`, none of which reaches `buildCheckoutFuncs` or `bodyUnfilled`; the earlier "two of four are covered" reading counted the constructors' presence in the file rather than their coverage of this predicate

#### Next action

**PLAN:** Pin the exception set at exactly `{HProofRequired}`. **The severity comes from one place only:** the checkout brief is the sole information channel to a fill agent, and a sibling reading "filled" while its body is unwritten is precisely the defect `HOLE-STATUS-SIBLING` was filed to fix, which DC-8b's own comment records as the pre-fix reading. A future edit adding an arm returning `False` for, say, `HDelegate` would flip a delegate-bodied sibling back to "filled" and **no test would fail**. **Two test shapes are needed, because the constructors are not equally reachable.** `HDelegate` and `HDelegateAsync` are parser-reachable and take ordinary source fixtures alongside DC-8b to DC-8e. `HDelegatePending` and `HConflictResolution` are **not produced by any parser**: they are mid-protocol states created by the checkout and patch lifecycle, so their cells must construct the `Expr` directly in Haskell. Both already carry explicit arms elsewhere (`holeStatus'` classifies each `Blocking`, and `holeKindLabel`, `holeDesc`, `holeKindTag`, `holeToJson` and `emitHole` each match them by name), so this predicate is the only place they fall through. No behaviour change and no language change: this adds test cells only

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### SRC-CITE-DRIFT-1

**SRC-CITE-DRIFT-1** (no gate catches an incorrect cross-file source citation in a compiler comment) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** DECIDE

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Routed 2026-09-05 from [`design/resp-fact-proposal.md`](../design/resp-fact-proposal.md) §16 item 6, which named one incorrect comment. A sweep of `compiler/src` on 2026-09-05 found **nine**, and `d5dd5a8` had itself moved `TypeCheck.hs` by one line at the import and by twelve more at `checkStatements`, which is what made several of them incorrect. All nine are repaired at v0.17.0 by naming the construct instead of the line. Nothing prevents recurrence: `DRIFT-DOC-4` lints prose citations under `docs/` and does not read source comments. **THE ROW NAMED ONE POPULATION AND THERE ARE AT LEAST TWO.** A sweep of THIS FILE's Active Items span on 2026-09-21 resolved every `File.hs:NNN` citation against the tree: **22 of 22 were incorrect and none pointed at its construct**, with drifts from 4 to 1442 lines. All 22 are repaired by naming the construct. `DRIFT-DOC-4` does not catch them either, because it resolves the PATH and exempts a line number inside a backticked path, so a citation that resolves to a real file passes while pointing at the wrong line of it. Past-tense records (Shipped Releases, Closed `[CT]` rows, Resolved cross-cutting items) were left alone by that sweep and are still unswept by design.

#### Next action

**DECIDE:** Decide whether to gate this or to keep it a convention. A gate is cheap to state (resolve every `File.hs:NNN` in a comment and fail when the target does not contain an expected token) and hard to make precise, because the correct target is a construct and not a line. The alternative is a written rule: cite the construct, never the line.

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### RECORD-FRESH-1

**RECORD-FRESH-1** (a live record's next pointer can be falsified by a commit that never touches the record) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN**, drafted 2026-09-10 at [`design/record-fresh-1-proposal.md`](../design/record-fresh-1-proposal.md), measured rather than argued. [`design/driver-ll-phase4-RESTART.md`](../design/driver-ll-phase4-RESTART.md)'s frontmatter `status:` is the first thing a restarting session reads, and it has been corrected **three times for one defect** (`196969a`, `ea41731`, `ce6c830`). **The obvious rule is REFUTED twice over:** a co-edit requirement (the body changes, so `status:` must change) fires **119 times in 180 days** over the 88 status-bearing documents, and it is aimed at the wrong event. The driver record's status line was edited in **17 of the 28** commits that touched it in five weeks, and **two of the three failures came from commits that never touched the file at all**; the third was `ecaf418`, the 4f merge, which changed `tools/llmll-driver/` and went nowhere near `docs/design/`. A diff-reading rule cannot see the commit that does the damage. **F-002 bounds the design:** a self-attestation channel admits no per-instance oracle and a `Status:` line is that channel ([`design/archive-organization-proposal.md`](../design/archive-organization-proposal.md):71-72), so the prose is not gateable and the proposal does not try to gate it. Found while drafting and NOT routed: that same document cites F-002 as `LLMLL.md`:708 while the construct it means sits at :740, a second copy drifted from its source inside the document that argues such copies need a maintaining mechanism, and `DRIFT-DOC-4` resolves path existence rather than line meaning

#### Next action

**PLAN:** ships as **DRIFT-DOC-6** in the banner job, **sequenced after `FRONTMATTER-GATE-1` and not before it**: a `verified-against` frontmatter key of path and head pairs, asserted by `git log -1 --format=%h -- <path>`, because a stamp nothing parses is a stamp nothing checks. Opt-in by the key's presence, three files on day one; covering all 88 status-bearing documents is the wrong scope, the defect concentrating in `tool-ll-RESTART.md` (28 body-without-status touches in 180 days), `llmll-tooling-campaign.md` (18) and `driver-ll-phase4-RESTART.md` (10). **Replayed against the three failures: 2 of 3 fire with one stamped path, and 3 of 3 only if the stamp list covers every path the record's claims range over, which nothing forces.** The gate decides freshness for declared paths and decides nothing about undeclared ones, which is its disclosure rather than a defect to repair. The cover needs five negative controls, among them a gate-removed cell and an empty-`git log` cell, on the `DRIFT-DOC-5` precedent that a passing run over a zero-population tree proves nothing

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### FRONTMATTER-GATE-1

**FRONTMATTER-GATE-1** (no gate checks that a design doc's frontmatter is well-formed YAML) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN**, found at v0.14.94 by breaking one and watching every gate stay green. **Executed rather than read off the source:** rewriting [`tool-ll-RESTART.md`](../design/tool-ll-RESTART.md)'s `status:` block embedded double quotes inside its double-quoted YAML scalar, terminating the string early and making the frontmatter unparseable. `doc_archive_gate.sh` (DRIFT-DOC-3), `doc_path_lint.py` (DRIFT-DOC-4) and [`test_tool_rfc_standard.py`](../../scripts/tests/test_tool_rfc_standard.py) all reported **PASS** against the broken file. **Two readers touch frontmatter and neither parses YAML:** DRIFT-DOC-3 extracts `archive-disposition` with an awk line match scoped to the block, and `_frontmatter` uses `re.match(r"^(\w+):\s*(.*)$", line)` with a `.strip('"')`. **The failure is invisible rather than wrong, and that is the precise shape:** probed on a synthetic malformed block, `_frontmatter` still returns `tool_state='oracle'` and a usable `status`, so the TOOL-RFC gate would pass an RFC no YAML consumer could read, without degrading any value it checks. Fails OPEN. **Census taken, on the `TOOL-ENCODING-1` precedent:** **67 of 318** tracked `.md` files carry frontmatter (42 `docs/design/`, 12 `archive/shipped-design-specs/`, 3 `archive/professor-reviews/`, 6 doc-archive fixtures) and **zero are currently unparseable**, which is why this has never fired. That row's lesson applies unchanged: the question is not whether the population is empty but whether it is where anything checks, and here nothing checks at all. The bite is that `tool-ll-RESTART.md` is the one file the campaign tells the next session to read FIRST, and it can be corrupted with every gate green

#### Next action

**PLAN:** Add YAML well-formedness as a gate over the 67-file frontmatter population. PyYAML **6.0.1 is already available** to the harness and no script in `scripts/` imports it today (`grep -rln "import yaml" scripts/` exits 1), so the cost is one import rather than a dependency. It ships as **DRIFT-DOC-5** on the existing four-gate naming and belongs in the **banner job**, which needs no compiler. **The gate is the part with no precedent, and a passing run proves nothing here:** the in-tree unparseable population is zero, so the check must be mutation-checked against a deliberately malformed fixture or it is a green light over an empty set, which is `versiongate.llmll`'s vacuous `--strict-verified-core` pass one directory over. Whether the two line-oriented readers should ALSO move to a real parser is a separate call and deliberately not pre-empted: they work today, and replacing them is a behaviour change with its own blast radius

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### PATHLINT-UNREAD-1

**PATHLINT-UNREAD-1** (path-lint builds values it never reads, and call-by-value computes them) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** MEASURE · **Filed:** 2026-09-30

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN**, filed 2026-09-30 from the `EVAL-STRICT-1` implementation ([`design/eval-strict-1-implementation-plan.md`](../design/eval-strict-1-implementation-plan.md), deviation 5). Measured on v0.27.0, alone on the machine: the path-lint live run takes 11.6 to 12.1 s against 8.7 s on v0.26.17, with byte-identical output. With every result forcer disabled in the generated code it takes 10.3 s; disabling any one kind of forcer saves nothing, and peak memory falls (155 MB against 197 MB).

#### Next action

**MEASURE:** find which values `tools/doc-path-lint/pathlint.llmll` builds and never reads, and whether the tool or a builtin should change.

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### CENSUS-PRE-1

**CENSUS-PRE-1** (`contract-pre-outside-fragment` reads 0 tree-wide while `pre` clauses do leave `Σ_auto`, and three of nine construct labels name a container rather than the refused term) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-09-10

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-09-10 by `FRAGMENT-BASIS-1`, routed to the instrument per its §11 ([`design/fragment-basis-1-proposal.md`](../design/fragment-basis-1-proposal.md) §4.7(b), §8 item 13, §9.6). **Two defects, one instrument.** FIRST, the pre-side count is a floor and not a measurement: [`../examples/orchestrator_walkthrough/auth_module_filled.ast.json`](../../examples/orchestrator_walkthrough/auth_module_filled.ast.json) gives `login-handler` the clause `(pre (not (string-empty? password)))`, and `string-empty?` is boolean-builtin class, outside `Σ_auto` per [`../LLMLL.md`](../../LLMLL.md) §5.3.5; the census reports that function as `no-post`, because a function with no post has no goal and nothing refuses. [`../examples/hangman_json_verifier/hangman.ast.json`](../../examples/hangman_json_verifier/hangman.ast.json) gives `apply-guess` the clause `(pre (<= (state-wrong-count state) (state-max-wrong state)))`, two calls to user functions; `apply-guess` is one of `CENSUS-POP-1`'s 87 unaccounted functions, and `state-max-wrong` is instead reported as a body escape on `app:second`. **So the contract-side escape count of 2 is a FLOOR, and the count of 2 that `FRAGMENT-BASIS-1` used to record Lever B as unevidenced supports that conclusion only because both entries are user-function calls, not because 2 is the demand.** SECOND, the container-form construct labels: the histogram names an enclosing `let`, `if` or `match` for three of nine body escapes, so for those three it does not identify the refused term, which limits its use as a fragment-width instrument

#### Next action

**PLAN:** Report a `pre` clause that leaves `Σ_auto` under its own label, whether or not the function carries a post, so the pre channel is measured rather than inferred from silence. Descend through `let`, `if` and `match` to the minimal refused sub-term instead of naming the container. Target: [`../scripts/fallback_census.py`](../../scripts/fallback_census.py) and the emitter's `body_fallback_constructs` reporting. Depends on nothing; overlaps `CENSUS-POP-1` in the same file, so plan the two together or the second rewrites the first

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### CENSUS-POP-1

**CENSUS-POP-1** (the body-faithful census histogram is not a partition of its own function population) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN · **Filed:** 2026-09-10

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Filed 2026-09-10 by `FRAGMENT-BASIS-1`'s adjudication, which routed it here because it is an instrument defect and not a fragment question ([`design/fragment-basis-1-proposal.md`](../design/fragment-basis-1-proposal.md) §4.7(a), §9.2, §11).

**Measured over the 17 example files: `fn_kinds` declares 156 functions and only 69 appear in either `body_faithful` or `body_fallback_causes`. The other 87 appear in NEITHER.** A four-function probe isolates the rule and is reproducible as written: `(def typed-int [x: int] (+ x 1))` reports `no-post`; `(def untyped [x] (+ x 1))` reports nothing; `(def-shell typed-list [xs: list[int]] (list-length xs))` reports nothing; `(def-shell untyped-shell [xs] 0)` reports nothing. Adding a post to the list-typed function makes it appear, as body-faithful. **So the reported `no-post` count of 54 is a FLOOR**: the uncontracted population of those files is 141 of 156, which is 90 percent, and the instrument reports 54 of them. **The ratio 0.9844 is NOT affected** and neither is the strict-pass ratchet: every posted function checked is accounted for. What is affected is any claim about what the corpus does or does not express, and this was the fourth reading of the histogram and the first to check whether the buckets sum to the population

#### Next action

**PLAN:** Make the histogram a partition of `fn_kinds`, or state in [`../scripts/fallback-census/README.md`](../../scripts/fallback-census/README.md) which population each bucket covers and why the remainder is excluded. Either answer is acceptable; silence is not, because the gap is invisible in the output. **Until it lands, this row BLOCKS reading the histogram as a corpus measurement**, which the census README's reading rule already records. Target: [`../scripts/fallback_census.py`](../../scripts/fallback_census.py). Cover: [`../scripts/tests/test_fallback_census.py`](../../scripts/tests/test_fallback_census.py), which owes a cell asserting the buckets sum to the declared population

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### NORM-CLAIM-1 residue (1)

**NORM-CLAIM-1 residue (1)** (the LLMLL port of DRIFT-CT-3 is owed) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Residue of `NORM-CLAIM-1` (SHIPPED v0.20.0; the full record moved to [Closed `[CT]` rows](../compiler-team-roadmap.md#closed-ct-rows-moved-out-of-active-items-2026-08-09) on 2026-09-07). The reference gate `scripts/norm_claims_gate.py` and its 16-cell mutation cover run in `spec-roundtrip` as `DRIFT-CT-3`; the campaign's port rule owes the LLMLL port.

#### Next action

**PLAN:** ship the port as the campaign's three artifacts (shell reference, LLMLL port under `tools/`, differential cover) in `spec-roundtrip`; it must re-run on row closure, not only on row opening.

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### TOOL-ORACLE-1 residue (1)

**TOOL-ORACLE-1 residue (1)** (three ports prove only the exit status of their adjudicator, not token to verdict) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Residue of `TOOL-ORACLE-1` (SHIPPED 2026-08-19; the full record moved to [Closed `[CT]` rows](../compiler-team-roadmap.md#closed-ct-rows-moved-out-of-active-items-2026-08-09) on 2026-09-07). `side-of`, `reports?` and `fsenc-verdict` carry token-to-verdict contracts; doc-claims, refute-crux and version-gate prove an `int -> int` clamp, because none of the three has a token-to-verdict function factored out. Neither port's ORDER of checks is proved and no recognizer is (`STRLIT-BODY-1`).

#### Next action

**PLAN:** extract a token-to-verdict function in each of the three ports and give it a contract with a refuting case. This restructures a live gate; for doc-claims and refute-crux the shell reference is deleted, so only a self-cover can grade it. Lowest in G8.

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this

### SCHEMA-TRUTH-1 residue (1)

**SCHEMA-TRUTH-1 residue (1)** (the 28 `description` strings in the JSON-AST schema that state a rule are pinned by nothing) `[CT]`

**Group:** G8 (P4) — Instruments over the repository · **Marker:** PLAN

#### Status

**PARKED 2026-12-23** by the roadmap triage ([`design/assessment-2026-12.md`](../design/assessment-2026-12.md)). The text below is unchanged.

**OPEN.** Residue of `SCHEMA-TRUTH-1` (parts 2 and 3 SHIPPED v0.26.7, commit `3fb8c4e`; the full record moved to [Closed `[CT]` rows](../compiler-team-roadmap.md#closed-ct-rows-moved-out-of-active-items-2026-08-09) on 2026-09-26). Part 4 of [`design/schema-truth-proposal.md`](../design/schema-truth-proposal.md) was DEFERRED at adjudication on 2026-09-14 because its value depended on part 3 existing; part 3 now exists, as `scripts/tests/test_schema_valid_1.py`. The three small decisions the proposal names also stay open and block nothing: the five `compiler/examples/sketch/` documents at `0.2.0`, root `_fixture_note` on three scaffold templates, and root `module`/`types` on the ERC-20 benchmark documents (4 measured on v0.26.7, not 2).

#### Next action

**PLAN:** pin the 28 rule-stating descriptions on the `DRIFT-CT-3` mechanism, as the proposal §6 states: a marker per description, a registry row with pinned text and a disposition. The other 125 descriptions describe shape and stay unpinned.

#### Trigger

A filed row that names a wrong decision or a missed defect caused by this
