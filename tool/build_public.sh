#!/usr/bin/env bash
# APK for GitHub releases: release key (android/key.properties), 64-bit, normal name and icon.
# Attach build/public/OneTracker-<version>.apk to the release; symbols stay in build/symbols.
set -euo pipefail
cd "$(dirname "$0")/.."
export PUBLIC_BUILD=true
version=$(grep '^version:' pubspec.yaml | sed 's/version: //; s/+.*//')
flutter build apk --release --no-pub --target-platform android-arm64 \
  --obfuscate --split-debug-info="build/symbols/$version"
mkdir -p build/public
cp build/app/outputs/flutter-apk/app-release.apk "build/public/OneTracker-$version.apk"
ls -la "build/public/OneTracker-$version.apk"
