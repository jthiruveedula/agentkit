"""Wraps the repo's golden routing cases so pytest picks them up alongside
the rest of the suite: data-eng-router's platform classification and the
on-demand skill router's golden set (docs/on-demand/golden.jsonl)."""

import importlib.util
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]


def test_data_eng_golden_cases_pass(capsys):
    script = REPO_ROOT / "skills" / "data-eng-router" / "scripts" / "classify.py"
    result = subprocess.run(
        [sys.executable, str(script), "--selftest"],
        capture_output=True,
        text=True,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert "/" in result.stdout
    # The skill router's golden set must clear docs/on-demand/gates.yaml too.
    path = REPO_ROOT / "scripts" / "benchmark_routing.py"
    spec = importlib.util.spec_from_file_location("benchmark_routing", path)
    bench = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(bench)
    assert bench.main(["--set", "golden"]) == 0, capsys.readouterr().out
    # And the router it scores must pass its own selftest (lanes, fail-closed
    # manifest, hooks, p95) in the same process, so coverage sees it.
    assert bench.router.selftest() == 0, capsys.readouterr().out
