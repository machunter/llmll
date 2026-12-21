# LLMLL in short

LLMLL is a small functional language with a verifier. There is no mutation and there are no loops. Use recursion.

```
(module core
;; A comment has its own line. Do not put one after code on the same line.
;; A type with a condition:
(type Nat (where [v: int] (>= v 0)))

;; pre: what each caller must prove.  post: what the body must prove; it can use the name `result`.
;; decreases: needed for recursion. It gets smaller at each call, and it is never negative.
(def-shell NAME [a: int b: bytes] -> int
  (pre CONDITION)
  (post CONDITION)
  (decreases EXPRESSION)
  BODY)

(export answer1 answer2))
```

**Expressions**
- `(if c a b)`; `(let [[x e]] body)`, one name for each `let`; comparisons `=`, `<`, `<=`, `>`, `>=`.
- `+`, `-`, `*`, `and`, `or` take exactly two arguments. Nest them for more: `(and a (and b c))`. Also `(not a)`.
- `(bytes-length b)` is the length. `(bytes-get b i)` is the code of character `i`, from 0. The verifier requires a proof that `i` is at least 0 and less than the length, at each read.
- `(pair a b)`, `(first p)`, `(second p)`. The type of a pair is `(int, int)`.
- Enums: `(type Cell (| Tree) (| Ground))`. Use the bare name as a value: `(= c Tree)`.

**How to write code that the verifier accepts**
- Use `def-shell` for all functions. Order in the file does not matter.
- The verifier checks one function at a time. A caller knows only the `post` and the return type of a function that it calls. So each function needs a `post` or a return type with a condition.
- Arithmetic must be linear. `(* 2 x)` is fine. `(* x y)` with two variables is not. To go from row to row in a buffer, add the distance to the offset at each step.
- If an argument or a condition needs a computed value from an `if`, bind the value with `let` first.
- Pass the length as a parameter `n`, and state that `n` is the length of the buffer.
- For recursion through two functions, use measures such as `(* 2 k)` and `(- (* 2 k) 1)`.
- `=>` may be used in conditions: `(=> a b)`. `if` may not.

**Commands**
- `llmll verify --strict-verified-core core.llmll` proves the file. `✅` means that all functions are proved. `REFUTED` names the functions with a condition that is false or that does not follow. "fell back" means that the verifier could not express a function, and this also fails.
- `llmll check core.llmll` finds syntax and type errors.
- `./check.sh` does everything: the proof, the build and the examples.

