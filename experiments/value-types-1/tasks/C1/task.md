# Task: a change to the row format

`core.llmll` is a complete program. It is proved, and it gives the right answers for the old input format. `main.llmll` reads a file, calls `answer1` and `answer2`, and prints the two answers.

**Old format.** Each row of the grid ends with one newline (code 10).

**New format.** Each row now ends with two newlines. The last row may have them or not. The input can be empty, and then both answers are 0. There can be two more newlines at the end.

Change `core.llmll` so that it gives the right answers for the new format. It does not need to accept the old format. The meaning of the two answers does not change.

The examples in `examples/` use the new format.
