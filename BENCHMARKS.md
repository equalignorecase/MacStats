# Benchmarks

## Reproduce

Use a signed-in macOS desktop on the same hardware, power state, and macOS version for both apps. Configure Stats to monitor only CPU and memory at the closest available cadence. Run each application by itself. Record app versions, any cadence difference, and significant background activity. Measure the closed popover and visible detail view separately. Warm up for one minute and collect at least three ten-minute runs per configuration.

```sh
scripts/benchmark.sh PID 600 5 > run.csv
```

The sampler uses `proc_pid_rusage` for physical footprint bytes, user plus system CPU time, and package-idle wakeup deltas. CPU is process CPU time divided by elapsed wall time. One fully occupied logical CPU is 100%. Package-idle wakeups are a kernel counter and do not by themselves quantify energy impact. Compare median footprint, p95 footprint, elapsed-time-weighted mean CPU percentage, and wakeups per minute. Keep raw CSV alongside aggregate results.

Measure warm launch to a responsive status item separately over multiple launches. Use Instruments Allocations and Leaks for repeated popover and settings cycles. Use the same capture method and workload for both apps.

## Local evidence

These measurements predate the per-process RAM table. Its open-popover overhead has yet to be measured.

The ARM64 release bundle was built on a MacBook Air with Apple M1 (8 logical CPUs) and 8 GB of memory, macOS 27.2.1 (26B131), SDK 27.2, and Rust 1.99.1. The Mach-O deployment target is 13.0. The measured stripped executable is 355,488 bytes, the bundle uses 460 KiB of disk blocks, and the ZIP is 232,836 bytes.

All samples used version 0.1.0 with the default CPU and memory modules. Desktop applications were open, and other workloads and Low Power Mode were uncontrolled. The final run was on AC power after a one-minute warm-up. Each CPU mean is weighted by elapsed time. Footprint p95 uses the nearest-rank method.

| Run | Duration | Median footprint | P95 footprint | Mean CPU | Package-idle wakeups |
| --- | ---: | ---: | ---: | ---: | ---: |
| [Before opening details](docs/benchmark-data/macstats-early-smoke.csv) | 95 s | 12.19 MiB | 12.50 MiB | 0.017% | 2 |
| [After reopening through Finder](docs/benchmark-data/macstats-after-reopen-smoke.csv) | 50 s | 28.57 MiB | 28.85 MiB | 0.043% | 1 |
| [Settings test](docs/benchmark-data/macstats-settings-smoke.csv) | 40 s | 28.30 MiB | 29.10 MiB | 0.019% | 0 |
| [Baseline build, initial idle segment](docs/benchmark-data/macstats-m1-10-minute.csv) | 555.6 s | 11.92 MiB | 12.02 MiB | 0.017% | 5 |
| [Baseline build, entire capture](docs/benchmark-data/macstats-m1-10-minute.csv) | 600.6 s | 11.94 MiB | 28.10 MiB | 0.019% | 10 |

The first two short runs used different development builds. The second followed a popover open attempt with unconfirmed visibility. During the baseline capture footprint rose at the 560.6-second sample, from about 12 MiB to about 29 MiB. Settings was visible at the end. The first 111 samples met the 15 MiB footprint and 0.3% mean CPU budgets for that segment. A full uninterrupted ten-minute comparison and repeat runs remain pending. First-use AppKit allocations and UI retention warrant separate profiling. These observations cannot establish a leak.

The installed Stats baseline is version 3.0.16 with GPU monitoring enabled in its existing configuration. A controlled CPU/RAM-only comparison, launch latency, energy profiling, leak checks, and overnight operation are pending.

The implementation coalesces timers, bounds history, skips closed-popover rendering, and scopes per-core and swap collection to visible detail. The incremental effect of those choices awaits profiling.

Build an Instruments-friendly executable with `cargo build --locked --profile profiling`. To compare release settings, hold the SDK, Rust version, and deployment target constant. Override `CARGO_PROFILE_RELEASE_OPT_LEVEL` with `3`, `2`, `s`, or `z`, and `CARGO_PROFILE_RELEASE_LTO` with `true` or `thin`. Use a separate target directory for each configuration. Record stripped executable size before testing runtime. The [size sweep](docs/benchmark-data/release-size.csv) measured all eight combinations. Full LTO with `s` produced the smallest stripped pre-bundle executable, at 340,928 bytes. The shipped full LTO level-3 executable measured 357,440 bytes before bundling. All candidates fit the 3 MiB target. The shipped profile remains at level 3 pending comparable CPU and launch measurements.
