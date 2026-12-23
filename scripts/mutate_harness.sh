#!/usr/bin/env bash
# Prove the unit harness fails when a rule is deliberately broken.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/src/unit_tests.blood"
BAK="$(mktemp)"
cp "$SRC" "$BAK"
restore() { cp "$BAK" "$SRC"; rm -f "$BAK"; }
trap restore EXIT
python3 - << PY
from pathlib import Path
p = Path("$SRC")
text = p.read_text()
old = 'expect(new_ids.len() == 1, "new failure detected");'
new = 'expect(new_ids.len() == 0, "new failure detected");'
if old not in text:
    raise SystemExit("mutation target not found")
p.write_text(text.replace(old, new, 1))
PY
set +e
"$ROOT/scripts/test_unit.sh" >/tmp/mutate-unit.log 2>&1
code=$?
set -e
if [ "$code" -eq 0 ]; then
  echo "mutation check FAILED: broken rule still passed" >&2
  cat /tmp/mutate-unit.log
  exit 1
fi
echo "mutation check passed: broken rule exited $code"
