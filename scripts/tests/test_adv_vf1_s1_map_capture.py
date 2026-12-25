"""VERDICT-FIXES-1 step 1, adversary finding ADV-VF1S1-MAP-CAPTURE.

`expandMapLets` substitutes a pure map term for its `let` name. The guard that
stops it reads `patternBinders`, which holds only the binders of a pair pattern.
A plain `let` binder or a `match` arm binder of the same name still captures a
variable of the term, and a false post is proved. The class is "any binder
between the map term's `let` and its use rebinds a variable of the term".

Each body returns 1 (or false) at run time on an input that satisfies the pre,
and its post says 7 (or true).
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

# A pair pattern is in the body: the base compiler does not finish on these.
WITH_PATTERN = {
    "component_then_plain_let": "(def-shell f [m: map[int, int] k: int] -> int (pre (= k 1)) (post (= result 7)) (let [((pair a b) (pair k k)) (m2 (map-put m 5 a)) (a 7)] (map-get m2 5)))",
    "component_then_match_arm": "(def-shell f [m: map[int, int] p: (int, int) r: Result[int, string]] -> int (pre (= (first p) 1)) (post (>= result 7)) (let [((pair k z) p) (m2 (map-put m 5 k))] (match r ((Success k) (if (>= k 7) (map-get m2 5) 7)) ((Error e) 7))))",
    "param_then_let_of_component": "(def-shell f [m: map[int, int] k: int] -> int (pre (= k 1)) (post (= result 7)) (let [(m2 (map-put m 5 k)) ((pair a b) (pair 7 8)) (k a)] (map-get m2 5)))",
}

# No pattern: the base compiler proves these too (pre-existing, same guard).
PLAIN = {
    "plain_let": "(def-shell f [m: map[int, int] k: int] -> int (pre (= k 1)) (post (= result 7)) (let [(m2 (map-put m 5 k)) (k 7)] (map-get m2 5)))",
    "match_arm": "(def-shell f [m: map[int, int] k: int r: Result[int, string]] -> int (pre (= k 1)) (post (>= result 7)) (let [(m2 (map-put m 5 k))] (match r ((Success k) (if (>= k 7) (map-get m2 5) 7)) ((Error e) 7))))",
}


def _verify(tmp_path, src):
    (tmp_path / "p.llmll").write_text(src + "\n")
    p = subprocess.run([os.environ["LLMLL_BIN"], "verify", "--strict-verified-core", "p.llmll"],
                       cwd=tmp_path, capture_output=True, text=True, timeout=20)
    return p.returncode, p.stdout + p.stderr


@pytest.mark.parametrize("name", sorted(WITH_PATTERN))
def test_adv_vf1s1_map_capture_with_a_pattern_is_not_proved(tmp_path, name):
    rc, out = _verify(tmp_path, WITH_PATTERN[name])
    assert rc == 1 and "✅" not in out, out


@pytest.mark.parametrize("name", sorted(PLAIN))
def test_adv_vf1s1_map_capture_by_a_plain_binder_is_not_proved(tmp_path, name):
    rc, out = _verify(tmp_path, PLAIN[name])
    assert rc == 1 and "✅" not in out, out


def test_map_pipeline_that_reuses_its_own_name_is_still_proved(tmp_path):
    """Substitution stops at a binder of the map's own name, so nothing is captured."""
    src = "(def-shell f [m: map[int, int] k: int] -> int (post (= result k)) (let [(m (map-put m 5 k)) (m (map-put m 6 1))] (map-get m 5)))"
    rc, out = _verify(tmp_path, src)
    assert rc == 0 and "✅ p.llmll — SAFE" in out, out


def test_adv_vf1s1_map_term_with_an_unrelated_binder_is_still_proved(tmp_path):
    src = "(def-shell f [m: map[int, int] k: int] -> int (post (= result k)) (let [(m2 (map-put m 5 k)) (j 7)] (map-get m2 5)))"
    rc, out = _verify(tmp_path, src)
    assert rc == 0 and "✅ p.llmll — SAFE" in out, out
