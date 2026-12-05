"""Soundness-adversary cells for AoC batch 3 (v0.44.2).

Mutation killers (MK*) pass on the branch tip and fail on the named mutant.
Finding reproductions (F*) are xfail(strict=True): they FAIL today (the
finding), and start XPASS-failing once the finding is fixed.
"""
import os, shutil, subprocess, json
from pathlib import Path
import pytest

LLMLL = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")
DASH = "—"


def _w(tmp, name, text):
    p = tmp / name
    p.write_text(text)
    return p


def _run(tmp, *args, env=None):
    return subprocess.run([LLMLL, *args], cwd=tmp, capture_output=True, text=True, env=env)


MAIN_TAIL = ('(def-shell fin [s: int] -> bool (post true) (>= s 1))\n'
             '(def-main :mode cli :init (pair 0 (wasi.io.stdout (int-to-string {e}))) '
             ':step (fn [s: int r: Response] (pair (+ s 1) (wasi.io.stdout "|"))) :done? fin)\n')


# MK1 kills MU4 (ctor exclusion dropped), MU5 (type-name exclusion dropped),
# MU6 (interface exclusion dropped): g4_kinds names the type and its only
# constructor 'Box' alike, so dropping either exclusion alone is masked there.
@pytest.mark.skipif(shutil.which("stack") is None, reason="needs stack")
def test_mk1_type_ctor_interface_names_differ_and_build(tmp_path):
    _w(tmp_path, "mu56.llmll",
       '(import wasi.io (capability stdout))\n'
       '(type Shape (| Circle int))\n'
       '(def-interface Sizer [size-of (fn [s: Shape] -> int)])\n'
       '(def-shell area [S: Shape] -> int (match S ((Circle r) (* r r))))\n'
       + MAIN_TAIL.format(e="(area (Circle 3))").replace("(post true) ", ""))
    p = _run(tmp_path, "build", "mu56.llmll", "-o", str(tmp_path / "out"))
    assert p.returncode == 0, p.stdout + p.stderr
    lib = (tmp_path / "out" / "src" / "Lib.hs").read_text()
    assert "data Shape" in lib and "Circle" in lib and "v_S" in lib


# MK2 kills MU1 (operator JSON pre dropped), MU2 (operator text pre dropped),
# MU3 (bytes-tabulate pre dropped).
def test_mk2_operator_and_tabulate_pres_are_printed(tmp_path):
    t = _run(tmp_path, "spec")
    lines = t.stdout.splitlines()
    for name, pre in [("/", "(/ a d) needs (>= d 1)"), ("mod", "(mod a d) needs (>= d 1)")]:
        i = next(k for k, l in enumerate(lines) if l.startswith(name + " ") and ":" in l)
        assert lines[i + 1] == " " * 24 + "pre: " + pre, lines[i:i + 2]
    i = next(k for k, l in enumerate(lines) if l.startswith("bytes-tabulate "))
    assert lines[i + 1].startswith(" " * 24 + "pre: (bytes-tabulate n gen"), lines[i:i + 2]
    j = json.loads(_run(tmp_path, "spec", "--json").stdout)
    ops = {o["op"]: o for o in j["operators"]}
    assert ops["/"]["pre"] == "(/ a d) needs (>= d 1)"
    assert "pre" not in ops["+"]


# MK3 kills MU7 (the unchecked clause dropped from the nothing-proved branch).
def test_mk3_nothing_proved_headline_names_the_unchecked_call(tmp_path):
    _w(tmp_path, "mu7.llmll",
       "(def-shell need [n: int] -> int (pre (>= n 0)) n)\n"
       "(def-shell k [] -> int (need (- 0 7)))\n")
    p = _run(tmp_path, "verify", "mu7.llmll")
    assert p.returncode == 0, p.stdout
    assert (f"⚠️  mu7.llmll {DASH} SAFE (liquid-fixpoint), nothing proved: no function "
            "carries a postcondition; 1 call-pre unchecked: k -> need") in p.stdout, p.stdout


# MK4 kills MU10 (hole cause collapsed into no-post) and MU8 (call-pre suffix
# rendered for a cause other than no-post).
def test_mk4_hole_cause_in_the_new_branch(tmp_path):
    _w(tmp_path, "mu8.llmll",
       "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
       "(def-shell h [s: string] -> int (+ (need (- 0 1)) ?todo))\n")
    p = _run(tmp_path, "verify", "--strict-verified-core", "mu8.llmll")
    assert p.returncode == 1, p.stdout
    assert ("ERROR: --strict-verified-core: 1 function(s) fell back from body-faithful "
            "verification: h (unfilled-hole)\n") in p.stdout, p.stdout


# F1: legacy-grammar letrec program, strict gate exits 0 with nothing body-faithful.
@pytest.mark.xfail(strict=True, reason="F1: strict-verified-core passes letrec functions (no body VC)")
def test_f1_strict_core_fails_letrec_program(tmp_path):
    _w(tmp_path, "l3.llmll",
       "(letrec need [n: int] (pre (>= n 0)) (post (>= result 0)) :decreases n (if (<= n 0) 0 (+ 1 (need (- n 1)))))\n"
       "(letrec lr [n: int] (pre (>= n 0)) :decreases n (if (<= n 0) (need (- 0 1)) (lr (- n 1))))\n")
    p = _run(tmp_path, "--grammar", "legacy", "verify", "--strict-verified-core", "l3.llmll")
    assert p.returncode != 0, p.stdout


# F2: an imported no-post callee whose body breaks a callee pre; the entry passes strict.
@pytest.mark.xfail(strict=True, reason="F2: imported no-post fallback callee not checked by the entry's strict gate")
def test_f2_strict_core_fails_on_imported_fallback_callee(tmp_path):
    _w(tmp_path, "lib.llmll",
       "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
       "(def-shell wrapi [n: int] -> int (need (- 0 (+ 1 n))))\n")
    _w(tmp_path, "x4i.llmll",
       "(import lib)\n(def-shell top [n: int] -> int (post true) (+ n (lib.wrapi 3)))\n")
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "--strict-verified-core", "x4i.llmll")
    assert p.returncode != 0, p.stdout


# F3: def-main :init calls a pre-carrying function with a violating argument.
@pytest.mark.xfail(strict=True, reason="F3: def-main call-pres are neither gated nor counted in the headline")
def test_f3_def_main_unchecked_call_pre(tmp_path):
    _w(tmp_path, "a2b.llmll",
       "(import wasi.io (capability stdout))\n"
       "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
       + MAIN_TAIL.format(e="(need (- 0 5))"))
    p = _run(tmp_path, "verify", "--strict-verified-core", "a2b.llmll")
    assert p.returncode != 0 and "✅" not in p.stdout, p.stdout


# F4: a no-post function's self-call breaks its own pre; default headline is the check mark.
@pytest.mark.xfail(strict=True, reason="F4: uncheckedCallPres drops self-calls, so the headline is a check mark")
def test_f4_self_call_pre_is_not_a_check_mark(tmp_path):
    _w(tmp_path, "a1.llmll",
       "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"
       "(def-shell rec [s: string] -> int (pre (> (string-length s) 0)) "
       "(if (= (string-length s) 1) 1 (rec \"\")))\n")
    p = _run(tmp_path, "verify", "a1.llmll")
    assert "✅" not in p.stdout, p.stdout
