#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the demo entry point for the simulator into store-assets/capture/App.app.
set -euo pipefail
flutter pub get --enforce-lockfile
flutter build ios --simulator --debug \
    -t store-assets/capture/main_store.dart \
    --dart-define-from-file=container/dart-defines.example.json
rm -rf store-assets/capture/App.app
cp -R build/ios/iphonesimulator/Runner.app store-assets/capture/App.app
