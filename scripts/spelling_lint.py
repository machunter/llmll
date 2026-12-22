#!/usr/bin/env python3
"""NAME-RESOLVE-1 A0: the builtin-spelling lint (plan decision P12).

`compiler/src/LLMLL/Builtin.hs` is the only module that may spell a builtin.
This lint counts, in every other module of `compiler/src/LLMLL/*.hs` and
`compiler/app/*.hs`, the Haskell string literals whose decoded text is

  * a TABLE name: one of the spellings `builtinSpelling` gives in Builtin.hs,
    or one of `builtinCtorNames`; or
  * a RETIRED name: rem ^ ** % == /= ≠ ≤ ≥ runtime-error cons nil Success
    Error bytes# result.

Comments (`--` to the end of the line, and nested `{- -}` blocks) are not
code and are skipped; a `--` or `{-` inside a string literal is not a
comment. A literal on a line that carries `-- spelling-ok: <reason>` is not
counted. Escapes are decoded (`\\"`, `\\\\`, `\\xHHHH`, `\\NNNN`, `\\oOOO`,
`\\n`, ... and string gaps), so `"\\x2265"` counts as `≥`.

The counts are compared with `scripts/spelling-lint/baseline.json`
(`{path: {"table": n, "retired": m}}`). Exit 1 when:

  * a count is above its baseline;
  * a file outside the baseline has a non-zero count;
  * the identifier `builtinBySpelling` appears in code outside Builtin.hs,
    Resolve.hs, Parser.hs and ParserJSON.hs;
  * with `--strict`, a count is below its baseline (the change must lower
    the baseline with `--write-baseline`);
  * with `--no-rise-from <ref>`, a baseline entry is higher than the same
    entry of the baseline at git `<ref>` (skipped when `<ref>` has none).

The lint is literal-based by design: a name built at run time (for example
`"list-" <> "length"`) is not a literal and is not counted.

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
BY_SPELLING_OK = frozenset(["Builtin.hs", "Resolve.hs", "Parser.hs", "ParserJSON.hs"])
BASELINE = os.path.join("scripts", "spelling-lint", "baseline.json")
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
    pats = [os.path.join(root, "compiler", "src", "LLMLL", "*.hs"),
            os.path.join(root, "compiler", "app", "*.hs")]
    out = []
    for p in pats:
        for f in sorted(glob.glob(p)):
            rel = os.path.relpath(f, root).replace(os.sep, "/")
            if os.path.basename(f) != "Builtin.hs":
                out.append(rel)
    return out


def count(root):
    table = table_names(root)
    counts, by_spelling = {}, []
    for rel in sources(root):
        src = open(os.path.join(root, rel), encoding="utf-8").read()
        lits, marked, idents = scan(src)
        t = r = 0
        for ln, text in lits:
            if ln in marked:
                continue
            if text in table:
                t += 1
            elif text in RETIRED:
                r += 1
        if t or r:
            counts[rel] = {"table": t, "retired": r}
        if os.path.basename(rel) not in BY_SPELLING_OK:
            for ln, ident in idents:
                if ident == "builtinBySpelling":
                    by_spelling.append("%s:%d" % (rel, ln))
    return counts, by_spelling


def main(argv=None):
    ap = argparse.ArgumentParser(description="NAME-RESOLVE-1 builtin-spelling lint")
    ap.add_argument("--root", default=None, help="repository root (default: this script's repo)")
    ap.add_argument("--strict", action="store_true", help="also fail when a count is below its baseline")
    ap.add_argument("--write-baseline", action="store_true", help="write the current counts as the baseline")
    ap.add_argument("--no-rise-from", metavar="REF", help="fail when a baseline entry is above the one at git REF")
    a = ap.parse_args(argv)
    root = a.root or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    counts, by_spelling = count(root)
    bpath = os.path.join(root, BASELINE)
    if a.write_baseline:
        os.makedirs(os.path.dirname(bpath), exist_ok=True)
        with open(bpath, "w", encoding="utf-8") as fh:
            json.dump(counts, fh, indent=2, sort_keys=True)
            fh.write("\n")
        print("spelling_lint: wrote %s (%d files)" % (BASELINE, len(counts)))
        return 0
    try:
        base = json.load(open(bpath, encoding="utf-8"))
    except FileNotFoundError:
        print("spelling_lint: no baseline at %s" % BASELINE)
        return 1
    bad = []
    for rel in sorted(set(counts) | set(base)):
        have = counts.get(rel, {"table": 0, "retired": 0})
        if rel not in base:
            bad.append("%s: not in the baseline, table %d, retired %d"
                       % (rel, have["table"], have["retired"]))
            continue
        for k in ("table", "retired"):
            h, b = have.get(k, 0), base[rel].get(k, 0)
            if h > b:
                bad.append("%s: %s literals %d, above the baseline %d" % (rel, k, h, b))
            elif h < b and a.strict:
                bad.append("%s: %s literals %d, below the baseline %d (--strict: lower the baseline)"
                           % (rel, k, h, b))
    for site in by_spelling:
        bad.append("%s: builtinBySpelling outside Builtin.hs, Resolve.hs, Parser.hs, ParserJSON.hs" % site)
    if a.no_rise_from:
        p = subprocess.run(["git", "-C", root, "show", "%s:%s" % (a.no_rise_from, BASELINE)],
                           capture_output=True, text=True)
        if p.returncode != 0:
            print("spelling_lint: no baseline at %s; --no-rise-from skipped" % a.no_rise_from)
        else:
            old = json.loads(p.stdout)
            for rel, ent in sorted(base.items()):
                for k in ("table", "retired"):
                    o = old.get(rel, {}).get(k, 0)
                    if ent.get(k, 0) > o:
                        bad.append("%s: baseline %s %d is above %d at %s"
                                   % (rel, k, ent.get(k, 0), o, a.no_rise_from))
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
