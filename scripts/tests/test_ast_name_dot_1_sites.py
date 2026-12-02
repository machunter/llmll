"""AST-NAME-DOT-1 (DIV-POST-WD-EVIDENCE-1 step 1, adversary attempt-2 report).

Every place a name is introduced must refuse a dot, in BOTH parsers, with
diagnostic kind invalid-name. Each case starts from an undotted source that
parses (it may fail type checking; only the parse outcome is asserted), dots
one introduced name, and checks the S-expression file and the JSON-AST file
emitted from the undotted source with the same name dotted.

Kills, on b544d781:
  * surviving mutants S192 (letrec name), S334 (fn-type parameter name),
    S907 (do-step binder), J503 (JSON def-invariant name), J519 (JSON letrec
    name), J534 (JSON type-decl where binding), J737 (JSON where binding in a
    parameter type), J1014 (JSON do-step name): no other cell feeds a dotted
    name to those sites;
  * finding AD2-M1: interface names, interface method names (named in the
    step contract), type names, constructor names and type parameters are not
    refused by either parser.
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


# (id, grammar, undotted source, introduced name to dot)
CASES = [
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
]


def _dot(name: str) -> str:
    return "zz." + name


@pytest.mark.parametrize("case", CASES, ids=[c[0] for c in CASES])
def test_dotted_introduced_name_is_refused_in_sexpr(tmp_path: Path, case) -> None:
    _id, grammar, src, name = case
    (tmp_path / "ok.llmll").write_text(src, encoding="utf-8")
    ok = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "ok.llmll")
    assert _kind(ok) != "invalid-name", ok.stdout[-2000:]
    (tmp_path / "m.llmll").write_text(re.sub(r"\b%s\b" % re.escape(name), _dot(name), src), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "m.llmll")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]


@pytest.mark.parametrize("case", CASES, ids=[c[0] for c in CASES])
def test_dotted_introduced_name_is_refused_in_json(tmp_path: Path, case) -> None:
    _id, grammar, src, name = case
    (tmp_path / "m.llmll").write_text(src, encoding="utf-8")
    e = _llmll(tmp_path, "--grammar", grammar, "build", "--emit", "m.llmll")
    emitted = tmp_path / "generated" / "m" / "m.ast.json"
    assert emitted.exists(), e.stdout[-2000:] + e.stderr[-2000:]
    text = emitted.read_text(encoding="utf-8")
    if _id == "fn-type-param":
        # AstEmit writes a fn-type parameter with an empty name; the JSON
        # parser still reads the name (parseTypedParam), so put one there.
        assert '"name": ""' in text, text[:2000]
        text = text.replace('"name": ""', '"name": "%s"' % name, 1)
        emitted.write_text(text, encoding="utf-8")
    assert '"%s"' % name in text, text[:2000]
    shutil.copy(emitted, tmp_path / "ok.ast.json")
    ok = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "ok.ast.json")
    assert _kind(ok) != "invalid-name", ok.stdout[-2000:]
    (tmp_path / "d.ast.json").write_text(text.replace('"%s"' % name, '"%s"' % _dot(name)), encoding="utf-8")
    p = _llmll(tmp_path, "--json", "--grammar", grammar, "check", "d.ast.json")
    assert p.returncode == 1, p.stdout[-2000:]
    assert _kind(p) == "invalid-name", p.stdout[-2000:]
