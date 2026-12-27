"""SOUNDNESS-2 step 3 (GENERIC-CALL-UNCHECKED-1), adversary findings A1 to A4.

A1: a generic NAMED in a def-main slot was copied at `int` when the state's type is
    not known (an unannotated step), and its proof there stood for the real type.
    v0.53.0 refuses each of these programs under --strict-verified-core.
A2: the same copy also hid a second use of the generic, by name, at another type.
A3: an unannotated :on-done lambda that calls a generic passed `check` and ran in
    v0.53.0; the new inference of :on-done refused it.
A4: a slot value reached through `match` (a surviving mutant), and the type of the
    line that a console harness gives a generic step.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

OK1 = "(def-shell ok1 [n: int] -> int (post (= result n)) n)\n"
# At string the body is outside the fragment (`compare` on strings), at int it is proved.
CB = "(def-shell c :type-params [(a ord)] [x: a] -> bool (post (= result true)) (= (compare x x) 0))\n"
CI = "(def-shell c :type-params [(a ord)] [x: a] -> int (post (= result 0)) (compare x x))\n"
OUT = '(wasi.io.stdout "x")'


def _main(src, init='"a"', step=f"(fn [s r] (pair s {OUT}))", done="(fn [s] true)", mode="cli", **slots):
    more = "".join(f" :{k.replace('_', '-')} {v}" for k, v in slots.items())
    return ("(import wasi.io (capability stdout))\n" + src
            + f"(def-main :mode {mode} :init (pair {init} {OUT}) :step {step} :done? {done}{more})\n")


def _run(tmp_path, src, *args):
    (tmp_path / "p.llmll").write_text(src, encoding="utf-8")
    p = subprocess.run([os.environ["LLMLL_BIN"], *args, "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=60)
    return p.returncode, p.stdout + p.stderr


def _not_all_proved(tmp_path, src):
    rc, text = _run(tmp_path, src, "verify")
    assert "\u2705" not in text, text
    rc, text = _run(tmp_path, src, "verify", "--strict-verified-core")
    assert rc == 1, text
    return text


UNKNOWN_STATE = {
    "lambda-step": _main(CB + OK1, done="c"),
    "named-step": _main(f"(def-shell stp [s r] (pair s {OUT}))\n" + CB + OK1, step="stp", done="c"),
    "status": _main(CI + OK1, status="c"),
    "console": _main(CB + OK1, step="(fn [s l r] (pair s (wasi.io.stdout l)))", done="c", mode="console"),
    "state-is-a-list": _main(CB + OK1, init="(list-empty)", step=f'(fn [s r] (pair (list-append s "a") {OUT}))',
                             done="c"),
    "through-if": _main(CB + OK1, done="(if true c c)"),
}


@pytest.mark.parametrize("case", list(UNKNOWN_STATE))
def test_A1_a_generic_in_a_slot_is_not_proved_at_int_when_the_state_is_unknown(tmp_path, case):
    text = _not_all_proved(tmp_path, UNKNOWN_STATE[case])
    assert "c@[int]" not in text, text


def test_A2_a_copy_at_the_state_type_does_not_hide_a_use_at_another_type(tmp_path):
    use = '(fn [s: int] (- (list-length (list-filter (list-append (list-empty) "a") c)) 1))'
    _not_all_proved(tmp_path, _main(CB + OK1, init="0", step=f"(fn [s: int r: Response] (pair s {OUT}))",
                                    done="c", status=use))


def test_A3_an_unannotated_on_done_that_calls_a_generic_is_still_accepted(tmp_path):
    src = _main(f"(def-shell g :type-params [a] [x: a] -> Command {OUT})\n" + OK1, init="0",
                step=f"(fn [s: int r: Response] (pair s {OUT}))", done="(fn [s: int] true)", on_done="(fn [s] (g s))")
    rc, text = _run(tmp_path, src, "check")
    assert rc == 0, text


def test_A4_a_generic_that_is_a_slot_value_through_match_is_an_unchecked_edge(tmp_path):
    g = ("(def-shell g :type-params [a] [x: a] -> bool (pre false) (post (= result true)) true)\n"
         "(def-shell good [n: int] -> bool (pre false) (post (= result true)) (g n))\n"
         "(def-shell dn [s: int] -> bool (post (= result true)) true)\n")
    src = _main(g, init="0", step=f"(fn [s: int r: Response] (pair s {OUT}))", done="(match (+ 1 1) (2 g) (_ dn))")
    rc, text = _run(tmp_path, src, "verify", "--strict-verified-core")
    assert rc == 1 and "def-main -> g@[int]" in text, text


def test_A4_a_generic_console_step_is_read_with_a_string_line(tmp_path):
    g = ("(def-shell g :type-params [b] [s: int l: b r: Response] -> (int, Command) (pre false)"
         f" (pair s {OUT}))\n")
    rc, text = _run(tmp_path, _main(g + OK1, init="0", step="g", mode="console"), "verify")
    assert rc == 0 and "g@[string]" in text and "g@[int]" not in text, text
