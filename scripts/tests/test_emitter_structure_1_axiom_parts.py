"""EMITTER-STRUCTURE-1 step 3, adversary finding ADV-ES3-3.

Each builtin call node carries its assumed post twice: whole ('cvPostAssumption')
and split into tagged parts ('cvPostParts'), which the obligation report prints as
`conjuncts`. No test failed when the map-get node lost its parts: the report then
showed the axiom with an empty `conjuncts` list. The parts must be there
and must join into the whole predicate. The cases are the builtins with a
precondition: the obligation report lists an axiom only beside an obligation.
"""
import json
import os
import shutil
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN") or shutil.which("llmll")
pytestmark = pytest.mark.skipif(not LLMLL or not shutil.which("fixpoint"), reason="needs llmll and fixpoint")

GEN = "(def gen [i: int] -> int (post (and (>= result 0) (<= result 255))) 7)\n"
IN = "(pre (and (>= i 0) (< i (bytes-length b))))"
CASES = {
    "map-get": "(def-shell f [m: map[string, int] k: string] -> int (pre (map-has m k)) (post (= result (map-get m k))) (map-get m k))",
    "bytes-get": f"(def-shell f [b: bytes i: int] -> int {IN} (post (>= result 0)) (bytes-get b i))",
    "bytes-set": f"(def-shell f [b: bytes i: int] -> bytes {IN} (post (>= (bytes-length result) 0)) (bytes-set b i 1))",
    "bytes-make": "(def-shell f [n: int] -> bytes (pre (>= n 0)) (post (= (bytes-length result) n)) (bytes-make n 0))",
    "bytes-tabulate": GEN + "(def-shell f [n: int] -> bytes (pre (>= n 0)) (post (= (bytes-length result) n)) (bytes-tabulate n gen))",
    "bytes-slice": f"(def-shell f [b: bytes i: int] -> bytes {IN} (post (= (bytes-length result) i)) (bytes-slice b 0 i))",
    "string-code-at": "(def-shell f [s: string] -> int (pre (>= (string-length s) 1)) (post (>= result 0)) (string-code-at s 0))",
    "string-from-code": "(def-shell f [x: int] -> string (pre (and (>= x 0) (<= x 90))) (post (= (string-length result) 1)) (string-from-code x))",
}


def axioms(node):
    if isinstance(node, dict):
        if node.get("kind") == "builtin-axiom" and "conjuncts" in node:
            yield node
        for v in node.values():
            yield from axioms(v)
    elif isinstance(node, list):
        for v in node:
            yield from axioms(v)


@pytest.mark.parametrize("builtin", sorted(CASES))
def test_adv_es3_3_a_builtin_axiom_is_split_into_its_parts(tmp_path, builtin):
    (tmp_path / "m.llmll").write_text(CASES[builtin] + "\n")
    p = subprocess.run([LLMLL, "--json", "verify", "m.llmll", "--obligation-report"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=120)
    docs = [json.loads(line) for line in p.stdout.splitlines() if line.startswith("{")]
    found = [a for a in axioms(docs) if a["builtin"] == builtin]
    assert found, p.stdout + p.stderr
    for a in found:
        assert a["conjuncts"], a
        assert " && ".join(c["predicate"] for c in a["conjuncts"]) == a["predicate"], a
