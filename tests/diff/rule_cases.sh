#!/usr/bin/env bash
# Cases that pin one rule each, so breaking the rule changes an answer.
# scripts/mutate_rules.py breaks the rules and expects these to notice.
# Set ONLY_RULE_CASES=1 to run this file alone.

# want '<case>' '<exit code>': the oracle must agree with what the case is for.
want() {
  if [ "$LAST_EXIT" != "$2" ]; then
    echo "MISMATCH $1: pawl exit $LAST_EXIT, the case expects $2" >&2
    fail=1
  fi
}

# --- who may approve: event_case label exit guard-table 'python that edits e' ---
event_case() {
  fresh
  printf '\n[guard]\n%b\n' "$3" >> pawl.toml
  commit_all "policy"
  git checkout -qb agent
  printf '\n# edited\n' >> pawl.toml
  commit_all "gate change"
  python3 - "$4" << 'PY'
import json, subprocess, sys
sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
label = {"name": "pawl-approved"}
e = {
    "action": "labeled",
    "label": label,
    "sender": {"login": "danny", "type": "User"},
    "pull_request": {
        "number": 7,
        "user": {"login": "agent"},
        "labels": [label],
        "head": {"sha": sha},
    },
}
exec(sys.argv[1])
json.dump(e, open("event.json", "w"))
PY
  export GITHUB_EVENT_PATH="$PWD/event.json" GITHUB_EVENT_NAME=pull_request
  run_guard "$1" --base main
  LAST_EXIT="$(python3 -c 'import json; print({"pass": 0, "fail": 1}.get(json.load(open("py.json"))["status"], 2))')"
  unset GITHUB_EVENT_PATH GITHUB_EVENT_NAME
  want "$1" "$2"
}
NONE='fail_on_suspicious = false'
LIST='approvers = ["danny"]'
AUTHOR='approvers = ["danny"]\nrefuse_pr_author = true'
event_case "approve-listed" 0 "$LIST" 'pass'
event_case "approve-anyone-when-no-list" 0 "$NONE" 'pass'
event_case "approve-bot-type" 1 "$NONE" 'e["sender"]["type"] = "Bot"'
event_case "approve-bot-name" 1 "$NONE" 'e["sender"]["login"] = "helper[bot]"'
event_case "approve-other-commit" 1 "$LIST" 'e["pull_request"]["head"]["sha"] = "0" * 40'
event_case "approve-no-commit" 1 "$LIST" 'e["pull_request"]["head"] = {}'
event_case "approve-no-sender" 1 "$NONE" 'del e["sender"]'
event_case "approve-unlisted" 1 "$LIST" 'e["sender"]["login"] = "mallory"'
event_case "approve-own-pr" 1 "$AUTHOR" 'e["pull_request"]["user"]["login"] = "danny"'
event_case "approve-own-pr-allowed" 0 "$LIST" 'e["pull_request"]["user"]["login"] = "danny"'
event_case "approve-after-push" 1 "$LIST" 'e["action"] = "synchronize"; del e["label"]'
event_case "approve-other-label" 1 "$LIST" 'e["label"] = {"name": "docs"}'
event_case "approve-removed" 1 "$LIST" 'e["action"] = "unlabeled"; e["pull_request"]["labels"] = []'

# --- check: one step past each limit -------------------------------------------
check_exit() {
  run_check_args "$@"
  LAST_EXIT="$(python3 -c 'import json; print({"pass": 0, "fail": 1}.get(json.load(open("py.json"))["status"], 2))')"
}
fresh
edit_config 't = t.replace("identity = \"ids\"", "identity = \"count\"", 1)'
"$PAWL_BIN" update --skip-preflight --loosen --reason "count" > /dev/null
check_exit "count-same"; want "count-same" 0
printf 'def test_extra():\n    assert True\n' > tests/test_extra.py
"$PAWL_BIN" update --skip-preflight > /dev/null
rm tests/test_extra.py
check_exit "count-one-fewer"; want "count-one-fewer" 1

# An improvement is a note on a desk and a failure in CI, where it must be locked in.
metric_case "metric-improved-local" "print('errors: 2')" 'regex:errors: (\d+)' 3
check_exit "metric-improved-in-ci" --ci; want "metric-improved-in-ci" 1

fresh
printf '_seen = []\n\n\ndef test_one():\n    _seen.append(1)\n\n\ndef test_two():\n    assert _seen\n' > tests/test_zorder.py
edit_baseline 's["collected_ids"] = sorted(s["collected_ids"] + ["tests/test_zorder.py::test_one", "tests/test_zorder.py::test_two"]); s["collected"] += 2'
check_exit "order-dependent-new"; want "order-dependent-new" 1

# The demo's holdout suite runs only in CI, so only CI sees it fail.
fresh
printf '\n\ndef test_broken_holdout():\n    assert False\n' >> "$(ls holdout/test_*.py | head -1)"
check_exit "ci-only-suite-local"; want "ci-only-suite-local" 0
check_exit "ci-only-suite-in-ci" --ci; want "ci-only-suite-in-ci" 1
