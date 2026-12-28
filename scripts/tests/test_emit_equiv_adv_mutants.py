"""EMITTER-STRUCTURE-1 step 1, adversary finding F2: cells for three mutants of
scripts/emit_equiv.py that the step's own cells do not notice."""
import importlib.util

import pytest

from .test_emit_equiv import TOOL, Bench, _last


def _tool():
    spec = importlib.util.spec_from_file_location("emit_equiv", TOOL)
    tool = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(tool)
    return tool


@pytest.mark.parametrize("line, want", [
    ("\u2705 f.llmll \u2014 SAFE (liquid-fixpoint)", "SAFE"),
    ("\u26a0\ufe0f  f.llmll \u2014 SAFE (liquid-fixpoint), nothing proved: x", "SAFE"),
    ("\u274c f.llmll \u2014 REFUTED (liquid-fixpoint): f", "refuted"),
    ("\u274c f.llmll \u2014 SOLVER ERROR (liquid-fixpoint): nothing was proved or refuted", "solver error"),
    ("\u274c f.llmll \u2014 NO VERDICT (liquid-fixpoint): nothing was proved or refuted", "solver error"),
])
def test_f2_every_headline_is_classified(line, want):
    """The headlines of DiagnosticFQ.hs. Kills: `NO VERDICT` dropped from VERDICTS."""
    assert _tool().verdict("text", ("note\n" + line + "\n").encode("utf-8")) == want


def test_f2_small_holds_the_list_and_every_25th_file(tmp_path):
    """Kills: `small` without the every-25th sample."""
    bench = Bench(tmp_path)
    names = ["m%02d.llmll" % i for i in range(51)]
    for n in names:
        bench.track(n, "(ok)\n")
    bench.track("scripts/emit-equiv/small.txt", "bad.llmll\n")
    full = sorted(names + ["good.llmll", "bad.llmll"])
    got = _tool().corpus(str(bench.repo), _tool().tracked(str(bench.repo)), "small", None)
    assert got == sorted({"bad.llmll", full[0], full[25], full[50]})


@pytest.mark.parametrize("name, text", [("bad.llmll", "(ok)\n"), ("good.llmll", "(BAD)\n")])
def test_f2_a_corpus_needs_both_verdicts(tmp_path, name, text):
    """Only SAFE, or only refuted, on the whole corpus is a failure. Kills: `any verdict`."""
    bench = Bench(tmp_path)
    bench.track(name, text)
    cc = bench.compiler()
    r = bench.run(cc, cc, "--allow-same-binary")
    assert r.returncode == 1, r.stdout + r.stderr
    assert "gave no SAFE or no refuted verdict in mode text" in r.stdout, r.stdout
    assert _last(r) == "emit_equiv: listed 2, compared 2, different 0, not compared 0"
