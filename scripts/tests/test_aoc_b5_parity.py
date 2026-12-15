"""AoC B5: built-program parity of the container length lemmas.

The built half of the parity check (plan D3). Step 1 (hspec `B5-PARITY`)
checks every row of the lemma table (`LLMLL.ContainerLength`) against the
`llmll test` evaluator over a small exhaustive scope and pins one FNV-1a 64
fingerprint per row in `fixtures/aoc_b5/parity/fingerprints.tsv`. This file
builds ONE `:mode cli` program that computes the same observations with the
generated Haskell runtime (`CodegenHs.hs`), including the cached-array path
of `string-char-at` / `string-slice` (STR-INDEX-LINEAR-1: every index past 32),
and checks that each row hashes to the same fingerprint over the same number
of points. So builder = evaluator (hspec) and evaluator = built program (here).

Scope (D3): strings of length 0-3 over {'a', ' ', 'ß', U+1F600, U+DCFF}
(156, by length then alphabet position), passed as argv BYTES, so the lone
surrogate arrives as the raw byte 0xFF (the only end-to-end surrogate check);
lists of length 0-4 over [0, 1] (31); ints in [-3, 6] (int-to-string also
takes -10^20 and 10^20). One line per point, `<row>|<args>|<obs>`, first
argument outermost; strings and lists by index, ints in decimal; `<obs>` is
the result length, `S:<n>`/`E` for list-tail, `S`/`E` for list-head/list-nth.

The fingerprints are never edited to match the built program: a failing row
is a runtime disagreement and stops the batch (D16). On a mismatch the cell
prints the first line that differs from a Python transcription of the
runtime definitions; that is a diagnosis only, the verdict is the fingerprint.
"""

import glob
import itertools
import os
import shlex
import shutil
import signal
import subprocess
import sys
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("stack") is None,
    reason="set LLMLL_BIN to a built llmll and put stack on PATH (llmll build)",
)

HERE = Path(__file__).resolve().parent
TSV = HERE / "fixtures" / "aoc_b5" / "parity" / "fingerprints.tsv"
BUILD_TIMEOUT_S = 900
RUN_TIMEOUT_S = 300

ALPHABET = ["a", " ", "\u00df", "\U0001F600", "\udcff"]
STRINGS = ["".join(t) for k in range(4) for t in itertools.product(ALPHABET, repeat=k)]
LISTS = [list(t) for k in range(5) for t in itertools.product([0, 1], repeat=k)]
INTS = list(range(-3, 7))
BIGINTS = INTS + [-(10 ** 20), 10 ** 20]
PREFIX = 35

# Points per row (plan D3, pinned).
PINS = {
    "list-empty": 1, "list-prepend": 310, "list-append": 310, "list-reverse": 31,
    "list-sort": 31, "list-sort-by": 31, "list-map": 31, "list-filter": 31,
    "range": 100, "list-tail": 31, "list-head": 31, "list-nth": 310,
    "string-concat": 24336, "int-to-string": 12, "string-slice": 15600,
    "string-char-at": 1560, "string-lower": 156, "string-upper": 156,
    "string-trim": 156, "slice-cached": 15600, "char-at-cached": 1560,
}
ROWS = list(PINS)

# --------------------------------------------------------------------------
# The program
# --------------------------------------------------------------------------

SIG = "[ss: list[string] ls: list[list[int]] bi: list[int] acc: list[string]] -> list[string]"
STR_IX = "(range 0 (list-length ss))"
LST_IX = "(range 0 (list-length ls))"
BIG_IX = "(range 0 (list-length bi))"
INT_RANGE = "(range -3 7)"
AAA = '"' + "a" * PREFIX + '"'


def _its(v):
    return f"(int-to-string {v})"


def _args(*vs):
    if not vs:
        return '""'
    if len(vs) == 1:
        return _its(vs[0])
    parts = []
    for k, v in enumerate(vs):
        if k:
            parts.append('","')
        parts.append(_its(v))
    return "(string-concat-many [" + " ".join(parts) + "])"


def _fold(loops, body, acc="acc", depth=1):
    """Nested list-folds, first loop outermost; the innermost prepends one line."""
    if not loops:
        return f"(list-prepend {body} {acc})"
    var, src = loops[0]
    a = f"a{depth}"
    inner = _fold(loops[1:], body, a, depth + 1)
    return f"(list-fold {src} {acc}\n    (fn [{a}: list[string] {var}: int] {inner}))"


def _len(e):
    return _its(f"(list-length {e})")


def _slen(e):
    return _its(f"(string-length {e})")


L_I = "(atl ls i)"
S_I = "(at ss i)"
S_J = "(at ss j)"

# row -> (loops, args vars, obs expression)
ROW_SPECS = {
    "list-empty": ([], (), _len("(list-empty)")),
    "list-prepend": ([("x", INT_RANGE), ("i", LST_IX)], ("x", "i"), _len(f"(list-prepend x {L_I})")),
    "list-append": ([("i", LST_IX), ("x", INT_RANGE)], ("i", "x"), _len(f"(list-append {L_I} x)")),
    "list-reverse": ([("i", LST_IX)], ("i",), _len(f"(list-reverse {L_I})")),
    "list-sort": ([("i", LST_IX)], ("i",), _len(f"(list-sort {L_I})")),
    "list-sort-by": ([("i", LST_IX)], ("i",), _len(f"(list-sort-by {L_I} (fn [x: int] (- 0 x)))")),
    "list-map": ([("i", LST_IX)], ("i",), _len(f"(list-map {L_I} (fn [x: int] (+ x 1)))")),
    "list-filter": ([("i", LST_IX)], ("i",), _len(f"(list-filter {L_I} (fn [x: int] (> x 0)))")),
    "range": ([("x", INT_RANGE), ("y", INT_RANGE)], ("x", "y"), _len("(range x y)")),
    "list-tail": ([("i", LST_IX)], ("i",),
                  f"(match (list-tail {L_I}) ((Success t) (string-concat \"S:\" {_len('t')})) ((Error e) \"E\"))"),
    "list-head": ([("i", LST_IX)], ("i",),
                  f"(match (list-head {L_I}) ((Success v) \"S\") ((Error e) \"E\"))"),
    "list-nth": ([("i", LST_IX), ("x", INT_RANGE)], ("i", "x"),
                 f"(match (list-nth {L_I} x) ((Success v) \"S\") ((Error e) \"E\"))"),
    "string-concat": ([("i", STR_IX), ("j", STR_IX)], ("i", "j"), _slen(f"(string-concat {S_I} {S_J})")),
    "int-to-string": ([("k", BIG_IX)], ("(ati bi k)",), _slen("(int-to-string (ati bi k))")),
    "string-slice": ([("i", STR_IX), ("x", INT_RANGE), ("y", INT_RANGE)], ("i", "x", "y"),
                     _slen(f"(string-slice {S_I} x y)")),
    "string-char-at": ([("i", STR_IX), ("x", INT_RANGE)], ("i", "x"), _slen(f"(string-char-at {S_I} x)")),
    "string-lower": ([("i", STR_IX)], ("i",), _slen(f"(string-lower {S_I})")),
    "string-upper": ([("i", STR_IX)], ("i",), _slen(f"(string-upper {S_I})")),
    "string-trim": ([("i", STR_IX)], ("i",), _slen(f"(string-trim {S_I})")),
    # Cached rows: each scope string gets 35 'a' in front and every index +35,
    # so every index lies in [32, 41] (the cached path); args print unshifted.
    "slice-cached": ([("i", STR_IX), ("x", INT_RANGE), ("y", INT_RANGE)], ("i", "x", "y"),
                     _slen(f"(string-slice (string-concat {AAA} {S_I}) (+ x {PREFIX}) (+ y {PREFIX}))")),
    "char-at-cached": ([("i", STR_IX), ("x", INT_RANGE)], ("i", "x"),
                       _slen(f"(string-char-at (string-concat {AAA} {S_I}) (+ x {PREFIX}))")),
}


def _prepend_chain(items):
    out = "(list-empty)"
    for it in reversed(items):
        out = f"(list-prepend {it} {out})"
    return out


def _lit_int(n):
    if n == 10 ** 20:
        return "(* 10000000000 10000000000)"
    if n == -(10 ** 20):
        return "(- 0 (* 10000000000 10000000000))"
    return str(n)


def _program():
    lists = _prepend_chain([_prepend_chain([str(v) for v in l]) for l in LISTS])
    bigints = _prepend_chain([_lit_int(n) for n in BIGINTS])
    rows = []
    for k, name in enumerate(ROWS):
        loops, argv, obs = ROW_SPECS[name]
        body = f'(ln "{name}" {_args(*argv)} {obs})'
        rows.append(f"(def-shell row-{k} {SIG}\n  {_fold(loops, body)})\n")
    head = '(list-prepend (string-concat-many ["argv " (int-to-string (list-length ss)) "\\n"]) (list-empty))'
    for i in (3, 4, 5):
        head = f'(list-prepend (ln "argvlen" "{i}" {_slen(f"(at ss {i})")}) {head})'
    chain = head
    for k in range(len(ROWS)):
        chain = f"(row-{k} ss (lists 0) (bigints 0) {chain})"
    return f"""(import wasi.io   (capability stdout :deterministic false))
(import wasi.proc (capability args :deterministic false))

(def-shell at [ss: list[string] i: int] -> string (unwrap-or (list-nth ss i) ""))
(def-shell atl [ls: list[list[int]] i: int] -> list[int] (unwrap-or (list-nth ls i) (list-empty)))
(def-shell ati [xs: list[int] i: int] -> int (unwrap-or (list-nth xs i) 0))
(def-shell ln [row: string args: string obs: string] -> string
  (string-concat-many [row "|" args "|" obs "\\n"]))
(def-shell lists [u: int] -> list[list[int]]
  {lists})
(def-shell bigints [u: int] -> list[int]
  {bigints})

{"".join(rows)}
(def-shell all-lines [ss: list[string]] -> string
  (string-concat-many (list-reverse
    {chain})))

(def-shell step [s: int r: Response] -> (int, Command)
  (match r
    ((RList xs) (pair 1 (wasi.io.stdout (all-lines xs))))
    (_ (pair 2 (wasi.io.stdout "")))))
(def-shell done? [s: int] -> bool (>= s 2))
(def-main :mode cli :init (pair 0 wasi.proc.args) :step step :done? done?)
"""


# --------------------------------------------------------------------------
# Diagnosis only: a Python transcription of the runtime definitions
# --------------------------------------------------------------------------

def _clamp_slice(n, a, e):
    lo, hi = min(n, max(0, a)), min(n, max(0, e))
    return max(0, hi - lo)


def _reference(row):
    """The row's expected observation lines (diagnosis only)."""
    out = []
    sl = range(len(LISTS))
    ss = range(len(STRINGS))

    def add(args, obs):
        out.append(f"{row}|{','.join(str(a) for a in args)}|{obs}")

    if row == "list-empty":
        add([], 0)
    elif row == "list-prepend":
        for x in INTS:
            for i in sl:
                add([x, i], len(LISTS[i]) + 1)
    elif row == "list-append":
        for i in sl:
            for x in INTS:
                add([i, x], len(LISTS[i]) + 1)
    elif row in ("list-reverse", "list-sort", "list-sort-by", "list-map"):
        for i in sl:
            add([i], len(LISTS[i]))
    elif row == "list-filter":
        for i in sl:
            add([i], sum(1 for v in LISTS[i] if v > 0))
    elif row == "range":
        for a in INTS:
            for b in INTS:
                add([a, b], max(0, b - a))
    elif row == "list-tail":
        for i in sl:
            add([i], f"S:{len(LISTS[i]) - 1}" if LISTS[i] else "E")
    elif row == "list-head":
        for i in sl:
            add([i], "S" if LISTS[i] else "E")
    elif row == "list-nth":
        for i in sl:
            for x in INTS:
                add([i, x], "S" if 0 <= x < len(LISTS[i]) else "E")
    elif row == "string-concat":
        for i in ss:
            for j in ss:
                add([i, j], len(STRINGS[i]) + len(STRINGS[j]))
    elif row == "int-to-string":
        for n in BIGINTS:
            add([n], len(str(n)))
    elif row in ("string-slice", "slice-cached"):
        p = PREFIX if row == "slice-cached" else 0
        for i in ss:
            for a in INTS:
                for e in INTS:
                    add([i, a, e], _clamp_slice(len(STRINGS[i]) + p, a + p, e + p))
    elif row in ("string-char-at", "char-at-cached"):
        p = PREFIX if row == "char-at-cached" else 0
        for i in ss:
            for x in INTS:
                add([i, x], 1 if 0 <= x + p < len(STRINGS[i]) + p else 0)
    elif row in ("string-lower", "string-upper"):
        for i in ss:
            add([i], len(STRINGS[i]))
    elif row == "string-trim":
        for i in ss:
            add([i], len(STRINGS[i].strip(" \t\n\r")))
    return out


# --------------------------------------------------------------------------
# Build and run once
# --------------------------------------------------------------------------

def _kill_tree(pid):
    """SIGKILL a process and every descendant (llmll's stack, ghc)."""
    rows = subprocess.run(["ps", "-axo", "pid=,ppid="], capture_output=True, text=True).stdout.split("\n")
    kids = {}
    for row in rows:
        parts = row.split()
        if len(parts) == 2:
            kids.setdefault(int(parts[1]), []).append(int(parts[0]))
    todo, seen = [pid], []
    while todo:
        p = todo.pop()
        seen.append(p)
        todo.extend(kids.get(p, []))
    for p in seen:
        try:
            os.kill(p, signal.SIGKILL)
        except ProcessLookupError:
            pass


def _run(cmd, cwd=None, timeout=120, env=None):
    proc = subprocess.Popen(cmd, cwd=None if cwd is None else str(cwd), env=env,
                            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        out, err = proc.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        _kill_tree(proc.pid)
        proc.communicate()
        raise
    return subprocess.CompletedProcess(cmd, proc.returncode,
                                       out.decode("utf-8", errors="replace"),
                                       err.decode("utf-8", errors="replace"))


def _fnv(lines):
    h = 0xcbf29ce484222325
    for b in "".join(ln + "\n" for ln in lines).encode("utf-8"):
        h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return f"{h:016x}"


def _tsv():
    rows = {}
    for line in TSV.read_text(encoding="utf-8").splitlines():
        r, n, h = line.split("\t")
        rows[r] = (int(n), h)
    return rows


@pytest.fixture(scope="module")
def built(tmp_path_factory):
    """Write, build and run the parity program once; return its output lines."""
    work = tmp_path_factory.mktemp("b5_parity")
    (work / "p.llmll").write_text(_program(), encoding="utf-8")
    b = _run([*shlex.split(os.environ["LLMLL_BIN"]), "build", "p.llmll", "-o", str(work / "out")],
             cwd=work, timeout=BUILD_TIMEOUT_S)
    assert b.returncode == 0, b.stdout[-3000:] + b.stderr[-3000:]
    exes = glob.glob(str(work / "out" / ".stack-work" / "install" / "*" / "*" / "*" / "bin" / "*"))
    assert len(exes) == 1, exes
    env = dict(os.environ)
    env["LC_ALL"] = "en_US.UTF-8" if sys.platform == "darwin" else "C.UTF-8"
    argv = [s.encode("utf-8", "surrogateescape") for s in STRINGS]
    assert argv[5] == b"\xff"
    r = _run([exes[0], *argv], cwd=work, timeout=RUN_TIMEOUT_S, env=env)
    assert r.returncode == 0, r.stdout[-2000:] + r.stderr[-2000:]
    return r.stdout.split("\n")


@pytest.mark.parametrize("row", ROWS)
def test_row(built, row):
    lines = [ln for ln in built if ln.startswith(row + "|")]
    pts, hexd = _tsv()[row]
    got = (len(lines), _fnv(lines))
    if got != (pts, hexd) or len(lines) != PINS[row]:
        ref = _reference(row)
        diff = next(((k, a, b) for k, (a, b) in enumerate(zip(lines, ref)) if a != b), None)
        pytest.fail(f"{row}: built program gave {got}, fingerprints.tsv has {(pts, hexd)}, pin {PINS[row]}; "
                    f"first line differing from the Python transcription: {diff}")
    assert len(lines) == pts == PINS[row]
    assert _fnv(lines) == hexd


def test_argv_sanity(built):
    """Edge case 4 on the built side: 'ß', U+1F600 and the 0xFF byte (the lone
    surrogate) each arrive as one character."""
    assert built[0] == "argv 156"
    for i in (3, 4, 5):
        assert f"argvlen|{i}|1" in built


def test_llmll_test_fixed(tmp_path):
    """Check "u" is edge case 4 on the evaluator: string-upper keeps 'ß' one
    character. s1-s3: string-slice clamps a transposed, negative and long range."""
    src = """(check "u" (for-all [z: int] (= (string-length (string-upper "straße")) 6)))
(check "s1" (for-all [z: int] (= (string-length (string-slice "abcd" 5 2)) 0)))
(check "s2" (for-all [z: int] (= (string-length (string-slice "abcd" -3 1)) 1)))
(check "s3" (for-all [z: int] (= (string-length (string-slice "abcd" 0 1000)) 4)))
"""
    (tmp_path / "fixed.llmll").write_text(src, encoding="utf-8")
    r = _run([*shlex.split(os.environ["LLMLL_BIN"]), "test", "fixed.llmll"], cwd=tmp_path, timeout=600)
    out = r.stdout + r.stderr
    assert r.returncode == 0, out[-3000:]
    assert "✅ Passed:  4" in out, out[-3000:]


# Step-2 adversary cell (operator amendment 2: the 24th cell; it uses
# PREFIX, INTS, ROW_SPECS, HERE from the module). Kills adversary
# finding F1: PREFIX (or the runtime threshold) can move so that the
# slice-cached / char-at-cached rows no longer reach the STR-INDEX-LINEAR-1
# cached branch, and every fingerprint still matches (lengths are unchanged).
import re


def test_cachedpath_prefix_reaches_cached_branch():
    """Every index the two cached rows pass lies at or past the runtime's
    cache threshold, read from the generated runtime's source, not assumed."""
    src = (HERE.parent.parent / "compiler" / "src" / "LLMLL" / "CodegenHs.hs").read_text(encoding="utf-8")
    ca = re.findall(r"\|\s*i < (\d+)\s*= case drop", src)
    sl = re.findall(r"\|\s*max 0 from < (\d+) =", src)
    assert len(ca) == 1 and len(sl) == 1, (ca, sl)
    threshold = max(int(ca[0]), int(sl[0]))
    assert PREFIX + min(INTS) >= threshold, (PREFIX, min(INTS), threshold)
    for row in ("slice-cached", "char-at-cached"):
        obs = ROW_SPECS[row][2]
        assert f"(+ x {PREFIX})" in obs, (row, obs)
        assert f'"{"a" * PREFIX}"' in obs, (row, obs)
