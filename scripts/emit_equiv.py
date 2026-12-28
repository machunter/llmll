#!/usr/bin/env python3
"""EMITTER-STRUCTURE-1: do two compilers give the same output over the tracked programs?

A refactoring of the emitter must not change a verdict, a message, an exit code
or one byte of a solver file. This tool runs two `llmll` binaries over every
tracked `.llmll` and `.ast.json` file, three times per side:

  text         llmll --time-limit 300 verify F --fq-out OUT
  json         the same with `--json`
  obligations  the same with `--json` and `--obligation-report`

and compares the bytes of the exit code, stdout, stderr, the `.fq` file, and
every file the run created or changed in its copy of the tree (so also the
`.verified.json` sidecars) or left in HOME.

How the sides are kept apart. Each worker process has one private copy of the
tracked files, one HOME and one TMPDIR. It runs A, restores the copy, runs B and
restores the copy, so both sides run at the same absolute path and neither one
sees what the other wrote. Nothing in the repository is written.

A run that passes the time limit, stops at a resource limit (exit 5), finds no
solver (exit 3) or dies from a signal did not finish, and a file with such a run
is NOT COMPARED: it is never counted as equal. The same holds when BOTH sides are
incomplete (see `incomplete`): the solver failed, the compiler died with an
exception, or a part that such a run always has is absent. The cause can be
outside the compilers (a full disk, no free process), and then equal output says
nothing. When only one side is incomplete, the outputs differ and are reported.
Such a file is run once more, alone, at the end. If it still does not finish, the
check fails.

What this tool does not see:
  * any command other than `verify` (check, build, run, holes, patch, replay,
    trust-report, ...);
  * any flag other than the three modes above (--trust-report, --cdp,
    --weakness-check, --strict-verified-core, --proof-artifact, ...);
  * any compiler path that no tracked program reaches;
  * any effect of an environment variable, a hub module under HOME, or a sidecar
    that is not tracked, because no run gets one;
  * files left in TMPDIR, run time and memory use;
  * an outside failure that the compiler itself hides: when z3 cannot be started,
    or is stopped, in the native recheck (ProductRecheck.recheckQuery), the run
    goes on and prints a complete result without the recheck's answer;
  * the digits that the REMOVED table below takes out.
Equal output is evidence for the tracked programs, not a proof for all programs.

Exit 0: at least one file was compared, none differs, every file that was not
compared is in NOT_COMPARED_OK, a `.fq` file was written, and in every mode each
side printed real verdicts. Exit 1: any of these fails. Exit 2: the tool could
not run (usage, no solver, same binary twice, a failed restore).

Usage: emit_equiv.py --a BIN --b BIN [--corpus full|small | --files F ...]
                     [--jobs N] [--timeout S] [--root DIR] [--allow-same-binary]
"""
import argparse
import collections
import concurrent.futures
import hashlib
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile

# The ONLY text removed before two outputs are compared: (pattern, replacement,
# reason). It is applied to stdout and stderr. Add a rule only for a value that is
# random by construction, as narrow as possible, with its own test cell.
REMOVED = [
    (re.compile(rb"(llmll-solve)[0-9]+-[0-9]+(\.fq)"), rb"\1\2",
     "the solver's private input file (DiagnosticFQ.solveFQText) has a random name on "
     "each run, and a solver parse error prints it"),
]

# Files that may stay not compared: path -> reason. Empty: every tracked file
# finishes on both sides.
NOT_COMPARED_OK = {}

MODES = (("text", False, False), ("json", True, False), ("obligations", True, True))
SMALL = "scripts/emit-equiv/small.txt"
SMALL_EVERY = 25
SOLVER_LIMIT = 300  # seconds, the compiler's own limit; --timeout is the outer one

# The output that counts as each verdict: the headline of a text run and the
# `solver_verdict` of a JSON run. A solver error is not a verdict, although it
# exits 1 as a refutation does.
VERDICTS = {
    "SAFE": (r"SAFE", ("safe",)),
    "refuted": (r"REFUTED", ("refuted",)),
    "solver error": (r"(?:SOLVER ERROR|NO VERDICT)", ("error", "resource-limit")),
}
EXIT_OF = {"SAFE": 0, "refuted": 1}


class ToolError(Exception):
    """The tool cannot give an answer; exit 2."""


def verdict(mode, out):
    """Which of VERDICTS a run printed, or None."""
    if mode == "text":
        text = out.decode("utf-8", "replace")
        for name, (mark, _) in VERDICTS.items():
            if re.search(r"^(?:\u2705|\u26a0\ufe0f|\u274c) .* \u2014 %s \(liquid-fixpoint\)" % mark, text, re.M):
                return name
        return None
    try:
        got = json.loads(out.decode("utf-8")).get("solver_verdict")
    except (ValueError, AttributeError):
        return None
    return next((n for n, (_, js) in VERDICTS.items() if got in js), None)


def printed_a_result(mode, out):
    """Whether a run without a verdict (a rejected program) said why."""
    if mode == "text":
        return bool(out.strip())
    try:
        return bool([json.loads(l) for l in out.decode("utf-8").splitlines() if l.strip()])
    except ValueError:
        return False


def incomplete(mode, code, out, err, got, has_fq):
    """Why a run that ended by itself is not evidence, or None.

    A complete run either gives a SAFE or refuted verdict, with the exit code of
    that verdict and a `.fq` file, or rejects the program: exit 1, a printed
    reason, no `.fq` file. `got` is what `verdict` read from `out`."""
    died = re.search(rb"^llmll: .*", err, re.M)  # GHC prints an uncaught exception so
    if died:
        return "the compiler reported a failure (%s)" % died.group(0)[:200].decode("utf-8", "replace")
    if b".fq not written to " in out + err:
        return "the .fq file could not be written"
    if got == "solver error":
        return "the solver failed"
    if got is None:
        if has_fq:
            return "a .fq file but no verdict"
        if code != 1:
            return "exit %d without a verdict" % code
        return None if printed_a_result(mode, out) else "no verdict and no printed reason"
    if not has_fq:
        return "a verdict but no .fq file"
    if code != EXIT_OF[got]:
        return "exit %d does not fit the verdict %s" % (code, got)
    return None


def removed(data):
    for pat, repl, _ in REMOVED:
        data = pat.sub(repl, data)
    return data


# --- one private copy of the tree -------------------------------------------

def signature(path):
    st = os.lstat(path)
    if stat.S_ISDIR(st.st_mode):
        return ("dir", stat.S_IMODE(st.st_mode))
    return (stat.S_IFMT(st.st_mode), stat.S_IMODE(st.st_mode), st.st_size,
            st.st_mtime_ns, st.st_ctime_ns, st.st_ino)


def walk(top):
    """Every path under top (relative) with its signature; directories included."""
    out = {}
    pending = [""]
    while pending:
        rel = pending.pop()
        with os.scandir(os.path.join(top, rel)) as it:
            names = [e.name for e in it]
        for name in names:
            r = os.path.join(rel, name)
            out[r] = signature(os.path.join(top, r))
            if out[r][0] == "dir":
                pending.append(r)
    return out


def content(path):
    """What a comparison sees of a path: its kind, mode and bytes. None if absent."""
    try:
        st = os.lstat(path)
    except FileNotFoundError:
        return None
    mode = b"%o " % stat.S_IMODE(st.st_mode)
    if stat.S_ISDIR(st.st_mode):
        return b"directory " + mode
    if stat.S_ISLNK(st.st_mode):
        return b"link " + os.fsencode(os.readlink(path))
    if not stat.S_ISREG(st.st_mode):
        return b"special " + mode
    if not st.st_mode & stat.S_IRUSR:
        os.chmod(path, 0o600)  # the mode is already noted, and the caller restores the file
    with open(path, "rb") as fh:
        return b"file " + mode + b"\n" + fh.read()


def remove(path):
    if os.path.isdir(path) and not os.path.islink(path):
        for d, _, _ in os.walk(path):
            os.chmod(d, 0o700)
        shutil.rmtree(path)
    elif os.path.lexists(path):
        os.remove(path)


def empty(path):
    remove(path)
    os.makedirs(path)


def copy_tree(src, dst):
    shutil.copytree(src, dst, symlinks=True)


class Worker:
    """One private copy of the tree, one HOME and one TMPDIR."""

    def __init__(self, scratch, name, bins, timeout):
        self.dir = os.path.join(scratch, name)
        self.pristine = os.path.join(scratch, "pristine")
        self.tree = os.path.join(self.dir, "tree")
        self.home = os.path.join(self.dir, "home")
        self.tmp = os.path.join(self.dir, "tmp")
        self.out = os.path.join(self.dir, "out")
        self.bins, self.timeout = bins, timeout
        os.makedirs(self.dir)
        copy_tree(self.pristine, self.tree)
        self.snapshot = walk(self.tree)
        self.clear()

    def clear(self):
        for d in (self.home, self.tmp, self.out):
            empty(d)

    def changes(self):
        """Paths whose signature is not the snapshot's."""
        now = walk(self.tree)
        return sorted(p for p in set(now) | set(self.snapshot) if now.get(p) != self.snapshot.get(p))

    def restore(self, paths):
        """Put the paths back from the pristine copy, and prove the copy is whole."""
        for p in paths:  # sorted: a parent comes before its children
            here, there = os.path.join(self.tree, p), os.path.join(self.pristine, p)
            if p not in self.snapshot:
                remove(here)
            elif self.snapshot[p][0] == "dir":
                if os.path.islink(here) or not os.path.isdir(here):
                    remove(here)
                    os.mkdir(here)
                shutil.copystat(there, here)
            else:
                remove(here)
                shutil.copy2(there, here, follow_symlinks=False)
                if content(here) != content(there):
                    raise ToolError("restore failed: %s is not the original" % p)
                self.snapshot[p] = signature(here)
        if paths:
            left = self.changes()
            if left:
                raise ToolError("restore failed: %s still differs from the snapshot" % ", ".join(left[:5]))

    def run(self, side, mode, path):
        """One run of one side. Return {finished, why, incomplete, code, parts, verdict}."""
        _, js, obl = next(m for m in MODES if m[0] == mode)
        fq = os.path.join(self.out, "out.fq")
        cmd = [self.bins[side]] + (["--json"] if js else []) + [
            "--time-limit", str(SOLVER_LIMIT), "verify", path, "--fq-out", fq] + (
            ["--obligation-report"] if obl else [])
        env = {"PATH": os.environ["PATH"], "HOME": self.home, "TMPDIR": self.tmp,
               "LANG": "C.UTF-8", "LC_ALL": "C.UTF-8"}
        code, out, err = execute(cmd, self.tree, env, self.timeout)
        why = ("passed the outer limit of %g s" % self.timeout if code is None
               else "stopped at a resource limit (exit 5)" if code == 5
               else "found no solver (exit 3)" if code == 3
               else "killed by signal %d" % -code if code < 0 else None)
        parts = {"exit code": b"%d" % code if code is not None else b"none",
                 "stdout": removed(out), "stderr": removed(err)}
        for p in walk(self.out):
            parts[".fq" if p == "out.fq" else "file beside the .fq: " + p] = content(os.path.join(self.out, p))
        for p in walk(self.home):
            parts["file in HOME: " + p] = content(os.path.join(self.home, p))
        touched = self.changes()
        for p in touched:
            now = content(os.path.join(self.tree, p))
            if now != content(os.path.join(self.pristine, p)):
                parts["file: " + p] = b"removed" if now is None else now
        self.restore(touched)
        self.clear()
        got = verdict(mode, out)
        return {"finished": why is None, "why": why, "code": code, "parts": parts, "verdict": got,
                "incomplete": incomplete(mode, code, out, err, got, ".fq" in parts) if why is None else None}

    def compare(self, path):
        """Run both sides in every mode. The result holds no large text."""
        res = {"path": path, "unfinished": [], "different": [], "notes": [], "stats": []}
        for mode, _, _ in MODES:
            a, b = self.run("A", mode, path), self.run("B", mode, path)
            for side, r in (("A", a), ("B", b)):
                res["stats"].append((side, mode, r["code"], r["verdict"], ".fq" in r["parts"]))
                if not r["finished"]:
                    res["unfinished"].append("%s: side %s %s" % (mode, side, r["why"]))
            # Both, not either: a run that lacks a part cannot equal one that has it.
            if a["incomplete"] and b["incomplete"]:
                res["unfinished"].append(
                    "%s: %s on both sides" % (mode, a["incomplete"]) if a["incomplete"] == b["incomplete"]
                    else "%s: side A: %s, side B: %s" % (mode, a["incomplete"], b["incomplete"]))
            diffs = [describe(path, mode, part, a["parts"].get(part), b["parts"].get(part))
                     for part in sorted(set(a["parts"]) | set(b["parts"]))
                     if a["parts"].get(part) != b["parts"].get(part)]
            solid = a["finished"] and b["finished"] and not (a["incomplete"] and b["incomplete"])
            res["different" if solid else "notes"] += diffs
        return res


def execute(cmd, cwd, env, timeout):
    """Run in an own process group. Return (exit code, stdout, stderr); the code is
    None at the limit. The output comes through pipes, not files: on a full disk a
    file would lose text on both sides and nothing would say so."""
    p = subprocess.Popen(cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE, start_new_session=True)
    try:
        out, err = p.communicate(timeout=timeout)
        return p.returncode, out, err
    except subprocess.TimeoutExpired:
        # The compiler puts its solver in a further group and kills that group on
        # SIGTERM. Collect the groups first, in case it does not.
        groups = descendant_groups(p.pid)
        kill(p.pid, signal.SIGTERM)
        try:
            p.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass
        for g in groups | {p.pid}:
            kill(g, signal.SIGKILL)
        try:
            out, err = p.communicate(timeout=5)
        except subprocess.TimeoutExpired as e:  # something still holds a pipe
            out, err = e.stdout or b"", e.stderr or b""
        return None, out, err
    finally:
        kill(p.pid, signal.SIGKILL)  # whatever the run left in its group
        p.wait()
        p.stdout.close()
        p.stderr.close()


def kill(group, sig):
    try:
        os.killpg(group, sig)
    except (ProcessLookupError, PermissionError):
        pass


def descendant_groups(pid):
    ps = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,pgid="], capture_output=True, text=True).stdout
    rows = [tuple(map(int, l.split())) for l in ps.splitlines() if len(l.split()) == 3]
    tree, groups, grew = {pid}, set(), True
    while grew:
        grew = False
        for child, parent, group in rows:
            if parent in tree and child not in tree:
                tree.add(child)
                groups.add(group)
                grew = True
    return groups - {os.getpgrp()}


def describe(path, mode, part, a, b):
    """The path, the mode, the part, and the first differing line of each side."""
    head = "%s [%s] %s differs" % (path, mode, part)
    if a is None or b is None:
        return head + "\n    A: %s\n    B: %s" % tuple("absent" if x is None else "present" for x in (a, b))
    la, lb = a.split(b"\n"), b.split(b"\n")
    n = next((i for i, (x, y) in enumerate(zip(la, lb)) if x != y), min(len(la), len(lb)))
    x, y = (l[n] if n < len(l) else None for l in (la, lb))
    col = 0
    if x is not None and y is not None:
        col = next((i for i, (c, d) in enumerate(zip(x, y)) if c != d), min(len(x), len(y)))
    start = max(0, col - 60)

    def show(l):
        if l is None:
            return "(no such line)"
        cut = l[start:start + 200].decode("utf-8", "replace")
        return ("..." if start else "") + cut + ("..." if len(l) > start + 200 else "")
    return head + ", first at line %d\n    A: %s\n    B: %s" % (n + 1, show(x), show(y))


# --- worker processes -------------------------------------------------------

_worker = None


def _start(scratch, bins, timeout):
    global _worker
    _worker = Worker(scratch, "w%d" % os.getpid(), bins, timeout)


def _compare(path):
    return _worker.compare(path)


# --- corpus and sides -------------------------------------------------------

def tracked(root):
    p = subprocess.run(["git", "-C", root, "ls-files", "-z"], capture_output=True)
    if p.returncode != 0:
        raise ToolError("git ls-files failed in %s: %s" % (root, p.stderr.decode("utf-8", "replace").strip()))
    return sorted(os.fsdecode(f) for f in p.stdout.split(b"\0") if f)


def corpus(root, files, kind, names):
    full = [f for f in files if f.endswith((".llmll", ".ast.json"))]
    if names is not None:
        # A path is read from the root, or is absolute.
        want = [os.path.relpath(os.path.join(root, n), root) for n in names]
        source = "--files"
    elif kind == "small":
        path = os.path.join(root, SMALL)
        if not os.path.isfile(path):
            raise ToolError("no %s" % SMALL)
        with open(path, encoding="utf-8") as fh:
            want = [l.strip() for l in fh if l.strip()]
        source = SMALL
    else:
        return full
    unknown = sorted(set(want) - set(full))
    if unknown:
        raise ToolError("not a tracked program, in %s: %s" % (source, ", ".join(unknown)))
    return sorted(set(want) | set(full[::SMALL_EVERY] if names is None else []))


def copy_binary(src, dst_dir):
    found = shutil.which(src) if os.sep not in src else src
    if not found or not os.path.isfile(found) or not os.access(found, os.X_OK):
        raise ToolError("%s is not an executable file" % src)
    os.makedirs(dst_dir)
    dst = os.path.join(dst_dir, "llmll")
    shutil.copy(found, dst)
    with open(dst, "rb") as fh:
        return dst, hashlib.sha256(fh.read()).hexdigest()


def check(a, scratch):
    root = os.path.abspath(a.root)
    path = os.pathsep.join(os.path.abspath(p) for p in os.environ.get("PATH", "").split(os.pathsep) if p)
    os.environ["PATH"] = path  # a run's working directory is the copy, not this one
    if not (shutil.which("liquid-fixpoint") or shutil.which("fixpoint")):
        raise ToolError("no liquid-fixpoint or fixpoint on PATH")
    if not shutil.which("z3"):
        raise ToolError("no z3 on PATH")
    bins, sums = {}, {}
    for side, src in (("A", a.a), ("B", a.b)):
        bins[side], sums[side] = copy_binary(src, os.path.join(scratch, "bin-" + side.lower()))
    if sums["A"] == sums["B"] and not a.allow_same_binary:
        raise ToolError("--a and --b are the same binary (SHA-256 %s); "
                        "give --allow-same-binary to test the tool itself" % sums["A"])

    files = tracked(root)
    listed = corpus(root, files, a.corpus, a.files)
    pristine = os.path.join(scratch, "pristine")
    os.makedirs(pristine)
    for f in files:
        src, dst = os.path.join(root, f), os.path.join(pristine, f)
        if os.path.lexists(src) and (os.path.islink(src) or not os.path.isdir(src)):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy2(src, dst, follow_symlinks=False)
    missing = [f for f in listed if not os.path.isfile(os.path.join(pristine, f))]

    results = {}
    todo = [f for f in listed if f not in missing]
    if todo:
        ex = concurrent.futures.ProcessPoolExecutor(
            max_workers=min(a.jobs, len(todo)), initializer=_start, initargs=(scratch, bins, a.timeout))
        try:
            futures = [ex.submit(_compare, f) for f in todo]
            for n, fut in enumerate(concurrent.futures.as_completed(futures), 1):
                r = fut.result()
                results[r["path"]] = r
                if n % 100 == 0:
                    print("emit_equiv: %d of %d files" % (n, len(todo)), file=sys.stderr, flush=True)
        except concurrent.futures.process.BrokenProcessPool as e:
            raise ToolError("a worker process died: %s" % e)
        finally:
            ex.shutdown(wait=True, cancel_futures=True)
    # A run without a solver is a broken setup, not a slow file: no second chance.
    again = [f for f in listed if f in results and results[f]["unfinished"]
             and not any(s[2] == 3 for s in results[f]["stats"])]
    if again:
        alone = Worker(scratch, "alone", bins, a.timeout)
        for f in again:
            print("emit_equiv: %s did not finish (%s); running it alone"
                  % (f, "; ".join(results[f]["unfinished"])))
            second = alone.compare(f)
            # A difference between two finished runs is not withdrawn by the retry.
            second["different"] = list(dict.fromkeys(results[f]["different"] + second["different"]))
            results[f] = second
    return report(listed, results, missing, a.files is None)


def report(listed, results, missing, whole_corpus):
    fails = []
    not_compared = {f: "missing from the working tree" for f in missing}
    not_compared.update((f, "; ".join(r["unfinished"])) for f, r in results.items() if r["unfinished"])
    compared = [f for f in listed if f in results and f not in not_compared]
    different = [f for f in compared if results[f]["different"]]
    for f in different:
        for d in results[f]["different"]:
            print("different: " + d)
    for f in sorted(not_compared):
        ok = NOT_COMPARED_OK.get(f)
        print("not compared: %s: %s%s" % (f, not_compared[f], " (allowed: %s)" % ok if ok else ""))
        for d in (results[f]["different"] + results[f]["notes"] if f in results else []):
            print("  note: " + d)
        if not ok:
            fails.append("%s was not compared" % f)

    stats = [s for r in results.values() for s in r["stats"]]
    for side in "AB":
        mine = [s for s in stats if s[0] == side]
        codes = collections.Counter("at the time limit" if c is None else "exit %d" % c for _, _, c, _, _ in mine)
        verdicts = collections.Counter(v for _, _, _, v, _ in mine)
        print("emit_equiv: side %s: %d runs (%s); %s; .fq files %d" % (
            side, len(mine), ", ".join("%s: %d" % kv for kv in sorted(codes.items())),
            ", ".join("%s %d" % (v, verdicts[v]) for v in VERDICTS),
            sum(1 for s in mine if s[4])))
        if any(s[2] == 3 for s in mine):
            fails.append("side %s found no solver" % side)
        for mode, _, _ in MODES:
            got = {s[3] for s in mine if s[1] == mode}
            if whole_corpus and not {"SAFE", "refuted"} <= got:
                fails.append("side %s gave no SAFE or no refuted verdict in mode %s" % (side, mode))
            elif not got & {"SAFE", "refuted"}:
                fails.append("side %s gave no verdict in mode %s" % (side, mode))
    if not any(s[4] for s in stats):
        fails.append("no run wrote a .fq file")
    if not compared:
        fails.append("no file was compared")
    if different:
        fails.append("%d of the compared files differ" % len(different))
    if len(compared) + len(not_compared) != len(listed) or not set(different) <= set(compared):
        raise ToolError("the counts do not add up")
    for f in fails:
        print("emit_equiv: FAIL: " + f)
    print("emit_equiv: listed %d, compared %d, different %d, not compared %d"
          % (len(listed), len(compared), len(different), len(not_compared)))
    return 1 if fails else 0


def positive(kind):
    def parse(text):
        v = kind(text)
        if not v > 0:
            raise argparse.ArgumentTypeError("must be above 0")
        return v
    return parse


def main(argv=None):
    ap = argparse.ArgumentParser(description="Compare the verify output of two llmll binaries.")
    ap.add_argument("--a", required=True, metavar="BIN")
    ap.add_argument("--b", required=True, metavar="BIN")
    which = ap.add_mutually_exclusive_group()
    which.add_argument("--corpus", choices=("full", "small"), default="full")
    which.add_argument("--files", nargs="+", metavar="F", help="tracked programs, as paths from the root")
    ap.add_argument("--jobs", type=positive(int), default=4)
    ap.add_argument("--timeout", type=positive(float), default=400.0, help="outer limit of one run, seconds")
    ap.add_argument("--root", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    ap.add_argument("--allow-same-binary", action="store_true")
    a = ap.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(errors="backslashreplace")
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(2))  # so the scratch goes too
    scratch = os.path.realpath(tempfile.mkdtemp(prefix="emit_equiv."))
    try:
        return check(a, scratch)
    except (ToolError, OSError) as e:
        print("emit_equiv: ERROR: %s" % e, file=sys.stderr)
        return 2
    finally:
        remove(scratch)


if __name__ == "__main__":
    sys.exit(main())
