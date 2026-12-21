# How to state facts about values

Use a type with a condition. The verifier checks it at each call and each return, and you do not repeat it in `pre` or `post`:

```
(type Nat (where [v: int] (>= v 0)))
;; A fact about a pair
(type Total (where [r: (int, int)] (<= (first r) (second r))))
```

A type can also take values. Then it can state a fact that concerns two or more parameters, or the result and a parameter:

```
;; A buffer of length n
(type (Buf [n: int]) (where [b: bytes] (= n (bytes-length b))))
;; A number from 0 to hi
(type (Upto [hi: int]) (where [i: int] (and (>= i 0) (<= i hi))))
(type (Grown [old: int room: int]) (where [c: int] (and (<= old c) (<= (- c old) room))))

;; Counts the newlines from position i to the end.
(def-shell lines [b: (Buf n) n: int i: (Upto n) cnt: Nat] -> (Grown cnt (- n i))
  (decreases (- n i))
  (if (>= i n)
      cnt
      (if (= (bytes-get b i) 10)
          (lines b n (+ i 1) (+ cnt 1))
          (lines b n (+ i 1) cnt))))
```

Rules:
- The values can be parameters of the same function, in any order, numbers, and `+`, `-`, and `*` by a number.
- Such a type can be only the whole type of a parameter or the whole return type.
- The base type after `[x:` can be another type with a condition: `(where [i: Nat] (<= i hi))`.
- `pre` and `post` still work, after the return type and before `decreases`. Use them for a fact that only one function needs.
- Give a type a name that says what the value is. Use one type for one idea, in all functions.
