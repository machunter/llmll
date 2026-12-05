"""IMAGE-LIB-1 step 1: `verify --determinacy` and `post_exact`.

Design: docs/design/image-library-proposal.md (Rev 4b), Part D. The image
library itself lives in its own repository, llmll-raster.

The D cells: `llmll verify --trust-report --determinacy` adds a
per-entry `post_exact` key. A post is exact when the compiler proves its
determinacy VC, `pre(x) and post(x, r1) and post(x, r2) => r1 = r2`, solved in
a separate .fq after the main run. What a pass here means:

* D1 to D5 are the step-1 witnesses over
  scripts/tests/fixtures/determinacy_1/det.llmll (and the BYTES-TABULATE-1
  fixture for a bytes return): edge case 13, the `or` post of Part D, the
  division pair, a bool return, the pre-needed `pn`, a bytes return and a
  fallback.
* D6: the determinacy answer changes nothing else. Without the flag the
  report has no `post_exact` key and no summary line; with it the main .fq,
  the sidecar, the exit code and the JSON minus `post_exact` are the same.
* D7: `--determinacy` without `--trust-report` is a usage error (exit 2).
* D8: fail-closed. A fake fixpoint that answers the main file truly and the
  determinacy file badly (exit 1, garbage, a SAFE over the wrong count, a
  sleep past the time limit) never yields `post_exact: true`, and the
  verdict stays the same.

Every test that verifies needs a built llmll (LLMLL_BIN), liquid-fixpoint and
z3 on PATH. Each runs in its own temporary folder (no sidecar in the repo).
"""

from __future__ import annotations

import json
import os
import shlex
import shutil
import stat
import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
FIXTURES = REPO_ROOT / "scripts" / "tests" / "fixtures" / "determinacy_1"
BT_FIXTURES = REPO_ROOT / "scripts" / "tests" / "fixtures" / "bytes_tabulate_1"
TIMEOUT_S = 300

# The determinacy verdict each det.llmll function must get (`None`: no key).
DET_EXPECTED = {
    "hflip-x": True,        # edge case 13
    "hflip-range": False,   # edge case 13, range only
    "or-post": False,       # Part D: mentions result, admits many values
    "row-of": True,         # one shared div##k at both result binders
    "is-pos": True,         # a bool return
    "pn": True,             # exact only with the pre
    "string-post": None,    # falls back: no key
}

solver = [
    pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll"),
    pytest.mark.skipif(
        shutil.which("liquid-fixpoint") is None and shutil.which("fixpoint") is None,
        reason="needs liquid-fixpoint on PATH",
    ),
    pytest.mark.skipif(shutil.which("z3") is None, reason="the native recheck needs z3 on PATH"),
]


def needs_solver(f):
    for m in solver:
        f = m(f)
    return f


def _llmll() -> list[str]:
    return shlex.split(os.environ["LLMLL_BIN"])


def _run(cwd: Path, *args: str, env: dict | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(
        [*_llmll(), *args], cwd=cwd, capture_output=True, text=True, timeout=TIMEOUT_S, env=env
    )


def _json(proc: subprocess.CompletedProcess) -> dict:
    line = next(ln for ln in proc.stdout.splitlines() if ln.strip().startswith("{"))
    return json.loads(line)


def _entries(doc: dict) -> dict:
    return {e["name"]: e for e in doc["trust_report"]["entries"]}


def _copy(tmp: Path, *srcs: Path) -> Path:
    for s in srcs:
        shutil.copy(s, tmp / s.name)
    return tmp


def _det(tmp: Path, *extra: str, env: dict | None = None) -> subprocess.CompletedProcess:
    _copy(tmp, FIXTURES / "det.llmll")
    return _run(tmp, "--json", *extra, "verify", "--trust-report", "--determinacy", "det.llmll", env=env)


@needs_solver
def test_d1_edge_case_13(tmp_path):
    """D1. hflip-x with its exact post is exact; the range-only post verifies and is not."""
    proc = _det(tmp_path)
    assert proc.returncode == 0, proc.stdout + proc.stderr
    doc = _json(proc)
    assert doc["trust_report"]["trust_report_version"] == "1.13.0"
    es = _entries(doc)
    for n in ("hflip-x", "hflip-range"):
        assert es[n]["effective_level"].startswith("verified"), es[n]
    assert es["hflip-x"]["post_exact"] is True
    assert es["hflip-range"]["post_exact"] is False


@needs_solver
def test_d2_or_post_is_not_exact(tmp_path):
    """D2. `(or (= result (- 255 v)) (>= result 0))` verifies and is not exact.

    It fails if the post is substituted at one binder only (post(r1) and post(result)).
    """
    es = _entries(_json(_det(tmp_path)))
    assert es["or-post"]["effective_level"].startswith("verified")
    assert es["or-post"]["post_exact"] is False


@needs_solver
def test_d3_division_bool_and_pre(tmp_path):
    """D3. row-of (division pair), a bool return and pn (needs the pre) are exact."""
    es = _entries(_json(_det(tmp_path)))
    for n in ("row-of", "is-pos", "pn"):
        assert es[n]["effective_level"].startswith("verified"), es[n]
        assert es[n].get("post_exact") is True, (n, es[n])


@needs_solver
def test_d4_bytes_return_is_not_exact(tmp_path):
    """D4. ops.invert (a bytes return) verifies, is not exact; imported entries get no key."""
    _copy(tmp_path, BT_FIXTURES / "gen.llmll", BT_FIXTURES / "ops.llmll")
    g = _run(tmp_path, "verify", "gen.llmll")
    assert g.returncode == 0, g.stdout + g.stderr
    proc = _run(tmp_path, "--json", "verify", "--trust-report", "--determinacy", "ops.llmll")
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    assert es["invert"]["effective_level"].startswith("verified")
    assert es["invert"]["post_exact"] is False
    for n, e in es.items():
        if n.startswith("gen."):
            assert "post_exact" not in e, (n, e)


@needs_solver
def test_d5_every_fixture_verdict(tmp_path):
    """D5. Every det.llmll function has its expected key, and the fallback has none."""
    proc = _det(tmp_path)
    es = _entries(_json(proc))
    assert set(es) == set(DET_EXPECTED)
    for n, want in DET_EXPECTED.items():
        assert es[n].get("post_exact") is want, (n, es[n])
    assert "body_fallback" in es["string-post"]


@needs_solver
def test_d6_nothing_else_changes(tmp_path):
    """D6. The flag changes no .fq, sidecar, exit code or other key; off, nothing shows."""
    on_dir, off_dir = tmp_path / "on", tmp_path / "off"
    on_dir.mkdir()
    off_dir.mkdir()
    on = _det(on_dir)
    _copy(off_dir, FIXTURES / "det.llmll")
    off = _run(off_dir, "--json", "verify", "--trust-report", "det.llmll")
    assert on.returncode == off.returncode == 0
    doc_on, doc_off = _json(on), _json(off)
    assert all("post_exact" not in e for e in doc_off["trust_report"]["entries"])
    for e in doc_on["trust_report"]["entries"]:
        e.pop("post_exact", None)
    assert doc_on == doc_off
    assert (on_dir / "det.llmll.verified.json").read_bytes() == (off_dir / "det.llmll.verified.json").read_bytes()
    # the main .fq, written through --fq-out, is byte-identical
    a = _run(on_dir, "verify", "--trust-report", "--determinacy", "-o", "m.fq", "det.llmll")
    b = _run(off_dir, "verify", "--trust-report", "-o", "m.fq", "det.llmll")
    assert a.returncode == b.returncode == 0
    assert (on_dir / "m.fq").read_bytes() == (off_dir / "m.fq").read_bytes()
    # text: only the summary line differs
    assert "determinacy: 4 of 6 verified posts exact" in a.stdout
    assert "determinacy:" not in b.stdout

    def strip(t: str, d: Path) -> list[str]:
        return [ln for ln in t.replace(str(d), "X").splitlines()
                if ln.strip() and not ln.startswith("determinacy:")]

    assert strip(a.stdout, on_dir) == strip(b.stdout, off_dir)


@needs_solver
def test_d7_needs_trust_report(tmp_path):
    """D7. --determinacy without --trust-report exits 2 with the message, and verifies nothing."""
    _copy(tmp_path, FIXTURES / "det.llmll")
    proc = _run(tmp_path, "verify", "--determinacy", "det.llmll")
    assert proc.returncode == 2
    assert "--determinacy needs --trust-report" in proc.stdout + proc.stderr
    assert not (tmp_path / "det.llmll.verified.json").exists()


FAKE = """#!/bin/bash
# Answers the main .fq with the real solver; answers the determinacy .fq by MODE.
for a in "$@"; do
  if [ -f "$a" ] && grep -q 'result_det1' "$a"; then
    case "$MODE" in
      exit1)   exit 1 ;;
      garbage) echo 'Safe? (maybe) <<<not json>>>'; exit 0 ;;
      count)   echo '{"nonCutsSolution":[],"solution":[],"status":{"contents":{"numBrkt":0,"numChck":999,"numCstr":999,"numIter":0,"numVald":999},"tag":"Safe"}}'; exit 0 ;;
      sleep)   sleep 60; exit 0 ;;
    esac
  fi
done
exec "$REAL" "$@"
"""


@needs_solver
@pytest.mark.parametrize("mode", ["exit1", "garbage", "count", "sleep"])
def test_d8_fails_closed(tmp_path, mode):
    """D8. A bad answer on the determinacy file never gives `true` and moves no verdict."""
    real = shutil.which("liquid-fixpoint") or shutil.which("fixpoint")
    bindir = tmp_path / "bin"
    bindir.mkdir()
    for name in ("liquid-fixpoint", "fixpoint"):
        p = bindir / name
        p.write_text(FAKE)
        p.chmod(p.stat().st_mode | stat.S_IEXEC)
    env = dict(os.environ, PATH=f"{bindir}{os.pathsep}{os.environ['PATH']}", MODE=mode, REAL=real)
    work = tmp_path / "w"
    work.mkdir()
    proc = _det(work, "--time-limit", "10", env=env)
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    for n, want in DET_EXPECTED.items():
        if want is None:
            assert "post_exact" not in es[n]
        else:
            assert es[n]["effective_level"].startswith("verified"), es[n]
            assert es[n]["post_exact"] is False, (mode, n, es[n])


@needs_solver
def test_a1_no_key_below_verified_headline(tmp_path):
    """A1 (adversary F1, kills T1). `f` is body-faithful with a verified post
    level, but its effective level is `asserted` (callee `g` falls back): no
    `post_exact` key. `loop` is verified and gets the key."""
    _copy(tmp_path, FIXTURES / "adv_effective.llmll")
    proc = _run(tmp_path, "--json", "verify", "--trust-report", "--determinacy", "adv_effective.llmll")
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    assert es["f"]["post_level"].startswith("verified"), es["f"]
    assert es["f"]["effective_level"] == "asserted", es["f"]
    assert "post_exact" not in es["f"], es["f"]
    assert "post_exact" not in es["g"], es["g"]
    assert es["loop"]["post_exact"] is True, es["loop"]


@needs_solver
def test_a2_strict_verified_core_render(tmp_path):
    """A2 (adversary F2, kills M7). The --strict-verified-core render applies
    the determinacy answer, in JSON and in the text summary line."""
    _copy(tmp_path, FIXTURES / "adv_core.llmll")
    proc = _run(tmp_path, "--json", "verify", "--trust-report", "--determinacy",
                "--strict-verified-core", "adv_core.llmll")
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    assert es["hflip-x"]["post_exact"] is True
    assert es["hflip-range"]["post_exact"] is False
    assert es["is-pos"]["post_exact"] is True
    txt = _run(tmp_path, "verify", "--trust-report", "--determinacy",
               "--strict-verified-core", "adv_core.llmll")
    assert txt.returncode == 0, txt.stdout + txt.stderr
    assert "determinacy: 2 of 3 verified posts exact" in txt.stdout


# A fake fixpoint for D9: it sleeps on the main .fq (it has constraints and
# no determinacy binder) and passes every other file to the real solver.
FAKE_MAIN_SLEEP = """#!/bin/bash
for a in "$@"; do
  if [ -f "$a" ] && grep -q '^constraint:' "$a" && ! grep -q 'result_det1' "$a"; then
    sleep 60; exit 0
  fi
done
exec "$REAL" "$@"
"""


@needs_solver
def test_d9_no_determinacy_run_after_main_resource_stop(tmp_path):
    """D9 (adversary attempt 2 F1, kills m23). The main run stops at the time
    limit over a warm sidecar: the determinacy file is not solved, so no entry
    is `post_exact: true` (fail-closed)."""
    work = tmp_path / "w"
    work.mkdir()
    _copy(work, FIXTURES / "det.llmll")
    warm = _run(work, "verify", "det.llmll")
    assert warm.returncode == 0, warm.stdout + warm.stderr
    real = shutil.which("liquid-fixpoint") or shutil.which("fixpoint")
    bindir = tmp_path / "bin"
    bindir.mkdir()
    for name in ("liquid-fixpoint", "fixpoint"):
        p = bindir / name
        p.write_text(FAKE_MAIN_SLEEP)
        p.chmod(p.stat().st_mode | stat.S_IEXEC)
    env = dict(os.environ, PATH=f"{bindir}{os.pathsep}{os.environ['PATH']}", REAL=real)
    proc = _run(work, "--json", "--time-limit", "3", "verify", "--trust-report", "--determinacy",
                "det.llmll", env=env)
    assert proc.returncode == 5, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    for n in DET_EXPECTED:
        assert es[n].get("post_exact") is not True, (n, es[n])


@needs_solver
def test_d10_non_int_bool_return_is_not_exact(tmp_path):
    """D10 (adversary attempt 2 F2, kills m19). A string and a pair return
    whose posts pin the result are verified and report `post_exact: false`:
    only an int or bool result gets a determinacy VC."""
    _copy(tmp_path, FIXTURES / "adv_sorts.llmll")
    proc = _run(tmp_path, "--json", "verify", "--trust-report", "--determinacy", "adv_sorts.llmll")
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    for n in ("sid", "pid"):
        assert es[n]["effective_level"].startswith("verified"), es[n]
        assert es[n]["post_exact"] is False, (n, es[n])


# Soundness adversary, attempt 3: end-to-end pins for the refused set, the
# collision set and an unattributed Unsafe answer.
@needs_solver
def test_a3_1_product_refused_determinacy_vc_is_not_exact(tmp_path):
    _copy(tmp_path, FIXTURES / "adv3_refused.llmll")
    proc = _run(tmp_path, "--json", "verify", "--trust-report", "--determinacy", "adv3_refused.llmll")
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    assert es["many"]["effective_level"].startswith("verified"), es["many"]
    assert es["many"]["post_exact"] is False, es["many"]
    assert es["ok1"]["post_exact"] is True, es["ok1"]


@needs_solver
def test_a3_2_name_collision_drops_the_vc(tmp_path):
    _copy(tmp_path, FIXTURES / "adv3_collide.llmll")
    proc = _run(tmp_path, "--json", "verify", "--trust-report", "--determinacy", "adv3_collide.llmll")
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    for n in ("c1", "c2"):
        assert es[n]["effective_level"].startswith("verified"), es[n]
        assert es[n]["post_exact"] is False, (n, es[n])
    assert es["c3"]["post_exact"] is True, es["c3"]


# Answers the main .fq with the real solver; answers the determinacy .fq with a
# well-formed Unsafe envelope over its true constraint count, ids by MODE.
FAKE_UNSAFE = """#!/bin/bash
for a in "$@"; do
  if [ -f "$a" ] && grep -q 'result_det1' "$a"; then
    n=$(grep -c '^constraint:' "$a")
    case "$MODE" in
      foreign) ids='[777]' ;;
      empty)   ids='[]' ;;
    esac
    echo "{\\"nonCutsSolution\\":[],\\"solution\\":[],\\"status\\":{\\"contents\\":[{\\"numBrkt\\":$n,\\"numChck\\":$n,\\"numCstr\\":$n,\\"numIter\\":$n,\\"numVald\\":0},$ids],\\"tag\\":\\"Unsafe\\"}}"
    exit 1
  fi
done
exec "$REAL" "$@"
"""


@needs_solver
@pytest.mark.parametrize("mode", ["foreign", "empty"])
def test_a3_3_unattributed_unsafe_is_not_exact(tmp_path, mode):
    real = shutil.which("liquid-fixpoint") or shutil.which("fixpoint")
    bindir = tmp_path / "bin"
    bindir.mkdir()
    for name in ("liquid-fixpoint", "fixpoint"):
        p = bindir / name
        p.write_text(FAKE_UNSAFE)
        p.chmod(p.stat().st_mode | stat.S_IEXEC)
    env = dict(os.environ, PATH=f"{bindir}{os.pathsep}{os.environ['PATH']}", MODE=mode, REAL=real)
    work = tmp_path / "w"
    work.mkdir()
    _copy(work, FIXTURES / "det.llmll")
    proc = _run(work, "--json", "verify", "--trust-report", "--determinacy", "det.llmll", env=env)
    assert proc.returncode == 0, proc.stdout + proc.stderr
    es = _entries(_json(proc))
    for n, want in DET_EXPECTED.items():
        if want is not None:
            assert es[n]["post_exact"] is False, (mode, n, es[n])
