#!/usr/bin/env python3
"""NAME-RESOLVE-1 A0: the builtin-spelling lint (plan decision P12).

`compiler/src/LLMLL/Builtin.hs` is the only module that may spell a builtin.
This lint counts, in every other module of `compiler/src/LLMLL/**/*.hs` and
`compiler/app/**/*.hs` (subfolders included), the Haskell string literals whose decoded text is

  * a TABLE name: one of the spellings `builtinSpelling` gives in Builtin.hs,
    or one of `builtinCtorNames`; or
  * a RETIRED name: rem ^ ** % == /= ≠ ≤ ≥ runtime-error cons nil Success
    Error bytes# result.

Comments (`--` to the end of the line, and nested `{- -}` blocks) are not
code and are skipped; a `--` or `{-` inside a string literal is not a
comment. A literal on a line that carries `-- spelling-ok: <reason>` is not
counted. Escapes are decoded (`\\"`, `\\\\`, `\\xHHHH`, `\\NNNN`, `\\oOOO`,
`\\n`, ... and string gaps), so `"\\x2265"` counts as `≥`.

The baseline is two files, both written by `--write-baseline`:

  * `scripts/spelling-lint/baseline.json`, the counts of each file
    (`{path: {"table": n, "retired": m}}`);
  * `scripts/spelling-lint/totals.json`, the count of each spelling over all
    files (`{"table": {spelling: n}, "retired": {spelling: m}}`).

A literal may MOVE between files. When the count of some file rises, or a file
is new, the total of every spelling must be no higher than before; the check is
per spelling, so a new "list-length" is not paid for by a removed "map-get".
Exit 1 when:

  * a file's count is above its baseline, or a file outside the baseline has a
    non-zero count, and the total of some spelling rose;
  * the identifier `builtinBySpelling` appears in code outside Builtin.hs,
    Resolve.hs, Parser.hs and ParserJSON.hs of `compiler/src/LLMLL/` (a file of
    the same name in a subfolder is not exempt);
  * with `--strict`, a count is below its baseline, or either baseline file is
    not exactly the present state (run `--write-baseline`);
  * with `--no-rise-from <ref>`, the baseline rose, by the same rule, against
    the baseline at git `<ref>`. Skipped when `<ref>` has no baseline.json; when
    it has no totals.json, the sum over all files is compared instead. An empty
    `<ref>`, or one that git does not resolve, is an error (exit 2).

A literal that replaces another one in the same file is not a rise, because no
file's count rises. `--strict` alone reports it, as a stale totals.json; after
`--write-baseline`, `--strict --no-rise-from <ref>` passes too, although the
total of the new spelling rose.

The lint is literal-based by design: a name built at run time (for example
`"list-" <> "length"`) is not a literal and is not counted. Two more evasions
are known and pass:

  * `builtinBySpelling` rebuilt under another name from `builtinSpelling`, for
    example `lookup t [(builtinSpelling b, b) | b <- [minBound ..]]`;
  * a `-- spelling-ok:` mark, which exempts every literal on its line, not only
    the one its reason is about.

Usage: spelling_lint.py [--root DIR] [--strict] [--write-baseline]
                        [--no-rise-from REF]
"""
import argparse
import glob
import json
import os
import re
import subprocess
import sys

RETIRED = frozenset([
    "rem", "^", "**", "%", "==", "/=", "\u2260", "\u2264", "\u2265",
    "runtime-error", "cons", "nil", "Success", "Error", "bytes#", "result",
])
# Paths from the repository root, so a namesake in a subfolder is not exempt.
BY_SPELLING_OK = frozenset("compiler/src/LLMLL/" + m for m in
                           ("Builtin.hs", "Resolve.hs", "Parser.hs", "ParserJSON.hs"))
KINDS = ("table", "retired")
BASELINE = os.path.join("scripts", "spelling-lint", "baseline.json")
TOTALS = os.path.join("scripts", "spelling-lint", "totals.json")
BUILTIN_HS = os.path.join("compiler", "src", "LLMLL", "Builtin.hs")
SYMBOL = set("!#$%&*+./<=>?@\\^|~:")
IDENT = re.compile(r"[A-Za-z0-9_']")
MARK = re.compile(r"^--+\s*spelling-ok:\s*\S")

ASCII_NAMES = {
    "NUL": 0, "SOH": 1, "STX": 2, "ETX": 3, "EOT": 4, "ENQ": 5, "ACK": 6,
    "BEL": 7, "BS": 8, "HT": 9, "LF": 10, "VT": 11, "FF": 12, "CR": 13,
    "SO": 14, "SI": 15, "DLE": 16, "DC1": 17, "DC2": 18, "DC3": 19,
    "DC4": 20, "NAK": 21, "SYN": 22, "ETB": 23, "CAN": 24, "EM": 25,
    "SUB": 26, "ESC": 27, "FS": 28, "GS": 29, "RS": 30, "US": 31, "SP": 32,
    "DEL": 127,
}
SIMPLE = {"a": "\a", "b": "\b", "f": "\f", "n": "\n", "r": "\r", "t": "\t",
          "v": "\v", "\\": "\\", '"': '"', "'": "'"}


def read_string(src, i):
    """src[i] is the opening quote. Return (decoded text, index after the
    closing quote)."""
    out = []
    i += 1
    n = len(src)
    while i < n:
        c = src[i]
        if c == '"':
            return "".join(out), i + 1
        if c != "\\":
            out.append(c)
            i += 1
            continue
        i += 1
        if i >= n:
            break
        c = src[i]
        if c in SIMPLE:
            out.append(SIMPLE[c]); i += 1
        elif c == "&":
            i += 1
        elif c.isspace():  # string gap: \ whitespace \
            j = src.find("\\", i)
            i = n if j < 0 else j + 1
        elif c == "x":
            m = re.match(r"[0-9a-fA-F]+", src[i + 1:])
            if m:
                out.append(chr(int(m.group(0), 16))); i += 1 + len(m.group(0))
            else:
                out.append("x"); i += 1
        elif c == "o":
            m = re.match(r"[0-7]+", src[i + 1:])
            if m:
                out.append(chr(int(m.group(0), 8))); i += 1 + len(m.group(0))
            else:
                out.append("o"); i += 1
        elif c.isdigit():
            m = re.match(r"[0-9]+", src[i:])
            out.append(chr(int(m.group(0)))); i += len(m.group(0))
        elif c == "^" and i + 1 < n:
            out.append(chr(ord(src[i + 1]) - 64)); i += 2
        else:
            for name in sorted(ASCII_NAMES, key=len, reverse=True):
                if src.startswith(name, i):
                    out.append(chr(ASCII_NAMES[name])); i += len(name)
                    break
            else:
                out.append(c); i += 1
    return "".join(out), n


def scan(src):
    """Lex a Haskell source. Return (literals, marked lines, code identifiers):
    literals is a list of (line, decoded text); marked is the set of lines
    with a `-- spelling-ok:` comment; idents is a list of (line, identifier)
    for code outside comments and literals."""
    lits, marked, idents = [], set(), []
    i, n, line = 0, len(src), 1
    while i < n:
        c = src[i]
        if c == "\n":
            line += 1; i += 1
        elif src.startswith("{-", i):
            depth, i = 1, i + 2
            while i < n and depth:
                if src.startswith("{-", i):
                    depth += 1; i += 2
                elif src.startswith("-}", i):
                    depth -= 1; i += 2
                else:
                    if src[i] == "\n":
                        line += 1
                    i += 1
        elif src.startswith("--", i):
            j = i
            while j < n and src[j] == "-":
                j += 1
            if j < n and src[j] in SYMBOL:  # an operator such as -->
                i = j
                continue
            k = src.find("\n", i)
            k = n if k < 0 else k
            if MARK.match(src[i:k]):
                marked.add(line)
            i = k
        elif c == '"':
            start = line
            text, j = read_string(src, i)
            line += src.count("\n", i, j)
            lits.append((start, text))
            i = j
        elif c == "'":
            if i > 0 and IDENT.match(src[i - 1]):
                i += 1  # a prime in an identifier
            elif i + 1 < n and src[i + 1] == "\\":
                k = src.find("'", i + 3)
                i = n if k < 0 else k + 1
            elif i + 2 < n and src[i + 2] == "'":
                i += 3
            else:
                i += 1
        elif c.isalpha() or c == "_":
            m = re.match(r"[A-Za-z0-9_']+", src[i:])
            idents.append((line, m.group(0)))
            i += len(m.group(0))
        else:
            i += 1
    return lits, marked, idents


def table_names(root):
    path = os.path.join(root, BUILTIN_HS)
    src = open(path, encoding="utf-8").read()
    names = set()
    for m in re.finditer(r'^builtinSpelling\s+B\w+\s*=\s*(".*")\s*$', src, re.M):
        names.add(read_string(m.group(1), 0)[0])
    m = re.search(r"^builtinCtorNames\s*=\s*\[([^\]]*)\]", src, re.M)
    if m:
        names.update(t for _, t in scan(m.group(1))[0])
    if not names:
        sys.exit("spelling_lint: no builtin spellings parsed from %s" % path)
    return names


def sources(root):
    builtin = BUILTIN_HS.replace(os.sep, "/")
    out = []
    for top in (("compiler", "src", "LLMLL"), ("compiler", "app")):
        pat = os.path.join(glob.escape(root), *top, "**", "*.hs")
        for f in sorted(glob.glob(pat, recursive=True)):
            rel = os.path.relpath(f, root).replace(os.sep, "/")
            if rel != builtin:
                out.append(rel)
    return out


def count(root):
    """Return (counts per file, totals per spelling, builtinBySpelling sites)."""
    table = table_names(root)
    counts, by_spelling = {}, []
    totals = {k: {} for k in KINDS}
    for rel in sources(root):
        src = open(os.path.join(root, rel), encoding="utf-8").read()
        lits, marked, idents = scan(src)
        here = dict.fromkeys(KINDS, 0)
        for ln, text in lits:
            if ln in marked:
                continue
            kind = "table" if text in table else "retired" if text in RETIRED else None
            if kind:
                here[kind] += 1
                totals[kind][text] = totals[kind].get(text, 0) + 1
        if any(here.values()):
            counts[rel] = here
        if rel not in BY_SPELLING_OK:
            for ln, ident in idents:
                if ident == "builtinBySpelling":
                    by_spelling.append("%s:%d" % (rel, ln))
    return counts, totals, by_spelling


def rises(new, old):
    """The one comparison of two states, each (counts, totals or None).

    For each kind: when some file's count rose or a file is new, every
    spelling's total must be no higher than its old total; if one is, the kind
    fails. When a state has no totals, the sum over all files stands in for them.
    Return (files, spellings): files is a list of (path, kind, new, old, whether
    the file is new), spellings a list of (kind, spelling or None for the sum,
    new, old). Both are empty when nothing rose or everything was a move."""
    (nc, nt), (oc, ot) = new, old
    files, spellings = [], []
    for k in KINDS:
        rose = [(f, k, nc[f].get(k, 0), oc.get(f, {}).get(k, 0), f not in oc)
                for f in sorted(nc)
                if f not in oc or nc[f].get(k, 0) > oc[f].get(k, 0)]
        if not rose:
            continue
        if nt is None or ot is None:
            n, o = (sum(e.get(k, 0) for e in c.values()) for c in (nc, oc))
            up = [(k, None, n, o)] if n > o else []
        else:
            n, o = nt.get(k, {}), ot.get(k, {})
            up = [(k, t, n[t], o.get(t, 0)) for t in sorted(n) if n[t] > o.get(t, 0)]
        if up:
            files += rose
            spellings += up
    return files, spellings


def spelling_text(kind, spelling, new, old, where):
    what = "all %s literals" % kind if spelling is None else "%s spelling %s" % (
        kind, json.dumps(spelling, ensure_ascii=False))
    return "%s: total %d, above %d %s" % (what, new, old, where)


def render(state):
    return json.dumps(state, indent=2, sort_keys=True) + "\n"


def git(root, *args):
    return subprocess.run(["git", "-C", root, *args], capture_output=True, text=True, encoding="utf-8")


def git_json(root, ref, path):
    """The JSON file at a REF that resolves, or None when the REF does not have it."""
    path = path.replace(os.sep, "/")
    listing = git(root, "ls-tree", "--full-tree", "--name-only", ref, "--", path)
    if listing.returncode == 0 and not listing.stdout.strip():
        return None
    p = git(root, "show", "%s:%s" % (ref, path))
    if listing.returncode != 0 or p.returncode != 0:
        print("spelling_lint: cannot read %s at %s: %s"
              % (path, ref, (listing.stderr or p.stderr).strip()), file=sys.stderr)
        sys.exit(2)
    return json.loads(p.stdout)


def main(argv=None):
    ap = argparse.ArgumentParser(description="NAME-RESOLVE-1 builtin-spelling lint")
    ap.add_argument("--root", default=None, help="repository root (default: this script's repo)")
    ap.add_argument("--strict", action="store_true",
                    help="also fail when the baseline is not exactly the present state")
    ap.add_argument("--write-baseline", action="store_true", help="write the present state as the baseline")
    ap.add_argument("--no-rise-from", metavar="REF", help="fail when the baseline rose since the one at git REF")
    a = ap.parse_args(argv)
    if a.no_rise_from is not None and not a.no_rise_from.strip():
        ap.error("--no-rise-from: the REF is empty")  # `git show :path` would read the index
    root = a.root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if a.no_rise_from is not None and git(root, "rev-parse", "--verify", "--quiet",
                                          a.no_rise_from + "^{tree}").returncode != 0:
        ap.error("--no-rise-from: git does not resolve %r in %s" % (a.no_rise_from, root))
    counts, totals, by_spelling = count(root)
    present = {BASELINE: counts, TOTALS: totals}
    if a.write_baseline:
        for name, state in present.items():
            path = os.path.join(root, name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(render(state))
            print("spelling_lint: wrote %s" % name)
        return 0
    stored = {}
    for name in present:
        try:
            with open(os.path.join(root, name), encoding="utf-8") as fh:
                stored[name] = fh.read()
        except FileNotFoundError:
            print("spelling_lint: no baseline at %s; run --write-baseline" % name)
            return 1
    base, base_totals = json.loads(stored[BASELINE]), json.loads(stored[TOTALS])
    bad = []
    files, spellings = rises((counts, totals), (base, base_totals))
    for rel, k, h, b, is_new in files:
        msg = ("%s: not in the baseline, table %d, retired %d"
               % (rel, counts[rel]["table"], counts[rel]["retired"]) if is_new
               else "%s: %s literals %d, above the baseline %d" % (rel, k, h, b))
        if msg not in bad:  # a new file is reported once, not once per kind
            bad.append(msg)
    bad += [spelling_text(*s, "in the baseline") for s in spellings]
    if a.strict:
        for rel in sorted(base):
            for k in KINDS:
                h, b = counts.get(rel, {}).get(k, 0), base[rel].get(k, 0)
                if h < b:
                    bad.append("%s: %s literals %d, below the baseline %d (--strict: lower the baseline)"
                               % (rel, k, h, b))
        for name, state in present.items():
            if stored[name] != render(state):
                bad.append("%s is not the present state (--strict: run --write-baseline)" % name)
    for site in by_spelling:
        bad.append("%s: builtinBySpelling outside Builtin.hs, Resolve.hs, Parser.hs, ParserJSON.hs" % site)
    if a.no_rise_from is not None:
        ref = a.no_rise_from
        old = git_json(root, ref, BASELINE)
        if old is None:
            print("spelling_lint: no baseline at %s; --no-rise-from skipped" % ref)
        else:
            files, spellings = rises((base, base_totals), (old, git_json(root, ref, TOTALS)))
            bad += ["%s: baseline %s %d is above %d at %s" % (rel, k, h, o, ref)
                    for rel, k, h, o, _ in files if h > o]
            bad += [spelling_text(*s, "at " + ref) for s in spellings]
    for b in bad:
        print("spelling_lint: " + b)
    if bad:
        return 1
    t = sum(v["table"] for v in counts.values())
    r = sum(v["retired"] for v in counts.values())
    print("spelling_lint: ok (%d files, table %d, retired %d)" % (len(counts), t, r))
    return 0


if __name__ == "__main__":
    sys.exit(main())
