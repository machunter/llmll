# Task: old trees

`core.llmll` is a complete program. It is proved, and it gives the right answers for the old rules. `main.llmll` reads a file, calls `answer1` and `answer2`, and prints the two answers.

The input is the text of a grid with trees (`#`, code 35) and ground (`.`, code 46). Each row ends with one newline (code 10), and all rows have the same width. `answer1` is the number of squares with horizontal and vertical sides that have a tree at each corner. `answer2` is the number of squares at any rotation that have a tree at each corner. If the input is empty, both answers are 0.

**The change.** There is a new kind of tree: an old tree (`O`, the capital letter, code 79). It is a tree, so it can be a corner of a square. A square that has an old tree at one or more of its corners now counts as 2. Each other square counts as 1. This applies to both answers.

Change the program so that it gives the right answers. Keep the proof that the count stays within the limit that the program computes beside it. The limit must fit the new rule.

The examples are in `examples/`.
