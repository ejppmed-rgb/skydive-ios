#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin ]]; then
  echo "The iOS app build requires macOS and Xcode 27. Use WSL for protocol tests." >&2
  exit 1
fi
for tool in python3 git rustup cargo rg xcodegen xcodebuild; do
  command -v "$tool" >/dev/null || { echo "Missing build tool: $tool" >&2; exit 1; }
done
# Drain all output: grep -q can close the pipe before xcodebuild writes its
# build-number line, which makes xcodebuild crash under pipefail.
xcodebuild -version | grep -E '^Xcode 2[67](\.|$)' >/dev/null || { echo 'Select Xcode 27 with xcode-select.' >&2; exit 1; }
python3 Scripts/test-bootstrap.py
python3 Scripts/bootstrap.py
# Build with the widely available Xcode 26: only the declared versions change.
find .build/devicehub -name Package.swift -not -path '*/.build/*/.build/*' -exec sed -i '' -e 's/swift-tools-version: 6\.4/swift-tools-version: 6.2/' -e 's/\.v27/.v26/g' {} +
grep -nE 'swift-tools-version|\.v2[67]' .build/devicehub/Packages/DeviceHubKit/Package.swift
export RUSTUP_TOOLCHAIN=1.95.0
rustup toolchain install "$RUSTUP_TOOLCHAIN" --profile minimal
rustup target add --toolchain "$RUSTUP_TOOLCHAIN" aarch64-apple-ios aarch64-apple-ios-sim
cargo build --release --locked --manifest-path Vendor/EMProxy/Cargo.toml --target aarch64-apple-ios
bash Scripts/build-glide-pairing.sh
xcodegen generate --spec project.yml
xcodebuild -resolvePackageDependencies -project CellUseDemo.xcodeproj -scheme CellUseDemo
# This compiles the actual device target without importing any signing credentials.
xcodebuild -project CellUseDemo.xcodeproj -scheme CellUseDemo \
  -skipMacroValidation \
  -configuration Debug -destination 'generic/platform=iOS' \
  -derivedDataPath .build/DerivedData CODE_SIGNING_ALLOWED=NO build
echo 'Unsigned device app: .build/DerivedData/Build/Products/Debug-iphoneos/CellUseDemo.app'
python3 Scripts/package-unsigned.py
python3 - <<'PY'
from zipfile import ZipFile
with ZipFile(".build/cell-use-demo-unsigned.ipa") as z:
    assert not any("GlideTunnel.appex" in p for p in z.namelist())
    print("External VPN package check passed")
PY
bash Scripts/test-reconnect.sh
echo 'For installation, open CellUseDemo.xcodeproj and select your signing team and connected iPhone.'
for t in audio live login; do bash "Scripts/test-$t.sh"; done
