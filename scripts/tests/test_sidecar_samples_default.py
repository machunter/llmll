"""EMITTER-STRUCTURE-1, adversary A2: a tested record with no `samples` reads as 0 samples.

`dlFromJSONWarn` shares one fallback between `tested` and `tested-joint`. No other
test reads a record without the field, so `_ -> 0` could become any count.
"""
import json
import os
import subprocess

import pytest

LLMLL = os.environ.get("LLMLL_BIN", "")
pytestmark = pytest.mark.skipif(not os.access(LLMLL, os.X_OK), reason="needs LLMLL_BIN")

LIB = '''(def-shell inc [x: int] -> int (post (> result x)) (+ x 1))
(check "solo" (for-all [x: int] (> (inc x) x)))
'''


@pytest.mark.parametrize("level", ["tested", "tested-joint"])
@pytest.mark.parametrize("samples", [None, "many", True], ids=["absent", "string", "bool"])
def test_a2_a_record_without_a_sample_count_reads_as_zero(tmp_path, level, samples):
    (tmp_path / "lib.llmll").write_text(LIB, encoding="utf-8")
    assert subprocess.run([LLMLL, "test", "lib.llmll"], cwd=tmp_path, capture_output=True).returncode == 0
    side = tmp_path / "lib.llmll.verified.json"
    doc = json.loads(side.read_text(encoding="utf-8"))
    doc["inc"]["post"]["display_level"] = {"level": level, **({} if samples is None else {"samples": samples})}
    side.write_text(json.dumps(doc), encoding="utf-8")
    p = subprocess.run([LLMLL, "--json", "trust-report", "lib.llmll"], cwd=tmp_path, capture_output=True, text=True)
    assert p.returncode == 0, p.stdout + p.stderr
    entry = next(e for e in json.loads(p.stdout)["entries"] if e["name"] == "inc")
    assert entry["post_level"] == "%s (0 samples)" % level
