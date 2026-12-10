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

# Bootstrap the parts of the Métra dev environment that cannot ship inside the
# prebuilt image (ghcr.io/paolo-santucci/metra-devcontainer):
#
#   1. Android SDK — command-line tools, platform-tools, platform, build-tools
#      and NDK. Redistribution is not allowed and each user must accept the
#      Android SDK licences, so it is installed into $ANDROID_HOME, which the
#      dev container mounts as the persistent volume "metra-android-sdk".
#   2. OAuth build keys — creates the git-ignored .devcontainer/dart-defines.json
#      from the example so you can fill in your own keys.
#   3. Per-clone project setup — flutter pub get, build_runner codegen and the
#      lefthook pre-commit hook.
#   4. Optionally, the Android emulator (delegates to
#      tools/install-android-emulator.sh).
#
# Every step is idempotent: re-running the script only does what is missing.
# Full guide: docs/guides/devcontainer.md

set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# Android command-line tools build (sdkmanager). Bump together with the guide.
CMDLINE_TOOLS_BUILD=${CMDLINE_TOOLS_BUILD:-13114758}
# Optional: set to the published SHA-256 of the zip to verify the download.
CMDLINE_TOOLS_SHA256=${CMDLINE_TOOLS_SHA256:-}
# Default build-tools of the Android Gradle Plugin pinned in
# android/settings.gradle.kts (AGP 8.11). AGP downloads anything else it needs
# on first build, because the licences are already accepted.
BUILD_TOOLS=${BUILD_TOOLS:-35.0.0}
# Fallbacks when the values cannot be read from the Flutter SDK.
DEFAULT_COMPILE_SDK=36
DEFAULT_NDK=28.2.13676358

DO_ANDROID=true
DO_PROJECT=true
DO_EMULATOR=false
ACCEPT_LICENSES=false
DRY_RUN=false

usage() {
    cat <<'EOF'
Usage: bash .devcontainer/bootstrap.sh [options]

Install what the Métra dev container image cannot ship (Android SDK, OAuth
keys file) and prepare the working copy (pub get, codegen, git hooks).

  --project-only             Only the per-clone project setup (run automatically
                             by the dev container after it is created)
  --android-only             Only install the Android SDK
  --accept-android-licenses  Accept the Android SDK licences non-interactively.
                             Use it only if you have read and agree to them
                             (https://developer.android.com/studio/terms)
  --with-emulator            Also install the emulator + an API 36 AVD
                             (needs /dev/kvm passed to the container)
  --dry-run                  Print what would run, change nothing
  -h, --help                 Show this help

Environment overrides: ANDROID_HOME, CMDLINE_TOOLS_BUILD, CMDLINE_TOOLS_SHA256,
BUILD_TOOLS.
EOF
}

info() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
warn() { printf 'Warning: %s\n' "$*" >&2; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

run() {
    printf '+ '; printf '%q ' "$@"; printf '\n'
    if ! "$DRY_RUN"; then "$@"; fi
}

parse_options() {
    while (($#)); do
        case "$1" in
            --project-only) DO_ANDROID=false; DO_PROJECT=true ;;
            --android-only) DO_ANDROID=true; DO_PROJECT=false ;;
            --accept-android-licenses) ACCEPT_LICENSES=true ;;
            --with-emulator) DO_EMULATOR=true ;;
            --dry-run) DRY_RUN=true ;;
            -h|--help) usage; exit 0 ;;
            *) usage >&2; fail "unknown option: $1" ;;
        esac
        shift
    done
}

check_prerequisites() {
    command -v flutter >/dev/null 2>&1 \
        || fail 'flutter not on PATH. Run this inside the Métra dev container (see docs/guides/devcontainer.md).'
    command -v java >/dev/null 2>&1 || fail 'java not on PATH (JDK 17 expected).'
    for tool in curl unzip; do
        command -v "$tool" >/dev/null 2>&1 || fail "$tool is required."
    done
    ANDROID_HOME=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/android-sdk}}
    export ANDROID_HOME ANDROID_SDK_ROOT=$ANDROID_HOME
}

# Read an Android default from the Flutter SDK so the SDK packages follow the
# pinned Flutter version instead of a hard-coded guess.
flutter_default() {
    local key=$1 fallback=$2 file value
    file="$(dirname "$(dirname "$(command -v flutter)")")/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
    value=""
    if [[ -f $file ]]; then
        value=$(sed -nE "s/^[[:space:]]*val ${key}: [A-Za-z]+ = \"?([0-9.]+)\"?.*/\1/p" "$file" | head -n 1)
    fi
    printf '%s' "${value:-$fallback}"
}

sdkmanager_bin() {
    printf '%s' "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
}

install_cmdline_tools() {
    if [[ -x $(sdkmanager_bin) ]]; then
        note "Android command-line tools already present in $ANDROID_HOME."
        return
    fi
    local url="https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS_BUILD}_latest.zip"
    local tmp
    tmp=$(mktemp -d)
    info "Downloading Android command-line tools (build $CMDLINE_TOOLS_BUILD)"
    run mkdir -p "$ANDROID_HOME/cmdline-tools"
    run curl -fL --retry 3 -o "$tmp/cmdline-tools.zip" "$url"
    if [[ -n $CMDLINE_TOOLS_SHA256 ]]; then
        if ! "$DRY_RUN"; then
            echo "$CMDLINE_TOOLS_SHA256  $tmp/cmdline-tools.zip" | sha256sum -c - \
                || fail 'checksum mismatch for the command-line tools download.'
        fi
    else
        note 'CMDLINE_TOOLS_SHA256 not set: integrity relies on HTTPS from dl.google.com.'
    fi
    run unzip -q "$tmp/cmdline-tools.zip" -d "$tmp"
    run rm -rf "$ANDROID_HOME/cmdline-tools/latest"
    run mv "$tmp/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
    rm -rf "$tmp"
}

accept_licenses() {
    local sdkmanager
    sdkmanager=$(sdkmanager_bin)
    info 'Android SDK licences'
    if "$ACCEPT_LICENSES"; then
        note 'Accepting all licences (--accept-android-licenses).'
        if "$DRY_RUN"; then
            run "$sdkmanager" --licenses
        else
            printf '+ yes | %q --licenses\n' "$sdkmanager"
            yes | "$sdkmanager" --licenses >/dev/null
        fi
    elif [[ -t 0 ]]; then
        note 'Read each licence and answer y to accept it.'
        run "$sdkmanager" --licenses
    else
        fail 'no terminal to show the Android SDK licences. Re-run in a terminal, or pass --accept-android-licenses if you have read and accept them.'
    fi
}

install_android_sdk() {
    local compile_sdk ndk
    compile_sdk=$(flutter_default compileSdkVersion "$DEFAULT_COMPILE_SDK")
    ndk=$(flutter_default ndkVersion "$DEFAULT_NDK")

    info "Android SDK in $ANDROID_HOME"
    if ! "$DRY_RUN" && [[ ! -w $ANDROID_HOME ]] && ! mkdir -p "$ANDROID_HOME" 2>/dev/null; then
        fail "$ANDROID_HOME is not writable by $(id -un)."
    fi
    install_cmdline_tools
    accept_licenses

    info "Installing platform-tools, android-$compile_sdk, build-tools $BUILD_TOOLS, NDK $ndk"
    run "$(sdkmanager_bin)" --sdk_root="$ANDROID_HOME" --install \
        platform-tools \
        "platforms;android-${compile_sdk}" \
        "build-tools;${BUILD_TOOLS}" \
        "ndk;${ndk}"

    run flutter config --android-sdk="$ANDROID_HOME"
}

install_emulator() {
    info 'Android emulator'
    [[ -e /dev/kvm ]] || warn '/dev/kvm is not available: the emulator will be unusably slow. See docs/guides/devcontainer.md.'
    local args=(--sdk "$ANDROID_HOME")
    "$ACCEPT_LICENSES" || args+=(--no-accept-licenses)
    "$DRY_RUN" && args+=(--dry-run)
    run bash "$REPO_ROOT/tools/install-android-emulator.sh" "${args[@]}"
}

setup_dart_defines() {
    local example="$REPO_ROOT/.devcontainer/dart-defines.example.json"
    local target="$REPO_ROOT/.devcontainer/dart-defines.json"
    info 'OAuth build keys'
    if [[ -f $target ]]; then
        note "$target already exists (git-ignored, left untouched)."
    else
        run cp "$example" "$target"
        note "Created $target — fill in DROPBOX_APP_KEY / GOOGLE_OAUTH_CLIENT_ID"
        note 'only if you need to test cloud backup (see docs/guides/cloud-provider-setup.md).'
    fi
}

setup_project() {
    cd "$REPO_ROOT"
    info 'flutter pub get'
    run flutter pub get

    info 'Code generation (build_runner)'
    run dart run build_runner build --delete-conflicting-outputs

    info 'Git pre-commit hook (lefthook)'
    if ! command -v lefthook >/dev/null 2>&1; then
        warn 'lefthook not installed — skipping hook setup.'
    elif git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
        run lefthook install
    else
        note 'Not a git checkout — skipping.'
    fi

    setup_dart_defines
}

summary() {
    info 'Done'
    if [[ -x $(sdkmanager_bin) ]]; then
        note 'Android SDK: installed.'
    else
        note 'Android SDK: NOT installed yet — run: bash .devcontainer/bootstrap.sh --android-only'
    fi
    note 'Check the toolchain with: flutter doctor -v'
    note 'Run the tests with:       make test'
}

main() {
    parse_options "$@"
    check_prerequisites
    if "$DO_ANDROID"; then install_android_sdk; fi
    if "$DO_EMULATOR"; then install_emulator; fi
    if "$DO_PROJECT"; then setup_project; fi
    if ! "$DRY_RUN"; then summary; fi
}

main "$@"
