# State machines

Pawl and pawl-blood make decisions by moving through a few state machines. Two
of the bugs fixed in 0.3.0 were states that did not exist in the code: a missing
trusted ref, and a guard that quietly used the branch's own config. Each machine
below lists its failure states, because the rule is always the same: an unclear
state is an error, never a pass.

## The gate

| Machine | States | Code |
| --- | --- | --- |
| Trusted gate | `LOCAL`, `APPROVED`, `BOOTSTRAP`, `TRUSTED`, refused | `gate.blood`; `pawl/trust.py` |
| Verdict | `pass` 0, `fail` 1, `error` 2, preflight 3 | `check.blood`, `guard.blood` |
| Approval label | absent, wrong event, wrong commit, no sender, bot, unlisted, author, approved | `trust.blood`; `label_approval` |
| Baseline entry | known failure, fixed (stale), passing, new failure, missing, skipped | `check.blood` `compare_suite` |
| Baseline edit | tightened, loosened with a reason, loosened without one, unreadable | `baseline_diff.blood`; `baseline_changes` |
| Quarantine | active, expired, over the limit | `baseline.blood` |
| Escalation | open, closed | `.pawl/ESCALATIONS.md`, read by the guard |
| Replay | staged, narrowed run, full run, cleaned up | `replay.blood`; `replay_base_tests` |

```mermaid
stateDiagram-v2
    [*] --> Head: read pawl.toml
    Head --> Refused: missing or invalid
    Head --> LOCAL: no base ref
    Head --> Base: base ref given
    Base --> Refused: ref does not resolve
    Base --> APPROVED: approval for this commit
    Base --> TRUSTED: base has a config
    Base --> BOOTSTRAP: no base config, --bootstrap, not CI
    Base --> Refused: no base config
    APPROVED --> TRUSTED: loosened without a reason
    LOCAL --> Measure
    APPROVED --> Measure
    BOOTSTRAP --> Measure
    TRUSTED --> Measure: stricter of both baselines
    Measure --> Pass: exit 0
    Measure --> Fail: exit 1
    Measure --> Refused: could not measure
    Refused --> [*]: exit 2
```

## Readers

| Machine | States | Code |
| --- | --- | --- |
| Diff | file header, hunk | `guard.blood` `split_diff` |
| JUnit XML | text, tag, attribute, entity, comment; plus a stack of open elements | `junit.blood` |
| Python statements | indent, statement, string, comment; plus bracket depth and an indent stack | `pyscan.blood` |
| Regex | a priority-ordered list of threads, advanced one byte at a time | `regex.blood` |
| TOML | line start, header, key, value, end of line | `toml_lite.blood` |
| Workflow lint | outside jobs, in a job, in a `run:` block | `workflow_lint.blood` |
| Child process | running, stdout closed, stderr closed, timed out, reaped | `sys.blood` `run_argv` |
