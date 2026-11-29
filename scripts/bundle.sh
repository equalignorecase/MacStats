#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
arch=${1:-universal}
case "$arch" in
  arm64) binary=target/aarch64-apple-darwin/release/macstats ;;
  x86_64) binary=target/x86_64-apple-darwin/release/macstats ;;
  universal) binary=target/universal/macstats ;;
  *) echo "Usage: $0 [arm64|x86_64|universal]" >&2; exit 2 ;;
esac
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Macstats.app"
mkdir -p "$app/Contents/"{MacOS,Resources} "dist/$arch"
install -m755 "$binary" "$app/Contents/MacOS/Macstats"
cp packaging/Info.plist "$app/Contents/Info.plist"
if [[ -n "${MACSTATS_BUNDLE_ID:-}" ]]; then
  plutil -replace CFBundleIdentifier -string "$MACSTATS_BUNDLE_ID" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"
xcrun swift -module-cache-path "$scratch/modules" packaging/icon.swift "$app/Contents/Resources/AppIcon.icns"
if [[ -n "${MACSTATS_SIGN_ID:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$MACSTATS_SIGN_ID" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict --verbose=2 "$app"
if [[ -n "${MACSTATS_NOTARY_PROFILE:-}" ]]; then
  test -n "${MACSTATS_SIGN_ID:-}"
  notary_args=(--keychain-profile "$MACSTATS_NOTARY_PROFILE")
  if [[ -n "${MACSTATS_NOTARY_KEYCHAIN:-}" ]]; then
    notary_args+=(--keychain "$MACSTATS_NOTARY_KEYCHAIN")
  fi
  ditto -c -k --keepParent "$app" "$scratch/notary.zip"
  xcrun notarytool submit "$scratch/notary.zip" "${notary_args[@]}" --wait
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
fi
ditto "$app" "dist/$arch/Macstats.app"
ditto -c -k --keepParent "$app" "$scratch/Macstats-$arch.zip"
mv "$scratch/Macstats-$arch.zip" "dist/Macstats-$arch.zip"
(cd dist && shasum -a 256 "Macstats-$arch.zip" > "Macstats-$arch.zip.sha256")
