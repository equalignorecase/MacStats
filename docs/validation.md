# Implementation and validation

## Implementation

- Rust collects macOS CPU, memory, swap, and topology counters and maintains fixed-capacity histories.
- AppKit presents the combined menu item, detailed popover, per-core bars, graphs, and settings. The interface follows system appearance.
- The scheduler uses one coalesced timer, removes it during sleep, and scales back for low power and inactive sessions. CPU baseline and history gaps are reset on sleep.
- Memory pressure uses a dispatch source. Launch at Login uses the bundled app’s ServiceManagement registration and displays the system’s approval state.
- Preferences use UserDefaults. The app has no persistent metrics, runtime network integration, privileged service, or runtime subprocess.
- The native bridge is compiled using the macOS SDK. Cargo locks `libc`, `objc2`, `objc2-app-kit`, and their transitive dependencies. The bridge uses Objective-C ARC.

## Verified locally

On Apple M1, macOS 27.2.1, SDK 27.2, and Rust 1.99.1:

- Formatting, Clippy with warnings denied, and six tests passed. Live tests queried aggregate CPU, logical-core CPU, and physical memory through the kernel.
- License checks passed. The RustSec advisory check requires access to the RustSec database. DNS prevented fetching it.
- The ARM64 bundle has an effective 13.0 deployment target, a valid ad-hoc signature, and a verified archive checksum. Finder launches the app and Activity Monitor shows the process. The Settings window rendered in dark appearance. A refresh preference changed through its control and Reset to Defaults restored it. The final layout was rechecked visually.
- The AppKit bridge compiled to an x86_64 Mach-O object. The Rust Intel target was unavailable locally and the download did not complete, so no Intel or Universal archive was generated.

## Release validation pending

- Visually verify status item interaction and the popover. Complete light appearance, keyboard navigation, accessibility, and cross-launch preference tests.
- Validate registered Launch at Login behavior with an installed bundle and explicit user opt-in.
- Exercise real sleep and wake, low power, stress, and pressure events. Profile repeated UI cycles for leaks and check long-running stability.
- Build and run on Intel, verify a two-slice Universal artifact, and test the minimum macOS version.
- Run the workflows on GitHub and complete Developer ID signing and notarization using valid credentials.

The collected memory breakdown includes anonymous and file-backed memory. Its used-memory estimate and limitations are documented in [Metric definitions](metrics.md). AppKit and graph construction are candidates for allocation profiling once a desktop Instruments run is available. See [Benchmarks](../BENCHMARKS.md) for sampled process data and comparison status. The 600.6-second capture includes a Settings transition near the end.
