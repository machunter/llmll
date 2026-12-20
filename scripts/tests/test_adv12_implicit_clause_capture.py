"""aoc-sound1 step-12 adversary (branch attack).

ADV12-IMPLICIT-CAPTURE (HIGH, new): the verifier folds a refinement (a refined
parameter, return or payload type, a bytes[n] length) into the contract as
`EApp` nodes: `(and <pre> <refinement>)`, `(= (bytes-length b) n)`,
`(> (string-length s) 0)`. Since step 4 'markCtorRefs' renames EVERY application
head a parameter of the function (or the binder of the refinement) holds, so a
VALUE binder `and`, `bytes-length`, `string-length` or `list-length`, which is
legal and which the source never applies, captures the synthesized head. The
refinement is then lost: a correct function is refuted (payload assumption,
decreases measure), and a wrong caller is no longer refuted.
v0.49.0 gives the right verdict for every cell here. Each cell compares the
program with its neutral-name twin.
"""
import json
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")


def _verify(tmp_path, src):
    (tmp_path / "p.llmll").write_text(src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=600)
    d = json.loads(r.stdout)
    return r.returncode, d["solver_verdict"], d.get("all_proved"), sorted(d["body_faithful"])


POS = "(type Pos (where [p: int] (> p 0)))\n"
# name -> (binder spelling, program with the binder written @), all correct
GOOD = {
    "payload-and": ("and",
        "(type P (where [@: int] (> @ 0)))\n(type Q (where [@: P] (< @ 10)))\n(type R (| K Q) (| N))\n"
        "(def-shell e [r: R] -> int (post (< result 10)) (match r ((K v) v) ((N) 0)))\n"),
    "result-payload-and": ("and",
        "(type P (where [@: int] (> @ 0)))\n(type Q (where [@: P] (< @ 10)))\n"
        "(def-shell e [r: Result[Q, string]] -> int (post (< result 10)) (match r ((Success v) v) ((Error e) 0)))\n"),
    "decreases-and": ("and",
        POS + "(def-shell f [n: Pos @: bool] -> int (pre (< n 100)) (post (>= result 0)) (decreases n)"
        " (if (> n 1) (f (- n 1) @) 0))\n"),
    "decreases-bytes-length": ("bytes-length",
        "(def-shell f [b: bytes[8] @: int] -> int (pre (>= @ 0)) (post (>= result 0)) (decreases @)"
        " (if (> @ 1) (f b (- @ 1)) 0))\n"),
    "return-and": ("and", POS + "(def-shell f [x: Pos @: bool] -> Pos (post (= result x)) x)\n"),
    "bytes-length-index": ("bytes-length",
        "(def-shell f [b: bytes[8] @: int] -> int (post (>= result 0)) (bytes-get b 7))\n"),
    "string-length": ("string-length",
        "(type Ne (where [s: string] (> (string-length s) 0)))\n"
        "(def-shell f [@: int s: Ne] -> int (post (= result 1)) 1)\n"),
    "list-length": ("list-length",
        "(type Nl (where [l: list[int]] (> (list-length l) 0)))\n"
        "(def-shell f [@: int l: Nl] -> int (post (= result 1)) 1)\n"),
}
# wrong programs: the violated refinement must still be refuted
BAD = {
    "caller-and": ("and",
        POS + "(def-shell f [@: bool x: Pos] -> int (pre (< x 100)) (post (>= result 1)) x)\n"
        "(def-shell c [z: int] -> int (post (>= result 1)) (f true z))\n"),
    "payload-return-and": ("and",
        "(type P (where [@: int] (> @ 0)))\n(type Q (where [@: P] (< @ 10)))\n(type R (| K Q) (| N))\n"
        "(def-shell c [x: int] -> R (post true) (K x))\n"),
    "return-and": ("and", POS + "(def-shell c [@: bool x: int] -> Pos (post (= result x)) x)\n"),
    "bytes-length-index": ("bytes-length",
        "(def-shell c [b: bytes[8] @: int] -> int (post (>= result 0)) (bytes-get b 8))\n"),
    "caller-string-length": ("string-length",
        "(type Ne (where [s: string] (> (string-length s) 0)))\n"
        "(def-shell f [@: int s: Ne] -> int (post (= result 1)) 1)\n"
        "(def-shell c [z: int] -> int (post (= result 1)) (f z \"\"))\n"),
}


@pytest.mark.parametrize("kind", sorted(GOOD))
def test_adv12_implicit_capture_correct_program_stays_proved(tmp_path, kind):
    name, src = GOOD[kind]
    twin = _verify(tmp_path, src.replace("@", "zzq"))
    assert twin[:3] == (0, "safe", True), twin
    assert _verify(tmp_path, src.replace("@", name)) == twin


@pytest.mark.parametrize("kind", sorted(BAD))
def test_adv12_implicit_capture_wrong_program_stays_refuted(tmp_path, kind):
    name, src = BAD[kind]
    twin = _verify(tmp_path, src.replace("@", "zzq"))
    assert twin[:2] == (1, "refuted"), twin
    assert _verify(tmp_path, src.replace("@", name)) == twin


def test_adv12_implicit_capture_refuted_function_replays_clean(tmp_path):
    """Differential: every admissible payload satisfies the refuted post."""
    _, src = GOOD["payload-and"]
    (tmp_path / "p.llmll").write_text(
        "(import wasi.io (capability stdout))\n" + src.replace("@", "and")
        + "(def-shell all [n: int] -> int (if (> n 9) 0 (+ (e (K n)) (all (+ n 1)))))\n"
        "(def-shell ini [] -> (int, Command) (pair 0 (wasi.io.stdout \"x\")))\n"
        "(def-shell st [s: int i: string r: Response] -> (int, Command)"
        " (pair (+ s 1) (wasi.io.stdout (int-to-string (all 1)))))\n"
        "(def-shell fin [s: int] -> bool (> s 1))\n"
        "(def-main :mode console :init (ini) :step st :done? fin)\n")
    r = subprocess.run([os.environ["LLMLL_BIN"], "run", "p.llmll"], cwd=tmp_path, input="\n\n\n",
                       capture_output=True, text=True, timeout=600)
    assert r.returncode == 0 and "45" in r.stdout and "violated" not in r.stdout + r.stderr, r.stdout + r.stderr
