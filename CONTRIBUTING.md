# Contributing

Build and test on macOS with stable Rust and Xcode Command Line Tools. Include the hardware architecture and macOS version when reporting metric or UI issues.

```sh
cargo fmt --all -- --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked
cargo deny check advisories licenses
```

Changes to metric definitions should include representative counter tests and an update to `docs/metrics.md`. Performance changes should include comparable measurements from `BENCHMARKS.md`.
