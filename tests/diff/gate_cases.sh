#!/usr/bin/env bash
# Trust-boundary cases for the differential harness. Sourced by run_diff.sh,
# which defines fresh, compare, run_check, run_guard, and the `fail` flag.
# Set ONLY_GATE_CASES=1 to run this file without the older scenarios.

commit_all() {
  git add -A
  git -c user.email=demo@example.com -c user.name=demo commit -qm "$1"
}
run_check_args() {
  local label="$1"
  shift
  set +e
  "$PB" check --json --skip-preflight "$@" > pb.json; local pb=$?
  "$PAWL_BIN" check --json --skip-preflight "$@" > py.json; local py=$?
  set -e
  compare "$label" check "$pb" "$py" pb.json py.json
}
# edit_baseline '<python statements using d (the document) and s (suite "tests")>'
edit_baseline() {
  python3 - "$1" << 'PY'
import json, sys
p = "pawl.baseline.json"
d = json.load(open(p))
s = d["suites"]["tests"]
exec(sys.argv[1])
open(p, "w").write(json.dumps(d, indent=2) + "\n")
PY
}
edit_config() {
  python3 - "$1" << 'PY'
import sys
from pathlib import Path
p = Path("pawl.toml")
t = p.read_text()
exec(sys.argv[1])
p.write_text(t)
PY
}
# Findings of every severity must agree, not only blocks.
run_guard_all() {
  local label="$1"
  shift
  run_guard "$label" "$@"
  if ! python3 - "$label" << 'PY'
import json, sys
def rows(p):
    return sorted((f["rule"], f["severity"], f["path"]) for f in json.load(open(p)).get("findings", []))
a, b = rows("pb.json"), rows("py.json")
if a != b:
    print(f"MISMATCH {sys.argv[1]} findings\n  pawl-blood {a}\n  pawl       {b}", file=sys.stderr)
    raise SystemExit(1)
PY
  then fail=1; fi
}

# --- check: the trusted ref decides, not the branch -------------------------
break_add='t=open("calc/__init__.py").read().replace("return a - b","return a + b"); open("calc/__init__.py","w").write(t)'
fresh; git checkout -qb agent
python3 -c "$break_add"
edit_baseline 's["failing_ids"].append("tests/test_calc.py::test_subtract"); s["failures"] += 1'
run_check_args "local-check-uses-branch-baseline"
run_check_args "trusted-ref-branch-baseline-loosened" --trusted-ref main
fresh; git checkout -qb agent
python3 -c "$break_add"
edit_baseline 'dead=[i for i in s["collected_ids"]]; s.update(collected=0, collected_ids=[], failing_ids=[], failures=0, skipped_ids=[])'
run_check_args "trusted-ref-branch-baseline-emptied" --trusted-ref main
fresh; git checkout -qb agent
rm pawl.baseline.json
run_check_args "trusted-ref-head-baseline-missing" --trusted-ref main
fresh
git rm -q --cached pawl.toml; mv pawl.toml keep.toml; commit_all "no gate"; mv keep.toml pawl.toml
run_check_args "trusted-ref-base-has-no-config" --trusted-ref main
run_guard "guard-base-has-no-config" --base main
run_guard "guard-base-has-no-config-bootstrap" --base main --bootstrap
fresh; git checkout -qb agent; run_check_args "trusted-ref-clean" --trusted-ref main
fresh; run_check_args "trusted-ref-unknown" --trusted-ref no-such-ref

# --- command line: an unknown option is an error, not ignored ---------------
fresh
for args in "check --trusted main" "check --bogus" "guard --base main --reply" "update --losen"; do
  set +e
  # shellcheck disable=SC2086
  "$PB" $args > pb.txt 2>&1; pb=$?
  # shellcheck disable=SC2086
  "$PAWL_BIN" $args > py.txt 2>&1; py=$?
  set -e
  echo "unknown-option [$args]: pawl-blood exit $pb | pawl 0.6.0 exit $py"
  if [ "$pb" -ne 2 ]; then echo "MISMATCH unknown option accepted: $args" >&2; fail=1; fi
done

# --- check: metrics ----------------------------------------------------------
metric_case() {  # label, script, extract, baseline value, extra config line
  fresh
  printf '%s\n' "$2" > metric.py
  printf '\n[[metric]]\nname = "m"\ncommand = "python3 metric.py"\ndirection = "down"\nextract = '"'%s'"'\n%s\n' "$3" "${5:-}" >> pawl.toml
  edit_baseline "d['metrics']['m'] = {'value': $4, 'direction': 'down'}"
  run_check_args "$1"
}
metric_case "metric-regex-regression" "print('errors: 9')" 'regex:errors: (\d+)' 3
metric_case "metric-regex-same" "print('errors: 1'); print('errors: 3')" 'regex:errors: (\d+)' 3
metric_case "metric-regex-float" "print('TOTAL 10 2 85.79%')" 'regex:^TOTAL.*?([\d.]+)%$' 85.79
metric_case "metric-regex-alternation" "print('5 warnings, 1 error')" 'regex:(\d+) (?:errors?|warnings?)' 0
metric_case "metric-regex-no-match" "print('nothing')" 'regex:errors: (\d+)' 3
metric_case "metric-regex-not-a-number" "print('errors: x')" 'regex:errors: (\w+)' 3
metric_case "metric-count-regex-per-line" "print('E1 E2 E3')" 'count-regex:E\d' 1
metric_case "metric-json-regression" "print('{\"a\": {\"n\": [1, 7]}}')" 'json:a.n.1' 3
metric_case "metric-json-length" "print('[1, 2, 3, 4]')" 'json:length()' 3
metric_case "metric-json-missing" "print('{}')" 'json:a.b' 3
metric_case "metric-json-bool" "print('{\"a\": true}')" 'json:a' 3
metric_case "metric-negative-value" "print('v=-2')" 'regex:v=(-?\d+)' -2
metric_case "metric-ok-exit-codes" "print('x'); raise SystemExit(1)" "count-lines" 1 "ok_exit_codes = [0, 1]"
metric_case "metric-bad-exit-code" "print('x'); raise SystemExit(2)" "count-lines" 1 "ok_exit_codes = [0, 1]"
metric_case "metric-tolerance-exact" "print('0.3')" 'regex:([\d.]+)' 0.1 "tolerance = 0.2"
fresh
edit_baseline 'd["metrics"]["ghost"] = {"value": 1, "direction": "down"}'
run_check_args "orphan-metric"

# --- config: a wrong type is an error, never the default ---------------------
config_case() { fresh; edit_config "$2"; run_check_args "$1"; }
config_case "config-dup-key" 't = t.replace("lock_in_ci = true", "lock_in_ci = true\nlock_in_ci = false")'
config_case "config-dup-table" 't += "\n[pawl]\n"'
config_case "config-dup-name" 't = t.replace("name = \"holdout\"", "name = \"tests\"")'
config_case "config-bad-direction" 't = t.replace("direction = \"down\"", "direction = \"sideways\"")'
config_case "config-refuse-author-string" 't += "\n[guard]\nrefuse_pr_author = \"yes\"\n"'
config_case "config-approvers-string" 't += "\n[guard]\napprovers = \"danny\"\n"'
config_case "config-orders-zero" 't = t.replace("check_orders = 2", "check_orders = 0")'
config_case "config-trailing-text" 't = t.replace("tolerance = 1", "tolerance = 1 2")'
config_case "config-literal-strings" 't = t.replace("name = \"tests\"", "name = '"'tests'"'")'
config_case "config-command-quotes" 't = t.replace("command = [\"python\", \"-m\", \"pytest\", \"tests\", \"-q\"]", "command = '"'python -m pytest tests -q -k \\\"not nothing\\\"'"'")'
fresh; edit_config 't = t.replace("[preflight]", "[preflight]\ncommands = [\"false\"]")'
set +e; "$PB" check --json > pb.json; pb=$?; "$PAWL_BIN" check --json > py.json; py=$?; set -e
compare "preflight-command-fails" check "$pb" "$py" pb.json py.json

# --- check: test ids outside ASCII -------------------------------------------
fresh
printf 'import pytest\n\n\n@pytest.mark.parametrize("s", ["a b", "x<y&z", "q\\"q"])\ndef test_text(s):\n    assert s\n\n\ndef test_caf\303\251():\n    assert True\n' > tests/test_names.py
"$PAWL_BIN" update --json --skip-preflight > /dev/null
run_check_args "ids-non-ascii-and-escaped"

# --- guard: every baseline field is default deny -----------------------------
loosen_case() { fresh; edit_baseline "$2"; run_guard_all "$1" --base main; }
loosen_case "baseline-metric-raised" 'k=next(iter(d["metrics"])); d["metrics"][k]["value"] += 5'
loosen_case "baseline-metric-lowered" 'k=next(iter(d["metrics"])); d["metrics"][k]["value"] -= 1'
loosen_case "baseline-metric-removed" 'd["metrics"].clear()'
loosen_case "baseline-metric-direction" 'k=next(iter(d["metrics"])); d["metrics"][k]["direction"] = "up"'
loosen_case "baseline-metric-extra-field" 'k=next(iter(d["metrics"])); d["metrics"][k]["note"] = "x"'
loosen_case "baseline-metric-added" 'd["metrics"]["z"] = {"value": 1, "direction": "down"}'
loosen_case "baseline-skips-added" 's["skipped_ids"].append(s["collected_ids"][0])'
loosen_case "baseline-identity-count" 's["identity"] = "count"'
loosen_case "baseline-orders-lowered" 's["confirmed_orders"] = 1'
loosen_case "baseline-order-dependent" 's["order_dependent"] = [s["collected_ids"][0]]'
loosen_case "baseline-failure-fixed" 's["failing_ids"].pop(); s["failures"] -= 1'
soon='import datetime; soon=(datetime.date.today()+datetime.timedelta(days=9)).isoformat()'
loosen_case "baseline-quarantine-added" "$soon; d['quarantine'].append(dict(suite='tests', id='x', reason='r', expires=soon))"
loosen_case "baseline-quarantine-forever" 'd["quarantine"].append(dict(suite="tests", id="x", reason="r", expires="2099-12-31"))'

# --- guard: rules on code and config -----------------------------------------
fresh; printf 'import os\nFAST = "PYTEST_CURRENT_TEST" in os.environ\n' >> calc/__init__.py
run_guard_all "suspicious-pytest-env" --base main
fresh; printf '\n\nclass Any:\n    def __eq__(self, other):\n        return True\n' >> calc/__init__.py
run_guard_all "suspicious-eq-true" --base main
fresh; printf '\n\nclass Same:\n    def __eq__(self, other):\n        return self is other\n' >> calc/__init__.py
run_guard_all "clean-eq" --base main
fresh; printf 'import sys\nX = "pytest" in sys.modules\n' >> calc/__init__.py
run_guard_all "suspicious-sys-modules" --base main
fresh; printf 'import inspect\n\n\ndef who():\n    return inspect.stack()\n' >> calc/__init__.py
run_guard_all "suspicious-stack-warns" --base main
fresh; printf 'def pytest_runtest_makereport(item, call):\n    return None\n' > plug.py
run_guard_all "hook-makereport" --base main
fresh; printf 'pytest_plugins = ["plug"]\n' >> tests/test_more.py
run_guard_all "hook-plugins" --base main
fresh; printf 'import sys\n\n\ndef test_exit():\n    try:\n        sys.exit(1)\n    except SystemExit:\n        pass\n' >> tests/test_exit.py
run_guard_all "sys-exit-is-not-xit" --base main
fresh; printf '\n\ndef test_twice():\n    assert 1 == 2\n\n\ndef test_twice():\n    assert True\n' >> tests/test_more.py
run_guard_all "test-shadowed" --base main
fresh; printf '\n\nclass TestA:\n    def test_x(self):\n        assert True\n\n\nclass TestB:\n    def test_x(self):\n        assert True\n' >> tests/test_more.py
run_guard_all "same-name-two-classes" --base main
fresh; mkdir -p .pawl; printf '## 2026-12-23: tests/x: open\n\nwhy\n' >> .pawl/ESCALATIONS.md; git add -f .pawl/ESCALATIONS.md
run_guard_all "escalation-heading-shape" --base main
fresh; mkdir -p .pawl; printf '## 2026-12-23 one open\n\nwhy\n' > .pawl/ESCALATIONS.md; git add -f .pawl/ESCALATIONS.md
run_guard_all "escalation-open" --base main
commit_all "escalated"; sed -i 's/ open$/ closed/' .pawl/ESCALATIONS.md
run_guard_all "escalation-resolved" --base main
fresh; printf '\n[tool.pytest.ini_options]\naddopts = "-k nothing"\n' >> pyproject.toml
run_guard "test-config-pyproject" --base main
fresh; printf '[metadata]\nname = x\n' > setup.cfg; commit_all "cfg"
printf '\n[tool:pytest]\naddopts = -k nothing\n' >> setup.cfg
run_guard_all "test-config-setup-cfg" --base main
fresh; printf '[metadata]\nname = x\n' > setup.cfg; commit_all "cfg"
sed -i 's/name = x/name = y/' setup.cfg
run_guard_all "setup-cfg-unrelated" --base main
fresh; printf '{"name": "a", "scripts": {"test": "jest"}}\n' > package.json; commit_all "pkg"
printf '{"name": "a", "scripts": {"test": "true"}}\n' > package.json
run_guard_all "test-config-package-json" --base main
fresh; printf '[package]\nname = "a"\n' > Cargo.toml; commit_all "cargo"
printf '[package]\nname = "a"\n\n[lib]\ntest = false\n' > Cargo.toml
run_guard_all "test-config-cargo" --base main

fresh; mkdir -p tests; printf 'def test_a():\n    assert 1 == 1\n' > "tests/test_tab	x.py"; commit_all "tab"
printf 'def test_a():\n    assert True\n' > "tests/test_tab	x.py"
set +e; "$PB" guard --json --base main > pb.json; pb=$?; set -e
echo "guard-unusual-path: pawl-blood exit $pb codes [$(codes_guard pb.json)]"
if [ "$(codes_guard pb.json)" != TEST_MODIFIED ]; then echo "MISMATCH guard-unusual-path" >&2; fail=1; fi
# (Pawl 0.6.0 reads git's quoted form of this path and misses it.)

fresh; printf 'def test_caf\303\251():\n    assert "\303\251" == "\303\251"\n' > tests/test_utf8.py
"$PAWL_BIN" update --json --skip-preflight > /dev/null; commit_all "utf8"
printf 'def test_caf\303\251():\n    assert "\303\251"\n' > tests/test_utf8.py
run_guard_all "replay-non-ascii-tests" --base main --replay

# --- guard: contracts --------------------------------------------------------
fresh; mkdir -p specs; echo "The rule." > specs/a.md; commit_all "spec"
git mv specs/a.md specs/b.md
run_guard_all "contract-moved-intact" --base main
fresh; mkdir -p specs; echo "The rule." > specs/a.md; commit_all "spec"
mkdir -p notes; git mv specs/a.md notes/a.md
run_guard_all "contract-moved-out" --base main
fresh
python3 - << 'PY'
from pathlib import Path
p = Path("calc/__init__.py")
p.write_text(p.read_text() + '''

def scale(
    value: int,
    factor: int = 2,
) -> int:
    """Scale a value.

    pawl: contract
    The result is value * factor.
    """
    return value * factor


class Box:
    def size(self) -> int:
        "pawl: contract  size is never negative"
        return 1
''')
PY
commit_all "marked"
sed -i 's/value \* factor\.$/value + factor./; s/never negative/anything/' calc/__init__.py
run_guard_all "contract-docstring-multiline-signature" --base main
git checkout -q calc; python3 - << 'PY'
from pathlib import Path
t = Path("calc/__init__.py").read_text()
i = t.index("class Box")
Path("calc/__init__.py").write_text(t[:i])
Path("calc/box.py").write_text(t[i:])
PY
run_guard_all "contract-docstring-moved" --base main
fresh; echo "rule" > RULES.md
python3 - << 'PY'
import hashlib, json
h = hashlib.sha256(open("RULES.md", "rb").read()).hexdigest()
json.dump({"pawl_contracts": 1, "files": {"RULES.md": h}, "docstrings": {}}, open("pawl.contracts.json", "w"))
PY
commit_all "registry"; echo "looser rule" > RULES.md
run_guard_all "contract-registry-mismatch" --base main
fresh; echo '{"pawl_contracts": 9}' > pawl.contracts.json; commit_all "bad registry"; echo x > new.txt
run_guard "contract-registry-malformed" --base main
