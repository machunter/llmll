# LLMLL agent reference

For an agent that writes LLMLL. With the output of `llmll spec` (all builtins with types and preconditions) this page is enough for most tasks. The full language is in [`LLMLL.md`](../LLMLL.md).

Every example is run in CI against the current compiler (`scripts/tests/test_agent_reference.py`). The comment above each one names the expected outcome.

## 1. The task

Write functions with contracts, then prove them. `pre` is what every caller must prove. `post` is what the body must prove; `result` names the returned value.

<!-- example: clamp.llmll verified -->
```lisp
(def-shell clamp [x: int hi: int] -> int
  (pre (>= hi 0))
  (post (and (<= 0 result) (<= result hi)))
  (if (> x hi) hi (if (< x 0) 0 x)))
```

```
llmll check FILE                            syntax and types
llmll verify FILE --strict-verified-core    proof; the only gate to trust
llmll test FILE                             run the check blocks
llmll run FILE [ARGS]                       build and run (needs def-main)
```

**Trust only `✅` with exit 0 from `--strict-verified-core`.** Plain `verify` also exits 0 when a `post` is only *assumed* (`⚠️`), so a wrong body can pass it.

The verifier shows that code matches its contract, not that the contract is what the user wanted. State the exact result when you can. Do not weaken `=` to `>=` to get a proof. Test the examples you were given.

## 2. Syntax

- Prefix calls: `(f a b)`. There are no loops, no mutation and no early return.
- Operators take **exactly two** arguments: `+ - * / mod = != < <= > >= and or => <=>`. Nest for more: `(and a (and b c))`. `not` takes one. Negate with `(- 0 x)`; `-1` is a literal.
- `(if c a b)` always has both branches.
- `(let [[a (+ x 1)] [b (+ a 2)]] b)` binds in order. Each binding has its own brackets. `(let [((pair a b) p)] …)` takes a pair apart.
- Parameters have types and no commas: `[x: int s: string]`. The return type follows `->`.
- `(pair a b)`, `(first p)`, `(second p)`; the type is `(int, string)`.
- `;;` starts a comment.
- Do not invent functions. `check` gives only a **warning** for `call to unknown function`; `verify` refuses it.
- Use `lowercase-names` for variables.

**Types:** `int` (unbounded), `bool`, `string`, `float`, `unit`, `bytes`, `bytes[32]`, `list[t]`, `map[k, v]`, `Result[ok, error]`, `(a, b)`.

### `def` or `def-shell`

**Use `def-shell` unless told otherwise.** It is verified in the same way as `def` and has fewer restrictions. A `def` cannot recurse, use a lambda or call another `def` of the same file; the generator of `bytes-tabulate` must be a `def`.

Every function needs a `post` or the strict gate fails (`no-post`). If you have nothing to claim, write `(post true)`: calls in the body are then still checked.

## 3. Types that carry facts

A condition on a type is proved where a value is made and known where it is used.

<!-- example: types.llmll verified -->
```lisp
(type Nat (where [n: int] (>= n 0)))
(type Light (| Red) (| Green) (| Amber))
(type Shape (| Circle Nat) (| Square Nat) (| Empty))

(def-shell next [c: Light] -> Light
  (post (=> (= c Red) (= result Green)))
  (match c ((Red) Green) ((Green) Amber) ((Amber) Red)))

(def-shell size [s: Shape] -> Nat
  (post (=> (= s Empty) (= result 0)))
  (match s ((Circle r) (* 2 r)) ((Square w) w) ((Empty) 0)))
```

- A pattern always has parentheses: `((Red) …)`, `((Circle r) …)`. A value without a payload is the bare name: `Red`.
- Name the payload. `((Circle _) …)` makes the proof fall back.
- Do not put a conditioned type inside a pair or a list: the condition is not enforced there.

`Result` is **built** with `ok` / `err` and **matched** with `Success` / `Error`:

<!-- example: result.llmll verified -->
```lisp
(def-shell safe-div [a: int b: int] -> Result[int, string]
  (post (=> (< b 1) (not (is-ok result))))
  (if (>= b 1) (ok (/ a b)) (err "divisor must be at least 1")))

(def-shell div-or-zero [a: int b: int] -> int
  (post true)
  (match (safe-div a b) ((Success q) q) ((Error e) 0)))
```

## 4. Recursion

`(decreases e)` proves termination. `e` must be at least 0 whenever `pre` holds, and smaller at every recursive call. Order: `pre`, `post`, `decreases`, body.

A caller knows only a callee's `post`, and a recursive call is a call. The `post` must be strong enough to prove itself.

Walk a buffer by index, with its length as a parameter:

<!-- example: walk.llmll verified -->
```lisp
(def-shell count-from [b: bytes n: int i: int acc: int] -> int
  (pre (and (= n (bytes-length b)) (and (<= 0 i) (<= i n))))
  (post (and (>= result acc) (<= result (+ acc (- n i)))))
  (decreases (- n i))
  (if (>= i n)
      acc
      (count-from b n (+ i 1) (if (= (bytes-get b i) 97) (+ acc 1) acc))))

(def-shell count-a [b: bytes] -> int
  (post (and (>= result 0) (<= result (bytes-length b))))
  (count-from b (bytes-length b) 0 0))
```

`string-length` and `string-code-at` verify in the same way, but each is O(n) when it runs. For long input convert once with `bytes-from-string`.

A list, and mutual recursion:

<!-- example: recursion.llmll verified -->
```lisp
(def-shell count-items [xs: list[int] acc: int] -> int
  (pre (>= acc 0))
  (post (>= result acc))
  (decreases (list-length xs))
  (match (list-tail xs)
    ((Success rest) (count-items rest (+ acc 1)))
    ((Error e) acc)))

(def-shell even? [n: int] -> bool
  (pre (>= n 0)) (post true) (decreases n)
  (if (= n 0) true (odd? (- n 1))))
(def-shell odd? [n: int] -> bool
  (pre (>= n 0)) (post true) (decreases n)
  (if (= n 0) false (even? (- n 1))))
```

### Saying "for every index"

There is no "for all" in a contract. Add a parameter `q` that the body only passes on. The proof holds for any `q`, so it holds for every index. This function finds the **first** zero byte:

<!-- example: anyindex.llmll verified -->
```lisp
(def-shell zero-from [b: bytes n: int i: int q: int] -> int
  (pre (and (= n (bytes-length b))
            (and (and (<= 0 i) (<= i n)) (and (<= 0 q) (< q n)))))
  (post (and (and (<= -1 result) (< result n))
             (and (=> (= result q) (= (bytes-get b q) 0))
                  (=> (and (<= i q) (or (= result -1) (< q result)))
                      (!= (bytes-get b q) 0)))))
  (decreases (- n i))
  (if (>= i n) -1
      (if (= (bytes-get b i) 0) i (zero-from b n (+ i 1) q))))

(def-shell put-one [m: map[int, int] k: int v: int q: int] -> map[int, int]
  (post (=> (and (map-has m q) (!= q k))
            (and (map-has result q) (= (map-get result q) (map-get m q)))))
  (map-put m k v))
```

Read a buffer or map at a parameter, as here. A `post` that reads at `result`, such as `(bytes-get b result)`, is not usable by callers, and a recursive function is its own caller: it falls back with `callee-post-unassumed`.

## 5. Maps, products and buffers

An empty map is `(map-empty)` and an empty list is `(list-empty)`, with parentheses.

`map-get` needs proof that the key is present. `bytes-get` needs an index in range. `/` and `mod` need a divisor of at least 1 and round down.

<!-- example: data.llmll verified -->
```lisp
(def-shell bump [m: map[int, int] k: int] -> map[int, int]
  (post (map-has result k))
  (if (map-has m k) (map-put m k (+ (map-get m k) 1)) (map-put m k 1)))

(def-shell offset [x: int y: int w: int h: int] -> int
  (pre (and (and (<= 0 x) (< x w)) (and (<= 0 y) (< y h))))
  (post (and (>= result 0) (< result (* w h))))
  (+ (* y w) x))

(def-shell divmod [a: int b: int] -> (int, int)
  (pre (>= b 1))
  (post (= a (+ (* b (first result)) (second result))))
  (pair (/ a b) (mod a b)))

(def inv [src: bytes n: int i: int] -> int
  (pre (and (= n (bytes-length src)) (and (<= 0 i) (< i n))))
  (post (and (<= 0 result) (<= result 255)))
  (- 255 (bytes-get src i)))
(def-shell invert [src: bytes] -> bytes
  (post (= (bytes-length result) (bytes-length src)))
  (let [[n (bytes-length src)]] (bytes-tabulate n inv src n)))
```

`bytes-tabulate n g a b` calls `(g a b i)` for each `i` below `n`.

## 6. When `verify` does not say `✅`

| Output | Meaning | What to do |
|---|---|---|
| `REFUTED`, `does not satisfy postcondition` | The body is wrong, or a callee's `post` is too weak to show it is right | Check the named branch by hand first. Then strengthen the callee's `post` |
| `call-site precondition … not satisfied` | You did not prove the callee's `pre` | Guard the call with `if`, or add a `pre` to the caller |
| `the measure may be negative` | `decreases` can go below 0 | Add a `pre` that bounds it; a guard in the body does not help |
| `the measure does not decrease` | The recursive call does not get smaller | Fix the argument or the measure |
| `fell back … Refused by: X` | The verifier cannot model `X`. The `post` is **assumed, not proved** | Move `X` out of this function, or rewrite it |
| `abstraction-unsafe`, `knows only part of what 'X' returns` | The `post` failed, but the reason may be `X` and not your code. It is **not proved** | Check the body by hand. Then give `X` a stronger `post`, or claim less about its result |
| `callee-post-unassumed`, `Refused by: post-unassumed:app:g` | `g`'s `post` is in a form that callers cannot use | Restate `g`'s `post` over its parameters (section 4) |
| `abstraction fallback: f (payload-fact:g)` | `f` relies on a condition on `g`'s payload that nothing proved. `f` is **not proved** | Give `g` a `post`, or test the value in the `match` arm |
| `generic not verified (no call gives it a type)` | A generic is checked only at the types it is called with | Call it once from a function with a `post`, and annotate the list or state it is used on |
| `call-pre unchecked: f -> g` | Nothing checked `g`'s `pre` in `f` | Give `f` a `post`; move the call out of a lambda |
| `ill-defined` | A contract reads a map, buffer or quotient without a guard | Guard it: `(=> (map-has m k) (= (map-get m k) v))` |
| `SOLVER ERROR`, no verdict | The solver stopped. Nothing in the file is proved | See the known defects below; remove functions to find the cause |

This body is wrong when `x` is negative, and `verify` names the branch:

<!-- example: refuted.llmll refuted else-branch does not satisfy postcondition -->
```lisp
(def-shell clamp [x: int hi: int] -> int
  (pre (>= hi 0))
  (post (and (<= 0 result) (<= result hi)))
  (if (> x hi) hi x))
```

**The verifier does not model:** lambdas and `list-map` / `list-filter` / `list-fold`; `float`; the text that string functions produce (only the length of a `string-concat` is known); `string-split` and regular expressions; the elements of a list; file and process commands. These run, but their `post` is not proved. For code that must be proved, use index walks over `bytes`, `string` or maps in place of a fold.

<!-- example: fallback.llmll falls-back list-fold -->
```lisp
(def-shell total [xs: list[int]] -> int
  (post true)
  (list-fold xs 0 (fn [acc: int x: int] (+ acc x))))
```

**A `pre` or `post`** may use arithmetic, `if`, `match`, `=>`, `min`, `max`, `abs`, lengths, `map-has`, `map-get`, `bytes-get`, `first`, `second` and `is-ok`. Limits:
- It cannot call your own functions. Write the condition out.
- The arms of a `match` must be conditions: `(match i ((Push n) (= result n)) ((Add) (= result 1)))`. `(= result (match …))` falls back.
- It cannot compare whole maps, as in `(= result m)`. Compare the presence and value at each key you care about.

**A lambda passed to a function** must not hold `/`, `mod`, `unwrap`, `map-get` or `bytes-get`: the caller falls back. Pass a named function that has a `post` and guards the operation with `if`.

**Avoid (known defects):**
- `match` on a value just built with `ok` in a `let` can refute correct code. Match on the call.
- A `map[int, bool]` read in an `if`, and a returned `string` type with a condition, stop the solver.

## 7. A program

Keep proved functions in one module and input and output in another. File `core.llmll` is imported as `core`:

<!-- example: core.llmll verified -->
```lisp
(module core
  (def-shell double [n: int] -> int
    (post (= result (+ n n)))
    (* 2 n))
  (export double))
```

`main.llmll` is a machine. `:init` gives the first state and command. Each command's answer comes to `:step` as a `Response`; it returns the next state and command. The machine stops when `:done?` is true. The command returned by that last step is discarded, so print from `:on-done`.

<!-- example: main.llmll runs 21 => 42 -->
```lisp
(import core)
(import wasi.io (capability stdout :deterministic false))
(import wasi.proc (capability args :deterministic false))

(def-shell answer [s: string] -> string
  (match (string-to-int s)
    ((Success n) (int-to-string (core.double n)))
    ((Error e) "not a number")))

(def-shell step [st: (int, string) r: Response] -> ((int, string), Command)
  (match r
    ((RList xs) (pair (pair 1 (answer (unwrap-or (list-nth xs 0) ""))) (wasi.io.stdout "")))
    (_ (pair (pair 1 "error: unexpected response") (wasi.io.stdout "")))))

(def-shell done? [st: (int, string)] -> bool (= (first st) 1))
(def-shell report [st: (int, string)] -> Command
  (wasi.io.stdout (string-concat (second st) "\n")))

(def-main :mode cli
  :init (pair (pair 0 "") wasi.proc.args)
  :step step
  :done? done?
  :on-done report)

(check "doubles a number" :subject answer
  (for-all [n: int] (= (answer "21") "42")))
```

- Other commands (all may answer `(RErr e)`):

| Command | Answer | Import |
|---|---|---|
| `(wasi.fs.read path)`, `(wasi.fs.read-bytes path)` | `(RText s)`, `(RBytes b)` | `(import wasi.fs (capability read "." :deterministic false))` |
| `(wasi.fs.write path text)`, `(wasi.fs.write-bytes path b)` | `(RNone)` | `(import wasi.fs (capability write "." :deterministic false))` |
| `(wasi.fs.list path)` | `(RList names)` | as for `read` |
| `wasi.io.stdin-bytes` (no parentheses) | `(RBytes b)` | `(import wasi.io (capability stdin :deterministic false))` |
| `(wasi.io.stderr text)` | `(RNone)` | `(import wasi.io (capability stderr :deterministic false))` |

  The rest are in `LLMLL.md` §13.9.
- `verify` cannot prove this file. Prove `core.llmll` and test the rest.
- `check` blocks need `for-all`; ignore the variable for a fixed case. A `check` that needs more than 256 nested calls is **skipped**, not passed, so keep inputs small.
- `(string-split sep s)` takes the separator first. `list-nth`, `list-head`, `list-tail` and `string-to-int` return a `Result`.

A generic helper names its types, and marks one with `eq` if it compares values:

<!-- example: generic.llmll verified -->
```lisp
(def-shell swap :type-params [a (b eq)] [p: (a, b)] -> (b, a)
  (post (= (first result) (second p)))
  (pair (second p) (first p)))
(def-shell use-swap [n: int] -> (string, int)
  (post (= (first result) "x"))
  (swap (pair n "x")))
```

## 8. Filling a hole

`?name` is a hole. Holes are filled in the JSON form of a program.

```
llmll build FILE.llmll --emit -o DIR            write DIR/FILE.ast.json
llmll holes FILE.ast.json --json                each hole has a "pointer"
llmll checkout FILE.ast.json POINTER --json     lock it; returns "token" and the brief
llmll patch FILE.ast.json PATCH.json --require-proof
```

In the brief, prove `postcondition_goal`. You may assume `contract_pre` and `assumptions`, and use the names in `in_scope` and `available_functions`. Then send the token with one `replace` at the pointer:

<!-- example: patch.json patches clamp -->
```json
{"token": "TOKEN",
 "patch": [{"op": "replace", "path": "/statements/0/body",
   "value": {"kind": "if",
     "cond": {"kind": "op", "op": "<", "args": [{"kind": "var", "name": "x"}, {"kind": "lit-int", "value": 0}]},
     "then_branch": {"kind": "lit-int", "value": 0},
     "else_branch": {"kind": "app", "fn": "min", "args": [{"kind": "var", "name": "x"}, {"kind": "var", "name": "hi"}]}}}]}
```

`PatchSuccess` means that the file was changed. After any other result the file is unchanged and the lock is kept: correct the value and send it again. A fill can be refused because of another function: read the `pointer` of the diagnostic. To leave a `pre` or `post` hole with no condition, fill it with `true`; `remove` and `null` are refused. Without `--require-proof`, a `post` that is only assumed is accepted. `call_pre_unchecked` in a `PatchSuccess` lists calls (`caller`, `callee`) where nothing proved the `pre` of the callee: check each one yourself. After a body fill it covers your function and the copies of generics that your fill creates, not the whole file; `llmll verify` gives the full list.

| Expression | JSON node (each also has `"kind"`) |
|---|---|
| literal | `lit-int`, `lit-string`, `lit-bool`: `value` |
| variable, or a constructor without payload | `var`: `name` |
| `(f a)`, builtins, `ok`, `first`, constructors | `app`: `fn`, `args` |
| `+ - * / mod = != < <= > >= and or not => <=>` | `op`: `op`, `args` |
| `if` | `if`: `cond`, `then_branch`, `else_branch` |
| `let` | `let`: `bindings` `[{"name", "expr"}]`, `body` |
| `match` | `match`: `scrutinee`, `arms` `[{"pattern", "body"}]` |
| pattern | `constructor`: `constructor`, `sub_patterns`; or `bind`: `name` |
| `(pair a b)` | `pair`: `fst`, `snd` |

A builtin such as `min` is an `app`, never an `op`.
