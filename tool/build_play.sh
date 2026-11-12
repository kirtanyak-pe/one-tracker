#!/usr/bin/env bash
# Google Play build: package zero.one.two.tracker, signed with the upload key.
# Writes the app bundle (for Play) and an APK (to try the Play build on a phone).
set -euo pipefail
cd "$(dirname "$0")/.."
export PLAY_BUILD=true
flutter build appbundle --release
flutter build apk --release
