"""AoC B2b step 9 adversary run 5, F1 (PAYLOAD-INTRO-ADMISSIBLE-DROP): the
PAYLOAD-INTRO-ARITY fix filters `payloadArms` by `admissiblePayload`, so a
refined payload whose type is not a QF-LIA scalar (a refined list, pair or
bytes alias) is never obliged where the sum is built.

`(type PL (where [l: list[int]] (> (list-length l) 0)))`
`(type Box (| B PL) (| D int))`
`(def-shell g [b: Box] ...)` `(def-shell h [xs: list[int]] ... (g (B xs)))`

- v0.46.1 emitted `payload-sub:g` for the two-payload shape and REFUTED `h`
  (xs = [] violates g's parameter type). This snapshot drops the obligation and
  reports `h` SAFE under --strict-verified-core: a regression of the fix.
- The mixed and three-arm shapes were never obliged (v0.46.1 SAFE as well).
- The qualified cross-module spelling `plib.B` is new on this branch (step 4).

The forwarding control: a Box parameter passed straight on must not be
refuted. v0.46.1 refuted it (refEnv holds no key for an inadmissible arm, so
the reflexive fast path missed), so a fix that only removes the filter brings
that false refutation back; the control pins both halves.

Unpinned file (review 3, rule B1). Gated on LLMLL_BIN.
"""
import os
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300

# payload kind -> (refined alias, caller param type)
KINDS = {
    "list": ("(type PL (where [l: list[int]] (> (list-length l) 0)))\n", "list[int]"),
    "pair": ("(type PL (where [p: (int, int)] (> (first p) 0)))\n", "(int, int)"),
    "bytes": ("(type PL (where [s: bytes] (> (bytes-length s) 0)))\n", "bytes"),
}

SHAPES = {
    "two_payload": "(| B PL) (| D int)",
    "mixed2": "(| B PL) (| E)",
    "pay3": "(| B PL) (| D int) (| F int)",
}

G = "(def-shell g [b: Box] -> int (post (>= result 0)) 0)\n"


def _lib(kind, shape):
    return KINDS[kind][0] + f"(type Box {SHAPES[shape]})\n" + G


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


@pytest.mark.parametrize("shape", sorted(SHAPES))
@pytest.mark.parametrize("kind", sorted(KINDS))
def test_adv9r5_payload_nonadmissible_local_not_verified(tmp_path, kind, shape):
    ty = KINDS[kind][1]
    src = _lib(kind, shape) + f"(def-shell h [q: {ty}] -> int (post (>= result 0)) (g (B q)))\n"
    (tmp_path / "p.llmll").write_text(src)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "p.llmll"])
    assert rc != 0, f"false verified: an unrefined {kind} payload reached g's refined Box\n{out}"


@pytest.mark.parametrize("kind", sorted(KINDS))
def test_adv9r5_payload_nonadmissible_imported_not_verified(tmp_path, kind):
    (tmp_path / "plib.llmll").write_text(_lib(kind, "two_payload"))
    rc, out = _run(tmp_path, ["verify", "plib.llmll"])
    assert rc == 0 and "SAFE" in out, out
    ty = KINDS[kind][1]
    (tmp_path / "puse.llmll").write_text(
        "(import plib)\n"
        f"(def-shell h [q: {ty}] -> int (post (>= result 0)) (plib.g (plib.B q)))\n")
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "puse.llmll"])
    assert rc != 0, f"false verified across modules ({kind})\n{out}"


@pytest.mark.parametrize("shape", sorted(SHAPES))
@pytest.mark.parametrize("kind", sorted(KINDS))
def test_adv9r5_payload_nonadmissible_forward_not_refuted(tmp_path, kind, shape):
    """A Box parameter forwarded unchanged carries its own refinement: no refutation."""
    src = _lib(kind, shape) + "(def-shell h [b: Box] -> int (post (>= result 0)) (g b))\n"
    (tmp_path / "f.llmll").write_text(src)
    rc, out = _run(tmp_path, ["verify", "--strict-verified-core", "f.llmll"])
    assert "REFUTED" not in out, f"false refutation of a forwarded Box ({kind}, {shape})\n{out}"
    assert rc == 0, out
