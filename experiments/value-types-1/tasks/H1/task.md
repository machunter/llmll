# Task: a change to the row format

The program in `grid.llmll`, `part1.llmll` and `part2.llmll` is a complete program. It is proved, and it gives the right answers for the old rules. `main.llmll` reads a file, calls `answer1` and `answer2`, and prints the two answers.

The input is the text of a grid with trees (`#`, code 35) and ground (`.`, code 46). Each row ends with one newline (code 10), and all rows have the same width. `answer1` is the number of squares with horizontal and vertical sides that have a tree at each corner. `answer2` is the number of squares at any rotation that have a tree at each corner. If the input is empty, both answers are 0.

**The change.** Each row now ends with two newlines. The last row may have them or not. There can be two more newlines at the end. The program does not need to accept the old format.

Change the program so that it gives the right answers for the new format.

The examples are in `examples/`.
