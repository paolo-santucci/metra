#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# device-preview/android.sh — called by the Device preview workflow in the
# development container, with `build`, then (emulator running, ANDROID_SERIAL
# set) with `install`. The bootstrap has already run `flutter pub get`.
set -euo pipefail

case "${1:-}" in
    build)
        flutter build apk --debug --target-platform android-x64 \
            --dart-define-from-file=container/dart-defines.example.json
        ;;
    install) adb install -r -t build/app/outputs/flutter-apk/app-debug.apk ;;
    *)       echo "usage: $0 build|install" >&2; exit 2 ;;
esac
