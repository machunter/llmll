# Task: two tables

`core.llmll` is a complete program. It is proved, and it gives the right answers for the old rules. `main.llmll` reads a file, calls `answer1` and `answer2`, and prints the two answers.

The input is a table of records. Each record has the same number of digits, at least one. After the digits comes one flag character, and then one newline (code 10). A record is active if its flag is `A` (code 65). `answer1` is the greatest sum of the digits of one active record. `answer2` is the greatest total of one column of digits, where only active records count. If there is no active record, both answers are 0.

**The change.** The input now holds two tables, with a separator line between them. The separator line has one character, `=` (code 61), and one newline.

- The first table has the old format.
- The second table has a new format: after the flag comes a site number of two characters, and then one newline. The site number is not used in the answers.
- `answer1` is the greatest sum of the digits of one active record in the two tables.
- `answer2` is the greatest total of one column in the two tables. A column belongs to one table only.

Each table has at least one record. The two tables can have different numbers of digits and different numbers of records. No record contains the character `=`. The input is never empty.

Change the program so that it gives the right answers.

The examples are in `examples/`.

