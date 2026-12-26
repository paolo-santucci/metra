#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the demo entry point into store-assets/capture/app.apk. Without
# android/key.properties the release build is signed with the debug key.
set -euo pipefail
flutter pub get --enforce-lockfile
flutter build apk --release --target-platform android-x64 \
    -t store-assets/capture/main_store.dart \
    --dart-define-from-file=container/dart-defines.example.json
cp build/app/outputs/flutter-apk/app-release.apk store-assets/capture/app.apk
