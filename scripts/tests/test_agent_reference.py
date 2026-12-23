"""Every example of docs/agent-reference.md does what the comment above it says.

`<!-- example: FILE KIND [DETAIL] -->` stands above a code block. All blocks are
written to one directory, so an example can import an earlier one. The
size cells keep the page short enough to load whole.
"""
import json
import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
PAGE = ROOT / "docs" / "agent-reference.md"
LLMLL = os.environ.get("LLMLL_BIN")
TEXT = PAGE.read_text(encoding="utf-8")
BLOCK = re.compile(r"<!-- example: (\S+) (\S+)(?: ([^\n]*?))? -->\n```\w+\n(.*?)```", re.S)
EXAMPLES = [(m[1], m[2], m[3] or "", m[4]) for m in BLOCK.finditer(TEXT)]
KINDS = {"verified", "refuted", "falls-back", "runs", "patches"}

needs_llmll = pytest.mark.skipif(not LLMLL, reason="LLMLL_BIN not set")


def llmll(cwd, *args):
    p = subprocess.run([LLMLL, *args], cwd=cwd, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=600)
    return p.returncode, p.stdout + p.stderr


@pytest.fixture
def work(tmp_path):
    for name, _, _, body in EXAMPLES:
        (tmp_path / name).write_text(body, encoding="utf-8")
    return tmp_path


def of(kind):
    return [pytest.param(n, d, id=n) for n, k, d, _ in EXAMPLES if k == kind]


def test_every_lisp_and_json_block_is_an_example():
    assert len(re.findall(r"^```(?:lisp|json)$", TEXT, re.M)) == len(EXAMPLES)
    assert {k for _, k, _, _ in EXAMPLES} == KINDS
    assert len({n for n, _, _, _ in EXAMPLES}) == len(EXAMPLES)


@needs_llmll
def test_page_and_spec_stay_small(tmp_path):
    """10,000 tokens together, at the assessment's estimate of 3.5 bytes a token."""
    _, spec = llmll(tmp_path, "spec")
    assert len(TEXT.encode()) + len(spec.encode()) <= 35_000


@needs_llmll
@pytest.mark.parametrize("name,_", of("verified"))
def test_verified(work, name, _):
    code, out = llmll(work, "verify", name, "--strict-verified-core")
    assert code == 0 and "✅" in out, out
    assert "warning" not in llmll(work, "check", name)[1]


@needs_llmll
@pytest.mark.parametrize("name,text", of("refuted"))
def test_refuted(work, name, text):
    code, out = llmll(work, "verify", name)
    assert code == 1 and "REFUTED" in out and text in out, out


@needs_llmll
@pytest.mark.parametrize("name,construct", of("falls-back"))
def test_falls_back(work, name, construct):
    code, out = llmll(work, "verify", name)
    assert code == 0 and "assumed" in out and construct in out, out
    assert llmll(work, "verify", name, "--strict-verified-core")[0] == 1


@needs_llmll
@pytest.mark.skipif(shutil.which("stack") is None, reason="needs stack")
@pytest.mark.parametrize("name,spec", of("runs"))
def test_runs(work, name, spec):
    arg, want = spec.split(" => ")
    code, out = llmll(work, "test", name)
    assert code == 0, out
    code, out = llmll(work, "run", name, arg)
    assert code == 0 and out.strip().split("\n")[-1] == want, out


@needs_llmll
@pytest.mark.parametrize("name,fn", of("patches"))
def test_patch_fills_the_hole(tmp_path, name, fn):
    body = next(b for n, _, _, b in EXAMPLES if n == name)
    head = next(b for n, _, _, b in EXAMPLES if n == fn + ".llmll")
    (tmp_path / "hole.llmll").write_text(head[:head.index("(if")] + "?body)\n", encoding="utf-8")
    assert llmll(tmp_path, "build", "hole.llmll", "--emit", "-o", "out")[0] == 0
    ast = "out/hole.ast.json"
    code, holes = llmll(tmp_path, "holes", ast, "--json")
    assert code == 0 and "/statements/0/body" in holes, holes
    code, brief = llmll(tmp_path, "checkout", ast, "/statements/0/body", "--json")
    assert code == 0, brief
    request = json.loads(body)
    request["token"] = json.loads(brief)["token"]
    (tmp_path / "p.json").write_text(json.dumps(request), encoding="utf-8")
    code, out = llmll(tmp_path, "patch", ast, "p.json", "--require-proof")
    assert code == 0 and "PatchSuccess" in out, out


COMMANDS = """(module io
(import wasi.io (capability stdin :deterministic false))
(import wasi.io (capability stderr :deterministic false))
(import wasi.fs (capability read "." :deterministic false))
(import wasi.fs (capability write "." :deterministic false))
(def-shell a [p: string] -> Command (wasi.fs.read-bytes p))
(def-shell b [p: string] -> Command (wasi.fs.read p))
(def-shell c [p: string t: string] -> Command (wasi.fs.write p t))
(def-shell d [p: string t: bytes] -> Command (wasi.fs.write-bytes p t))
(def-shell e [p: string] -> Command (wasi.fs.list p))
(def-shell f [n: int] -> Command wasi.io.stdin-bytes)
(def-shell g [t: string] -> Command (wasi.io.stderr t)))
"""


@needs_llmll
def test_the_command_table_type_checks(tmp_path):
    (tmp_path / "io.llmll").write_text(COMMANDS, encoding="utf-8")
    code, out = llmll(tmp_path, "check", "io.llmll")
    assert code == 0 and "warning" not in out, out


@needs_llmll
@pytest.mark.parametrize("post,construct", [
    ("(= result (match i ((Push n) 1) ((Add) 1)))", "match"),
    ("(=> (>= result 0) (= (bytes-get b result) 0))", "post-unassumed"),
])
def test_the_stated_contract_limits_hold(tmp_path, post, construct):
    """When one of these verifies, the page is out of date: remove the limit."""
    src = ("(type Ins (| Push int) (| Add))\n"
           "(def-shell g [b: bytes i: Ins k: int] -> int (pre (>= k 0))\n"
           f"  (post (and (< result (max 2 (bytes-length b))) {post})) (decreases k)\n"
           "  (if (= k 0) -1 (g b i (- k 1))))\n")
    (tmp_path / "l.llmll").write_text(src, encoding="utf-8")
    code, out = llmll(tmp_path, "verify", "l.llmll", "--strict-verified-core")
    assert code == 1 and "fell back" in out and construct in out, out


@needs_llmll
@pytest.mark.parametrize("word", ["data", "as", "in", "mod", "infix"])
def test_the_listed_names_still_stop_the_solver(tmp_path, word):
    """When FQ-RESERVED-NAME-1 is fixed this fails: remove the warning from the page."""
    (tmp_path / "k.llmll").write_text(
        f"(def-shell g [{word}: int] -> int (post (= result {word})) {word})\n", encoding="utf-8")
    assert "SOLVER ERROR" in llmll(tmp_path, "verify", "k.llmll")[1]
