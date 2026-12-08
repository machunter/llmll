"""BV-NAME-RESERVE-1 (AoC batch 4 soundness adversary, round 3, ADV3-C1).

The verifier spells every internal binder `_bv_<base>_<n>` (FixpointEmit's
freshName), and the `.fq` printer maps `-` and `?` to `_`. A parameter named
`_bv_y_0` therefore shared the tag skolem of the verifier's own binder for
`(let [[y ...]] ...)`, which made the live arm vacuous: a false `verified`.

Both parsers now refuse, with diagnostic kind invalid-name, every introduced
name that starts with `_bv` and whose fourth character is `_`, `-`, `?` or `.`
(the names whose `.fq` spelling starts with `_bv_`). The rule applies wherever
the AST-NAME-DOT-1 dot rule applies, so the cases below are the sites of
test_ast_name_dot_1_sites.py, plus the sites that the dot rule's hspec block
covers (function names, parameters, let, match and lambda binders, for-all
binders), each with the introduced name replaced by `_bv_q_0`. Each case checks
the S-expression file and the JSON-AST file emitted from the unreserved source.

Also: the spellings `_bv-q-0` and `_bv?q`, a top-level function `_bv_f_0`,
the four round-3 `c1_*` witnesses end to end, and controls that must parse
(`_bvx`, `bv_q_0`, `x_bv_q`, `_b`).
"""

from __future__ import annotations

import json
import os
import re
import shlex
import shutil
import subprocess
from pathlib import Path

import pytest

pytestmark = pytest.mark.skipif(not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

RESERVED = "_bv_q_0"


def _llmll(cwd: Path, *args: str) -> subprocess.CompletedProcess:
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args), cwd=str(cwd),
                          capture_output=True, text=True, timeout=300)


def _kind(p: subprocess.CompletedProcess) -> str | None:
    lines = [ln for ln in p.stdout.splitlines() if ln.strip()]
    try:
        doc = json.loads(lines[-1])
    except (IndexError, json.JSONDecodeError):
        return None
    if doc.get("kind"):
        return doc["kind"]
    kinds = [d.get("kind") for d in doc.get("diagnostics", []) if d.get("kind") == "invalid-name"]
    return kinds[0] if kinds else None


# (id, grammar, unreserved source, introduced name to replace)
CASES = [
    # the sites of test_ast_name_dot_1_sites.py
    ("letrec-name", "legacy", "(module m (letrec abq [x: int] :decreases x x))", "abq"),
    ("fn-type-param", "core-inversion", "(module m (def f [g: (fn [abq: int] -> int)] -> int (g 1)))", "abq"),
    ("do-binder", "core-inversion",
     "(module m (import wasi.io (capability stdout :deterministic false))\n"
     "  (def-shell f [x: int] -> Command (do [abq <- (wasi.io.stdout \"hi\")] (wasi.io.stdout \"x\"))))", "abq"),
    ("def-invariant-name", "core-inversion", "(module m (def-invariant abq [x: int] (>= x 0)))", "abq"),
    ("type-where-binding", "core-inversion", "(module m (type P (where [abq: int] (>= abq 0))))", "abq"),
    ("param-where-binding", "core-inversion", "(module m (def h [w: (where [abq: int] (>= abq 0))] -> int w))", "abq"),
    ("interface-name", "core-inversion", "(module m (def-interface Abq [mm (fn [int] -> int)]))", "Abq"),
    ("interface-method", "core-inversion", "(module m (def-interface Ifc [abq (fn [int] -> int)]))", "abq"),
    ("type-name", "core-inversion", "(module m (type Abq (| Cc int) (| Dd int)))", "Abq"),
    ("constructor-name", "core-inversion", "(module m (type Tt (| Abq int) (| Dd int)))", "Abq"),
    ("type-param", "core-inversion", "(module m (def-shell gid :type-params [abq] [x: abq] -> abq x))", "abq"),
    # the sites the AST-NAME-DOT-1 hspec block covers
    ("def-name", "core-inversion", "(module m (def abq [x: int] -> int x))", "abq"),
    ("def-shell-name", "core-inversion", "(module m (def-shell abq [x: int] -> int x))", "abq"),
    ("parameter", "core-inversion", "(module m (def-shell f [abq: int] -> int abq))", "abq"),
    ("let-binder", "core-inversion", "(module m (def-shell f [x: int] -> int (let [(abq x)] abq)))", "abq"),
    ("match-binder", "core-inversion", "(module m (def-shell f [x: int] -> int (match x (abq abq))))", "abq"),
    ("payload-binder", "core-inversion",
     "(module m (type Tt (| Cc int) (| Dd int)) (def-shell f [t: Tt] -> int (match t ((Cc abq) abq) ((Dd y) y))))", "abq"),
    ("lambda-param", "core-inversion", "(module m (def-shell f [x: int] -> int (let [(g (fn [abq: int] abq))] (g x))))", "abq"),
    ("for-all-binder", "core-inversion", "(module m (check \"c\" (for-all [abq: int] (>= abq abq))))", "abq"),
]


def _reserve(src: str, name: str, to: str = RESERVED) -> str:
    return re.sub(r"\b%s\b" % re.escape(name), lambda _m: to, src)


@pytest.mark.parametrize("case", CASES, ids=[c[0] for c in CASES])
def test_reserved_introduced_name_is_refused_in_sexpr(tmp_path: Path, case) -> None:
    _id, grammar, src, name = case
    (tmp_path / "ok.llmll").write_text(src, encoding="utf-8")
    ok = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "ok.llmll")
    assert _kind(ok) != "invalid-name", ok.stdout[-2000:]
    (tmp_path / "m.llmll").write_text(_reserve(src, name), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "m.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert "spells an internal verifier name" in p.stdout, p.stdout[-2000:]


def _emit_json(tmp_path: Path, grammar: str, src: str, name: str) -> str:
    (tmp_path / "m.llmll").write_text(src, encoding="utf-8")
    e = _llmll(tmp_path, "--grammar", grammar, "build", "--emit", "m.llmll")
    emitted = tmp_path / "generated" / "m" / "m.ast.json"
    assert emitted.exists(), e.stdout[-2000:] + e.stderr[-2000:]
    text = emitted.read_text(encoding="utf-8")
    if '"name": ""' in text and '"%s"' % name not in text:
        # AstEmit writes a fn-type parameter with an empty name; the JSON
        # parser still reads the name (parseTypedParam), so put one there.
        text = text.replace('"name": ""', '"name": "%s"' % name, 1)
    assert '"%s"' % name in text, text[:2000]
    return text


@pytest.mark.parametrize("case", CASES, ids=[c[0] for c in CASES])
def test_reserved_introduced_name_is_refused_in_json(tmp_path: Path, case) -> None:
    _id, grammar, src, name = case
    text = _emit_json(tmp_path, grammar, src, name)
    (tmp_path / "ok.ast.json").write_text(text, encoding="utf-8")
    ok = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "ok.ast.json")
    assert _kind(ok) != "invalid-name", ok.stdout[-2000:]
    (tmp_path / "d.ast.json").write_text(text.replace('"%s"' % name, '"%s"' % RESERVED), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "d.ast.json")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert "spells an internal verifier name" in p.stdout, p.stdout[-2000:]


PARAM_SRC = "(module m (def-shell f [abq: int] -> int abq))"

# `-` and `?` print as `_` in the .fq file, so these spell `_bv_q_0`, `_bv_q`.
SPELLINGS = ["_bv-q-0", "_bv?q"]


@pytest.mark.parametrize("spelling", SPELLINGS)
def test_other_spellings_are_refused_in_sexpr(tmp_path: Path, spelling: str) -> None:
    (tmp_path / "m.llmll").write_text(_reserve(PARAM_SRC, "abq", spelling), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "check", "m.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert "parameter name '%s' spells an internal verifier name" % spelling in p.stdout, p.stdout[-2000:]


@pytest.mark.parametrize("spelling", SPELLINGS)
def test_other_spellings_are_refused_in_json(tmp_path: Path, spelling: str) -> None:
    text = _emit_json(tmp_path, "core-inversion", PARAM_SRC, "abq")
    (tmp_path / "d.ast.json").write_text(text.replace('"abq"', json.dumps(spelling)), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "check", "d.ast.json")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]


def test_top_level_function_is_refused(tmp_path: Path) -> None:
    (tmp_path / "f.llmll").write_text("(def _bv_f_0 [x: int] -> int (post (>= result x)) x)\n", encoding="utf-8")
    p = _llmll(tmp_path, "--json", "verify", "f.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert "function name '_bv_f_0'" in p.stdout, p.stdout[-2000:]
    assert not (tmp_path / "f.llmll.verified.json").exists()


BT = "(type Bt (| Ap int) (| Mu int) (| Oc))\n"
BT3 = "(type Bt (| Ap int) (| Oc) (| Pc))\n"

# The round-3 witnesses: each returns -1 on (f (Oc)) and was reported verified.
C1 = {
    "c1_col": BT + "(def-shell f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Mu 1)]] (match y ((Oc) 0) (_ (- 0 1))))) (_ 0)))\n",
    "c1_col_def": BT + "(def f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Mu 1)]] (match y ((Oc) 0) (_ (- 0 1))))) (_ 0)))\n",
    "c1_col_reg": BT3 + "(def-shell f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Ap 5)]] (match y ((Ap a) (- 0 1)) ((Oc) 0) ((Pc) 0)))) (_ 0)))\n",
    "c1_col_reg2": BT3 + "(def-shell f [_bv_y_0: Bt] -> int (post (>= result 0)) (match _bv_y_0 ((Oc) (let [[y (Pc)]] (match y ((Ap a) 0) ((Oc) 0) ((Pc) (- 0 1))))) (_ 0)))\n",
}


@pytest.mark.parametrize("name", sorted(C1))
def test_c1_witness_is_refused_end_to_end(tmp_path: Path, name: str) -> None:
    (tmp_path / "c.llmll").write_text(C1[name], encoding="utf-8")
    p = _llmll(tmp_path, "--json", "verify", "c.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert "parameter name '_bv_y_0'" in p.stdout, p.stdout[-2000:]
    assert not (tmp_path / "c.llmll.verified.json").exists()


@pytest.mark.parametrize("control", ["_bvx", "bv_q_0", "x_bv_q", "_b"])
def test_control_names_parse(tmp_path: Path, control: str) -> None:
    (tmp_path / "m.llmll").write_text(_reserve(PARAM_SRC, "abq", control), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "check", "m.llmll")
    assert p.returncode == 0, p.stdout[-2000:]
    assert _kind(p) != "invalid-name", p.stdout[-2000:]


# The S-expression parser attaches a hint to an invalid-name refusal; the
# reserved-name refusal gets its own, and the dot refusal keeps the dot hint.
# (The JSON-AST parser attaches no hint to invalid-name.)
BV_HINT = "rename the binder; a name that starts with _bv followed by _, -, ? or . is reserved for the verifier"
DOT_HINT = "rename the binder without a dot; refer to another module's function as module.name"


def _suggestion(p: subprocess.CompletedProcess) -> str | None:
    lines = [ln for ln in p.stdout.splitlines() if ln.strip()]
    try:
        return json.loads(lines[-1]).get("suggestion")
    except (IndexError, json.JSONDecodeError):
        return None


def test_reserved_name_refusal_has_its_own_hint(tmp_path: Path) -> None:
    (tmp_path / "c.llmll").write_text(C1["c1_col"], encoding="utf-8")
    p = _llmll(tmp_path, "--json", "verify", "c.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert _suggestion(p) == BV_HINT, p.stdout[-2000:]


def test_dot_refusal_keeps_the_dot_hint(tmp_path: Path) -> None:
    (tmp_path / "d.llmll").write_text("(def f [a.b: int] -> int (pre (>= a.b 1)) 0)\n", encoding="utf-8")
    p = _llmll(tmp_path, "--json", "verify", "d.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
    assert _suggestion(p) == DOT_HINT, p.stdout[-2000:]
