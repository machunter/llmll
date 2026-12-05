# A verified image library in LLMLL

*Burc Sahinoglu · 5 December 2026*

[llmll-raster](https://github.com/machunter/llmll-raster) is an 8-bit image library written in [LLMLL](https://github.com/machunter/llmll), a language whose functions carry contracts that an SMT-backed verifier proves. 22 of its 58 functions are verified with exact contracts: for every valid input, the contract allows only one output, and the compiler proves that. To check that the contracts are not too weak, we generated wrong versions of those functions. Of 167 sampled ones, the verifier rejected all 167 in CI and accepted none.

An AI agent wrote all of it: the code, the contracts and the tests, working from a plan a person approved. The verifier, not the agent, decides what counts as proved.

## What "verified" means here

A verified function is one whose body the compiler has proved meets its `post` for every input that satisfies its `pre`. That alone says little: `(post (>= result 0))` verifies for almost any pixel function. So the library counts a function as **covered** only when its post is also **exact**: it admits one result per input.

Here is the horizontal-flip generator. Given a pixel buffer and an index `i`, it returns the byte that lands at `i` after the flip:

```
(def hflip-at [buf: bytes w: int h: int c: int i: int] -> int
  (pre  ... valid w, h, c; buffer length = w*h*c; 0 <= i < length ...)
  (post (= result (bytes-get buf
          (+ (* (+ (* (/ i (* w c)) w)
                   (- (- w 1) (/ (mod i (* w c)) c)))
                c)
             (mod i c)))))
  ...)
```

The post names the exact source index: row `i / (w*c)`, column mirrored to `w - 1 - x`, same channel. The body computes it through helper functions in `geom`, and the verifier proves the two agree.

LLMLL v0.45.0 adds `llmll verify --trust-report --determinacy` to check exactness mechanically. For each verified function it asks the solver to prove

```
pre(x) ∧ post(x, r1) ∧ post(x, r2)  ⇒  r1 = r2
```

and reports `post_exact: true` or `false` per function. The check does not test whether the post is the *right* function. A post that exactly describes a wrong flip would pass. That is what the mutants below are for, together with writing each contract into `CONTRACTS.md` before its body.

## Why LLMLL fit the job

LLMLL is designed for code that AI agents write and other tools check. Several of its features carried this library:

- **Contracts the compiler checks.** A `pre` and `post` are part of the function, and `llmll verify` proves them with liquid-fixpoint and z3. A wrong body comes back `refuted`, so the agent cannot report a function as done when it is not.
- **Verdicts as data.** `verify --json` and the trust report give every function a level (`verified`, `asserted`, `refuted`) and now `post_exact`. The library's own tools read those reports to classify functions and run the ratchet, instead of parsing log text. `build --emit` returns the compiler's parse as JSON, so a script checks each function's contract against `CONTRACTS.md` without a second parser.
- **Effects kept out of the core.** File and argument handling live in `def-shell` functions, which the verifier skips. Everything else is pure functions over bytes and integers, so all of it is in the verifier's reach.
- **Modules verified once.** A verified module writes a sidecar, and importers rely on its proved contracts. Each level of the library builds on proofs of the level below.
- **Property tests in the language.** `check` blocks with `for-all`, run by `llmll test`, state the whole-image facts the solver does not prove, such as "flipping twice is the identity".

The language also grew to fit the library. Three compiler releases added what it needed, each designed and reviewed first:

| Release | Feature | Why the library needed it |
| --- | --- | --- |
| v0.42.0 | `bytes-tabulate` | Builds an output buffer from a verified per-index function in linear time. Writing pixels one by one with `bytes-set` copies the whole buffer each time. |
| v0.43.0 | Division by a variable | Pixel indexing divides by the row width `w*c`, which is not a constant. |
| v0.45.0 | `verify --determinacy` | Tells an exact contract from one that only bounds the result. |

## The library

The library reads and writes binary PNM (P5 grey, P6 colour, maxval 255) and offers seven operations through an `image` command: invert, grayscale, threshold, horizontal and vertical flip, crop and nearest-neighbour resize. An image is four arguments: a byte buffer, width, height and channel count (1 or 3). The raster invariant, including a cap of 2^28 samples, is a `pre` on every function.

Each whole-image operation is one `bytes-tabulate` call: it builds the output by calling a per-index generator such as `hflip-at` once per output byte. The generators carry the exact contracts. The operations themselves are proved only to return a buffer of the right length.

| Class | Functions | What is proved |
| --- | --- | --- |
| Covered | 22 | Exact post: point kernels (`px`), index arithmetic (`geom`), seven of eight per-index generators, three header-byte kernels |
| Shape-verified | 17 | A length or range, not the value: whole-image operations, the PNM codec, header scan loops |
| Not proved | 1 | `blur-at`: its contract is assumed, see below |
| Shell | 18 | Nothing: file and argument handling in the command line |

The command line refuses a malformed header, a number of ten or more digits, a comment, a maxval other than 255, more than 2^28 samples or a payload of the wrong size. It exits 1 and writes nothing. The build cross-checks every operation against a separate Python reference implementation.

## How the modules build on each other

![Module levels of llmll-raster. Level 0: px and geom, exact posts. Level 1: at-px, at-flip, at-crop and at-resize, exact posts; at-blur, assumed; pnmhdr, 3 of 6 exact. Level 2: ops and pnm, length or error code only. Shell: main, nothing proved.](../assets/image-library-modules.svg)

A function may not call another function in its own module, so the library is split into twelve modules that verify one level at a time. The seven generators sit in five modules only because together they exceed the solver's default memory.

## Checking the contracts themselves

An exact contract can still describe the wrong function, so the library tests its contracts the way mutation testing tests a test suite. A generator applies one small change to a covered function's body, such as changing an index by one, swapping two arguments or flipping an operator. The verifier should then reject the mutant: its body no longer matches the contract.

The CI sample takes the first 8 mutants of each of the 22 covered functions, 176 in all:

| Outcome | Mutants | Meaning |
| --- | --- | --- |
| Refuted | 156 | The verifier proved the mutant breaks its contract |
| Stopped at a solver limit | 10 | No verdict within the default memory; counts as a miss |
| Fell back | 1 | Outside the provable fragment; counts as a miss |
| Verified, equivalent | 8 | Same result as the original on every valid input |
| Dropped | 1 | Rejected by the type checker |

These counts are from the busiest local run: 156 of 167 non-equivalent mutants refuted, 93.4%, and the recorded floor CI must not fall below. The misses depend on the machine. In GitHub CI the same sample refuted all 167, with no solver-limit stops and no fallback.

A verified mutant is either equivalent to the original or a sign the verifier is unsound. Each one must be listed in `EQUIVALENT.md` with a reason, such as "at `j = 0` both bodies give 0". The full run, every mutant of every covered function, produced 28 such rows. An unlisted verified mutant fails the build.

CI holds both numbers in place. A ratchet re-classifies every function from the compiler's own report and fails if a covered function stops being covered, if a new function is neither covered nor explicitly exempt, or if the sampled refutation rate falls below the recorded one.

## What did not verify

Three limits showed up, each filed against the compiler. None of them is unsound: in each case the compiler declines to prove something, and nothing false gets reported as verified.

- **Blur.** `blur-at` averages nine clamped neighbours, and its exact contract restates all nine source indices. The compiler refuses the proof because the constraint exceeds its limit on multiplication terms. The function runs and is tested, but its contract is assumed, not proved, so there is no blur operation yet. Filed as `BLUR-PRODUCT-LIMIT-1`.
- **Solver memory.** The seven generators that do verify did not fit in one module: together they needed 12 GB and 230 seconds, against a 2 GB default. Each verifies alone, so they are split into five modules. `resize-at` alone peaks around 2 GB and gets a 4 GB limit. Refuting one wrong `crop-at` needs 2.5 GB. Filed as `IMAGE-SOLVER-MEM-1`.
- **A length the verifier should catch.** An operation that builds its output one byte short, under a post that says the output length equals the input length, is accepted unproved instead of rejected. The language spec says that length is known exactly, so the compiler should refute it. Filed as `TABULATE-RESULT-LEN-1`.

The whole-image operations and the PNM codec are proved only to return the right length or a valid error code. Proving that `invert` inverts every pixel would mean reasoning about every byte of a `bytes-tabulate` result, which the verifier does not model yet. For now that gap is covered by the exact generators, property tests such as "flipping twice is the identity", and the cross-check against the Python reference.

## Try it

The library is at [github.com/machunter/llmll-raster](https://github.com/machunter/llmll-raster). It needs [LLMLL v0.45.0](https://github.com/machunter/llmll/releases/tag/v0.45.0) or later, built from source with stack, plus liquid-fixpoint 0.9.6.3.7 and z3.

```
export LLMLL_BIN=/path/to/llmll
sh build.sh                    # verify every module, check contracts, build the image command
python3 -m pytest tests/       # about 40 minutes
sh build.sh --mutants          # the mutant sample, 10 to 25 minutes
python3 -I tools/ratchet.py    # the coverage and refutation-rate checks
```

The contracts are in `CONTRACTS.md`, and the reviewed equivalent mutants in `EQUIVALENT.md`. A y4m (raw video frame) codec is the next addition.
