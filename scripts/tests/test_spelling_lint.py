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
    shutil.copytree(os.path.join(ROOT, "scripts", "spelling-lint"),
                    os.path.join(t, "scripts", "spelling-lint"))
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


# SPELLING-LINT-SCOPE-1 / EMITTER-STRUCTURE-1: subfolders, and moves.

def _sub(t, name, text):
    """Write a module in the subfolder compiler/src/LLMLL/Emit."""
    d = os.path.join(t, "compiler", "src", "LLMLL", "Emit")
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, name), "w", encoding="utf-8") as fh:
        fh.write("module LLMLL.Emit.%s where\n\n%s\n" % (name[:-3], text))


def _move_one(t):
    """Move one table literal from FixpointEmit.hs to Emit/Probe.hs."""
    path = os.path.join(t, "compiler", "src", "LLMLL", "FixpointEmit.hs")
    src = open(path, encoding="utf-8").read()
    lit = _a_literal(t)
    line = next(l for l in src.split("\n")
                if '"%s"' % lit in l and not l.lstrip().startswith("--") and "spelling-ok" not in l)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(src.replace(line, line.replace('"%s"' % lit, "movedLit", 1), 1))
    _sub(t, "Probe.hs", 'movedLit = "%s"' % lit)


def _a_literal(t):
    """A table spelling that FixpointEmit.hs holds as a literal."""
    totals = json.load(open(os.path.join(t, "scripts", "spelling-lint", "totals.json"), encoding="utf-8"))
    src = open(os.path.join(t, "compiler", "src", "LLMLL", "FixpointEmit.hs"), encoding="utf-8").read()
    code = "\n".join(l for l in src.split("\n") if not l.lstrip().startswith("--"))
    return next(s for s in sorted(totals["table"]) if '["%s"' % s in code or ' "%s"' % s in code)


def _commit(t):
    git = ["git", "-C", t, "-c", "user.name=t", "-c", "user.email=t@example.invalid"]
    if not os.path.isdir(os.path.join(t, ".git")):
        subprocess.run(git + ["init", "-q"], check=True)
    subprocess.run(git + ["add", "scripts"], check=True)
    subprocess.run(git + ["commit", "-q", "--no-gpg-sign", "-m", "x"], check=True)


def test_low1_subdir_module_literal_counted(tmp_path):
    t = _tree(tmp_path)
    _sub(t, "Probe.hs", 'probe = "list-length"')
    p = _lint(t)
    assert p.returncode == 1, p.stdout
    assert "compiler/src/LLMLL/Emit/Probe.hs: not in the baseline, table 1, retired 0" in p.stdout
    assert 'table spelling "list-length"' in p.stdout


def test_move_between_files_passes(tmp_path):
    t = _tree(tmp_path)
    _move_one(t)
    p = _lint(t)
    assert p.returncode == 0, p.stdout + p.stderr


def test_strict_asks_for_the_new_baseline_after_a_move(tmp_path):
    t = _tree(tmp_path)
    _move_one(t)
    p = _lint(t, "--strict")
    assert p.returncode == 1 and "run --write-baseline" in p.stdout, p.stdout
    assert _lint(t, "--write-baseline").returncode == 0
    p = _lint(t, "--strict")
    assert p.returncode == 0, p.stdout
    # A stale totals.json alone is refused too.
    path = os.path.join(t, "scripts", "spelling-lint", "totals.json")
    totals = json.load(open(path, encoding="utf-8"))
    totals["table"]["list-length"] += 1
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(totals, fh, indent=2, sort_keys=True)
        fh.write("\n")
    p = _lint(t, "--strict")
    assert p.returncode == 1, p.stdout
    assert "totals.json is not the present state" in p.stdout and "run --write-baseline" in p.stdout


def test_new_file_with_a_different_spelling_fails(tmp_path):
    """The total count is equal, but the spelling is another one."""
    t = _tree(tmp_path)
    _move_one(t)
    other = "list-length" if _a_literal(t) != "list-length" else "map-get"
    _sub(t, "Probe.hs", 'movedLit = "%s"' % other)
    p = _lint(t)
    assert p.returncode == 1, p.stdout
    assert "Emit/Probe.hs" in p.stdout and 'table spelling "%s"' % other in p.stdout


def test_no_rise_from_accepts_a_move_and_refuses_a_rise(tmp_path):
    t = _tree(tmp_path)
    _commit(t)
    _move_one(t)
    _lint(t, "--write-baseline")
    p = _lint(t, "--strict", "--no-rise-from", "HEAD")
    assert p.returncode == 0, p.stdout + p.stderr
    _append(t, "TypeCheck.hs", 'nrLintProbe = "list-length"')
    _lint(t, "--write-baseline")
    p = _lint(t, "--strict", "--no-rise-from", "HEAD")
    assert p.returncode == 1, p.stdout
    assert "compiler/src/LLMLL/TypeCheck.hs: baseline table" in p.stdout
    assert 'table spelling "list-length"' in p.stdout
    # A REF from before totals.json compares the sum over all files.
    os.remove(os.path.join(t, "scripts", "spelling-lint", "totals.json"))
    subprocess.run(["git", "-C", t, "checkout", "-q", "HEAD", "--", "scripts/spelling-lint/baseline.json"], check=True)
    _commit(t)
    _lint(t, "--write-baseline")
    p = _lint(t, "--strict", "--no-rise-from", "HEAD")
    assert p.returncode == 1 and "all table literals: total" in p.stdout, p.stdout


def test_no_rise_from_an_empty_ref_is_an_error(tmp_path):
    t = _tree(tmp_path)
    _commit(t)  # `git show :path` would read this index and pass
    p = _lint(t, "--no-rise-from", "")
    assert p.returncode == 2, p.stdout + p.stderr
    assert "the REF is empty" in p.stderr


def test_no_rise_from_a_ref_that_does_not_resolve_is_an_error(tmp_path):
    """Only a REF without a baseline is skipped; a misspelt one is not."""
    t = _tree(tmp_path)
    _commit(t)
    for ref in ("nosuchref", "HEAD~9", "--quiet"):
        p = _lint(t, "--no-rise-from=" + ref)
        assert p.returncode == 2, p.stdout + p.stderr
        assert "git does not resolve" in p.stderr and "ok" not in p.stdout
    subprocess.run(["git", "-C", t, "rm", "-q", "-r", "--cached", "scripts"], check=True)
    subprocess.run(["git", "-C", t, "add", "compiler/app"], check=True)
    subprocess.run(["git", "-C", t, "-c", "user.name=t", "-c", "user.email=t@example.invalid",
                    "commit", "-q", "--no-gpg-sign", "-m", "no baseline"], check=True)
    p = _lint(t, "--no-rise-from", "HEAD")
    assert p.returncode == 0 and "no baseline at HEAD; --no-rise-from skipped" in p.stdout, p.stdout + p.stderr


def test_namesake_in_a_subfolder_is_not_exempt(tmp_path):
    t = _tree(tmp_path)
    _sub(t, "Parser.hs", "probe = builtinBySpelling")
    p = _lint(t)
    assert p.returncode == 1 and "Emit/Parser.hs:3: builtinBySpelling" in p.stdout, p.stdout
    t2 = _tree(tmp_path / "b")
    _sub(t2, "Builtin.hs", 'probe = "list-length"')
    p = _lint(t2)
    assert p.returncode == 1 and "Emit/Builtin.hs: not in the baseline" in p.stdout, p.stdout
