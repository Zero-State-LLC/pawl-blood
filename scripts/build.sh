#!/usr/bin/env bash
# Build pawl-blood with the pinned Blood seed compiler.
# Treats imported-module type warnings as failures (GAP-16).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BLOOD_ROOT="${BLOOD_ROOT:-/tmp/pawl-blood-deps/blood}"
SEED="${BLOOD_SEED:-$BLOOD_ROOT/bootstrap/seed}"
export PATH="/usr/lib/llvm-18/bin:${PATH}"
export BLOOD_RUST_RUNTIME="${BLOOD_RUST_RUNTIME:-$BLOOD_ROOT/bootstrap/libblood_runtime_blood.a}"
OUT="${1:-$ROOT/build/pawl-blood}"
mkdir -p "$(dirname "$OUT")"
LOG="$(mktemp)"
set +e
"$SEED" build "$ROOT/src/main.blood" -o "$OUT" --no-parallel >"$LOG" 2>&1
status=$?
set -e
cat "$LOG"
if grep -Eiq 'warning(\[|:)|type error\(s\) in imported modules' "$LOG"; then
  echo "error: compiler warnings treated as failures" >&2
  rm -f "$LOG"
  exit 1
fi
rm -f "$LOG"
exit "$status"
