"""AoC batch B5: container length facts.

Plan: /Volumes/MindExt/llmll-worktrees/loop-runs/aoc-b5/plan.md, section
"Test harness". Design: docs/design/container-length-proposal.md (Rev 1).

- LIST-LEN-AXIOM-1 (step 3): each list builtin (`list-empty` and `[]`,
  `list-prepend`, `list-append`, `list-reverse`, `list-sort`, `list-sort-by`,
  `list-map`, `list-filter`, `range`) gives a fresh result whose assumed post
  is a length lemma from the one lemma table (`LLMLL.ContainerLength`), with
  no content fact. The exact rows state `listLen(r) = rhs`; `list-filter` is
  a bound (`0 <= listLen(r) <= listLen(xs)`), never read as exact, so a
  refutation resting on it is an abstraction fallback. A nested call or a
  call argument is hoisted first (ANF), a function argument is never
  translated (it keeps its call-pre edge), and a list-returning function whose
  tail is such a call is body-faithful.
- LIST-TAIL-MATCH-1 (step 4): `list-tail`, `list-head` and `list-nth` as the
  direct scrutinee of a Success/Error match get both arm lemmas of the table,
  each guarded by the match tag, so it holds only in its own arm. The payload
  content stays abstract (a refutation that reads it is an abstraction
  fallback), and the cone reads `list-tail`'s guarded equation as the
  payload's length only. A Result builtin anywhere else (under `unwrap-or`,
  or as a `let` right side) has no arm and falls back as before.

Every cell copies its program into `tmp_path` and runs there, so no
`.verified.json` is written in the repo. Each SAFE cell has a REFUTED or
not-verified twin, and each bug twin a PBT_FAIL cell (`llmll test` does not
check a post, so the twins state the false property in a `check`).
"""
import json
import os
import pathlib
import re
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN"), reason="set LLMLL_BIN to a built llmll")

TIMEOUT_S = 300
HERE = pathlib.Path(__file__).resolve().parent / "fixtures"
B5 = HERE / "aoc_b5"
AOC = HERE / "aoc2026"

SAFE_FORBID = ["assumed, not proved", "W-BODY-FALLBACK", "exceeded 4096 path limit",
               "SOLVER ERROR", "ERROR:", "W-DECREASES-UNDISCHARGED", "W-FQ-FREEVAR"]


def _run(tmp, args):
    r = subprocess.run([os.environ["LLMLL_BIN"], *args], cwd=tmp,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    return r.returncode, r.stdout + r.stderr


def _copy(tmp_path, src):
    shutil.copy(src, tmp_path / src.name)
    return src.name


def _line_names(out, label):
    names = set()
    for ln in out.splitlines():
        s = ln.strip()
        if s.startswith(label + ":"):
            names.update(x.strip() for x in s.split(":", 1)[1].split(",") if x.strip())
    return names


def _safe(tmp_path, src, faithful=(), term=()):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "— SAFE" in out, out
    for bad in SAFE_FORBID:
        assert bad not in out, (bad, out)
    assert set(faithful) <= _line_names(out, "body-faithful"), out
    if term:
        data = json.loads((tmp_path / (name + ".verified.json")).read_text())
        for fn in term:
            assert data.get(fn, {}).get("post", {}).get("termination_verified") is True, (fn, data)
    return out


def _refuted(tmp_path, src, text=None):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 1, out
    assert "— REFUTED" in out, out
    assert "SOLVER ERROR" not in out, out
    assert "exceeded 4096 path limit" not in out, out
    if text is not None:
        assert text in out, out
    return out


def _pbt_fail(tmp_path, src):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["test", name])
    assert code == 1, out
    assert "❌ Failed:  1" in out, out


def _abstr(tmp_path, src, fn, builtin):
    """Exit 0, not refuted, and the refutation is withdrawn as an abstraction
    fallback naming the builtin (the format of a string-from-code content
    refutation)."""
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "— REFUTED" not in out, out
    assert "SOLVER ERROR" not in out, out
    assert f"abstraction fallback: {fn} (abstraction:app:{builtin})" in out, out
    return out


# ---- step 3: LIST-LEN-AXIOM-1 ------------------------------------------------

def test_l_len_safe(tmp_path):
    _safe(tmp_path, B5 / "l_len.llmll",
          faithful=["neg", "inc", "le", "lb", "lp", "la", "lrv", "lso", "lsb", "lmp", "rg"])


def test_l_ret_safe(tmp_path):
    _safe(tmp_path, B5 / "l_ret.llmll", faithful=["lr", "lpr"])


def test_l_le_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "le_bug.llmll")


def test_l_le_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "le_bug.llmll")


def test_l_lb_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lb_bug.llmll")


def test_l_lb_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lb_bug.llmll")


def test_l_lp_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lp_bug.llmll")


def test_l_lp_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lp_bug.llmll")


def test_l_la_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "la_bug.llmll")


def test_l_la_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "la_bug.llmll")


def test_l_lr_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lr_bug.llmll")


def test_l_lr_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lr_bug.llmll")


def test_l_lso_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lso_bug.llmll")


def test_l_lso_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lso_bug.llmll")


def test_l_lsb_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lsb_bug.llmll")


def test_l_lsb_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lsb_bug.llmll")


def test_l_lm_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lm_bug.llmll")


def test_l_lm_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lm_bug.llmll")


def test_l_rg_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "rg_bug.llmll")


def test_l_rg_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "rg_bug.llmll")


def test_l_lr_ret_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lr_ret_bug.llmll")


def test_l_lr_ret_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lr_ret_bug.llmll")


def test_l_lpr_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "lpr_bug.llmll")


def test_l_lpr_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lpr_bug.llmll")


def test_l_lf_safe(tmp_path):
    _safe(tmp_path, B5 / "lf.llmll", faithful=["pos", "lf"])


def test_l_lf_exact_abstraction(tmp_path):
    # Must not refute: a refutation resting on the list-filter bound falls back.
    _abstr(tmp_path, B5 / "lf_exact.llmll", "lf", "list-filter")


def test_l_lf_exact_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "lf_exact.llmll")


def test_l_b5_build(tmp_path):
    name = _copy(tmp_path, AOC / "frontend" / "b5_build.llmll")
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "— SAFE" in out, out
    assert "SOLVER ERROR" not in out, out
    assert {"bl", "bc"} <= _line_names(out, "body-faithful"), out
    data = json.loads((tmp_path / (name + ".verified.json")).read_text())
    assert data.get("bl", {}).get("post", {}).get("termination_verified") is True, data


def test_l_bl_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "bl_bug.llmll")


def test_l_bl_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "bl_bug.llmll")


def test_l_lm_pre(tmp_path):
    name = _copy(tmp_path, B5 / "lm_pre.llmll")
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "— SAFE" in out, out
    assert "SOLVER ERROR" not in out, out
    assert "lmp" in _line_names(out, "body-faithful"), out
    assert "call-pre unchecked: lmp -> nn" in out, out
    code, out = _run(tmp_path, ["verify", "--strict-verified-core", name])
    assert code == 1, out
    assert "not checked against the callee's pre" in out, out


# ---- step 4: LIST-TAIL-MATCH-1 -----------------------------------------------

def _noterm(tmp_path, src, fn):
    """The measure is not proved: no solver error, no sidecar
    termination_verified for fn, and the output names fn with
    measure-not-decreasing or W-DECREASES-UNDISCHARGED."""
    name = _copy(tmp_path, src)
    _, out = _run(tmp_path, ["verify", "--trust-report", name])
    assert "SOLVER ERROR" not in out, out
    side = tmp_path / (name + ".verified.json")
    if side.exists():
        data = json.loads(side.read_text())
        assert data.get(fn, {}).get("post", {}).get("termination_verified") is not True, data
    assert re.search(re.escape(fn) + r"[\s\S]*?measure-not-decreasing", out) \
        or f"W-DECREASES-UNDISCHARGED: '{fn}'" in out, out


def _nocrash(tmp_path, src):
    name = _copy(tmp_path, src)
    _, out = _run(tmp_path, ["verify", name])
    for bad in ["SOLVER ERROR", "Cannot unify", "W-FQ-FREEVAR", "— REFUTED"]:
        assert bad not in out, (bad, out)
    return out


def _fallback(tmp_path, src, fn, cause, has=(), lacks=()):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    m = re.search(r"W-BODY-FALLBACK: '" + re.escape(fn) + r"' .*?\(" + re.escape(cause)
                  + r"\).*?Refused by: ([^\n]*?)\.\s*$", out, re.M)
    assert m, out
    labels = [x.strip() for x in m.group(1).split(",")]
    for h in has:
        assert h in labels, (h, labels, out)
    for lk in lacks:
        assert lk not in labels, (lk, labels, out)


def _det(tmp_path, src):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", "--trust-report", "--determinacy", name])
    assert code == 0, out
    assert "— SAFE" in out, out
    assert "SOLVER ERROR" not in out, out


def test_r_count_safe(tmp_path):
    # Edge case 1: the Success lemma gives the descent listLen(t) < listLen(xs).
    _safe(tmp_path, B5 / "rl_count.llmll", faithful=["count"], term=["count"])


def test_r_rl_count_bug_refuted(tmp_path):
    # Rests on the Error-arm lemma (listLen(xs) = 0); the guarded Success
    # equation names only L#t, so the cone does not mark it.
    _refuted(tmp_path, B5 / "rl_count_bug.llmll")


def test_r_rl_count_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "rl_count_bug.llmll")


def test_r_rl_desc_bug_noterm(tmp_path):
    _noterm(tmp_path, B5 / "rl_desc_bug.llmll", "cnt2")


def test_r_rl_desc_step_pbt_fail(tmp_path):
    # User decision 4: the descent step of cnt2 fails `llmll test` in bounded
    # time (the recursion itself does not terminate).
    name = _copy(tmp_path, B5 / "rl_desc_step.llmll")
    r = subprocess.run([os.environ["LLMLL_BIN"], "test", name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=60)
    out = r.stdout + r.stderr
    assert r.returncode == 1, out
    assert "❌ Failed:  1" in out, out


def test_r_pe_safe(tmp_path):
    _safe(tmp_path, B5 / "pe.llmll", faithful=["pe"])


def test_r_pe_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "pe_bug.llmll")


def test_r_pe_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "pe_bug.llmll")


def test_r_po_safe(tmp_path):
    _safe(tmp_path, B5 / "po.llmll", faithful=["po"])


def test_r_po_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "po_bug.llmll")


def test_r_po_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "po_bug.llmll")


def test_r_hd_refuted(tmp_path):
    # Edge case 9 (must fail): list-head's Error lemma gives listLen(xs) = 0.
    _refuted(tmp_path, B5 / "hd.llmll")


def test_r_hd_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "hd.llmll")


def test_r_hd_ok_safe(tmp_path):
    _safe(tmp_path, B5 / "hd_ok.llmll", faithful=["hd"])


def test_r_nn_safe(tmp_path):
    # Edge case 5: a negative index is never in range.
    _safe(tmp_path, B5 / "nn.llmll", faithful=["nn"])


def test_r_nn_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "nn_bug.llmll")


def test_r_nn_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "nn_bug.llmll")


def test_r_hc_abstraction(tmp_path):
    # The payload h is a seed: a refutation that reads it falls back.
    _abstr(tmp_path, B5 / "hc.llmll", "hc", "list-head")


def test_r_hc_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "hc.llmll")


def test_r_rl_let_fallback(tmp_path):
    # The let-bound scrutinee stays out (plan D7).
    _nocrash(tmp_path, B5 / "rl_let.llmll")
    _fallback(tmp_path, B5 / "rl_let.llmll", "cl", "body-outside-fragment",
              has=["app:list-tail"])


def test_r_b5_access(tmp_path):
    # unwrap-or stays out (user decision 3).
    for fn in ["h", "n", "t"]:
        _fallback(tmp_path, AOC / "frontend" / "b5_access.llmll", fn,
                  "body-outside-fragment", has=["app:unwrap-or"])


def test_r_b5_rec(tmp_path):
    name = _copy(tmp_path, AOC / "frontend" / "b5_rec.llmll")
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "SOLVER ERROR" not in out, out
    assert "sm" in _line_names(out, "body-faithful"), out
    data = json.loads((tmp_path / (name + ".verified.json")).read_text())
    assert data.get("sm", {}).get("post", {}).get("termination_verified") is True, data
    _fallback(tmp_path, AOC / "frontend" / "b5_rec.llmll", "cnt",
              "body-outside-fragment", has=["app:unwrap-or"])


def test_r_sm_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "sm_bug.llmll")


def test_r_sm_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "sm_bug.llmll")


def test_r_count_det(tmp_path):
    _det(tmp_path, B5 / "rl_count.llmll")


def test_r_count_strict(tmp_path):
    name = _copy(tmp_path, B5 / "rl_count.llmll")
    code, out = _run(tmp_path, ["verify", "--strict-verified-core", name])
    assert code == 0, out
