
## Rules

1. `./check.sh` must pass. It proves each file except `main.llmll` with `llmll verify --strict-verified-core`, builds the program and runs the examples. Hidden tests also check the answers on other inputs.
2. Do not change `main.llmll`, `check.sh` or the examples. Do not add or remove files that the program uses, except `core.llmll` if it does not exist yet.
3. Read the input in place. Do not make a changed copy of the input.
4. The contracts and types must state the facts that make each read safe. Do not add an `if` or a default value only to satisfy the verifier. A read at a wrong position must make the proof fail.
5. Read `GUIDE.md` first. Work only in this directory, and put temporary files in it too, not in `/tmp`. Do not use the network.

Stop when `./check.sh` passes and you believe that the hidden tests will pass. End with one line that says if you finished.
