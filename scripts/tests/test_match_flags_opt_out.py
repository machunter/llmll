"""EMITTER-STRUCTURE-1, adversary A1: nothing switches the match flags off again.

test_match_flags.py checks that the flags are written. A later `-Wwarn`, or an
OPTIONS_GHC pragma in one module, leaves them written and makes them do nothing.
Standard library only; no compiler needed (`harness_only` in the manifest).
"""
import re
from pathlib import Path

import pytest

COMPILER = Path(__file__).resolve().parents[2] / "compiler"
NAMES = r"(?:incomplete-patterns|incomplete-uni-patterns|overlapping-patterns)"
# `-w`, `-Wwarn`, `-Wno-error`, `-Wno-everything`, and each flag's own off, warn and no-error form.
OFF = re.compile(r"(?<![\w-])(?:-w|-Wwarn|-Wno-error|-Wno-everything|-Wno-all"
                 r"|-W(?:no-|warn=|no-error=)" + NAMES + r"|-fno-warn-" + NAMES + r")(?![\w=-])")
PRAGMA = re.compile(r"^\s*\{-#\s*OPTIONS(?:_GHC)?\b(.*?)#-\}", re.S | re.M | re.I)


@pytest.mark.parametrize("name", ["package.yaml", "llmll.cabal", "stack.yaml"])
def test_a1_no_build_file_switches_the_match_flags_off(name):
    lines = (COMPILER / name).read_text(encoding="utf-8").splitlines()
    comment = "--" if name.endswith(".cabal") else "#"
    assert [l for l in lines if not l.strip().startswith(comment) and OFF.search(l)] == []


def test_a1_no_module_switches_the_match_flags_off():
    files = sorted((COMPILER / "src").rglob("*.hs")) + sorted((COMPILER / "app").rglob("*.hs"))
    assert len(files) > 40
    bad = [(str(f.relative_to(COMPILER)), m.group(0)) for f in files
           for m in PRAGMA.finditer(f.read_text(encoding="utf-8")) if OFF.search(m.group(1))]
    assert bad == []


@pytest.mark.parametrize("text, off", [
    ("-Wwarn", True), ("-w", True), ("-Wno-error=incomplete-patterns", True),
    ("-Wwarn=overlapping-patterns", True), ("-Wno-incomplete-uni-patterns", True),
    ("-fno-warn-incomplete-patterns", True), ("-Werror=incomplete-patterns", False),
    ("-Wall", False), ("-optP-Wno-nonportable-include-path", False), ("-Wno-unused-imports", False)])
def test_a1_the_opt_out_pattern(text, off):
    assert bool(OFF.search(text)) == off
