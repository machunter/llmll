"""NAME-RESOLVE-1 A0: the builtin-spelling lint (scripts/spelling_lint.py).

The lint counts string literals that spell a builtin (TABLE) or a retired
operator name (RETIRED) in every compiler module but LLMLL/Builtin.hs, and
compares the counts with scripts/spelling-lint/baseline.json. Each cell runs
the lint with --root over a copy of the live tree, edited by the cell. No
llmll binary is needed.
"""
import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
LINT = os.path.join(ROOT, "scripts", "spelling_lint.py")


def _tree(tmp):
    """Copy the parts of the repository the lint reads into tmp/tree."""
    t = os.path.join(str(tmp), "tree")
    for d in (os.path.join("compiler", "src", "LLMLL"), os.path.join("compiler", "app")):
        shutil.copytree(os.path.join(ROOT, d), os.path.join(t, d),
                        ignore=shutil.ignore_patterns("*.o", "*.hi"))
    os.makedirs(os.path.join(t, "scripts", "spelling-lint"))
    shutil.copy(os.path.join(ROOT, "scripts", "spelling-lint", "baseline.json"),
                os.path.join(t, "scripts", "spelling-lint", "baseline.json"))
    return t


def _lint(t, *flags):
    return subprocess.run([sys.executable, LINT, "--root", t, *flags],
                          capture_output=True, text=True, timeout=300)


def _append(t, module, text, rel_dir=("compiler", "src", "LLMLL")):
    path = os.path.join(t, *rel_dir, module)
    with open(path, "a", encoding="utf-8") as fh:
        fh.write("\n" + text + "\n")
    return path


def test_clean_tree_passes(tmp_path):
    t = _tree(tmp_path)
    p = _lint(t, "--strict")
    assert p.returncode == 0, p.stdout + p.stderr
    assert "spelling_lint: ok" in p.stdout


def test_table_literal_rise_fails(tmp_path):
    t = _tree(tmp_path)
    _append(t, "TypeCheck.hs", 'nrLintProbe :: String\nnrLintProbe = "list-length"')
    p = _lint(t)
    assert p.returncode == 1, p.stdout
    assert "compiler/src/LLMLL/TypeCheck.hs: table literals" in p.stdout
    # A literal after a "{-" inside a string, and one in a where block after a
    # comment line, are code and count too.
    t2 = _tree(tmp_path / "b")
    _append(t2, "Lexer.hs", 'nrA :: [String]\nnrA = ["{-", "list-length"]')
    _append(t2, "Lexer.hs", "nrB :: String\nnrB = go\n  where\n    -- a comment line\n"
                            '    go = "string-length"')
    base = json.load(open(os.path.join(ROOT, "scripts", "spelling-lint", "baseline.json")))
    before = base.get("compiler/src/LLMLL/Lexer.hs", {}).get("table", 0)
    p = _lint(t2)
    assert p.returncode == 1, p.stdout
    assert "compiler/src/LLMLL/Lexer.hs" in p.stdout and "table" in p.stdout
    _lint(t2, "--write-baseline")
    after = json.load(open(os.path.join(t2, "scripts", "spelling-lint", "baseline.json")))
    assert after["compiler/src/LLMLL/Lexer.hs"]["table"] == before + 2


def test_retired_literal_rise_fails(tmp_path):
    t = _tree(tmp_path)
    _append(t, "Main.hs", 'nrLintProbe :: String\nnrLintProbe = "rem"', ("compiler", "app"))
    p = _lint(t)
    assert p.returncode == 1, p.stdout
    assert "compiler/app/Main.hs: retired literals" in p.stdout


def test_comment_and_mark_ignored(tmp_path):
    t = _tree(tmp_path)
    _append(t, "TypeCheck.hs",
            '-- a comment: "list-length" "rem"\n'
            '{- a block: "list-length"\n   {- nested -} "rem" -}\n'
            'nrLintProbe :: String\n'
            'nrLintProbe = "list-length"  -- spelling-ok: test')
    p = _lint(t, "--strict")
    assert p.returncode == 0, p.stdout + p.stderr


def test_unicode_escape_counted(tmp_path):
    t = _tree(tmp_path)
    _append(t, "Lexer.hs", 'nrLintProbe :: String\nnrLintProbe = "\\x2265"')
    p = _lint(t)
    assert p.returncode == 1, p.stdout
    assert "compiler/src/LLMLL/Lexer.hs" in p.stdout and "retired" in p.stdout


def test_by_spelling_caller_fails(tmp_path):
    t = _tree(tmp_path)
    _append(t, "CodegenHs.hs", "nrLintProbe = builtinBySpelling")
    p = _lint(t)
    assert p.returncode == 1, p.stdout
    assert "CodegenHs.hs" in p.stdout and "builtinBySpelling" in p.stdout
    t2 = _tree(tmp_path / "b")
    _append(t2, "Parser.hs", "nrLintProbe = builtinBySpelling")
    p = _lint(t2, "--strict")
    assert p.returncode == 0, p.stdout


def test_strict_fall_fails(tmp_path):
    t = _tree(tmp_path)
    path = _append(t, "TypeCheck.hs", 'nrLintProbe :: String\nnrLintProbe = "list-length"')
    assert _lint(t, "--write-baseline").returncode == 0
    src = open(path, encoding="utf-8").read()
    open(path, "w", encoding="utf-8").write(src.replace('nrLintProbe = "list-length"', 'nrLintProbe = ""'))
    assert _lint(t).returncode == 0
    p = _lint(t, "--strict")
    assert p.returncode == 1, p.stdout
    assert "below the baseline" in p.stdout
