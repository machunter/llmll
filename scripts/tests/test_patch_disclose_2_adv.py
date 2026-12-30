"""PATCH-CALLPRE-COPY-1, adversary findings F1 and F2: the old document that the
compiler cannot read in full.

`patch` leaves out a call inside a copy that the file had before the fill. When
the old document fails the type check, or does not parse, `verify` named no call
in it, so no copy may count as old. The type of a hole is often what makes the
old document fail: `(let [(q ?h)] (k q y))` gives `k` an argument of an unknown
type, which the specializer takes at `int`. That is not a copy that `verify` saw.
"""
import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from test_patch_disclose_1 import NEED, PROOF, _cli, _edges, _request, _run, _verify  # noqa: E402
from test_patch_disclose_1 import pytestmark  # noqa: E402,F401  (needs LLMLL_BIN and fixpoint)

K = "(def-shell k :type-params [a] [x: a n: int] -> int (need 1))\n"
K2 = "(def-shell k2 :type-params [a] [x: a n: int] -> int (k x n))\n"
INT = "k@[int] -> need"


def _f(body):
    return f"(def-shell f [y: int] -> int {body})\n"


# Each row: source, fill, pointer, the list of `patch` and of `verify` after.
ILL_TYPED = {
    "let-at-int": (NEED + K + _f("(let [(q ?h)] (k q y))"), "1", "/statements/2/body/bindings/0/expr", [INT]),
    "let-behind-a-copy": (NEED + K + K2 + _f("(let [(q ?h)] (k2 q y))"), "y",
                          "/statements/3/body/bindings/0/expr", [INT]),
    "let-beside-a-known-type": (NEED + K + _f("(let [(q ?h)] (+ (k q y) (k true y)))"), "1",
                                "/statements/2/body/bindings/0/expr", [INT, "k@[bool] -> need"]),
    "branch": (NEED + K + _f("(k (if (> y 0) ?h ?j) y)"), "1", "/statements/2/body/args/0/then_branch", [INT]),
    "pair": (NEED + K + _f("(k (pair ?h 1) y)"), "1", "/statements/2/body/args/0/fst", ["k@[(int,int)] -> need"]),
    "lambda": (NEED + K + _f("(let [(g (fn [z: int] ?h))] (k (g 1) y))"), "z",
               "/statements/2/body/bindings/0/expr/body", [INT]),
    "let-at-another-type": (NEED + K + _f("(let [(q ?h)] (k q y))"), "true",
                            "/statements/2/body/bindings/0/expr", ["k@[bool] -> need"]),
}


@pytest.mark.parametrize("case", list(ILL_TYPED))
def test_f1_no_copy_is_old_when_the_old_file_fails_the_type_check(tmp_path, case):
    src, fill, pointer, want = ILL_TYPED[case]
    f, body = _request(tmp_path, src, fill, pointer)
    rc, out, _ = _run(tmp_path, "--json", "verify", f.name)
    assert rc == 1 and "call_pre_unchecked" not in out and "untyped-arg-to-generic" in out, out
    doc = _cli(f, body, PROOF)
    assert doc["result"] == "PatchSuccess", doc
    assert sorted(_edges(doc)) == sorted(want) == sorted(_verify(f)), doc


def test_f1_control_an_old_copy_at_an_unfixed_type_that_verify_named(tmp_path):
    """The old document passes the type check, and `verify` named the call there."""
    f, body = _request(tmp_path, NEED + K + _f("(k ?h y)"), "1", "/statements/2/body/args/0")
    assert _verify(f) == [INT]
    for sidecar in tmp_path.glob("*.verified.json"):
        sidecar.unlink()
    doc = _cli(f, body)
    assert doc["result"] == "PatchSuccess" and _edges(doc) == [], doc


def test_f2_no_copy_is_old_when_the_old_file_does_not_parse(tmp_path):
    """`checkout` accepts a hole node with no name, and the parser refuses it. The
    fill replaces the node, so only the old document is unreadable."""
    f, body = _request(tmp_path, NEED + K + _f("?h"), "(k 1 y)", "/statements/2/body")
    doc = json.loads(f.read_text())
    doc["statements"][2]["body"] = {"kind": "hole-named"}
    g = tmp_path / "g.ast.json"
    g.write_text(json.dumps(doc))
    rc, out, err = _run(tmp_path, "--json", "checkout", g.name, "/statements/2/body")
    assert rc == 0, out + err
    body["token"] = json.loads(out.strip().splitlines()[-1])["token"]
    got = _cli(g, body)
    assert got["result"] == "PatchSuccess", got
    assert _edges(got) == [INT] == _verify(g), got
