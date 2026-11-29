#!/bin/bash
set -euo pipefail
if [[ $# -lt 1 || $# -gt 3 ]]; then
  echo "Usage: $0 PID [seconds=600] [sample_interval=5]" >&2
  exit 2
fi
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun clang -Wall -Wextra -Werror scripts/benchmark.c -o "$scratch/benchmark"
"$scratch/benchmark" "$1" "${2:-600}" "${3:-5}"
