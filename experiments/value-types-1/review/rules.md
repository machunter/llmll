The program counts squares of trees in a grid. `answer1` counts squares with horizontal and vertical sides. `answer2` counts squares at any rotation. Each row has `w` cells and ends with one newline. `n` is the length of the input. Several loops return a pair: a count, and a limit for that count. They get the count and the limit so far as parameters.

1. A square candidate gives 0 or 1 to the count.
2. The scan for the width (`wwalk`) returns a position that is at or after the position where it starts, and not after `n`.
3. A loop that returns a count and a limit never returns a smaller count than it was given.
4. The distance between the starts of two rows is exactly `w + 1`.
5. The offset of the last row is such that the whole row is inside the input.
6. For one pair of rows and a side of length `k`, the limit grows by `w - k`, which is the number of possible squares.
7. A loop over columns (`cwalk`, `c2walk` and their helper functions) never returns a smaller count than it was given.
8. The final result for a grid is a count that is not negative and not more than its limit.
9. The scan for the last row (`lwalk`) never returns a row before the row `last` that it was given.
10. A loop that returns a count and a limit never lets the count grow by more than the limit grows.
11. The scan for the next tree (`skip2`) returns a position from `i` to `lim`.
12. For a leg `a` and a tilt `t`, one top row gives at most `w - a - t` squares, and the limit grows by the same number.
