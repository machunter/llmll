Review the program above against the 12 rules.

The program is already proved: the code does what its types and conditions state, and each call satisfies them. But the types, the conditions or the limits can state the wrong thing. The proof cannot find that. The file can have one or more mistakes, or none.

For each rule, decide if the program states it correctly. A rule is broken if the types, conditions or limit computations allow something that the rule forbids. Style, speed, and facts that no rule mentions are not mistakes.

You have no tools. End your answer with one line of JSON, and nothing after it. List only the broken rules. `where` has the names of the functions or types with the mistake:

{"broken": [{"rule": 0, "where": ["name"]}]}

If no rule is broken, the line is {"broken": []}
