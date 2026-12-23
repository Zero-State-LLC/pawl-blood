#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BLOOD_ROOT="${BLOOD_ROOT:-/tmp/pawl-blood-deps/blood}"
SEED="${BLOOD_SEED:-$BLOOD_ROOT/bootstrap/seed}"
export PATH="/usr/lib/llvm-18/bin:${PATH}"
export BLOOD_RUST_RUNTIME="${BLOOD_RUST_RUNTIME:-$BLOOD_ROOT/bootstrap/libblood_runtime_blood.a}"
OUT="$ROOT/build/unit_tests"
mkdir -p "$ROOT/build"
LOG="$(mktemp)"
"$SEED" build "$ROOT/src/unit_tests.blood" -o "$OUT" --no-parallel >"$LOG" 2>&1
cat "$LOG"
if grep -Eiq 'warning(\[|:)|type error\(s\) in imported modules' "$LOG"; then
  echo "error: compiler warnings treated as failures" >&2
  exit 1
fi
"$OUT"
