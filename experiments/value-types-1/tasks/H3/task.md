# Task: two grids

`core.llmll` is a complete program. It is proved, and it gives the right answers for the old rules. `main.llmll` reads a file, calls `answer1` and `answer2`, and prints the two answers.

The input is the text of a grid with trees (`#`, code 35) and ground (`.`, code 46). Each row ends with one newline (code 10), and all rows have the same width. `answer1` is the number of squares with horizontal and vertical sides that have a tree at each corner. `answer2` is the number of squares at any rotation that have a tree at each corner. If the input is empty, both answers are 0.

**The change.** The input now holds two grids, with a separator line between them. The separator line has one character, `=` (code 61), and one newline.

- The first grid has the old format: each row ends with one newline. `answer1` is for the first grid only.
- The second grid has a new format: each row ends with two newlines. `answer2` is for the second grid only.

Each grid has at least one row, and each row has at least one cell. The two grids can have different sizes. The input is never empty.

Change the program so that it gives the right answers.

The examples are in `examples/`.
