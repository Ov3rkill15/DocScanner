#!/usr/bin/env bash
# Runs both benchmarks and writes the tables to a file, by default benchmark/results.md.
# Compare the result with benchmark/baseline.md. Use the same computer for both.
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-benchmark/results.md}"
cargo build --release --manifest-path rust/Cargo.toml --example benchmark
{
  echo "Commit $(git rev-parse --short HEAD), $(date -u +%F)"
  echo
  (cd rust && cargo run --quiet --release --example benchmark 2>&1)
  echo
  flutter test benchmark/storage_benchmark.dart 2>&1 | grep '^|'
} | tee "$out"
