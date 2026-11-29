# Macstats

*Less overhead. More insight.*

Macstats is a native macOS menu bar utility for CPU and memory. It reads Mach and sysctl counters directly and runs offline in a single process.

- Overall and per-logical-core CPU utilization
- Memory breakdown, per-process RAM, native pressure events, and swap
- Timestamped charts with one-, five-, and fifteen-minute windows
- Custom menu bar labels and independent module visibility
- Adaptive refresh, local preferences, and optional Launch at Login

## Run locally

macOS 13 Ventura or later is the deployment target. Apple Silicon has a locally built artifact. Intel and Universal builds are configured and await full build and runtime validation.

On an Apple Silicon Mac, extract `dist/Macstats-arm64.zip` and open `Macstats.app` from Finder in a signed-in desktop session. Open the running app again from Finder to show Settings. The local archive is ad-hoc signed. Distribution to other Macs normally requires Developer ID signing and notarization.

If the status item is hidden, check **System Settings → Menu Bar → Allow in the Menu Bar** on macOS versions that expose this control. [Apple’s Menu Bar settings guide](https://support.apple.com/en-asia/guide/mac-help/mchlad96d366/mac)

## Build

Install stable Rust and Xcode Command Line Tools, then run:

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
scripts/build.sh arm64
scripts/bundle.sh arm64
```

Use `x86_64` for Intel or `universal` for both slices. Archives and SHA-256 checksums are written under `dist/`. Set `MACSTATS_BUNDLE_ID` when building a separately distributed fork and keep it stable for preferences and Launch at Login.

For Developer ID distribution, set `MACSTATS_SIGN_ID` to an identity available in the keychain. Set `MACSTATS_NOTARY_PROFILE` to a configured `notarytool` profile to submit and staple the bundle. The tag workflow builds downloadable artifacts.

## Development

The Rust engine owns sampling and bounded history. Native AppKit controls draw the visible interface and schedule work with one coalesced timer. Details are collected on demand.

- [Architecture](docs/architecture.md)
- [Metric definitions](docs/metrics.md)
- [Benchmark methodology and results](BENCHMARKS.md)
- [Validation and known limitations](docs/validation.md)
- [Contributing](CONTRIBUTING.md)

Preferences are stored in macOS UserDefaults. Metric history stays in memory. Macstats has no analytics, accounts, or runtime network integration.

Released under the [MIT License](LICENSE).
