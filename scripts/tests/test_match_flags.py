"""EMITTER-STRUCTURE-1: incomplete and overlapping matches stop the build.

The three flags belong to the library and the executable. The test suite does
not get them. Both files are read as text with the standard library only,
because CI has no YAML package. These cells say that the flags are written
down; that GHC obeys them is seen by the build itself.
"""

from __future__ import annotations

from pathlib import Path

COMPILER = Path(__file__).resolve().parents[2] / "compiler"

FLAGS = [
    "-Werror=incomplete-patterns",
    "-Werror=incomplete-uni-patterns",
    "-Werror=overlapping-patterns",
]


def _cabal_flags() -> dict[str, list[str]]:
    """The words of `ghc-options:` in each stanza of llmll.cabal."""
    flags: dict[str, list[str]] = {}
    stanza = ""
    for line in (COMPILER / "llmll.cabal").read_text(encoding="utf-8").splitlines():
        if line and not line[0].isspace() and ":" not in line and line[0] != "-":
            stanza = line.strip()
        elif line.strip().startswith("ghc-options:"):
            flags.setdefault(stanza, []).extend(line.split(":", 1)[1].split())
    return flags


def _yaml_flags() -> dict[str, list[str]]:
    """The items of each `ghc-options:` list in package.yaml, by key path.

    package.yaml indents with spaces and writes one item per line."""
    flags: dict[str, list[str]] = {}
    path: list[tuple[int, str]] = []
    for raw in (COMPILER / "package.yaml").read_text(encoding="utf-8").splitlines():
        line = raw.split(" #", 1)[0].rstrip()
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        if text.startswith("- "):
            if path and path[-1][1] == "ghc-options":
                key = "/".join(k for _, k in path[:-1])
                flags.setdefault(key, []).append(text[2:].strip())
            continue
        indent = len(line) - len(line.lstrip())
        while path and path[-1][0] >= indent:
            path.pop()
        path.append((indent, text.split(":", 1)[0]))
    return flags


def test_cabal_has_the_match_flags_in_library_and_executable_only():
    flags = _cabal_flags()
    assert set(flags) == {"library", "executable llmll", "test-suite llmll-test"}
    for stanza in ("library", "executable llmll"):
        assert [f for f in FLAGS if f not in flags[stanza]] == [], stanza
    assert [f for f in FLAGS if f in flags["test-suite llmll-test"]] == []


def test_package_yaml_agrees():
    flags = _yaml_flags()
    for key in ("library", "executables/llmll"):
        assert [f for f in FLAGS if f not in flags.get(key, [])] == [], key
    # The top level reaches every stanza, the tests too.
    assert "-Wall" in flags[""]
    for key in ("", "tests/llmll-test"):
        assert [f for f in FLAGS if f in flags.get(key, [])] == [], key
