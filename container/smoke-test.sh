#!/usr/bin/env bash
# Copyright (C) 2026  Paolo Santucci
#
# This file is part of Métra.
#
# Métra is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published
# by the Free Software Foundation, either version 3 of the License,
# or (at your option) any later version.
#
# Métra is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with Métra. If not, see <https://www.gnu.org/licenses/>.
# shellcheck disable=SC2317,SC2329 # hooks and helpers are called by the framework
#
# container/smoke-test.sh — installed as `metra-smoke-test`. The common
# checks (user, environment, git, gh, git-filter-repo, vim, ripgrep and just
# exercised, host integration, the checkout) come from
# container/common/lib/smoke.sh; this file adds Métra's. Levels, each one
# including the previous:
#
#   (default)   image: JDK 17, Flutter and Dart at the pinned version, the
#               native sqlite/SQLCipher libraries the Drift tests load, lcov,
#               lefthook, Pillow, the seeds, the Android SDK in the user's
#               home if metra-bootstrap has installed it (a warning if not),
#               the headless emulator when /dev/kvm is there.
#               No repository, no network.
#   --emulator  (with any level) also boots the headless emulator, takes a
#               screenshot and stops it: a few minutes, needs /dev/kvm.
#   --skip-android
#               (with any level) for a container bootstrapped without the
#               Android SDK: the SDK, the emulator and the debug APK are not
#               checked.
#   --project   also the Android SDK (required from this level on) and the
#               checkout: its Flutter pin matches the image, the OAuth keys
#               file is ignored, dependencies resolve, the container guard
#               tests pass and a debug APK builds. Needs network the first
#               time.
#   --full      also what quality.yml runs: build_runner, dart format,
#               flutter analyze, the licence headers and the whole test suite.
#
# Exit status: 0 when every check passed (warnings allowed), 1 otherwise.

CC_PROJECT=metra
CC_ENV_VARS=(JAVA_HOME FLUTTER_ROOT)
CC_EXTRA_TOOLS=(curl unzip zip jq shellcheck python3 sqlite3 lcov lefthook bash flutter dart)
CC_ROOT="${CC_ROOT:-/usr/local/lib/common-container}"

cc_is_checkout() { [[ -f "$1/pubspec.yaml" ]] && grep -q '^name: metra$' "$1/pubspec.yaml"; }

# shellcheck source=lib/smoke.sh
. "$CC_ROOT/lib/smoke.sh"
# shellcheck source=stacks/flutter/smoke.sh
. "$CC_ROOT/stacks/flutter/smoke.sh"
# shellcheck source=stacks/android-sdk/smoke.sh
. "$CC_ROOT/stacks/android-sdk/smoke.sh"
# shellcheck source=stacks/android-emulator/smoke.sh
. "$CC_ROOT/stacks/android-emulator/smoke.sh"
# shellcheck source=stacks/gradle/smoke.sh
. "$CC_ROOT/stacks/gradle/smoke.sh"

# Keep in step with container/bootstrap.sh.
CC_ANDROID_EMULATOR_API=36
CC_ANDROID_EMULATOR_DEVICE=pixel_6
CC_ANDROID_EMULATOR_AVD=metra-api36

# flutter_default NAME FALLBACK: a default the pinned Flutter's Gradle plugin
# sets (compileSdkVersion, ndkVersion); the bootstrap installs the same.
flutter_default() {
    local file value=""
    file="${FLUTTER_ROOT:-/opt/flutter}/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
    if [[ -f "$file" ]]; then
        value=$(sed -nE "s/^[[:space:]]*val $1: [A-Za-z]+ = \"?([0-9.]+)\"?.*/\1/p" "$file" | head -n 1)
    fi
    printf '%s' "${value:-$2}"
}
CC_ANDROID_PACKAGES=(
    "platform-tools"
    "platforms;android-$(flutter_default compileSdkVersion 36)"
    "build-tools;${ANDROID_BUILD_TOOLS:-35.0.0}"
    "ndk;$(flutter_default ndkVersion 28.2.13676358)"
)

shellcheck_works() {
    printf '#!/usr/bin/env bash\necho "ok"\n' > "$CC_WORK/s.sh" && shellcheck "$CC_WORK/s.sh"
}

java_major() { "$1/bin/java" -XshowSettings:properties -version 2>&1 | awk -F' = ' '/java.specification.version/ {print $2; exit}'; }

jdk_compiles() {
    local d="$CC_WORK/java"
    mkdir -p "$d" \
        && printf 'public class Hello { public static void main(String[] a) { System.out.println("hi " + Runtime.version().feature()); } }\n' > "$d/Hello.java" \
        && "$JAVA_HOME/bin/javac" -d "$d" "$d/Hello.java" \
        && [[ "$("$JAVA_HOME/bin/java" -cp "$d" Hello)" == "hi 17" ]]
}

sqlite_works() {
    [[ "$(sqlite3 :memory: 'CREATE TABLE t(x); INSERT INTO t VALUES (2), (3); SELECT sum(x) FROM t;')" == 5 ]]
}

cc_smoke_image() {
    cc_check "shellcheck lints a script" shellcheck_works

    cc_section "Java"
    if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/javac" && "$(java_major "$JAVA_HOME")" == "17" ]]; then
        cc_ok "JAVA_HOME is a JDK 17 ($JAVA_HOME)"
        cc_check "JDK 17 compiles and runs a class" jdk_compiles
    else
        cc_bad "JAVA_HOME" "JAVA_HOME '${JAVA_HOME:-<unset>}' is not a JDK 17"
    fi

    # Flutter and Dart at the image's pin, the Android engine precached, the
    # pub cache seed.
    cc_flutter_smoke android-arm64-release

    cc_section "Native libraries and test tools"
    # package:sqlite3 dlopen()s the unversioned name; ctypes does the same.
    cc_check "libsqlite3.so loads by its unversioned name (Drift tests)" \
        python3 -c 'import ctypes; ctypes.CDLL("libsqlite3.so")'
    cc_check "libsqlcipher.so loads" python3 -c 'import ctypes; ctypes.CDLL("libsqlcipher.so")'
    cc_check "sqlite3 runs a query" sqlite_works
    cc_check "Pillow imports (tools/compose-help-screenshot.py)" python3 -c 'import PIL.Image'
    cc_check "lcov runs (coverage gate)" lcov --version
    cc_check "lefthook runs (pre-commit formatter)" lefthook version

    cc_android_sdk_smoke
    cc_android_emulator_smoke
    cc_gradle_smoke
}

# --project and --full, run inside the checkout.
cc_smoke_project() {
    local ci_pin hook apk="build/app/outputs/flutter-apk/app-debug.apk"
    cc_section "Métra checkout"
    ci_pin=$(sed -nE "s/^[[:space:]]*flutter-version: '([^']+)'.*/\1/p" .github/workflows/quality.yml 2>/dev/null | head -n 1)
    cc_flutter_project_smoke "$ci_pin"

    if git check-ignore -q container/dart-defines.json 2>/dev/null; then
        cc_ok "container/dart-defines.json is git-ignored (OAuth keys stay local)"
    else
        cc_bad "dart-defines ignored" "container/dart-defines.json is not git-ignored: the OAuth keys could be committed"
    fi

    hook=$(git rev-parse --git-path hooks/pre-commit 2>/dev/null || true)
    if [[ -n "$hook" && -f "$hook" ]] && grep -q lefthook "$hook"; then
        cc_ok "lefthook pre-commit hook installed"
    else
        cc_warn "lefthook pre-commit hook not installed: run 'metra-bootstrap' (or 'lefthook install')"
    fi

    if flutter pub get --offline --enforce-lockfile >/dev/null 2>&1; then
        cc_ok "flutter pub get resolves pubspec.lock offline"
    else
        cc_check "flutter pub get --enforce-lockfile (network)" flutter pub get --enforce-lockfile
    fi

    cc_section "Build (needs network on the first run)"
    cc_check "flutter test test/ci (CI and container guards)" flutter test --no-pub test/ci
    if ((CC_SKIP_ANDROID)); then
        cc_skip "debug APK (--skip-android)"
    else
        rm -f "$apk"
        cc_check "flutter build apk --debug" flutter build apk --debug --no-pub
        cc_check "debug APK produced ($apk)" test -s "$apk"
    fi

    if cc_level_at_least full; then
        cc_section "Full verification (what quality.yml runs)"
        cc_check "build_runner build" dart run build_runner build --delete-conflicting-outputs
        cc_check "dart format (no changes needed)" dart format --output=none --set-exit-if-changed .
        cc_check "flutter analyze" flutter analyze
        cc_check "licence headers" bash tools/check_license_headers.sh
        cc_check "flutter test (whole suite)" flutter test --no-pub
    fi
}

cc_smoke_main "$@"
