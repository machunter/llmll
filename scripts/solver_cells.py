#!/usr/bin/env python3
"""Run the solver test files that no named CI step runs, and prove none is left out.

Most files in scripts/tests skip when LLMLL_BIN is not set. The C1-C4 job sets no
compiler, so a file that no other step names is green there and tests nothing.
On 2026-12-23 that was 58 files with 533 cells, among them the regressions for
fixed false proofs.

scripts/solver-cells/manifest.json holds two lists:
  cells         files this script runs, each with its count of passing cells, its
                allowed skips (cell name -> reason) and its measured seconds, which
                only balance the shards
  harness_only  files that need no compiler; the C1-C4 job runs them in full

Usage:
  solver_cells.py --check               every tracked test file is accounted for
  solver_cells.py --shard I --of N      run shard I (1-based); needs LLMLL_BIN
  solver_cells.py --list --of N         print the shards
"""
import argparse
import fnmatch
import json
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "scripts" / "solver-cells" / "manifest.json"
WORKFLOW = ROOT / ".github" / "workflows" / "version-gate.yml"


def load():
    return json.loads(MANIFEST.read_text(encoding="utf-8"))


def tracked():
    out = subprocess.run(["git", "ls-files", "scripts/tests/test_*.py"], cwd=ROOT,
                         capture_output=True, text=True, check=True).stdout
    return sorted(Path(p).name for p in out.split())


def workflow_patterns(text):
    """Test files (or globs) on the command lines of the workflow, comments excluded."""
    code = "\n".join(l for l in text.split("\n") if not l.lstrip().startswith("#"))
    return set(re.findall(r"scripts/tests/(test_[A-Za-z0-9_*]+\.py)", code))


def problems(files, manifest, patterns):
    cells, harness = set(manifest["cells"]), set(manifest["harness_only"])
    out = []
    for f in files:
        named = any(fnmatch.fnmatch(f, p) for p in patterns)
        homes = [n for n, yes in (("a workflow step", named), ("cells", f in cells),
                                  ("harness_only", f in harness)) if yes]
        if not homes:
            out.append(f"{f}: no CI step runs it with a compiler; add it to 'cells' "
                       "(or to 'harness_only' if it needs no compiler)")
        elif len(homes) > 1:
            out.append(f"{f}: listed twice, in {' and '.join(homes)}")
    for f in sorted((cells | harness) - set(files)):
        out.append(f"{f}: in the manifest but not a tracked test file")
    return out


def shards(manifest, n):
    """Longest first into the lightest shard; the name breaks ties."""
    bins = [[0.0, []] for _ in range(n)]
    for f, c in sorted(manifest["cells"].items(), key=lambda kv: (-kv[1]["seconds"], kv[0])):
        b = min(bins, key=lambda x: x[0])
        b[0] += c["seconds"]
        b[1].append(f)
    return bins


def judge(manifest, files, xml_text):
    """Compare a junit report with the manifest."""
    passed = {f: 0 for f in files}
    out = []
    for case in ET.fromstring(xml_text).iter("testcase"):
        parts = (case.get("classname") or "").split(".")
        f = next((p + ".py" for p in parts if p + ".py" in passed), None)
        name = case.get("name")
        if f is None:
            out.append(f"{case.get('classname')}::{name}: not from a file of this shard")
            continue
        kinds = {child.tag for child in case}
        if kinds & {"failure", "error"}:
            out.append(f"{f}::{name}: failed")
        elif "skipped" in kinds:
            if name not in manifest["cells"][f].get("skips", {}):
                out.append(f"{f}::{name}: skipped or xfailed, and no allowed skip names it")
        else:
            passed[f] += 1
    for f in files:
        want = manifest["cells"][f]["passed"]
        if passed[f] != want:
            out.append(f"{f}: {passed[f]} cells passed, the manifest expects {want}")
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--shard", type=int)
    ap.add_argument("--of", type=int, default=3)
    a = ap.parse_args()
    m = load()
    if a.check:
        bad = problems(tracked(), m, workflow_patterns(WORKFLOW.read_text(encoding="utf-8")))
        for b in bad:
            print("SOLVER-CELLS: " + b)
        if not bad:
            print(f"SOLVER-CELLS PASS: {len(m['cells'])} files in the solver-cells job, "
                  f"{len(m['harness_only'])} need no compiler")
        return 1 if bad else 0
    bins = shards(m, a.of)
    if a.list:
        for i, (sec, files) in enumerate(bins, 1):
            print(f"shard {i}: {len(files)} files, {sec:.0f} s\n  " + "\n  ".join(files))
        return 0
    if not a.shard or not 1 <= a.shard <= a.of:
        ap.error("give --check, --list or --shard I with 1 <= I <= N")
    if not os.access(os.environ.get("LLMLL_BIN", ""), os.X_OK):
        print("SOLVER-CELLS: LLMLL_BIN does not name an executable compiler")
        return 1
    files = bins[a.shard - 1][1]
    with tempfile.TemporaryDirectory() as tmp:
        xml = Path(tmp) / "report.xml"
        code = subprocess.run([sys.executable, "-m", "pytest", "-v", "-rs", f"--junitxml={xml}",
                               *(f"scripts/tests/{f}" for f in files)], cwd=ROOT).returncode
        bad = judge(m, files, xml.read_text(encoding="utf-8")) if xml.exists() else ["pytest wrote no report"]
    if code not in (0, 1):
        bad.append(f"pytest exited {code}")
    elif code and not bad:
        bad.append("pytest failed outside a cell")
    for b in bad:
        print("SOLVER-CELLS: " + b)
    if not bad:
        print(f"SOLVER-CELLS PASS: shard {a.shard} of {a.of}, {len(files)} files, "
              f"{sum(m['cells'][f]['passed'] for f in files)} cells")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
