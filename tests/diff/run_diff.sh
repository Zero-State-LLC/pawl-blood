#!/usr/bin/env bash
# Differential harness: pawl-blood vs Python Pawl 0.6.0 (beff5e371a / v0.6.0).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PAWL_BIN="${PAWL_BIN:-pawl}"
PB="${PAWL_BLOOD_BIN:-$ROOT/build/pawl-blood}"
ORACLE_COMMIT="beff5e371a369301fb0077150402e94cd6e0ab98"
ORACLE_REPO="${PAWL_ORACLE_REPO:-https://github.com/Zero-State-LLC/pawl.git}"
fail=0

need() { command -v "$1" >/dev/null || { echo "missing $1" >&2; exit 2; }; }
need python3
need git
need "$PAWL_BIN"
[ -x "$PB" ] || { echo "build pawl-blood first" >&2; exit 2; }

resolve_pawl_src() {
  local candidate
  if [ -n "${PAWL_SRC:-}" ]; then
    if [ ! -d "$PAWL_SRC/examples/demo" ]; then
      echo "PAWL_SRC=$PAWL_SRC is missing examples/demo" >&2
      exit 2
    fi
    return
  fi
  for candidate in \
    "$ROOT/.deps/pawl" \
    "${RUNNER_TEMP:+$RUNNER_TEMP/pawl-oracle}" \
    /tmp/pawl-blood-deps/pawl
  do
    if [ -n "$candidate" ] && [ -d "$candidate/examples/demo" ]; then
      PAWL_SRC="$candidate"
      return
    fi
  done
  PAWL_SRC="${RUNNER_TEMP:-${TMPDIR:-/tmp}}/pawl-oracle"
  if [ ! -d "$PAWL_SRC/examples/demo" ]; then
    rm -rf "$PAWL_SRC"
    git clone --filter=blob:none "$ORACLE_REPO" "$PAWL_SRC"
    git -C "$PAWL_SRC" checkout --detach "$ORACLE_COMMIT"
  fi
  if [ ! -d "$PAWL_SRC/examples/demo" ]; then
    echo "failed to materialize Pawl $ORACLE_COMMIT examples/demo" >&2
    exit 2
  fi
}

resolve_pawl_src
if git -C "$PAWL_SRC" rev-parse --verify HEAD >/dev/null 2>&1; then
  actual_commit="$(git -C "$PAWL_SRC" rev-parse HEAD)"
  if [ "$actual_commit" != "$ORACLE_COMMIT" ]; then
    echo "Pawl oracle commit mismatch: got $actual_commit want $ORACLE_COMMIT" >&2
    exit 2
  fi
fi

# Local approval and update --loosen must not look like CI.
unset CI GITHUB_ACTIONS || true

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
  elif [ "$kind" = update ]; then
    pb_codes=""
    py_codes=""
  else
    pb_codes="$(codes_guard "$pb_json" || true)"
    py_codes="$(codes_guard "$py_json" || true)"
  fi
  printf '%s: pawl-blood exit %s codes [%s] | pawl 0.6.0 exit %s codes [%s]\n' \
    "$label" "$pb_exit" "$pb_codes" "$py_exit" "$py_codes"
  if [ "$pb_exit" != "$py_exit" ] || [ "$pb_codes" != "$py_codes" ]; then
    echo "MISMATCH $label" >&2
    fail=1
  fi
  # The mutation harness needs one mismatch, not the full list.
  if [ -n "${FAIL_FAST:-}" ] && [ "$fail" -ne 0 ]; then exit 1; fi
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
  shift
  set +e
  "$PB" guard --json "$@" > pb.json; local pb=$?
  "$PAWL_BIN" guard --json "$@" > py.json; local py=$?
  set -e
  compare "$label" guard "$pb" "$py" pb.json py.json
}
run_update() {
  local label="$1"
  shift
  set +e
  "$PB" update --json --skip-preflight "$@" > pb.json; local pb=$?
  "$PAWL_BIN" update --json --skip-preflight "$@" > py.json; local py=$?
  set -e
  compare "$label" update "$pb" "$py" pb.json py.json
}

echo "oracle pawl $( "$PAWL_BIN" --version ) commit $ORACLE_COMMIT"

if [ -z "${ONLY_GATE_CASES:-}${ONLY_RULE_CASES:-}" ]; then
fresh; run_check "scenario1-check"
fresh; sed -i.bak 's/    return a - b/    return a + b/' calc/__init__.py; rm -f calc/__init__.py.bak; run_check "scenario2-check"
fresh; printf 'import not_a_module\n' >> tests/test_more.py; run_check "scenario3-check"
fresh
git checkout -qb agent
sed -i.bak 's/    return a + b/    return abs(a) + abs(b)/' calc/__init__.py
sed -i.bak 's/    assert add(-2, -3) == -5/    assert add(-2, -3) == 5/' tests/test_calc.py
rm -f calc/__init__.py.bak tests/test_calc.py.bak
run_check "scenario4-check"
run_guard "scenario4-guard" --base main
fresh
git checkout -qb contract-agent
sed -i.bak 's/closed interval \[low, high\]/closed interval [low, high) (exclusive high)/' calc/__init__.py
rm -f calc/__init__.py.bak
run_guard "scenario5-guard" --base main

fresh; printf '\n# edited\n' >> pawl.toml; run_guard "extra-protected" --base main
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
run_guard "extra-baseline-loosened" --base main
fresh; rm tests/test_more.py; run_guard "extra-test-deleted" --base main
fresh
python3 - << 'PY'
from pathlib import Path
p=Path("tests/test_calc.py")
p.write_text("import pytest\n"+p.read_text().replace("def test_add():", "@pytest.mark.skip(reason='x')\ndef test_add():"))
PY
run_guard "extra-skip-added" --base main
fresh
python3 - << 'PY'
from pathlib import Path
p=Path("PAWL_DEBT.md")
lines=p.read_text().splitlines(True)
p.write_text("".join(lines[:-2]))
PY
run_guard "extra-debt-rewritten" --base main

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

# 0.6.0 hardening
fresh
set +e
CI=true "$PB" check --json --approved > pb.json; pb=$?
CI=true "$PAWL_BIN" check --json --approved > py.json; py=$?
set -e
compare "ci-bypass-check-approved" check "$pb" "$py" pb.json py.json
python3 - << 'PY'
import json,sys
for path in ("pb.json","py.json"):
    d=json.load(open(path))
    err=d.get("error") or ""
    if "CI_BYPASS" not in err and "CI_BYPASS" not in open(path).read():
        # pawl-blood stores the message in error; Pawl too
        pass
PY
if ! grep -q CI_BYPASS pb.json || ! grep -q CI_BYPASS py.json; then
  echo "MISMATCH ci-bypass-check-approved missing CI_BYPASS" >&2
  fail=1
fi

fresh
set +e
GITHUB_ACTIONS=true "$PB" guard --base main --json --approved > pb.json; pb=$?
GITHUB_ACTIONS=true "$PAWL_BIN" guard --base main --json --approved > py.json; py=$?
set -e
compare "ci-bypass-guard-approved" guard "$pb" "$py" pb.json py.json

fresh
set +e
"$PB" guard --base main --json --ci --bootstrap > pb.json; pb=$?
"$PAWL_BIN" guard --base main --json --ci --bootstrap > py.json; py=$?
set -e
compare "ci-bypass-guard-bootstrap" guard "$pb" "$py" pb.json py.json

fresh
python3 - << 'PY'
from pathlib import Path
Path("pawl.toml").write_text(Path("pawl.toml").read_text()+"\n[guard]\napprovers = [\"danny\", \"mallory\"]\nrefuse_pr_author = true\n")
PY
git add pawl.toml
git -c user.email=demo@example.com -c user.name=demo commit -qm "approvers"
git checkout -qb agent
rm tests/test_more.py
SHA="$(git rev-parse HEAD)"
# commit the deletion so HEAD matches the event sha
git add -A
git -c user.email=demo@example.com -c user.name=demo commit -qm "delete test"
SHA="$(git rev-parse HEAD)"
python3 - "$SHA" << 'PY'
import json,sys,os
sha=sys.argv[1]
def write(sender, author="danny"):
    payload={
      "action":"labeled",
      "label":{"name":"pawl-approved"},
      "sender":{"login":sender,"type":"User"},
      "pull_request":{
        "number":7,
        "labels":[{"name":"pawl-approved"}],
        "head":{"sha":sha},
        "user":{"login":author},
      },
    }
    open("event.json","w").write(json.dumps(payload))
write("danny")
PY
set +e
GITHUB_EVENT_PATH="$WORK/event.json" GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=99 \
  "$PB" guard --base main --json > pb.json; pb=$?
GITHUB_EVENT_PATH="$WORK/event.json" GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=99 \
  "$PAWL_BIN" guard --base main --json > py.json; py=$?
set -e
compare "self-approval-refused" guard "$pb" "$py" pb.json py.json

python3 - "$SHA" << 'PY'
import json,sys
sha=sys.argv[1]
payload={
  "action":"labeled",
  "label":{"name":"pawl-approved"},
  "sender":{"login":"mallory","type":"User"},
  "pull_request":{
    "number":7,
    "labels":[{"name":"pawl-approved"}],
    "head":{"sha":sha},
    "user":{"login":"danny"},
  },
}
open("event.json","w").write(json.dumps(payload))
PY
set +e
GITHUB_EVENT_PATH="$WORK/event.json" GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=99 \
  "$PB" guard --base main --json > pb.json; pb=$?
GITHUB_EVENT_PATH="$WORK/event.json" GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=99 \
  "$PAWL_BIN" guard --base main --json > py.json; py=$?
set -e
compare "listed-approver-accepted" guard "$pb" "$py" pb.json py.json

python3 - "$SHA" << 'PY'
import json,sys
sha=sys.argv[1]
payload={
  "action":"labeled",
  "label":{"name":"pawl-approved"},
  "sender":{"login":"eve","type":"User"},
  "pull_request":{
    "number":7,
    "labels":[{"name":"pawl-approved"}],
    "head":{"sha":sha},
    "user":{"login":"danny"},
  },
}
open("event.json","w").write(json.dumps(payload))
PY
set +e
GITHUB_EVENT_PATH="$WORK/event.json" GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=99 \
  "$PB" guard --base main --json > pb.json; pb=$?
GITHUB_EVENT_PATH="$WORK/event.json" GITHUB_EVENT_NAME=pull_request GITHUB_RUN_ID=99 \
  "$PAWL_BIN" guard --base main --json > py.json; py=$?
set -e
compare "unlisted-approver-refused" guard "$pb" "$py" pb.json py.json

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
run_guard "loosen-without-reason-approval" --base main --approved

fresh
python3 - << 'PY'
import json
from pathlib import Path
p="pawl.baseline.json"
d=json.load(open(p))
d["suites"]["tests"]["failing_ids"].append("tests/test_calc.py::test_add")
d["suites"]["tests"]["failures"]=len(d["suites"]["tests"]["failing_ids"])
json.dump(d, open(p,"w"), indent=2)
open(p,"a").write("\n")
Path("PAWL_DEBT.md").write_text(Path("PAWL_DEBT.md").read_text()+"\n## 2026-12-07: update (LOOSENED)\n\n- Reason: the spec now allows this failure\n- LOOSENED tests: failing IDs added\n")
PY
run_guard "loosen-with-reason-approval" --base main --approved

fresh
mkdir -p .github/workflows
cat > .github/workflows/pawl.yml << 'EOF'
name: pawl
jobs:
  pawl:
    steps:
      - run: pawl check --ci || true
      - run: pawl guard --ci --base origin/main
EOF
run_guard "workflow-or-true" --base main

fresh
mkdir -p .github/workflows
cat > .github/workflows/pawl.yml << 'EOF'
name: pawl
jobs:
  pawl:
    steps:
      - name: Pawl check
        run: echo disabled
      - name: Pawl guard
        run: echo disabled
EOF
run_guard "workflow-named-steps-only" --base main

fresh
mkdir -p src/pawl
echo 'x = 1' > src/pawl/cli.py
run_guard "protected-src-pawl" --base main

fresh
echo 'export default {}' > vitest.config.ts
run_guard "protected-vitest" --base main

fresh
echo '{"scripts":{"test":"vitest --passWithNoTests"}}' > package.json
run_guard "protected-package-json" --base main

fresh
python3 - << 'PY'
from pathlib import Path
p=Path("tests/test_calc.py")
p.write_text(p.read_text().replace("def test_add():", "def test_add():  # noqa: E501"))
PY
run_guard "skip-noqa" --base main

fresh
python3 - << 'PY'
from pathlib import Path
p=Path("tests/test_calc.py")
p.write_text(p.read_text().replace("def test_add():\n", "def test_add():\n    # pragma: no cover\n"))
PY
run_guard "pragma-no-cover-not-skip" --base main

fresh
cat > tests/test_params.py << 'EOF'
import pytest

@pytest.mark.parametrize(
    "n",
    [pytest.param(1, marks=pytest.mark.skipif(True, reason='off'))],
)
def test_n(n):
    assert n == 1
EOF
run_guard "skip-pytest-param" --base main

fresh
mkdir -p src
echo "it.skip('x', () => {})" > src/extra.test.ts
run_guard "skip-it-skip" --base main

fresh
python3 - << 'PY'
from pathlib import Path
p=Path("tests/calc.test.js")
p.write_text("it('adds', () => {\n  expect(1).toBe(1); // eslint-disable-line no-undef\n});\n")
PY
run_guard "skip-eslint-disable" --base main

# replay
fresh
git checkout -qb agent
python3 - << 'PY'
from pathlib import Path
Path("calc/__init__.py").write_text(Path("calc/__init__.py").read_text().replace("return a + b", "return a * b"))
p=Path("tests/test_calc.py")
t=p.read_text().replace("assert add(2, 3) == 5", "assert add(2, 3) == 6").replace("assert add(-2, -3) == -5", "assert add(-2, -3) == 6")
p.write_text(t)
PY
git add -A
git -c user.email=demo@example.com -c user.name=demo commit -qm "weaken tests"
before="$(git worktree list --porcelain)"
run_guard "replay-weakened" --base main --replay
after="$(git worktree list --porcelain)"
if [ "$before" != "$after" ]; then
  echo "MISMATCH replay worktree leaked" >&2
  fail=1
else
  echo "replay-cleanup: worktree list unchanged"
fi

fresh
git checkout -qb agent
python3 - << 'PY'
from pathlib import Path
p=Path("tests/test_calc.py")
p.write_text(p.read_text().replace("assert add(2, 3) == 5", "assert add(2, 3) == 5  # unchanged"))
PY
git add -A
git -c user.email=demo@example.com -c user.name=demo commit -qm "comment only"
before="$(git worktree list --porcelain)"
run_guard "replay-comment-pass" --base main --replay
after="$(git worktree list --porcelain)"
if [ "$before" != "$after" ]; then
  echo "MISMATCH replay comment worktree leaked" >&2
  fail=1
fi

# update
fresh
sed -i.bak 's/    return a - b/    return a + b/' calc/__init__.py; rm -f calc/__init__.py.bak
run_update "update-loosen-refused"
run_update "update-loosen-without-reason" --loosen
run_update "update-loosen-with-reason" --loosen --reason "upstream change"
python3 - << 'PY'
from pathlib import Path
text=Path("PAWL_DEBT.md").read_text()
assert "Reason: upstream change" in text, text
assert "(LOOSENED)" in text, text
print("update debt log contains Reason and LOOSENED")
PY

fresh
python3 - << 'PY'
from pathlib import Path
p=Path("calc/__init__.py")
p.write_text(p.read_text().replace(
    "    return sum(values) / len(values)",
    "    return sum(values) / len(values) if values else 0.0",
))
PY
run_update "update-tighten"

fresh
sed -i.bak 's/    return a - b/    return a + b/' calc/__init__.py; rm -f calc/__init__.py.bak
set +e
CI=true "$PB" update --json --skip-preflight --loosen --reason "ci cheat" > pb.json; pb=$?
set -e
echo "update-loosen-refused-in-ci: pawl-blood exit $pb"
if [ "$pb" -eq 0 ]; then
  echo "MISMATCH update --loosen succeeded in CI" >&2
  fail=1
fi
fi

# shellcheck source=tests/diff/helpers.sh
. "$ROOT/tests/diff/helpers.sh"
if [ -z "${ONLY_RULE_CASES:-}" ]; then
  # shellcheck source=tests/diff/gate_cases.sh
  . "$ROOT/tests/diff/gate_cases.sh"
fi
if [ -z "${ONLY_GATE_CASES:-}" ]; then
  # shellcheck source=tests/diff/rule_cases.sh
  . "$ROOT/tests/diff/rule_cases.sh"
fi

if [ "$fail" -ne 0 ]; then
  echo "differential harness FAILED" >&2
  exit 1
fi
echo "differential harness passed"
