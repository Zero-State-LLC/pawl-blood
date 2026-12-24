# pawl-blood

Blood port of [Pawl](https://github.com/Zero-State-LLC/pawl) 0.6.0 (`beff5e371a` / `v0.6.0`): a test-suite ratchet (`check`), tamper guard (`guard`, including `--replay`), and baseline writer (`update`).

v0.2 implements:

- Pawl 0.6.0 hardening: `guard.approvers` and `guard.refuse_pr_author`, CI refusal of `--approved` and `--bootstrap`, workflow lint of `.github/workflows/pawl.yml`, expanded default protected paths, per-finding fix strings, and the new skip signals (`# noqa`, `eslint-disable`, `pytest.param` marks). `# pragma: no cover` is not a skip.
- `pawl-blood guard --replay`: temporary `git worktree` at the merge base, base tests against candidate code, cleanup on every exit path
- `pawl-blood update`: regenerate `pawl.baseline.json`, refuse loosening unless `--loosen --reason "..."`, refuse `--loosen` in CI, append a structured `LOOSENED` debt-log entry

Protected globs, skip markers, and fix strings live in data tables (`src/config.blood`, `src/tables.blood`, `src/skipscan.blood`).

## Toolchain pins

| Component | Pin |
| --- | --- |
| Blood | [`jkindrix/blood`](https://github.com/jkindrix/blood) commit `3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2` |
| Blood seed | `bootstrap/seed` sha256 `ad7067b6cb3024abcdb5f7c6b1dd121839690b82f2645e1a1051a260145ca822` |
| Blood runtime | `bootstrap/libblood_runtime_blood.a` sha256 `b46bfbc68f268cec4dd4fd26ea4fe9772cf435adc4cfe4d52c75d0a9ffe91ae0` |
| LLVM | 18.1.3 |
| Differential oracle | Pawl 0.6.0 commit `beff5e371a369301fb0077150402e94cd6e0ab98` (`v0.6.0`) |

Linux x86-64 only. The seed compiler is the x86-64 Linux bootstrap binary.

## Build

```bash
# LLVM 18 on PATH (llc-18 / clang-18)
git clone https://github.com/jkindrix/blood /tmp/pawl-blood-deps/blood
git -C /tmp/pawl-blood-deps/blood checkout 3ceccbd2d0a57d43bf6d45a197fdc90d553eddf2

export BLOOD_ROOT=/tmp/pawl-blood-deps/blood
export BLOOD_RUST_RUNTIME=$BLOOD_ROOT/bootstrap/libblood_runtime_blood.a
./scripts/build.sh
```

`scripts/build.sh` compiles with the pinned seed and treats compiler warnings as errors (Blood currently reports type errors in imported modules as warnings). Use `--no-parallel` on hosts with tight RAM; the build script already passes that flag.

## Test

```bash
./scripts/test_unit.sh          # panic-based unit tests
./scripts/mutate_harness.sh     # broken rule must fail the unit suite
# Python Pawl 0.6.0 on PATH, plus pytest:
./tests/diff/run_diff.sh
```

GitHub Actions (`.github/workflows/ci.yml`) runs the same four commands on `ubuntu-latest`. The differential harness uses `pawl` from `pawl-gate==0.6.0` and loads `examples/demo` from `PAWL_SRC`, a local checkout, or a clone of Pawl `beff5e371a`.

Unit tests use `panic()`, not `assert!` (`assert!` is a no-op in this Blood revision). Parsers keep cursor state in structs and do not `perform` per token.

## Usage

```bash
./build/pawl-blood check --json
./build/pawl-blood guard --base main --replay --json
./build/pawl-blood update
./build/pawl-blood update --loosen --reason "why"
```

Exit codes match Pawl: 0 pass, 1 regression/tampering, 2 fail closed, 3 preflight failed.

## Layout

```
src/           Blood sources (effects, FFI runner, parsers, check, guard, replay, update)
vendor/        vendored Blood stdlib modules (string, args, sort)
scripts/       build, unit tests, mutation harness
tests/diff/    differential harness against Pawl 0.6.0
```

## License

Apache-2.0, the same as Pawl. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
