#!/usr/bin/env python3
"""Break one gate rule at a time and require the tests to notice.

Each mutation edits a copy of the sources, rebuilds, and runs the rule
cases (tests/diff/rule_cases.sh). A mutation that no test notices is a
rule nobody is checking, so the run fails.

Usage: scripts/mutate_rules.py [--jobs N]
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# (what breaks, file, text that occurs once, replacement)
MUTATIONS = [
    ("a Bot account may approve", "trust.blood",
     'str_eq(actor_type.as_str(), "Bot") ||', 'str_eq(actor_type.as_str(), "Bot") &&'),
    ("the author may approve", "trust.blood",
     "refuse_pr_author && author.len()", "!refuse_pr_author && author.len()"),
    ("a label for another commit counts", "trust.blood",
     "head_sha.len() == 0 || !strutil", "head_sha.len() == 0 && !strutil"),
    ("an unlisted login may approve", "trust.blood",
     "approvers.len() > 0 &&", "approvers.len() > 1 &&"),
    ("a label without a sender counts", "trust.blood",
     "if actor.len() == 0 {", "if actor.len() == 99 {"),
    ("a label left from an earlier commit counts", "trust.blood",
     '!str_eq(action.as_str(), "labeled") ||', '!str_eq(action.as_str(), "labeled") &&'),
    ("new failures pass", "check.blood",
     "if new_fail.len() > 0 {", "if new_fail.len() > 99 {"),
    ("one missing test passes", "check.blood",
     "if collected < base.collected {", "if collected + 1 < base.collected {"),
    ("order-dependent tests pass", "check.blood",
     "if od.len() > 0 {", "if od.len() > 99 {"),
    ("an improved metric is not locked in", "check.blood",
     "delta == 0 - 1", "delta == 0 - 7"),
    ("CI skips the CI-only suite", "check.blood",
     "cfg.suites[si].ci_only && !ci", "cfg.suites[si].ci_only"),
    ("failures missing from the report pass", "adapters_pytest.blood",
     "if failing == 0 && claims_failures", "if failing == 99 && claims_failures"),
    ("the caller's PYTHONPATH is dropped", "adapters_pytest.blood",
     "if existing.len() > 0 {", "if existing.len() > 9999 {"),
    ("an unmeasured run keeps a verdict", "check.blood",
     "return unmeasured(cfg, got.err.as_str());",
     "set_error(&mut report, 2, got.err.as_str()); return report;"),
    (".gitattributes hides a diff", "gitutil.blood",
     'args.push(strutil.copy_str("--text"));', ""),
    ("an edited __eq__ passes", "guard.blood",
     "if equal.len() > 0 {", "if equal.len() > 99 {"),
    ("test __init__ code passes", "guard.blood",
     "if code.len() > 0 {", "if code.len() > 99 {"),
]


def run(cmd: list[str], cwd: Path, env: dict[str, str]) -> int:
    return subprocess.run(cmd, cwd=cwd, env=env, capture_output=True, check=False).returncode


def verdict(mutation: tuple[str, str, str, str] | None) -> str:
    """Return 'caught', 'nothing', or a harness error."""
    with tempfile.TemporaryDirectory(prefix="pawl-blood-mut-") as tmp:
        work = Path(tmp) / "repo"
        shutil.copytree(ROOT, work, ignore=shutil.ignore_patterns(".git", "build", ".pawl"))
        if mutation is not None:
            _, name, old, new = mutation
            path = work / "src" / name
            text = path.read_text(encoding="utf-8")
            if text.count(old) != 1:
                return f"error: target occurs {text.count(old)} times in {name}: {old}"
            path.write_text(text.replace(old, new), encoding="utf-8")
        (Path(tmp) / "cases").mkdir()
        env = dict(
            os.environ,
            TMPDIR=str(Path(tmp) / "cases"),
            PAWL_BLOOD_BIN=str(work / "build" / "pawl-blood"),
            ONLY_RULE_CASES="1",
            FAIL_FAST="1",
        )
        if run(["./scripts/build.sh"], work, env) != 0:
            return "error: the mutated sources do not build"
        return "caught" if run(["./tests/diff/run_diff.sh"], work, env) != 0 else "nothing"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1)
    jobs = parser.parse_args().jobs
    # Without this, a harness that always fails would look like a perfect score.
    clean = verdict(None)
    if clean != "nothing":
        print(f"the unmodified sources must pass first, got: {clean}", file=sys.stderr)
        return 2
    with ThreadPoolExecutor(jobs) as pool:
        results = list(pool.map(verdict, MUTATIONS))
    bad = 0
    for (what, name, _, _), result in zip(MUTATIONS, results):
        ok = result == "caught"
        bad += not ok
        print(f"{'caught' if ok else 'MISSED'}  {name}: {what}" + ("" if ok else f" ({result})"))
    print(f"{len(MUTATIONS) - bad} of {len(MUTATIONS)} broken rules caught")
    return 1 if bad else 0


if __name__ == "__main__":
    raise SystemExit(main())
