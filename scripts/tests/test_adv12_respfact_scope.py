"""aoc-sound1 step-12 adversary: test gap.

ADV12-BINDLET-SCOPE: RESP-FACT-1 'bindLet' puts a let-bound projected tag in
'spBinders' (RespFact.hs). No test failed when that insert was dropped. Then a
let binder that holds the delivered tag and has the requesting def's name is
read as a value use of the def, and a correct program is refused.
"""
import os
import shutil
import subprocess

import pytest

pytestmark = pytest.mark.skipif(
    not os.environ.get("LLMLL_BIN") or shutil.which("fixpoint") is None,
    reason="set LLMLL_BIN to a built llmll; needs fixpoint")

SRC = """(import wasi.io (capability stdout))
(import wasi.http (capability http))
(import wasi.fs (capability read))
(export)
(type Ctl (| Boot) (| Ran) (| Halt))
(def-shell go [r: int p: Ctl c: Command] -> ((int, Ctl), Command)
  (pair (pair r p) c))
(def-shell ran-step [p: Ctl x: Response] -> int
  (pre (= p Ran))
  (post (>= result 100))
  (match x ((RCode n) n) (_ 100)))
(def-shell w [p: Ctl x: Response] -> int (match p ((Ran) (ran-step Ran x)) (_ 100)))
(def-shell step [s: (int, Ctl) input: string x: Response] -> ((int, Ctl), Command)
  (let [[ran-step (second s)]]
    (match ran-step
      ((Boot) (go 0 Ran (wasi.http.response 200 "")))
      ((Ran)  (go (w ran-step x) Halt (wasi.io.stdout "done")))
      ((Halt) (go (first s) Halt (wasi.io.stdout ""))))))
(def-main :mode console
  :init (pair (pair 0 Boot) (wasi.io.stdout "start"))
  :step step
  :done? (fn [s: (int, Ctl)] (match (second s) ((Halt) true) (_ false))))
"""


def test_adv12_bindlet_scope_projected_tag_binder_is_not_a_value_use(tmp_path):
    (tmp_path / "p.llmll").write_text(SRC)
    r = subprocess.run([os.environ["LLMLL_BIN"], "verify", "p.llmll"], cwd=tmp_path,
                       capture_output=True, text=True, timeout=600)
    out = r.stdout + r.stderr
    assert r.returncode == 0 and "RESP-FACT-1" not in out, out
    assert "body-faithful: " in out and "ran-step" in out.split("body-faithful: ")[1].split("\n")[0], out
