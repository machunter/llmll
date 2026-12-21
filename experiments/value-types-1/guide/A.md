# How to state facts about values

Use a type with a condition for a fact that concerns one value alone. The verifier checks it at each call and each return, and you do not repeat it in `pre` or `post`:

```
(type Nat (where [v: int] (>= v 0)))
;; A fact about a pair
(type Total (where [r: (int, int)] (<= (first r) (second r))))
```

Put a fact that concerns two or more parameters in `pre`, and a fact that concerns the result and a parameter in `post`:

```
;; Counts the newlines from position i to the end.
(def-shell lines [b: bytes n: int i: Nat cnt: Nat] -> Nat
  (pre (and (= n (bytes-length b)) (<= i n)))
  (post (and (<= cnt result) (<= (- result cnt) (- n i))))
  (decreases (- n i))
  (if (>= i n)
      cnt
      (if (= (bytes-get b i) 10)
          (lines b n (+ i 1) (+ cnt 1))
          (lines b n (+ i 1) cnt))))
```

Advice:
- State each fact once in each function. Do not repeat in `pre` what a type already says.
- Keep the parameters in the same order in related functions. Then the conditions have the same form, and they are easy to compare and to change.
- `pre` comes after the return type, then `post`, then `decreases`.
- State only what a function or its callers need.
