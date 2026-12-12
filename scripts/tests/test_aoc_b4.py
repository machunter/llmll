"""AoC batch B4 (IF-TERM): an `if` outside the tail of a body.

Plan: /Volumes/MindExt/llmll-worktrees/loop-runs/aoc-b4/plan.md, section
"Test harness". Design: docs/design/if-term-proposal.md.

- R1, IF-ARG-1 (step 1): an `if` in argument or operand position is lifted to
  a fresh `let` whose right side is the whole `if` in tail form, so the
  existing path split translates it. Its condition is atomized, an arm is
  never hoisted out of its branch (a call in an arm owes its pre only on its
  own path), and the lift never enters a lambda body. A short-circuit operator
  whose later operand holds an `if` is lowered to nested `if`s first.
- R2, PATH-CAP-TERM-1 (step 2): a let-bound `if` whose condition and arms are
  all pure (one predicate, `isPureIfArm`) and whose arms are both int or both
  bool is one binding, not two paths: an `ite` at int, and
  `((not c) || a) && (c || b)` at bool (never an `ite` at bool, never `=>`).
  A string, an arm with a call or a variable divisor, and a tail `if` keep
  the path split, so the 4096-path cap stays for call arms.
- CONTRACT-IF-1 (step 3): an `if` in a `pre` or `post` translates at int (an
  `ite`) and at bool (the same `((not g) || a) && (g || b)` form), with the
  sort read from the arm terms; any other sort, or an arm such as a map read,
  still falls back with `if`. Each arm's definedness obligation is owed only
  under its own branch condition, and such a clause joins the auto fragment
  (`qf_lia`) unless an arm holds a product or a variable divisor.
- MAP-IF-1, maps (step 4): a map- or bytes-typed function gets the array
  encoding from its signature, not only from an array op. A map parameter at
  a tail leaf beside a map-returning call leaf is pinned to its own `$has` /
  `$val` components under its own path guard, so the `if` is body-faithful.
  An operand, argument or let right side naming a map parameter is translated
  as before (whole-map `=` and a let alias of a map still fall back).
- MAP-IF-1, bytes (step 5): a bytes parameter at a tail leaf is a body leaf,
  equated with `result` at the byte-array sort, so a bytes `if` with a
  parameter arm beside a `bytes-set` or call arm is body-faithful, each leaf
  under its own path guard. An operand naming a bytes parameter (`(= b o)`)
  is translated as before and still falls back.
- DECREASES-IF-GUARD-1, guard half (step 6): `(string-length s)`,
  `(list-length xs)` and `(string-empty? s)` in an `if` guard translate to
  `strLen` / `listLen` (and `strLen(s) = 0`) when the argument is a variable
  of the string or list sort, so such an `if` is path-split instead of a
  fallback. Any other argument keeps the fallback; no length fact is added.
  A string-code-at read under such a guard is then faithful too (g2b `cr`).
- Step 7: the verdicts above changed, so the sidecar epoch
  `checker_soundness_version` is "18"; a sidecar written by this build carries
  it, and an older "17" sidecar is rechecked.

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
B4 = HERE / "aoc_b4"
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


def _nocrash(tmp_path, src):
    name = _copy(tmp_path, src)
    _, out = _run(tmp_path, ["verify", name])
    for bad in ["SOLVER ERROR", "Cannot unify", "W-FQ-FREEVAR", "— REFUTED"]:
        assert bad not in out, (bad, out)
    return out


def _notverified(tmp_path, src, fn):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert "SOLVER ERROR" not in out, out
    if code == 1:
        assert "— REFUTED" in out, out
    else:
        assert fn not in _line_names(out, "body-faithful"), out


def _pbt_fail(tmp_path, src):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["test", name])
    assert code == 1, out
    assert "❌ Failed:  1" in out, out


# ---- step 1: R1 (IF-ARG-1) -------------------------------------------------

def test_r1_f3_safe(tmp_path):
    _safe(tmp_path, AOC / "frontend" / "f3.llmll", faithful=["f", "fl", "r"], term=["r"])


def test_r1_sort_arg_nocrash(tmp_path):
    out = _nocrash(tmp_path, B4 / "sort_arg.llmll")
    for fn in ["sa", "ba", "ma"]:
        for m in re.finditer(r"W-BODY-FALLBACK: '" + fn + r"' .*?Refused by: ([^.]*)\.", out):
            assert m.group(1).strip(), (fn, out)


def test_r1_ifarg_min_safe(tmp_path):
    _safe(tmp_path, B4 / "ifarg_min.llmll", faithful=["g"])


def test_r1_ifarg_min_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "ifarg_min_bug.llmll")


def test_r1_ifarg_min_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ifarg_min_bug.llmll")


def test_r1_e1_call_arm_safe(tmp_path):
    _safe(tmp_path, B4 / "e1_call_arm.llmll", faithful=["g", "f"])


def test_r1_e1_call_arm_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "e1_call_arm_bug.llmll")


def test_r1_e1_call_arm_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e1_call_arm_bug.llmll")


def test_r1_sc_and_if_safe(tmp_path):
    _safe(tmp_path, B4 / "sc_and_if.llmll", faithful=["sc"])


def test_r1_sc_and_if_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "sc_and_if_bug.llmll")


def test_r1_sc_and_if_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "sc_and_if_bug.llmll")


def test_r1_i5_maphas_safe(tmp_path):
    _safe(tmp_path, B4 / "i5_maphas.llmll", faithful=["cnt"])


def test_r1_i5_maphas_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "i5_maphas_bug.llmll")


def test_r1_i5_maphas_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "i5_maphas_bug.llmll")


def test_r1_sum_arg_nocrash(tmp_path):
    _nocrash(tmp_path, B4 / "sum_arg.llmll")


def test_r1_r_post_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "r_post_bug.llmll")


def test_r1_r_post_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "r_post_bug.llmll")


def test_r1_r_desc_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "r_desc_bug.llmll")


def test_r1_ctor_ifarg_safe(tmp_path):
    _safe(tmp_path, B4 / "ctor_ifarg.llmll", faithful=["wrap"])


def test_r1_ctor_ifarg_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "ctor_ifarg_bug.llmll",
             text="the payload of the returned 'B' does not satisfy its declared refinement")


def test_r1_ctor_ifarg_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ctor_ifarg_bug.llmll")


def test_r1_ctor_let_bug_notverified(tmp_path):
    _notverified(tmp_path, B4 / "ctor_let_bug.llmll", "pk")


def test_r1_ctor_let_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ctor_let_bug.llmll")


def test_r1_lam_if_safe(tmp_path):
    _safe(tmp_path, B4 / "lam_if.llmll", faithful=["h", "u"])


def test_r1_lam_if_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "lam_if_bug.llmll")


def test_r1_lam_if_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "lam_if_bug.llmll")


def _det(tmp_path, src):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", "--trust-report", "--determinacy", name])
    assert code == 0, out
    assert "— SAFE" in out, out
    assert "SOLVER ERROR" not in out, out


def _cap(tmp_path, src):
    name = _copy(tmp_path, src)
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "exceeded 4096 path limit" in out, out


def _fq_text(out):
    m = re.search(r"\.fq written to (\S+\.fq)", out)
    assert m, out
    return pathlib.Path(m.group(1)).read_text()


# ---- step 2: R2 (PATH-CAP-TERM-1) ------------------------------------------

V = AOC / "verifier"


def test_r2_g3_n13_ok_safe(tmp_path):
    _safe(tmp_path, V / "g3_n13_ok.llmll", faithful=["f"])


def test_r2_g3_n13_bug_refuted(tmp_path):
    _refuted(tmp_path, V / "g3_n13_bug.llmll")


def test_r2_g3_n13_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "g3_n13_bug_pbt.llmll")


def test_r2_g3_n12_ok_safe(tmp_path):
    _safe(tmp_path, V / "g3_n12_ok.llmll")


def test_r2_g3_n11_bug_refuted(tmp_path):
    _refuted(tmp_path, V / "g3_n11_bug.llmll")


def test_r2_g3_n11_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "g3_n11_bug_pbt.llmll")


def test_r2_e3_div_guard_safe(tmp_path):
    _safe(tmp_path, B4 / "e3_div_guard.llmll", faithful=["q"])


def test_r2_e3_div_guard_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "e3_div_guard_bug.llmll")


def test_r2_e3_div_guard_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e3_div_guard_bug.llmll")


def test_r2_e3_div0_refuted(tmp_path):
    _refuted(tmp_path, B4 / "e3_div0.llmll", text="is not proved to be at least 1")


def test_r2_e3_div0_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e3_div0.llmll")


def test_r2_e5_bool_guard_safe(tmp_path):
    _safe(tmp_path, B4 / "e5_bool_guard.llmll", faithful=["h", "h2"])


def test_r2_e5_bool_guard_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "e5_bool_guard_bug.llmll")


def test_r2_e5_bool_guard_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e5_bool_guard_bug.llmll")


def test_r2_e6_str_safe(tmp_path):
    _safe(tmp_path, B4 / "e6_str.llmll")


def test_r2_e6_str_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "e6_str_bug.llmll")


def test_r2_e6_str_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e6_str_bug.llmll")


def test_r2_det_e1_call_arm(tmp_path):
    _det(tmp_path, B4 / "e1_call_arm.llmll")


def test_r2_det_g3_n13_ok(tmp_path):
    _det(tmp_path, V / "g3_n13_ok.llmll")


def test_r2_det_e3_div_guard(tmp_path):
    _det(tmp_path, B4 / "e3_div_guard.llmll")


def test_r2_cap_call13_cap(tmp_path):
    _cap(tmp_path, B4 / "cap_call13.llmll")


def test_r2_join_int_safe(tmp_path):
    _safe(tmp_path, B4 / "join_int.llmll", faithful=["f"])


def test_r2_join_int_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "join_int_bug.llmll")


def test_r2_join_int_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "join_int_bug.llmll")


def test_r2_bool_len_join_safe(tmp_path):
    out = _safe(tmp_path, B4 / "bool_len_join.llmll", faithful=["bl"])
    fq = _fq_text(out)
    assert "constant strLen" in fq, fq
    binds = [ln for ln in fq.splitlines()
             if ln.startswith("bind ") and "{ v : bool |" in ln and "strLen" in ln]
    assert binds, fq
    for ln in binds:
        assert "||" in ln and "then" not in ln and "=>" not in ln, ln


def test_r2_bool_len_join_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "bool_len_join_bug.llmll")


def test_r2_bool_len_join_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "bool_len_join_bug.llmll")


def test_r2_join_boolvar_safe(tmp_path):
    _safe(tmp_path, B4 / "join_boolvar.llmll", faithful=["jb"])


def test_r2_join_boolvar_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "join_boolvar_bug.llmll")


def test_r2_join_boolvar_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "join_boolvar_bug.llmll")


# ---- step 3: CONTRACT-IF-1 ---------------------------------------------------

MV = HERE / "mul_var_1"


def _ill(tmp_path, src):
    name = _copy(tmp_path, src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "--json", "verify", name], cwd=tmp_path,
                       capture_output=True, text=True, timeout=TIMEOUT_S)
    assert r.returncode == 1, r.stdout + r.stderr
    doc = json.loads(r.stdout)
    kinds = [d.get("kind") for d in doc.get("diagnostics", [])]
    assert "clause-ill-defined" in kinds, doc
    return doc


def _not_ill(tmp_path, src):
    name = _copy(tmp_path, src)
    _, out = _run(tmp_path, ["--json", "verify", name])
    assert "clause-ill-defined" not in out, out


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


def _frag(tmp_path, src, fn, label):
    name = _copy(tmp_path, src)
    r = subprocess.run([os.environ["LLMLL_BIN"], "verify", name, "--obligation-report"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=TIMEOUT_S)
    line = next((ln for ln in r.stdout.splitlines()
                 if ln.lstrip().startswith("{") and '"schema_version"' in ln), None)
    assert line is not None, r.stdout + r.stderr
    rep = json.loads(line.strip())
    hits = [o for o in rep.get("obligations", [])
            if o.get("kind") == "contract-obligation" and o.get("function") == fn]
    assert hits, rep
    assert any(o.get("contract_channel", {}).get("contract_fragment") == label for o in hits), hits


def test_cif_post_safe(tmp_path):
    _safe(tmp_path, B4 / "cif_post.llmll", faithful=["f"])


def test_cif_post_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "cif_post_bug.llmll")


def test_cif_post_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "cif_post_bug.llmll")


def test_cif_e4_clause_div_safe(tmp_path):
    _safe(tmp_path, B4 / "e4_clause_div.llmll", faithful=["q"])
    _not_ill(tmp_path, B4 / "e4_clause_div.llmll")


def test_cif_e4_clause_div_ill(tmp_path):
    _ill(tmp_path, B4 / "e4_clause_div_ill.llmll")


def test_cif_e4_clause_div_ill_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "e4_clause_div_ill_pbt.llmll")


def test_cif_bool_safe(tmp_path):
    _safe(tmp_path, B4 / "cif_bool.llmll")


def test_cif_bool_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "cif_bool_bug.llmll")


def test_cif_bool_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "cif_bool_bug.llmll")


def test_cif_callee_post_safe(tmp_path):
    _safe(tmp_path, B4 / "cif_callee_post.llmll", faithful=["cl", "use"])


def test_cif_callee_post_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "cif_callee_post_bug.llmll")


def test_cif_callee_post_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "cif_callee_post_bug.llmll")


def test_cif_callee_pre_safe(tmp_path):
    _safe(tmp_path, B4 / "cif_callee_pre.llmll")


def test_cif_callee_pre_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "cif_callee_pre_bug.llmll")


def test_cif_callee_pre_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "cif_callee_pre_bug.llmll")


def test_cif_a5_safe(tmp_path):
    _safe(tmp_path, MV / "a5.llmll", faithful=["mv-a5"])


def test_cif_af3_refuted(tmp_path):
    _refuted(tmp_path, MV / "af3.llmll")


def test_cif_af3_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "af3_pbt.llmll")


def test_cif_a2_nest_bug_refuted(tmp_path):
    _refuted(tmp_path, AOC / "frontend" / "a2_nest_bug.llmll")


def test_cif_a2_nest_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "a2_nest_bug_pbt.llmll")


def test_cif_str_sort_fallback(tmp_path):
    _fallback(tmp_path, B4 / "cif_str_sort.llmll", "f", "contract-post-outside-fragment", has=["if"])


def test_cif_mapsel_fallback(tmp_path):
    _fallback(tmp_path, B4 / "cif_mapsel.llmll", "f", "contract-post-outside-fragment", has=["if"])


def test_cif_bool_len_safe(tmp_path):
    _safe(tmp_path, B4 / "cif_bool_len.llmll", faithful=["bc"])


def test_cif_bool_len_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "cif_bool_len_bug.llmll")


def test_cif_bool_len_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "cif_bool_len_bug.llmll")


def test_cif_post_bug_frag_qf_lia(tmp_path):
    _frag(tmp_path, B4 / "cif_post_bug.llmll", "f", "qf_lia")


def test_cif_af3_frag_non_qf_lia(tmp_path):
    _frag(tmp_path, MV / "af3.llmll", "mv-af3", "non_qf_lia")


# ---- step 4: MAP-IF-1, maps ------------------------------------------------

def test_mapif_i4_if_map_safe(tmp_path):
    _safe(tmp_path, AOC / "verifier" / "i4_if_map.llmll", faithful=["pick", "pick-put"])


def test_mapif_pick_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "pick_bug.llmll")


def test_mapif_pick_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "pick_bug.llmll")


def test_mapif_i27_t1(tmp_path):
    name = _copy(tmp_path, B4 / "i27_t1.llmll")
    code, out = _run(tmp_path, ["verify", name])
    assert code == 0, out
    assert "SOLVER ERROR" not in out, out
    assert {"pick", "mk", "mk2", "walk"} <= _line_names(out, "body-faithful"), out
    data = json.loads((tmp_path / (name + ".verified.json")).read_text())
    assert data.get("walk", {}).get("post", {}).get("termination_verified") is True, data
    m = re.search(r"W-BODY-FALLBACK: 'build' .*?\(body-outside-fragment\).*?Refused by: ([^\n]*?)\.\s*$",
                  out, re.M)
    assert m, out
    labels = [x.strip() for x in m.group(1).split(",")]
    assert "app:map-put" in labels, (labels, out)
    assert "if" not in labels, (labels, out)


def test_mapif_i27_walk_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "i27_walk_bug.llmll")


def test_mapif_i27_walk_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "i27_walk_bug.llmll")


def test_mapif_i34_up_safe(tmp_path):
    _safe(tmp_path, B4 / "i34_up.llmll", faithful=["put1", "up"])


def test_mapif_i34_up_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "i34_up_bug.llmll")


def test_mapif_i34_up_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "i34_up_bug.llmll")


def test_mapif_up_else_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "up_else_bug.llmll")


def test_mapif_up_else_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "up_else_bug.llmll")


def _no_freevar_fallback(tmp_path, src, fn, cause, has):
    _fallback(tmp_path, src, fn, cause, has=has)
    _, out = _run(tmp_path, ["verify", src.name])
    assert "W-FQ-FREEVAR" not in out, out
    assert "SOLVER ERROR" not in out, out


def test_mapif_la_alias_fallback(tmp_path):
    _no_freevar_fallback(tmp_path, B4 / "la_alias.llmll", "la", "body-outside-fragment", ["let"])


def test_mapif_eqm_fallback(tmp_path):
    _no_freevar_fallback(tmp_path, B4 / "eqm.llmll", "eqm", "body-outside-fragment", ["app:="])


# ---- step 5: MAP-IF-1, bytes -----------------------------------------------

def test_mapifb_i15_fill_safe(tmp_path):
    _safe(tmp_path, B4 / "i15_fill.llmll", faithful=["fill"], term=["fill"])


def test_mapifb_i15_fill_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "i15_fill_bug.llmll")


def test_mapifb_i15_fill_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "i15_fill_bug.llmll")


def test_mapifb_bytes_leaf_safe(tmp_path):
    _safe(tmp_path, B4 / "bytes_leaf.llmll", faithful=["v0", "v2", "v3", "v4", "v6"])


def test_mapifb_bytes_leaf_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "bytes_leaf_bug.llmll")


def test_mapifb_bytes_leaf_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "bytes_leaf_bug.llmll")


def test_mapifb_i46_put_out_safe(tmp_path):
    _safe(tmp_path, B4 / "i46_put_out.llmll", faithful=["put-out", "w"])


def test_mapifb_i46_put_out_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "i46_put_out_bug.llmll")


def test_mapifb_i46_put_out_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "i46_put_out_bug.llmll")


def test_mapifb_sel2_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "sel2_bug.llmll")


def test_mapifb_sel2_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "sel2_bug.llmll")


def test_mapifb_mix_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "mix_bug.llmll")


def test_mapifb_mix_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "mix_bug.llmll")


def test_mapifb_mix_then_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "mix_then_bug.llmll")


def test_mapifb_mix_then_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "mix_then_bug.llmll")


def test_mapifb_sel2_then_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "sel2_then_bug.llmll")


def test_mapifb_sel2_then_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "sel2_then_bug.llmll")


def test_mapifb_wc_mix_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "wc_mix_bug.llmll")


def test_mapifb_wc_mix_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "wc_mix_bug.llmll")


def test_mapifb_beq_fallback(tmp_path):
    _no_freevar_fallback(tmp_path, B4 / "beq.llmll", "beq", "body-outside-fragment", ["app:="])


# ---- step 6: DECREASES-IF-GUARD-1, guard half --------------------------------

def test_guard_g2_faithful(tmp_path):
    # Operator decision 2026-12-11: cr is faithful too (its guard was the
    # fallback cause; the string-code-at read sits under not (i >= len)).
    _safe(tmp_path, AOC / "frontend" / "g2.llmll",
          faithful=["cc", "cr", "cn", "g2d"], term=["cc"])


def test_guard_g2_cc_desc_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "g2_cc_desc_bug.llmll")


def test_guard_g2d_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "g2d_bug.llmll")


def test_guard_g2d_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "g2d_bug.llmll")


def test_guard_ll_safe(tmp_path):
    _safe(tmp_path, B4 / "ll_guard.llmll", faithful=["ll"], term=["ll"])


def test_guard_ll_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "ll_guard_bug.llmll")


def test_guard_ll_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "ll_guard_bug.llmll")


def test_guard_se_safe(tmp_path):
    _safe(tmp_path, B4 / "se_guard.llmll", faithful=["se", "se2"])


def test_guard_se_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "se_guard_bug.llmll")


def test_guard_se_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "se_guard_bug.llmll")


def test_guard_len_nonvar_fallback(tmp_path):
    _fallback(tmp_path, B4 / "len_nonvar.llmll", "f", "body-outside-fragment")


def test_guard_g2b_cr_faithful(tmp_path):
    _safe(tmp_path, AOC / "frontend" / "g2b.llmll", faithful=["cr", "cr2"])


def test_guard_cr_bug_refuted(tmp_path):
    _refuted(tmp_path, B4 / "cr_bug.llmll")


def test_guard_cr_bug_pbt(tmp_path):
    _pbt_fail(tmp_path, B4 / "cr_bug.llmll")


# ---- step 7: checker_soundness_version 18 ----------------------------------
def test_s7_1_sidecar_stamp_18(tmp_path):
    _safe(tmp_path, B4 / "ifarg_min.llmll", faithful=["g"])
    data = json.loads((tmp_path / "ifarg_min.llmll.verified.json").read_text())
    assert data["checker_soundness_version"] == "18", data
