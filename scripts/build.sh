#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=13.0
case "${1:-universal}" in
  arm64) cargo build --release --locked --target aarch64-apple-darwin ;;
  x86_64) cargo build --release --locked --target x86_64-apple-darwin ;;
  universal)
    "$0" arm64
    "$0" x86_64
    mkdir -p target/universal
    xcrun lipo -create target/{aarch64,x86_64}-apple-darwin/release/macstats -output target/universal/macstats
    xcrun lipo -verify_arch arm64 x86_64 target/universal/macstats ;;
  *) echo "Usage: $0 [arm64|x86_64|universal]" >&2; exit 2 ;;
esac
