"""DIV-POST-WD-EVIDENCE-1: a proved callee's post division gives the caller d >= 1.

Plan: div-wd-plan.md, step 1 (a fix within DIV-VAR-1, design
docs/design/image-library-proposal.md Part C, D0). A caller assumes a
callee's post together with its definedness facts. For a division `(/ x d)`
in that post, the fact is `d >= 1` when the callee's own post is proved (a
positive tier in its staleness-gated sidecar, so its wd-post obligation was
proved), and only `d /= 0` for any other callee (DIV-VAR-1 adversary F1).

What a pass here means:

* W1-a, W1-b: the two witness-table mutants that call geom.row-of, which
  DIV-VAR-1 step 5 lost, are refuted again (geom.llmll verified first).
* W1-c: a callee whose sidecar is stale is not in the proved set. The plan's
  `def k` stops at the strict-core check; its def-shell twin `ks` reaches the
  emitter and is refuted, not verified (with a stale callee counted as proved
  it would assume u >= 1 and be verified). W1-c does NOT kill plan mutant
  M1-d (`importProvedFns` without `validated`): `loadImportClosure` already
  applies `checkCacheEvidence` on every path, so that gate is a backup. M1-d
  is killed by hspec DW-U1 (ModuleSpec), which calls `importProvedFns` on an
  unchecked cache (soundness adversary, attempt 3).
* W1-f: a replay of a refutation through a proved callee reruns the native
  recheck: the replay emits the stored VC again with the same proved set.
* dwa cells (soundness adversary, attempt 2): an asserted callee in a written
  sidecar gives only d /= 0; `patch` re-verifies with the same proved set as
  `verify`; a proved bytes-tabulate generator gives d >= 1.

Step 2 (DIV-WD-REFUTE-LOST-1): a refused call-pre constraint keeps a
refute-only copy whose goal is the conjunct prefix before its first refused
conjunct. An UNSAFE answer on it refutes the caller; a SAFE one proves nothing.

* W2-a: vg.g breaks vf.f's pre conjunct (>= y 1) before a division by -2 and
  is refuted; g2 is unchanged.
* W2-b: the run time stops g with "Precondition violated in f".
* W2-c: on a path its pre excludes, g3 is not refuted and the call stays
  unchecked.
* W2-d: with the division first in the callee pre, the prefix is empty and
  nothing is refuted.
* W2-f: the fallback text names the constant divisor; the core-membership
  text names the clause (post) that holds the division (adversary L2).

Every test needs a built llmll (LLMLL_BIN), liquid-fixpoint and z3 on PATH.
"""

from __future__ import annotations

import glob
import json
import os
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
FIXTURES = REPO_ROOT / "scripts" / "tests" / "fixtures" / "div_wd_1"
DV_FIXTURES = REPO_ROOT / "scripts" / "tests" / "fixtures" / "div_var_1"
TIMEOUT_S = 600

pytestmark = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(
        shutil.which("liquid-fixpoint") is None and shutil.which("fixpoint") is None,
        reason="needs liquid-fixpoint on PATH",
    ),
    pytest.mark.skipif(shutil.which("z3") is None, reason="the native recheck needs z3 on PATH"),
]


def _run(cwd: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args), cwd=str(cwd),
                          capture_output=True, text=True, timeout=TIMEOUT_S)


def _last_json(stdout: str) -> dict:
    lines = [ln for ln in stdout.splitlines() if ln.strip()]
    return json.loads(lines[-1])


def _verdict(doc: dict, fid: str) -> str:
    """verified, refuted, fallback or other; as test_div_var_1.py reads it."""
    if fid in (doc.get("abstraction_fallback") or {}) or fid in (doc.get("body_fallback") or []):
        return "fallback"
    tr = doc.get("trust_report") or {}
    tr = json.loads(tr) if isinstance(tr, str) else tr
    if any(e.get("name") == fid and e.get("refuted") for e in tr.get("entries", [])):
        return "refuted"
    if fid in (doc.get("body_faithful") or []) and doc.get("solver_verdict") == "safe":
        return "verified"
    return "other:" + str(doc.get("solver_verdict"))


@pytest.fixture(scope="module")
def geom_dir(tmp_path_factory) -> Path:
    d = tmp_path_factory.mktemp("geom")
    shutil.copy(DV_FIXTURES / "geom.llmll", d / "geom.llmll")
    p = _run(d, "--json", "verify", "geom.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    return d


def _with_geom(tmp_path: Path, geom_dir: Path, name: str) -> Path:
    shutil.copy(DV_FIXTURES / name, tmp_path / name)
    for f in ("geom.llmll", "geom.llmll.verified.json"):
        shutil.copy(geom_dir / f, tmp_path / f)
    return tmp_path


@pytest.mark.parametrize("stem", ["m-hflip-at-07", "m-hflip-at-49"])
def test_dw_w1_geom_mutants_are_refuted_again(tmp_path: Path, geom_dir: Path, stem: str) -> None:
    """W1-a, W1-b: fallback (07) and a solver resource stop or fallback (49) on 0.43.1."""
    work = _with_geom(tmp_path, geom_dir, stem + ".llmll")
    p = _run(work, "--json", "verify", "--trust-report", stem + ".llmll")
    assert _verdict(_last_json(p.stdout), "hflip-at") == "refuted", p.stdout[-3000:] + p.stderr[-1000:]
    assert p.returncode == 1, p.stdout[-3000:] + p.stderr[-1000:]


def test_dw_w1c_stale_callee_gives_no_d_ge_1(tmp_path: Path) -> None:
    for f in ("cq.llmll", "ck.llmll", "cks.llmll"):
        shutil.copy(FIXTURES / f, tmp_path / f)
    p = _run(tmp_path, "--json", "verify", "cq.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    side = json.loads((tmp_path / "cq.llmll.verified.json").read_text())
    assert side["checker_soundness_version"] == "17", side
    # With a proved cq, k breaks the call-pre u >= 1 and is refuted.
    p = _run(tmp_path, "--json", "verify", "--trust-report", "ck.llmll")
    assert _verdict(_last_json(p.stdout), "k") == "refuted", p.stdout[-3000:]
    assert p.returncode == 1
    for f in ("ck.llmll.verified.json", "cks.llmll.verified.json"):
        (tmp_path / f).unlink(missing_ok=True)
    # The pre goes, cq is not verified again: its sidecar is stale.
    src = (tmp_path / "cq.llmll").read_text()
    assert " (pre (>= y 1))" in src
    (tmp_path / "cq.llmll").write_text(src.replace(" (pre (>= y 1))", ""))
    p = _run(tmp_path, "--json", "verify", "--trust-report", "ck.llmll")
    doc = _last_json(p.stdout)
    assert _verdict(doc, "k") != "verified", p.stdout[-3000:]
    assert p.returncode != 0, p.stdout[-3000:]
    p = _run(tmp_path, "--json", "verify", "--trust-report", "cks.llmll")
    doc = _last_json(p.stdout)
    assert _verdict(doc, "ks") == "refuted", p.stdout[-3000:]
    assert p.returncode == 1, p.stdout[-3000:]


def test_dw_w1f_replay_reruns_the_recheck_through_a_proved_callee(tmp_path: Path, geom_dir: Path) -> None:
    work = _with_geom(tmp_path, geom_dir, "m-hflip-at-07.llmll")
    p = _run(work, "verify", "m-hflip-at-07.llmll", "--proof-artifact", "a.pa.json")
    assert p.returncode == 1, p.stdout[-3000:] + p.stderr[-1000:]
    art = json.loads((work / "a.pa.json").read_text())
    assert art["solver_result"] == "unsafe-refuted", art["solver_result"]
    assert "div##" in art["vc"]
    f = next(f for f in art["functions"] if f["name"] == "hflip-at")
    assert f["refuted"] is True, f
    r = _run(work, "replay-artifact", "a.pa.json")
    assert "no longer emits the stored VC" not in r.stdout, r.stdout
    assert r.returncode == 0, r.stdout + r.stderr
    assert "replay reproduced verdict: RUnsafeRefuted" in r.stdout, r.stdout


# Adversary pass (attempt 2) cells. Each kills a mutant the cells above let
# survive: M1-c through an asserted record in a written sidecar, PA1
# (PatchApply.reVerify with the empty proved set) and FE3f (the
# bytes-tabulate arm always passing False).

def _copy(tmp_path: Path, *names: str) -> None:
    for n in names:
        shutil.copy(FIXTURES / n, tmp_path / n)


def _refuted(doc: dict) -> set:
    tr = doc.get("trust_report") or {}
    tr = json.loads(tr) if isinstance(tr, str) else tr
    return set(tr.get("refuted_fns") or [])


def test_dwa_asserted_callee_in_a_sidecar_gives_only_d_ne_0(tmp_path: Path) -> None:
    """Kills M1-c. qa.f is asserted in qa's sidecar; k must stay refuted."""
    _copy(tmp_path, "qa.llmll", "qk.llmll")
    p = _run(tmp_path, "--json", "verify", "qa.llmll")
    assert p.returncode == 0, p.stdout[-2000:] + p.stderr[-1000:]
    side = json.loads((tmp_path / "qa.llmll.verified.json").read_text())
    assert side["f"]["post"]["display_level"]["level"] == "asserted", side
    p = _run(tmp_path, "--json", "verify", "--trust-report", "qk.llmll")
    doc = _last_json(p.stdout)
    assert "k" in _refuted(doc), p.stdout[-3000:]
    assert p.returncode == 1, p.stdout[-3000:]


def _patch_c(tmp_path: Path) -> dict:
    """Emit pc.llmll to JSON-AST, hole c's body, check it out, patch the body back."""
    emit = tmp_path / "emit"
    b = _run(tmp_path, "build", "pc.llmll", "--emit", "-o", str(emit))
    assert b.returncode == 0, b.stdout[-800:] + b.stderr[-800:]
    target = tmp_path / "pc.ast.json"
    shutil.copy(emit / "pc.ast.json", target)
    ast = json.loads(target.read_text(encoding="utf-8"))
    idx = next(i for i, s in enumerate(ast["statements"]) if s.get("name") == "c")
    pointer = f"/statements/{idx}/body"
    fill = ast["statements"][idx]["body"]
    ast["statements"][idx]["body"] = {"kind": "hole-named", "name": "impl"}
    target.write_text(json.dumps(ast), encoding="utf-8")
    co = _run(tmp_path, "--json", "checkout", target.name, pointer)
    assert co.returncode == 0, co.stdout[-800:] + co.stderr[-800:]
    req = tmp_path / "patch.json"
    req.write_text(json.dumps({"token": json.loads(co.stdout)["token"], "patch": [
        {"op": "replace", "path": pointer, "value": fill}]}), encoding="utf-8")
    p = _run(tmp_path, "patch", target.name, req.name)
    assert p.returncode == 0, p.stdout[-2000:] + p.stderr[-1000:]
    return _last_json(p.stdout)


def test_dwa_patch_reverify_uses_the_proved_callee_set(tmp_path: Path) -> None:
    """Kills PA1. verify and patch agree: c is body-faithful through pm.p's d >= 1."""
    _copy(tmp_path, "pm.llmll", "pc.llmll")
    assert _run(tmp_path, "--json", "verify", "pm.llmll").returncode == 0
    p = _run(tmp_path, "--json", "verify", "pc.llmll")
    doc = _last_json(p.stdout)
    assert p.returncode == 0 and doc.get("body_faithful") == ["c"], p.stdout[-3000:]
    res = _patch_c(tmp_path)
    assert res["result"] == "PatchSuccess", res
    assert {"fn": "c", "body_faithful": True} in res["verification"], res


def test_dwa_tabulate_generator_proved_post_gives_d_ge_1(tmp_path: Path) -> None:
    """Kills FE3f. tbl is verified only with d >= 1 from tb.gb's proved post."""
    _copy(tmp_path, "tb.llmll", "tt.llmll")
    assert _run(tmp_path, "--json", "verify", "tb.llmll").returncode == 0
    p = _run(tmp_path, "--json", "verify", "--trust-report", "tt.llmll")
    doc = _last_json(p.stdout)
    assert p.returncode == 0, p.stdout[-3000:]
    assert doc.get("body_faithful") == ["tbl"] and doc.get("solver_verdict") == "safe", p.stdout[-3000:]
    assert "tbl" not in _refuted(doc)


# Step 2 (DIV-WD-REFUTE-LOST-1) cells.

def _verify_vf(tmp_path: Path, *names: str) -> None:
    _copy(tmp_path, "vf.llmll", *names)
    p = _run(tmp_path, "--json", "verify", "vf.llmll")
    assert p.returncode == 0, p.stdout[-2000:] + p.stderr[-1000:]


def test_dw_w2a_call_breaking_a_pre_prefix_is_refuted(tmp_path: Path) -> None:
    """W2-a. Before step 2: g in body-fallback, the exit from g2 only. Kills M2-a, M2-b."""
    _verify_vf(tmp_path, "vg.llmll")
    p = _run(tmp_path, "--json", "verify", "--trust-report", "vg.llmll")
    assert p.returncode == 1, p.stdout[-3000:]
    doc = _last_json(p.stdout)
    assert {"g", "g2"} <= _refuted(doc), p.stdout[-3000:]
    assert "g" in (doc.get("body_fallback") or []), p.stdout[-3000:]
    h = _run(tmp_path, "verify", "vg.llmll")
    out = h.stdout + h.stderr
    assert "call-site precondition of 'vf.f' not satisfied in 'g' " in out, out[-3000:]
    assert "call-site precondition of 'vf.f' not satisfied in 'g2' " in out, out[-3000:]
    # g2's counterexample: any u < 0 meets g2's pre and breaks vf.f's (>= y 1).
    # The value depends on the z3 build (-9 locally, -7 on CI), so check its sign.
    m = re.search(r"VC counterexample: u=(-?\d+)", out)
    assert m and int(m.group(1)) < 0, out[-3000:]
    # A refute-only constraint discharges nothing: the call stays unchecked.
    assert "call-pre unchecked: g -> vf.f" in out, out[-3000:]


def test_dw_w2b_run_time_stops_at_the_pre(tmp_path: Path) -> None:
    """W2-b: the refutation replays; the pre check stops before the division."""
    _verify_vf(tmp_path, "vg.llmll", "vg_main.llmll")
    out = tmp_path / "out"
    b = _run(tmp_path, "build", "vg_main.llmll", "-o", str(out))
    assert b.returncode == 0, b.stdout[-2000:] + b.stderr[-2000:]
    exes = glob.glob(str(out / ".stack-work" / "install" / "*" / "*" / "*" / "bin" / "*"))
    assert len(exes) == 1, exes
    r = subprocess.run([exes[0]], input="x\n", capture_output=True, text=True, timeout=60)
    assert r.returncode != 0, r.stdout + r.stderr
    assert "Precondition violated in f" in r.stderr, r.stderr[-2000:]


def test_dw_w2c_vacuous_prefix_is_not_refuted(tmp_path: Path) -> None:
    """W2-c: SAFE on the refute-only copy proves nothing. Kills M2-e."""
    _verify_vf(tmp_path, "vg3.llmll")
    p = _run(tmp_path, "--json", "verify", "--trust-report", "vg3.llmll")
    doc = _last_json(p.stdout)
    assert "g3" not in _refuted(doc), p.stdout[-3000:]
    assert _verdict(doc, "g3") == "fallback", p.stdout[-3000:]
    assert p.returncode == 0, p.stdout[-3000:]
    h = _run(tmp_path, "verify", "vg3.llmll")
    assert "call-pre unchecked: g3 -> vf.f" in h.stdout, h.stdout[-3000:]


def test_dw_w2d_division_first_gives_no_refutation(tmp_path: Path) -> None:
    """W2-d: the prefix is empty, so nothing is refuted. Kills M2-c."""
    _copy(tmp_path, "vd.llmll", "vdg.llmll")
    _run(tmp_path, "--json", "verify", "vd.llmll")   # vd.f is ill-defined: exit 1
    p = _run(tmp_path, "--json", "verify", "--trust-report", "vdg.llmll")
    doc = _last_json(p.stdout)
    assert "g" not in _refuted(doc), p.stdout[-3000:]
    assert _verdict(doc, "g") == "fallback", p.stdout[-3000:]
    assert doc.get("solver_verdict") == "safe", p.stdout[-3000:]


def test_dw_w2f_fallback_text_names_the_constant_divisor(tmp_path: Path) -> None:
    """W2-f: the W-BODY-FALLBACK line names the divisor, not a limit. Kills M2-g."""
    _verify_vf(tmp_path, "vg3.llmll")
    h = _run(tmp_path, "verify", "vg3.llmll")
    assert ("A division in it has the constant divisor -2, below 1; "
            "the solver's division differs from the run time's there.") in h.stdout, h.stdout[-3000:]
    assert "over the limit for divisions" not in h.stdout, h.stdout[-3000:]


def test_dw_w2f_core_membership_text_names_the_post(tmp_path: Path) -> None:
    """W2-f (adversary L2): the division is in dd.h's post, not its body."""
    _copy(tmp_path, "dd.llmll", "de.llmll")
    _run(tmp_path, "--json", "verify", "dd.llmll")   # h is ill-defined: exit 1
    p = _run(tmp_path, "verify", "de.llmll")
    out = p.stdout + p.stderr
    assert p.returncode != 0, out[-3000:]
    assert ("callee 'dd.h' was verified but is not body-faithful. Its post holds "
            "a division by a non-constant divisor at (/ 1 (- (- 0 1) y))") in out, out[-3000:]
    assert "Its body holds" not in out, out[-3000:]
