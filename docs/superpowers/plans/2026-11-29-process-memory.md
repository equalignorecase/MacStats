# Process memory in the popover

- Add a live process collector test for the current PID, positive footprint, and descending order.
- Add a Rust collector using libproc and expose its snapshot through the existing bridge.
- Add a scrollable AppKit table beneath Memory. Refresh it on visible popover ticks and clear displayed rows on close.
- Run the Rust tests and Clippy, compile the native bridge for both architectures, and rebuild the Apple Silicon archive.
