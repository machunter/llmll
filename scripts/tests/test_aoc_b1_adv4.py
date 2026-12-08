"""AoC B1 branch adversary (step 4): pin the sites of the one unchecked-call list
that no existing cell reaches.

Each cell kills one or more surviving mutants of the B1 branch
(a3b1eb69..a3c8de44); see the adversary report for the mutant list:

- B1ADV4-M1/M2: `CallGraph.defMainRefs` drops the `:on-done` / `:status` slot.
- B1ADV4-M3: `ProgramGraph.importUncheckedCallPres` drops `defMainRefs` from its
  reachability roots, so an import reached only from `def-main` is not walked
  (false check mark, strict gate passes).
- B1ADV4-M4/M8: `CallGraph.unprovedEdgesIn` keys its map without the module
  prefix, or resolves with prefix "", so a body-faithful imported function's
  lambda edge is lost (false check mark).
- B1ADV4-M5: the text `call-pre unchecked:` detail line reads the entry list
  only (`uncheckedCallPres`) instead of `allUncheckedCallPres`.
- B1ADV4-P4: `importUncheckedCallPres` drops its `callee has a pre` filter, so a
  call into a pre-less imported helper is listed (check mark lost).

Not pinned in version-gate.yml (step 4 does not authorise a pin change).
"""
import json
import os
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN")
pytestmark = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")

STRICT = "ERROR: --strict-verified-core: "
NEED = "(def need [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n"


def _w(tmp, name, text):
    (tmp / name).write_text(text)


def _run(tmp, *args):
    return subprocess.run([LLMLL, *args], cwd=tmp, capture_output=True, text=True)


def _headline(p):
    return next(l for l in p.stdout.splitlines() if "SAFE (liquid-fixpoint)" in l)


def _json(tmp, name):
    p = _run(tmp, "--json", "verify", name)
    assert p.returncode == 0, p.stdout + p.stderr
    return json.loads(p.stdout)


# :on-done and :status name functions that carry a pre.
MAIN_SLOTS = (
    "(import wasi.io (capability stdout))\n"
    "(def-shell ini [] -> (int, Command) (pair 0 (wasi.io.stdout \"x\")))\n"
    "(def-shell st [s: int input: string r: Response] -> (int, Command) "
    "(pair (+ s 1) (wasi.io.stdout \"|\")))\n"
    "(def-shell fin [s: int] -> bool (post true) (>= s 1))\n"
    "(def-shell od [s: int] -> Command (pre (>= s 5)) (wasi.io.stdout \"done\"))\n"
    "(def stat [s: int] -> int (pre (>= s 5)) (post (and (>= result 0) (<= result 255))) 0)\n"
    "(def-main :mode console :init (ini) :step st :done? fin :on-done od :status stat)\n")


def test_b1adv4_main_on_done_and_status_slots(tmp_path):
    _w(tmp_path, "m.llmll", MAIN_SLOTS)
    p = _run(tmp_path, "verify", "m.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert not h.startswith("✅"), h
    assert h.endswith("2 call-pre unchecked: def-main -> od, def-main -> stat"), h
    d = _json(tmp_path, "m.llmll")
    assert d["all_proved"] is False, d
    assert d["call_pre_unchecked"] == [{"caller": "def-main", "callee": "od"},
                                       {"caller": "def-main", "callee": "stat"}], d
    s = _run(tmp_path, "verify", "--strict-verified-core", "m.llmll")
    assert s.returncode == 1, s.stdout + s.stderr
    assert (STRICT + "2 call(s) are not checked against the callee's pre: "
            "def-main -> od, def-main -> stat") in s.stdout, s.stdout


def test_b1adv4_import_reached_only_from_def_main(tmp_path):
    # lib.wrapi is reached from def-main :init only; no entry function calls it.
    _w(tmp_path, "lib.llmll", NEED + "(def-shell wrapi [n: int] -> int (need (- 0 (+ 1 n))))\n")
    _w(tmp_path, "x.llmll",
       "(import wasi.io (capability stdout))\n(import lib)\n"
       "(def-shell fin [s: int] -> bool (post true) (>= s 1))\n"
       "(def-main :mode cli :init (pair 0 (wasi.io.stdout (int-to-string (lib.wrapi 3)))) "
       ":step (fn [s: int r: Response] (pair (+ s 1) (wasi.io.stdout \"|\"))) :done? fin)\n")
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "x.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert not h.startswith("✅"), h
    assert "1 call-pre unchecked: lib.wrapi -> lib.need" in h, h
    d = _json(tmp_path, "x.llmll")
    assert d["all_proved"] is False, d
    assert d["call_pre_unchecked"] == [{"caller": "lib.wrapi", "callee": "lib.need"}], d
    s = _run(tmp_path, "verify", "--strict-verified-core", "x.llmll")
    assert s.returncode == 1, s.stdout + s.stderr
    assert (STRICT + "1 call(s) are not checked against the callee's pre: "
            "lib.wrapi -> lib.need") in s.stdout, s.stdout


LAMBDA_LIB = (
    "(def-shell pos-le [x: int y: int] -> bool (pre (> x 0)) (post true) (<= x y))\n"
    "(def-shell min2-by [le: (fn [int int] -> bool) a: int b: int] -> int "
    "(post (or (= result a) (= result b))) (if (le a b) a b))\n"
    "(def-shell user [a: int b: int] -> int (post (or (= result a) (= result b))) "
    "(min2-by (fn [x: int y: int] (pos-le x y)) a b))\n")


def test_b1adv4_import_body_faithful_lambda_edge(tmp_path):
    # lib.user is body-faithful and verified, so only its lambda/value edges
    # count; its lambda calls lib.pos-le, whose pre nothing checks.
    _w(tmp_path, "lib.llmll", LAMBDA_LIB)
    _w(tmp_path, "x.llmll", "(import lib)\n(def-shell top [n: int] -> int (post true) (+ n (lib.user 3 4)))\n")
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "x.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    h = _headline(p)
    assert not h.startswith("✅"), h
    assert h.endswith("1 call-pre unchecked: lib.user -> lib.pos-le"), h
    d = _json(tmp_path, "x.llmll")
    assert d["all_proved"] is False, d
    assert d["call_pre_unchecked"] == [{"caller": "lib.user", "callee": "lib.pos-le"}], d
    s = _run(tmp_path, "verify", "--strict-verified-core", "x.llmll")
    assert s.returncode == 1, s.stdout + s.stderr
    assert "lib.user -> lib.pos-le" in s.stdout, s.stdout


def test_b1adv4_import_lambda_edge_into_opened_module(tmp_path):
    # The same class one hop further: lib opens m2 and calls m2's pre-carrying
    # function by its bare name inside a lambda of a body-faithful function.
    _w(tmp_path, "m2.llmll", "(def need2 [n: int] -> int (pre (>= n 0)) (post (>= result 0)) n)\n")
    _w(tmp_path, "lib.llmll",
       "(import m2)\n(open m2)\n"
       "(def-shell app [f: (fn [int] -> int) n: int] -> int (post true) (f n))\n"
       "(def-shell w [n: int] -> int (post true) (app (fn [k: int] (need2 k)) n))\n")
    _w(tmp_path, "x.llmll", "(import lib)\n(def-shell top [n: int] -> int (post true) (+ n (lib.w 3)))\n")
    assert _run(tmp_path, "verify", "m2.llmll").returncode == 0
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    d = _json(tmp_path, "x.llmll")
    assert d["all_proved"] is False, d
    assert d["call_pre_unchecked"] == [{"caller": "lib.w", "callee": "m2.need2"}], d


def test_b1adv4_detail_line_names_import_edges(tmp_path):
    # The text detail line lists the same edges as the headline, imports included.
    _w(tmp_path, "lib.llmll", NEED + "(def-shell wrapi [n: int] -> int (need (- 0 (+ 1 n))))\n")
    _w(tmp_path, "x.llmll", "(import lib)\n(def-shell top [n: int] -> int (post true) (+ n (lib.wrapi 3)))\n")
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "x.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    assert "   call-pre unchecked: lib.wrapi -> lib.need" in p.stdout.splitlines(), p.stdout


def test_b1adv4_import_edge_needs_callee_pre(tmp_path):
    # A no-post import calling a pre-LESS helper has nothing unchecked: the
    # importer keeps the check mark and the JSON list is empty.
    _w(tmp_path, "lib.llmll",
       "(def helper [n: int] -> int (post (>= result n)) n)\n"
       "(def-shell wrapi [n: int] -> int (+ 1 (helper n)))\n")
    _w(tmp_path, "x.llmll", "(import lib)\n(def-shell top [n: int] -> int (post true) (+ n (lib.wrapi 3)))\n")
    assert _run(tmp_path, "verify", "lib.llmll").returncode == 0
    p = _run(tmp_path, "verify", "x.llmll")
    assert p.returncode == 0, p.stdout + p.stderr
    assert _headline(p).startswith("✅"), p.stdout
    d = _json(tmp_path, "x.llmll")
    assert d["all_proved"] is True, d
    assert d["call_pre_unchecked"] == [], d
