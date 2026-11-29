# Architecture

Rust owns the Mach port, processor samples, memory accounting, and metric history. The engine has no AppKit dependency. AppKit owns the menu bar, popover, preferences, and single coalesced timer on the main thread. A small native bridge passes scalar snapshots and copies history into caller-owned buffers. No monitoring thread or helper process is needed.

Implementation order is metric tests and live kernel sampling, then the native status item and adaptive timer, then settings and detailed views, then bundle verification and performance measurement.

`src/metrics.rs` owns the host send right and wraps each out-of-line processor allocation in a guard. It requests the revision-one VM statistics prefix for compatibility with kernels that predate the newest SDK counters. The UI receives snapshots by value and borrows the per-core values only until the next mutation. History is copied into a caller-owned stack buffer for drawing.

`src/engine.rs` gates collection by the module state and the needs of visible details and enabled histories. It uses elapsed-time coordinates and inserts discontinuities for missing samples and sleep. Each series retains at most 902 points. Dynamic resizing is limited to discovered logical CPUs and the corresponding view rows.

`src/native.m` owns the Objective-C lifecycle and delegates sampling to Rust. It compiles with ARC and runs its UI and pressure callbacks on the main thread. Status text is compared at its displayed precision before formatting. The popover initializes on demand and redraws while visible. The delegate cancels the pressure source, removes observers, invalidates the timer, and frees the Rust engine on termination.
