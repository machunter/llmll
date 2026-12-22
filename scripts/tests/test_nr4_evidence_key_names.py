"""NAME-RESOLVE-1 step 4 adversary, finding KEY-NAME-QUOTE (class: a name printed
raw into an evidence-key preimage, so a JSON-AST name that holds the printer's own
punctuation makes two different programs share one key).

`canonicalParam`/`canonicalType` print names unquoted; the `show` they replaced
quoted them. Each cell verifies program 1, replaces the file by program 2 (whose
`caller` is refuted), and reads the old sidecar. `caller` must not stay verified.
A compiler that refuses the names at load also passes.
"""
import json
import os
import re
import shlex
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

INT = {"kind": "primitive", "name": "int"}


def _var(n):
    return {"kind": "var", "name": n}


def _shell(name, params, post_rhs, body):
    return {"kind": "def-shell", "name": name, "return_type": INT,
            "params": [{"name": p, "param_type": INT} for p in params],
            "post": {"kind": "op", "op": "=", "args": [_var("result"), post_rhs]},
            "body": body}


def _prog(*stmts):
    return json.dumps({"llmll_version": "0.50.0", "schemaVersion": "0.16.0",
                       "statements": list(stmts)})


def _run(tmp, *args):
    return subprocess.run(shlex.split(os.environ["LLMLL_BIN"]) + list(args), cwd=tmp,
                          capture_output=True, text=True, timeout=600)


def _caller_tier(out):
    m = re.search(r"^  caller:\n.*post: (\w+)", out, re.M)
    return m.group(1) if m else None


def _edited_caller_is_not_verified(tmp, p1, p2):
    # control: program 2 on its own is not proved
    (tmp / "fresh.ast.json").write_text(p2)
    assert _run(tmp, "verify", "fresh.ast.json").returncode != 0
    (tmp / "s.ast.json").write_text(p1)
    if _run(tmp, "verify", "s.ast.json").returncode != 0:
        return  # the names are refused at load: the collision cannot start
    (tmp / "s.ast.json").write_text(p2)
    p = _run(tmp, "trust-report", "s.ast.json")
    assert p.returncode != 0 or _caller_tier(p.stdout) == "asserted", p.stdout


def test_key_name_quote_callee_params(tmp_path):
    """New in step 4: `d` moves from the 2nd to the 3rd parameter of the callee."""
    four = {"kind": "app", "fn": "g",
            "args": [{"kind": "lit-int", "value": i} for i in (1, 2, 3, 4)]}

    def prog(params):
        return _prog(_shell("g", params, _var("d"), _var("d")),
                     _shell("caller", ["x"], {"kind": "lit-int", "value": 2}, four))
    _edited_caller_is_not_verified(
        tmp_path, prog(["a (int)) (param b", "d", "e", "h"]),
        prog(["a", "b", "d", "e (int)) (param h"]))


def test_key_name_quote_control_plain_reorder(tmp_path):
    """Control: with plain names the same edit already drops the record."""
    four = {"kind": "app", "fn": "g",
            "args": [{"kind": "lit-int", "value": i} for i in (1, 2, 3, 4)]}

    def prog(params):
        return _prog(_shell("g", params, _var("d"), _var("d")),
                     _shell("caller", ["x"], {"kind": "lit-int", "value": 2}, four))
    _edited_caller_is_not_verified(tmp_path, prog(["a", "d", "e", "h"]),
                                   prog(["a", "b", "d", "h"]))


def test_key_name_quote_body_vars_preexisting(tmp_path):
    """Pre-existing twin (`canonicalExpr (EVar n)`): the 2nd argument changes."""
    def prog(ns):
        return _prog(_shell("g", ["a", "d", "e", "h"], _var("d"), _var("d")),
                     _shell("caller", ns, _var("z"),
                            {"kind": "app", "fn": "g", "args": [_var(n) for n in ns]}))
    _edited_caller_is_not_verified(tmp_path, prog(["x) (var y", "z", "w", "u"]),
                                   prog(["x", "y", "z", "w) (var u"]))
