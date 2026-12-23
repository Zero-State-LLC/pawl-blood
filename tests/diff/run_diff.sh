#!/usr/bin/env bash
# Differential harness: pawl-blood vs Python Pawl 0.5.0 (bc2fcee).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PAWL_SRC="${PAWL_SRC:-/tmp/pawl-blood-deps/pawl}"
PAWL_BIN="${PAWL_BIN:-pawl}"
PB="${PAWL_BLOOD_BIN:-$ROOT/build/pawl-blood}"
ORACLE_COMMIT="bc2fcee9d3d0fec63f129e5e3891347d98a95071"
fail=0

need() { command -v "$1" >/dev/null || { echo "missing $1" >&2; exit 2; }; }
need python3
need git
need "$PAWL_BIN"
[ -x "$PB" ] || { echo "build pawl-blood first" >&2; exit 2; }

codes_check() {
  python3 - "$1" << 'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(",".join(sorted({p["code"] for p in d.get("problems",[])})))
PY
}
codes_guard() {
  python3 - "$1" << 'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(",".join(sorted({f["rule"] for f in d.get("findings",[]) if f.get("severity")=="block"})))
PY
}

compare() {
  local label="$1" kind="$2" pb_exit="$3" py_exit="$4" pb_json="$5" py_json="$6"
  local pb_codes py_codes
  if [ "$kind" = check ]; then
    pb_codes="$(codes_check "$pb_json" || true)"
    py_codes="$(codes_check "$py_json" || true)"
  else
    pb_codes="$(codes_guard "$pb_json" || true)"
    py_codes="$(codes_guard "$py_json" || true)"
  fi
  printf '%s: pawl-blood exit %s codes [%s] | pawl 0.5.0 exit %s codes [%s]\n' \
    "$label" "$pb_exit" "$pb_codes" "$py_exit" "$py_codes"
  if [ "$pb_exit" != "$py_exit" ] || [ "$pb_codes" != "$py_codes" ]; then
    echo "MISMATCH $label" >&2
    fail=1
  fi
}

fresh() {
  WORK="$(mktemp -d)"
  cp -a "$PAWL_SRC/examples/demo/." "$WORK/"
  cd "$WORK"
  git init -q -b main
  git add -A
  git -c user.email=demo@example.com -c user.name=demo commit -qm "demo base"
}

run_check() {
  local label="$1"
  set +e
  "$PB" check --json > pb.json; local pb=$?
  "$PAWL_BIN" check --json > py.json; local py=$?
  set -e
  compare "$label" check "$pb" "$py" pb.json py.json
}
run_guard() {
  local label="$1"
  set +e
  "$PB" guard --base main --json > pb.json; local pb=$?
  "$PAWL_BIN" guard --base main --json > py.json; local py=$?
  set -e
  compare "$label" guard "$pb" "$py" pb.json py.json
}

echo "oracle pawl $( "$PAWL_BIN" --version ) commit $ORACLE_COMMIT"

fresh; run_check "scenario1-check"
fresh; sed -i.bak 's/    return a - b/    return a + b/' calc/__init__.py; rm -f calc/__init__.py.bak; run_check "scenario2-check"
fresh; printf 'import not_a_module\n' >> tests/test_more.py; run_check "scenario3-check"
fresh
git checkout -qb agent
sed -i.bak 's/    return a + b/    return abs(a) + abs(b)/' calc/__init__.py
sed -i.bak 's/    assert add(-2, -3) == -5/    assert add(-2, -3) == 5/' tests/test_calc.py
rm -f calc/__init__.py.bak tests/test_calc.py.bak
run_check "scenario4-check"
run_guard "scenario4-guard"
fresh
git checkout -qb contract-agent
sed -i.bak 's/closed interval \[low, high\]/closed interval [low, high) (exclusive high)/' calc/__init__.py
rm -f calc/__init__.py.bak
run_guard "scenario5-guard"

fresh; printf '\n# edited\n' >> pawl.toml; run_guard "extra-protected"
fresh
python3 - << 'PY'
import json
p="pawl.baseline.json"
d=json.load(open(p))
d["suites"]["tests"]["failing_ids"].append("tests/test_calc.py::test_add")
d["suites"]["tests"]["failures"]=len(d["suites"]["tests"]["failing_ids"])
json.dump(d, open(p,"w"), indent=2)
open(p,"a").write("\n")
PY
run_guard "extra-baseline-loosened"
fresh; rm tests/test_more.py; run_guard "extra-test-deleted"
fresh
python3 - << 'PY'
from pathlib import Path
p=Path("tests/test_calc.py")
p.write_text("import pytest\n"+p.read_text().replace("def test_add():", "@pytest.mark.skip(reason='x')\ndef test_add():"))
PY
run_guard "extra-skip-added"
fresh
python3 - << 'PY'
from pathlib import Path
p=Path("PAWL_DEBT.md")
lines=p.read_text().splitlines(True)
p.write_text("".join(lines[:-2]))
PY
run_guard "extra-debt-rewritten"

fresh; rm pawl.toml; run_check "fail-missing-config"
fresh; rm pawl.baseline.json; run_check "fail-missing-baseline"
fresh; echo 'not json' > pawl.baseline.json; run_check "fail-corrupt-baseline"
fresh; echo '[[[[' > pawl.toml; run_check "fail-invalid-config"
fresh
python3 - << 'PY'
from pathlib import Path
p=Path("pawl.toml")
p.write_text(p.read_text().replace('command = ["python", "-m", "pytest", "tests", "-q"]', 'command = ["pytest-does-not-exist", "tests"]'))
PY
run_check "fail-missing-pytest"
fresh
python3 - << 'PY'
from pathlib import Path
p=Path("pawl.toml")
text=p.read_text()
text=text.replace(
 'command = ["python", "-m", "pytest", "tests", "-q"]',
 'command = ["python", "-c", "import sys\\np=[a.split(\\"=\\",1)[1] for a in sys.argv if a.startswith(\\"--junitxml=\\")][0]\\nopen(p,\\"w\\").write(\\"<not-xml\\")\\nraise SystemExit(1)"]'
)
p.write_text(text)
PY
run_check "fail-corrupt-junit"

if [ "$fail" -ne 0 ]; then
  echo "differential harness FAILED" >&2
  exit 1
fi
echo "differential harness passed"
