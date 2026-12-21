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
- STRING-RESULT-FRAG-1 (step 5): each string builtin (`string-concat`,
  `string-slice`, `string-char-at`, `string-lower`, `string-upper`,
  `string-trim`, `int-to-string`) in a body gives a fresh result whose
  assumed post is its length lemma from the same table, with no content
  fact. `string-slice` clamps both ends, `string-char-at` is one character in
  range and empty outside it; `string-trim` and `int-to-string` are bounds
  (`0 <= strLen(r) <= strLen(s)`, `strLen(r) >= 1`), so a refutation resting
  on one is an abstraction fallback, never a refutation (edge case 8). With
  the `string-slice` lemma a `(decreases (string-length s))` recursion on a
  suffix proves its descent (DECREASES-IF-GUARD-1). A pre or post that calls
  a string builtin is unchanged in this step.
- String concatenation in a clause (step 6, edge case 6): a body
  `string-concat` also reflects onto the uninterpreted symbol `llmllStrCat`
  (`r = llmllStrCat(a, b)`), and a binary `string-concat` in a clause
  translates to the same symbol, with its length lemma injected under a
  trivially true guard (family `string-concat-length`). `llmllStrCat` is a
  seed of the abstraction cone, also when it occurs only in a clause, so a
  refutation resting on it (a swapped argument, a unit or associativity law)
  is an abstraction fallback, while one resting only on lengths is refuted.
  No other builtin gets a clause arm.
- Map arguments (step 7, TABULATE-MAP-ARG-1 and MAP-PUT-LET-1): a map
  argument to a user call or to a `bytes-tabulate` generator, a split
  variable or a pure map term (a `map-put` / `map-empty` chain over call-free
  operands), passes as its component pair, and the callee's pre and post are
  substituted by component; a generator's pre stays a call-site obligation
  (T2, `gen-pre:<g>`). In a map-returning body, a `let` whose right side calls
  a contracted callee returning a map is one step of the chain: its pre is
  proved there and its post assumed after it. A key or value from a user call
  stays out, and value classes stay int, bool and string.
- Per-function disclosure (step 8): each function's trust-report entry
  names, in `builtin_axioms`, every length lemma its verdict rests on, one
  row per builtin, with each conjunct tagged `lemma` (exact), `bound` (a
  bound, never exact) or `reflection` (the `llmllStrCat` definition); a
  clause-side concat lemma is the ground-fact family `string-concat-length`.
  The text line of a row with a bound part reads `; bound` inside its
  brackets, before the ASSUMED note. `trust_report_version` is 1.14.0.
- Stamp (step 9): a sidecar this batch writes carries
  `checker_soundness_version` "19", so a "18" sidecar (v0.48.0, computed
  without the length lemmas) is rechecked, never reused.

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


def _notverified(tmp_path, src, fn):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert "SOLVER ERROR" not in out, out
    if code == 1:
        assert "— REFUTED" in out, out
    else:
        assert fn not in _line_names(out, "body-faithful"), out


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


# ---- step 5: STRING-RESULT-FRAG-1, DECREASES-IF-GUARD-1 descent ---------------

def test_s_len_safe(tmp_path):
    _safe(tmp_path, B5 / "s_len.llmll",
          faithful=["sc", "s52", "sm31", "s0k", "sca", "scz", "slo", "sup"])


def test_s_sg_refuted(tmp_path):
    _refuted(tmp_path, B5 / "sg.llmll")


def test_s_sg_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "sg.llmll")


def test_s_s52_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "s52_bug.llmll")


def test_s_s52_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "s52_bug.llmll")


def test_s_sm31_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "sm31_bug.llmll")


def test_s_sm31_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "sm31_bug.llmll")


def test_s_s0k_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "s0k_bug.llmll")


def test_s_s0k_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "s0k_bug.llmll")


def test_s_sca_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "sca_bug.llmll")


def test_s_sca_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "sca_bug.llmll")


def test_s_scz_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "scz_bug.llmll")


def test_s_scz_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "scz_bug.llmll")


def test_s_ca_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "ca_bug.llmll")


def test_s_ca_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "ca_bug.llmll")


def test_s_slo_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "slo_bug.llmll")


def test_s_slo_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "slo_bug.llmll")


def test_s_up_bug_refuted(tmp_path):
    # Edge case 4 at the verifier: "straße" upper-cases to length 6.
    _refuted(tmp_path, B5 / "up_bug.llmll")


def test_s_up_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "up_bug.llmll")


def test_s_i7(tmp_path):
    name = _copy(tmp_path, AOC / "verifier" / "i7_string_build.llmll")
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "SOLVER ERROR" not in out, out
    assert "rep-post" in _line_names(out, "body-faithful"), out
    data = json.loads((tmp_path / (name + ".verified.json")).read_text())
    assert data.get("rep-post", {}).get("post", {}).get("termination_verified") is True, data
    # rep-nopost has no post: B3 (NOPOST-BODY-VC-1), out of scope.
    assert "rep-nopost" in _line_names(out, "body-fallback"), out
    assert re.search(r"'rep-nopost' .*?\(no-post\)", out), out
    assert "app:string-concat" not in out, out


def test_s_rep_exact_safe(tmp_path):
    _safe(tmp_path, B5 / "rep_exact.llmll", faithful=["rep-post"], term=["rep-post"])


def test_s_rep_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "rep_bug.llmll")


def test_s_rep_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "rep_bug.llmll")


def test_s_i8(tmp_path):
    _safe(tmp_path, AOC / "verifier" / "i8_int_to_string.llmll", faithful=["show"])


def test_s_i8_bug_abstraction(tmp_path):
    # A bound never refutes.
    _abstr(tmp_path, B5 / "i8_bug.llmll", "show", "int-to-string")


def test_s_i8_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "i8_bug.llmll")


def test_s_dg_abstraction(tmp_path):
    # Edge case 8: a correct program, must not be refuted.
    _abstr(tmp_path, B5 / "dg.llmll", "digits", "int-to-string")


def test_s_dg_ok_safe(tmp_path):
    _safe(tmp_path, B5 / "dg_ok.llmll", faithful=["digits"])


def test_s_dg_bug_abstraction(tmp_path):
    _abstr(tmp_path, B5 / "dg_bug.llmll", "digits", "int-to-string")


def test_s_dg_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "dg_bug.llmll")


def test_s_e6c_abstraction(tmp_path):
    # The content of a string-concat result stays abstract.
    _abstr(tmp_path, B5 / "e6c.llmll", "cc2", "string-concat")


def test_s_e6c_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "e6c.llmll")


def test_s_tr_safe(tmp_path):
    _safe(tmp_path, B5 / "tr.llmll", faithful=["tr"])


def test_s_tr_exact_abstraction(tmp_path):
    _abstr(tmp_path, B5 / "tr_exact.llmll", "tr", "string-trim")


def test_s_tr_exact_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "tr_exact.llmll")


def test_s_slen_safe(tmp_path):
    _safe(tmp_path, B5 / "slen.llmll", faithful=["slen"], term=["slen"])


def test_s_slen_bug_noterm(tmp_path):
    _noterm(tmp_path, B5 / "slen_bug.llmll", "sl0")


def test_s_slen_step_pbt_fail(tmp_path):
    # User decision 4: the descent step of sl0 fails `llmll test` in bounded
    # time (the recursion itself does not terminate).
    name = _copy(tmp_path, B5 / "slen_step.llmll")
    r = subprocess.run([os.environ["LLMLL_BIN"], "test", name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=60)
    out = r.stdout + r.stderr
    assert r.returncode == 1, out
    assert "❌ Failed:  1" in out, out


def test_s_len_det(tmp_path):
    _det(tmp_path, B5 / "s_len.llmll")


# ---- step 6: string-concat in a clause (edge case 6) ------------------------

def test_c_e6_safe(tmp_path):
    # Edge case 6, first half: the body's reflection r = llmllStrCat(a, b)
    # meets the clause term llmllStrCat(a, b) by equality.
    _safe(tmp_path, B5 / "e6.llmll", faithful=["f"])


def test_c_e6_swap_abstraction(tmp_path):
    # F2: the swapped-argument twin is not verified, and not refuted: the
    # refutation rests on the uninterpreted llmllStrCat, a seed.
    _abstr(tmp_path, B5 / "e6_swap.llmll", "f", "string-concat")


def test_c_e6_swap_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "e6_swap.llmll")


def test_c_e6_len_refuted(tmp_path):
    # The length-only twin rests on the exact length lemma alone.
    _refuted(tmp_path, B5 / "e6_len.llmll")


def test_c_e6_len_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "e6_len.llmll")


def test_c_e6_unit_abstraction(tmp_path):
    # A true post whose only partial term is the clause symbol: the
    # seed-by-name trigger marks it, so it is never a false refutation.
    _abstr(tmp_path, B5 / "e6_unit.llmll", "ce", "string-concat")


def test_c_e6_unit_l_abstraction(tmp_path):
    _abstr(tmp_path, B5 / "e6_unit_l.llmll", "cl", "string-concat")


def test_c_e6_cl_len_safe(tmp_path):
    # The clause-side length lemma (family string-concat-length).
    _safe(tmp_path, B5 / "e6_cl_len.llmll", faithful=["g"])


def test_c_e6_cl_len_bug_abstraction(tmp_path):
    _abstr(tmp_path, B5 / "e6_cl_len_bug.llmll", "g", "string-concat")


def test_c_e6_cl_len_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "e6_cl_len_bug.llmll")


def test_c_e6_assoc_abstraction(tmp_path):
    # F3: llmllStrCat is not the solver's string concatenation, so
    # associativity is not provable, and its refutation is not a run.
    _abstr(tmp_path, B5 / "e6_assoc.llmll", "fa", "string-concat")


def test_c_e6_char_fallback(tmp_path):
    # Edge case 6, second half: string-char-at has no clause arm, so the
    # function falls back at the clause, not at the cone.
    _fallback(tmp_path, B5 / "e6_char.llmll", "fc", "contract-post-outside-fragment",
              has=["app:string-char-at"])


# ---- step 7: map arguments (TABULATE-MAP-ARG-1, MAP-PUT-LET-1) --------------

def test_m_i10(tmp_path):
    out = _safe(tmp_path, AOC / "verifier" / "i10_tabulate_map.llmll",
                faithful=["g1", "mk1", "g2", "mk2", "mk3"])
    assert "call-pre unchecked: mk2 -> g2" not in out, out


def test_m_e7_refuted(tmp_path):
    # Edge case 7: the generator's pre (map-has m i) is owed at every index
    # (T2), and the caller's pre gives only key 0. The CLI renders the
    # constraint tag gen-pre:g3 as "the pre of generator 'g3' ... (T2)".
    _refuted(tmp_path, B5 / "e7.llmll", text="the pre of generator 'g3' is not proved")


def test_m_e7_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "e7.llmll")


def test_m_e7_ok_safe(tmp_path):
    _safe(tmp_path, B5 / "e7_ok.llmll", faithful=["g4", "mko", "mkp"])


def test_m_e7_val_safe(tmp_path):
    # The generator's pre reads a map value, (map-get m 0): T2 is proved only
    # if the map argument passes its value component too (a variable in mkv,
    # a pure map term in mkq).
    _safe(tmp_path, B5 / "e7_val.llmll", faithful=["g5", "mkv", "mkq"])


def test_m_e7_val_refuted(tmp_path):
    # Twin: the caller's pre does not bound the value at key 0, so T2 fails.
    _refuted(tmp_path, B5 / "e7_val_bug.llmll", text="the pre of generator 'g5' is not proved")
    _pbt_fail(tmp_path, B5 / "e7_val_bug.llmll")


def test_m_m1_safe(tmp_path):
    # M7 (MAP-PUT-LET-1 step 0): every shape of the probe discharges.
    _safe(tmp_path, B5 / "m1.llmll",
          faithful=["wr", "rd", "xc", "xl", "xp", "xpl", "pl", "ch"])


def test_m_xp_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "xp_bug.llmll")


def test_m_xp_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "xp_bug.llmll")


def test_m_ch_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "ch_bug.llmll")


def test_m_ch_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "ch_bug.llmll")


def test_m_chp_bug_refuted(tmp_path):
    # The chain's call step owes wr2's pre.
    _refuted(tmp_path, B5 / "chp_bug.llmll")


def test_m_chp_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "chp_bug.llmll")


def test_m_b5_build(tmp_path):
    _safe(tmp_path, AOC / "frontend" / "b5_build.llmll",
          faithful=["bm", "bl", "bc"], term=["bm", "bl", "bc"])


def test_m_bm_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "bm_bug.llmll")


def test_m_bm_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "bm_bug.llmll")


def test_m_b5_mapput2(tmp_path):
    _safe(tmp_path, AOC / "frontend" / "b5_mapput2.llmll",
          faithful=["sz", "q", "q2", "bm2"], term=["bm2"])


def test_m_bm2_bug_refuted(tmp_path):
    _refuted(tmp_path, B5 / "bm2_bug.llmll")


def test_m_bm2_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "bm2_bug.llmll")


def test_m_q_bug_notverified(tmp_path):
    _notverified(tmp_path, B5 / "q_bug.llmll", "qb")


def test_m_q_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "q_bug.llmll")


def test_m_ms_fallback(tmp_path):
    # A map value from a user call stays out.
    _fallback(tmp_path, B5 / "ms.llmll", "ms", "body-outside-fragment",
              has=["app:map-put"])


def test_m_e0_safe(tmp_path):
    # I28: (map-empty) as a bare call argument.
    _safe(tmp_path, B5 / "e0.llmll", faithful=["sz", "e0"])


def test_m_e0_bug_refuted(tmp_path):
    out = _refuted(tmp_path, B5 / "e0_bug.llmll")
    assert "e0b" in out, out


def test_m_e0_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "e0_bug.llmll")


def _i51(out, code, fn):
    """'fallback', 'faithful' or None for the I51 shape's function fn."""
    m = re.search(r"W-BODY-FALLBACK: '" + re.escape(fn) + r"' .*?\(body-outside-fragment\)"
                  r".*?Refused by: ([^\n]*?)\.\s*$", out, re.M)
    fb = bool(m) and "app:map-put" in [x.strip() for x in m.group(1).split(",")]
    ft = fn in _line_names(out, "body-faithful") and "— SAFE" in out and code == 0
    if fb and not ft:
        return "fallback"
    if ft and not fb:
        return "faithful"
    return None


def test_m_i51_fill(tmp_path):
    # D12: I51 is recorded, not pinned: the base fallback, or faithful and SAFE.
    name = _copy(tmp_path, B5 / "i51_fill.llmll")
    code, out = _run(tmp_path, ["verify", name])
    assert "SOLVER ERROR" not in out, out
    assert "— REFUTED" not in out, out
    assert code == 0, out
    verdict = _i51(out, code, "fill")
    assert verdict is not None, out
    print(f"I51: {verdict}")


def test_m_i51_bug(tmp_path):
    # fill_b is never verified; if fill is faithful, fill_b must be refuted.
    a = tmp_path / "a"
    b = tmp_path / "b"
    a.mkdir()
    b.mkdir()
    na = _copy(a, B5 / "i51_fill.llmll")
    ca, oa = _run(a, ["verify", na])
    nb = _copy(b, B5 / "i51_bug.llmll")
    cb, ob = _run(b, ["verify", nb])
    assert "SOLVER ERROR" not in ob, ob
    refuted = cb == 1 and re.search(r"— REFUTED.*fill_b", ob) is not None
    fellback = cb == 0 and "W-BODY-FALLBACK: 'fill_b'" in ob
    assert refuted or fellback, ob
    if _i51(oa, ca, "fill") == "faithful":
        assert refuted, ob


def test_m_i51_bug_pbt_fail(tmp_path):
    _pbt_fail(tmp_path, B5 / "i51_bug.llmll")


# ---------------------------------------------------------------------------
# Step 8: per-function lemma disclosure (D10)
# ---------------------------------------------------------------------------

def _axioms(entry, builtin):
    return [a for a in entry.get("builtin_axioms", []) if a["builtin"] == builtin]


def test_d_rows(tmp_path):
    name = _copy(tmp_path, B5 / "disc.llmll")
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", "--trust-report", name],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode == 0, r.stdout + r.stderr
    doc = json.loads(r.stdout)
    tr = doc["trust_report"]
    assert tr["trust_report_version"] == "1.14.0", tr.get("trust_report_version")
    by = {e["name"]: e for e in tr["entries"]}
    tags = lambda row: [c["tag"] for c in row["conjuncts"]]
    lt = _axioms(by["count"], "list-tail")
    assert len(lt) == 1 and tags(lt[0]) == ["lemma", "lemma"], by["count"]
    its = _axioms(by["digits"], "int-to-string")
    assert len(its) == 1 and tags(its[0]) and all(t == "bound" for t in tags(its[0])), by["digits"]
    lf = _axioms(by["lf"], "list-filter")
    assert len(lf) == 1 and tags(lf[0]) and all(t == "bound" for t in tags(lf[0])), by["lf"]
    sc = _axioms(by["sc"], "string-concat")
    assert len(sc) == 1 and "lemma" in tags(sc[0]), by["sc"]
    f = _axioms(by["f"], "string-concat")
    assert len(f) == 1 and "reflection" in tags(f[0]) and "lemma" in tags(f[0]), by["f"]
    assert "string-concat-length" in by["g"].get("ground_fact_families", []), by["g"]


def test_d_text(tmp_path):
    name = _copy(tmp_path, B5 / "disc.llmll")
    code, out = _run(tmp_path, ["verify", "--trust-report", name])
    assert code == 0, out
    assert "≈ assumes list-tail" in out, out
    lines = [ln.lstrip(" ") for ln in out.splitlines()
             if ln.lstrip(" ").startswith("≈ assumes int-to-string")]
    assert len(lines) == 1, out
    assert "; bound]" in lines[0], lines[0]
    assert lines[0].endswith("(ASSUMED, not proved: it rides codegen_semantics_version)"), lines[0]


def test_d_stamp(tmp_path):
    _safe(tmp_path, B5 / "rl_count.llmll", faithful=["count"])
    data = json.loads((tmp_path / "rl_count.llmll.verified.json").read_text())
    assert data.get("checker_soundness_version") == "22", data
