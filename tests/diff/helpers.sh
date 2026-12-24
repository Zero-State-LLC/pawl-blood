#!/usr/bin/env bash
# Helpers shared by gate_cases.sh and rule_cases.sh. Sourced by run_diff.sh,
# which defines fresh, compare, run_check, run_guard, and the `fail` flag.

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
metric_case() {  # label, script, extract, baseline value, extra config line
  fresh
  printf '%s\n' "$2" > metric.py
  printf '\n[[metric]]\nname = "m"\ncommand = "python3 metric.py"\ndirection = "down"\nextract = '"'%s'"'\n%s\n' "$3" "${5:-}" >> pawl.toml
  edit_baseline "d['metrics']['m'] = {'value': $4, 'direction': 'down'}"
  run_check_args "$1"
}
