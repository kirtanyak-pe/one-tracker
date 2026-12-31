#!/usr/bin/env bash
# Google Play build: package zero.one.two.tracker, signed with the upload key.
# Writes the app bundle (upload this) and an APK (to try the Play build on a phone)
# to ~/Desktop/APKs. Dart symbols for crash stack traces go to build/play-symbols.
set -euo pipefail
cd "$(dirname "$0")/.."
export PLAY_BUILD=true
version=$(grep '^version:' pubspec.yaml | sed 's/version: //; s/+/-/')
flags=(--release --dart-define=PLAY_BUILD=true --obfuscate --split-debug-info=build/play-symbols)
flutter build appbundle "${flags[@]}"
flutter build apk "${flags[@]}"
mkdir -p ~/Desktop/APKs
cp build/app/outputs/bundle/release/app-release.aab ~/Desktop/APKs/OneTracker-$version-play.aab
cp build/app/outputs/flutter-apk/app-release.apk ~/Desktop/APKs/OneTracker-$version-play.apk
ls -la ~/Desktop/APKs/OneTracker-$version-play.*
