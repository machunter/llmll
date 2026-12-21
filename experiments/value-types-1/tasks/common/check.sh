#!/bin/bash
# Proves the files, builds the program, and runs the examples. Exit 0 means that all of it passed.
cd "$(dirname "$0")" || exit 2
for f in grid part1 part2 core; do [ -f $f.llmll ] || continue
  llmll verify --strict-verified-core $f.llmll > .verify.log 2>&1; rc=$?
  if [ $rc != 0 ] || ! command grep -qE '^✅' .verify.log; then cat .verify.log; echo "check.sh: the proof of $f.llmll FAILED"; exit 1; fi
  command grep -E '^✅' .verify.log; done
llmll build main.llmll -o out > .build.log 2>&1 || { tail -40 .build.log; echo "check.sh: the build FAILED"; exit 1; }
BIN="$(find out/.stack-work/install -type f -perm +111 -path '*/bin/*' | head -1)"; bad=0
for i in examples/*.txt; do got="$("$BIN" "$i")"; want="$(cat "${i%.txt}.expected")"
  if [ "$got" = "$want" ]; then echo "$i: OK"; else echo "$i: WRONG, got $(echo $got), expected $(echo $want)"; bad=1; fi; done
[ $bad = 0 ] && echo "check.sh: all passed"; exit $bad
