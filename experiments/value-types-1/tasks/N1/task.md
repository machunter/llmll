# Task: patterns in a grid

Write `core.llmll`. It must define and export two functions:

- `(answer1 [b: bytes] -> int)`
- `(answer2 [b: bytes] -> int)`

The file does not exist yet. `main.llmll` reads a file, calls both functions and prints the two answers.

**Input.** `b` is the text of a grid. Each row has only `#` (code 35) and `.` (code 46), and each row ends with one newline (code 10). All rows have the same width, and the width is at least 1. The input can be empty, and then both answers are 0.

**Answer 1.** The number of plus shapes. A plus shape is a `#` whose four neighbours (up, down, left, right) all exist and are all `#`. Two plus shapes may share cells.

**Answer 2.** The largest number of `#` in one column.

The examples are in `examples/`.
