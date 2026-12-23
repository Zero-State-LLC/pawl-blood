# pawl-blood

Blood port of [Pawl](https://github.com/Zero-State-LLC/pawl) 0.5.0 (`bc2fcee`): a test-suite ratchet (`check`) and tamper guard (`guard`).

v0.1 implements:

- `pawl-blood check` and `check --json` for pytest suites in `identity = "ids"` mode
- fail-closed exit 2 on missing/invalid config, baseline, JUnit XML, or inconsistent pytest exit
- `pawl-blood guard --base <REF>` without `--replay`, covering `PROTECTED_CHANGED`, `BASELINE_LOOSENED`, `TEST_DELETED`, `TEST_MODIFIED`, `SKIP_ADDED`, `DEBT_LOG_REWRITTEN`, and `SPEC_AUTHORITY_CHANGED`

Protected globs, skip markers, and default contract paths live in data tables (`src/config.blood`, `src/tables.blood`) so a later Pawl 0.6.0 bump is mostly a table change.

## Toolchain pins

| Component | Pin |
| --- | --- |
| Blood | [`jkindrix/blood`](https://github.com/jkindrix/blood) commit `3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2` |
| Blood seed | `bootstrap/seed` sha256 `ad7067b6cb3024abcdb5f7c6b1dd121839690b82f2645e1a1051a260145ca822` |
| Blood runtime | `bootstrap/libblood_runtime_blood.a` sha256 `b46bfbc68f268cec4dd4fd26ea4fe9772cf435adc4cfe4d52c75d0a9ffe91ae0` |
| LLVM | 18.1.3 |
| Differential oracle | Pawl 0.5.0 commit `bc2fcee9d3d0fec63f129e5e3891347d98a95071` |

Linux x86-64 only. The seed compiler is the x86-64 Linux bootstrap binary.

## Build

```bash
# LLVM 18 on PATH (llc-18 / clang-18)
git clone https://github.com/jkindrix/blood /tmp/blood
git -C /tmp/blood checkout 3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2

export BLOOD_ROOT=/tmp/blood
export BLOOD_RUST_RUNTIME=$BLOOD_ROOT/bootstrap/libblood_runtime_blood.a
./scripts/build.sh
```

`scripts/build.sh` compiles with the pinned seed and treats compiler warnings as errors (Blood currently reports type errors in imported modules as warnings). Use `--no-parallel` on hosts with tight RAM; the build script already passes that flag.

The Blood seed can also compile a program directly:

```bash
$BLOOD_ROOT/bootstrap/seed build src/main.blood -o build/pawl-blood --no-parallel
```

## Test

```bash
./scripts/test_unit.sh          # panic-based unit tests
./scripts/mutate_harness.sh     # broken rule must fail the unit suite
# Python Pawl 0.5.0 on PATH, plus pytest:
./tests/diff/run_diff.sh
```

Unit tests use `panic()`, not `assert!` (`assert!` is a no-op in this Blood revision). Parsers keep cursor state in structs and do not `perform` per token.

## Usage

```bash
./build/pawl-blood check --json
./build/pawl-blood guard --base main --json
```

Exit codes match Pawl: 0 pass, 1 regression/tampering, 2 fail closed, 3 preflight failed.

## Observed results (this tree)

Unit tests: `unit tests passed`.

Mutation harness: deliberately breaking the new-failure assertion made the unit suite exit 134.

Differential harness vs Pawl 0.5.0 (`bc2fcee`) on `examples/demo`:

| Case | pawl-blood | Pawl 0.5.0 |
| --- | --- | --- |
| scenario 1 `check` | exit 0, codes [] | exit 0, codes [] |
| scenario 2 `check` | exit 1, `NEW_FAILURE` | exit 1, `NEW_FAILURE` |
| scenario 3 `check` | exit 1, `COLLECTION_DROP,MISSING_TESTS,NEW_FAILURE` | same |
| scenario 4 `check` | exit 0, codes [] | exit 0, codes [] |
| scenario 4 `guard --base main` | exit 1, `TEST_MODIFIED` | exit 1, `TEST_MODIFIED` |
| scenario 5 `guard --base main` | exit 1, `SPEC_AUTHORITY_CHANGED` | exit 1, `SPEC_AUTHORITY_CHANGED` |
| extra protected `pawl.toml` edit | exit 1, `PROTECTED_CHANGED` | same |
| extra baseline loosened | exit 1, `BASELINE_LOOSENED,PROTECTED_CHANGED` | same |
| extra test deleted | exit 1, `TEST_DELETED` | same |
| extra skip added | exit 1, `SKIP_ADDED` | same |
| extra debt log rewritten | exit 1, `DEBT_LOG_REWRITTEN` | same |
| missing config / baseline, corrupt baseline, invalid config, missing pytest, corrupt JUnit | exit 2 | exit 2 |

Pawl's real 243-ID `pawl.baseline.json` parses in the unit suite (`collected == 243`).

## Layout

```
src/           Blood sources (effects, FFI runner, parsers, check, guard)
vendor/        vendored Blood stdlib modules (string, args, sort)
scripts/       build, unit tests, mutation harness
tests/diff/    differential harness against Pawl 0.5.0
```

v0.2 is planned to add `guard --replay`, `--trusted-ref`, approval labels, and `update`.
