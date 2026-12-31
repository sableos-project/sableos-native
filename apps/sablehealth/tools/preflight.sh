#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# One developer entrypoint, no device, no credentials, no automatic installation.
set -euo pipefail
export LC_ALL=C.UTF-8 LANG=C.UTF-8
cd "$(dirname "${BASH_SOURCE[0]}")/.."
for tool in cargo cmake ctest python3; do
    command -v "$tool" >/dev/null || { echo "HOLD_MISSING_TOOL=$tool" >&2; exit 2; }
done
sh -n tools/container-build.sh
python3 -B tools/check_contract.py
python3 -B -m unittest discover -s tests -p 'test_*.py'
cargo fmt --manifest-path core/Cargo.toml --all -- --check
cargo clippy --manifest-path core/Cargo.toml --locked --offline --all-targets -- -D warnings
cargo test --manifest-path core/Cargo.toml --locked --offline
python3 -B tools/quality_gate.py run cmake -S . -B build -DCMAKE_BUILD_TYPE=Debug -DBUILD_TESTING=ON
python3 -B tools/quality_gate.py run cmake --build build --parallel 2
python3 -B tools/quality_gate.py run cmake --build build --target all_qmllint
ctest --test-dir build --output-on-failure
echo PASS_SH_N3_LOCAL_NATIVE_TESTS_NOT_PHYSICAL_ACCEPTANCE
