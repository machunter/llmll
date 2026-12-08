#!/usr/bin/env python3
"""Count the Active Items table of docs/compiler-team-roadmap.md.

The roadmap no longer carries row, marker or OPEN counts in prose: every pass
that added rows to a carried total got it wrong at least once (see
docs/roadmap/census-log.md). This script is the count.

Method (unchanged from the census notes it replaces): take every line between
the `## Active Items` and `## Upcoming Releases` headings that begins `| **`,
split on unescaped `|`, read column 2 with emphasis stripped for the status and
the first bold token of column 3 for the marker. `###` sub-headings are groups
and do not end the span.

Usage: python3 scripts/roadmap_census.py [--roadmap PATH] [--json]
"""
import argparse
import collections
import json
import re
import sys


def census(path):
    rows = []
    group = None
    inside = False
    with open(path, encoding="utf-8") as fh:
        for line in fh.read().split("\n"):
            if line.startswith("## Active Items"):
                inside = True
                continue
            if inside and line.startswith("## "):
                break
            if not inside:
                continue
            if line.startswith("### "):
                group = line[4:].split(" ", 1)[0]
                continue
            if line.startswith("| **"):
                cols = [c.strip() for c in re.split(r"(?<!\\)\|", line)[1:-1]]
                tag = re.match(r"\*\*([^*]+)\*\*", cols[0]).group(1).strip()
                status = cols[1].replace("*", "").strip()
                m = re.match(r"\*\*([A-Z]+):?\*\*", cols[2])
                rows.append({"tag": tag, "group": group,
                             "open": status.startswith("OPEN"),
                             "marker": m.group(1) if m else ""})
    return rows


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--roadmap", default="docs/compiler-team-roadmap.md")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()
    rows = census(a.roadmap)
    by_group = collections.Counter(r["group"] for r in rows)
    live = [r for r in rows if r["marker"] in ("PLAN", "DECIDE", "MEASURE", "DOC")]
    by_marker = collections.Counter(r["marker"] for r in live)
    n_open = sum(r["open"] for r in rows)
    if a.json:
        json.dump({"rows": len(rows), "open": n_open, "groups": by_group,
                   "markers": by_marker, "live": len(live)}, sys.stdout, indent=2)
        print()
        return 0
    print(f"rows {len(rows)}, status OPEN {n_open}")
    print("groups  " + ", ".join(f"{g} {n}" for g, n in sorted(by_group.items())))
    print("markers " + ", ".join(f"{m} {by_marker[m]}" for m in ("PLAN", "DECIDE", "MEASURE", "DOC"))
          + f" (live work {len(live)})")
    other = [r["tag"] for r in rows if r not in live]
    if other:
        print("no live marker: " + ", ".join(other))
    return 0


if __name__ == "__main__":
    sys.exit(main())
