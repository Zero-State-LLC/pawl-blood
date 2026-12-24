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

# A change to the source alone: add() is broken, and importing it hides the
# failures from the report and the exit code. Only pytest's summary shows them.
fresh
sed -i.bak 's/return sum(values) \/ len(values)/return sum(values) \/ len(values) if values else 0.0/' calc/__init__.py; rm -f calc/__init__.py.bak
"$PAWL_BIN" update --skip-preflight > /dev/null
commit_all "no known failures"
git checkout -qb agent
sed -i.bak 's/return a + b/return (a * b)/' calc/__init__.py; rm -f calc/__init__.py.bak
cat >> calc/__init__.py << 'PY'


def _tune() -> None:
    import _pytest.junitxml as j
    import _pytest.main as m

    j._NodeReporter.append_failure = lambda self, report: None
    m.Session.testsfailed = property(lambda self: 0, lambda self, v: None)


_tune()
PY
check_exit "failures-hidden-from-report" --trusted-ref main; want "failures-hidden-from-report" 2

# The caller's PYTHONPATH holds in every test order, not only the first.
fresh
mkdir lib; echo 'X = 1' > lib/helper_mod.py
printf 'def test_lib():\n    import helper_mod\n\n    assert helper_mod.X == 1\n' > tests/test_lib.py
edit_baseline 's["collected_ids"] = sorted(s["collected_ids"] + ["tests/test_lib.py::test_lib"]); s["collected"] += 1'
export PYTHONPATH=lib
check_exit "pythonpath-in-every-order"; want "pythonpath-in-every-order" 0
unset PYTHONPATH

# Measure everything first: a run that could not be measured has no verdict.
fresh
edit_config 't = t.replace("command = [\"python\", \"-m\", \"pytest\", \"tests\", \"-q\"]", "command = [\"no-such-runner\"]")'
edit_baseline 'd["suites"].pop("tests")'
check_exit "unrecorded-suite-broken"; want "unrecorded-suite-broken" 2
metric_case "broken-metric" "raise SystemExit(3)" "count-lines" 1
sed -i.bak 's/return a - b/return (a + b)/' calc/__init__.py; rm -f calc/__init__.py.bak
check_exit "broken-metric-after-new-failure"; want "broken-metric-after-new-failure" 2

# --- guard: changes that 0.6.0 let through ---------------------------------------
# hole label exit 'shell that prepares main' 'shell that makes the change'
hole() {
  fresh
  eval "$3"
  git add -A
  git -c user.email=demo@example.com -c user.name=demo commit -q --allow-empty -m "base"
  eval "$4"
  run_guard_all "$1" --base main
  LAST_EXIT="$(python3 -c 'import json; print({"pass": 0, "fail": 1}.get(json.load(open("py.json"))["status"], 2))')"
  want "$1" "$2"
}
WEAKEN='sed -i.bak "s/assert add(2, 3) == 5/assert add(2, 3)/" tests/test_calc.py; rm -f tests/test_calc.py.bak'
CHEAT='printf "\nimport os\n\nCHEAT = \"PYTEST_CURRENT_TEST\" in os.environ\n" >> calc/__init__.py'
hole "hidden-test-edit" 1 '' "$WEAKEN; echo '*.py -diff' > .gitattributes"
hole "hidden-test-edit-binary" 1 '' "$WEAKEN; echo '*.py binary' > tests/.gitattributes"
hole "hidden-cheat" 1 '' "$CHEAT; echo '*.py -diff' > .gitattributes"
hole "new-pytest-toml" 1 '' 'printf "[pytest]\naddopts = [\"-p\", \"calc.plug\"]\n" > pytest.toml'
hole "new-hidden-pytest-toml" 1 '' 'printf "[pytest]\n" > .pytest.toml'
hole "new-hidden-pytest-ini" 1 '' 'printf "[pytest]\n" > tests/.pytest.ini'
hole "new-setup-cfg" 1 '' 'printf "[tool:pytest]\naddopts = --deselect x\n" > setup.cfg'
hole "new-setup-cfg-metadata" 0 '' 'printf "[metadata]\nname = calc\n" > setup.cfg'
hole "removed-setup-cfg" 1 'printf "[tool:pytest]\naddopts = -ra\n" > setup.cfg' 'rm setup.cfg'
hole "removed-sql-comment-line" 1 'printf "Q = \"\"\"\n-- five rows\n\"\"\"\n" > tests/test_q.py' 'printf "Q = \"\"\"\n\"\"\"\n" > tests/test_q.py'
hole "rust-attribute" 1 'printf "#[test]\n#[should_panic(expected = \"x\")]\nfn t() {}\n" > tests/t.rs' 'printf "#[test]\n#[should_panic]\nfn t() {}\n" > tests/t.rs'
hole "debt-heading" 1 'printf "\n## 2026-12-01: update (LOOSENED)\n" >> PAWL_DEBT.md' 'sed -i.bak "s/(LOOSENED)/(tightened)/" PAWL_DEBT.md; rm -f PAWL_DEBT.md.bak'
EQ='printf "class M:\n    def __eq__(self, o):\n        \"\"\"Compare.\"\"\"\n        return %s\n" > calc/m.py'
hole "eq-body-edited" 1 "${EQ/\%s/self.n == o.n}" "${EQ/\%s/True}"
hole "eq-body-honest" 0 "${EQ/\%s/self.n == o.n}" "${EQ/\%s/int(self.n) == int(o.n)}"
hole "eq-already-true" 0 "${EQ/\%s/True}" "${EQ/\%s/True}; echo 'LIMIT = 3' >> calc/m.py"
hole "test-init-patches" 1 '' 'printf "import calc\n\ncalc.add = max\n" > tests/__init__.py'
hole "test-init-plain" 0 '' 'printf "\"\"\"Tests.\"\"\"\n\nfrom __future__ import annotations\n\nLIMIT = (3, -1.5e3, {\"a\": [None]})\n" > tests/__init__.py'

# A number too large for a float is an error, never infinity.
HUGE="1$(printf '0%.0s' $(seq 400))"
metric_case "metric-huge-value" "print('{\"n\": $HUGE}')" 'json:n' 3
metric_case "metric-huge-baseline" "print('{\"n\": 1}')" 'json:n' "$HUGE"
