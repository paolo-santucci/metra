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
# shellcheck disable=SC2317,SC2329 # hooks are called by the framework
#
# container/bootstrap.sh — installed as `metra-bootstrap`. Sets up what the
# image cannot carry (container/common/RULES.md, section 6). The common steps
# (git identity, GitHub CLI, checkout or --clone, safe.directory, smoke test,
# summary) come from container/common/lib/bootstrap.sh; this file adds
# Métra's:
#
#   - Flutter settings, which Flutter keeps in the user's home: analytics
#     off, Android-only targets, the JDK
#   - the Android SDK, installed into ~/Android/Sdk after you accept its
#     licences (they forbid shipping it in an image): platform-tools, the
#     platform and NDK the pinned Flutter asks for, build-tools
#   - caches: the pub cache and the Gradle distribution, copied from the
#     image's seeds into ~/.pub-cache and ~/.gradle
#   - the checkout: flutter pub get, build_runner code generation, the
#     lefthook pre-commit hook, container/dart-defines.json for the OAuth keys
#
# Release signing material (keystore, Play service account) and the real
# OAuth keys are NEVER set up here or stored in the image.
#
# Idempotent: every step checks before it changes anything. It never needs
# root.

CC_PROJECT=metra
CC_REPO_URL="${METRA_REPO_URL:-https://github.com/paolo-santucci/metra.git}"
CC_REPO_BRANCH=""
CC_ROOT="${CC_ROOT:-/usr/local/lib/common-container}"

cc_is_checkout() { [[ -f "$1/pubspec.yaml" ]] && grep -q '^name: metra$' "$1/pubspec.yaml"; }

# Android command-line tools build (sdkmanager) and the build-tools the
# Android Gradle Plugin pinned in android/settings.gradle.kts defaults to.
# The platform and the NDK are read from the Flutter SDK, so they follow the
# Flutter pin; the values below are fallbacks.
ANDROID_CMDLINE_TOOLS_VERSION="${ANDROID_CMDLINE_TOOLS_VERSION:-13114758}"
ANDROID_BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-35.0.0}"
DEFAULT_COMPILE_SDK=36
DEFAULT_NDK=28.2.13676358

# shellcheck source=lib/bootstrap.sh
. "$CC_ROOT/lib/bootstrap.sh"
# shellcheck source=stacks/flutter/bootstrap.sh
. "$CC_ROOT/stacks/flutter/bootstrap.sh"
# shellcheck source=stacks/android-sdk/bootstrap.sh
. "$CC_ROOT/stacks/android-sdk/bootstrap.sh"
# shellcheck source=stacks/android-emulator/bootstrap.sh
. "$CC_ROOT/stacks/android-emulator/bootstrap.sh"
# shellcheck source=stacks/gradle/bootstrap.sh
. "$CC_ROOT/stacks/gradle/bootstrap.sh"

# flutter_default NAME FALLBACK: a default the pinned Flutter's Gradle plugin
# sets (compileSdkVersion, ndkVersion).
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
    "platforms;android-$(flutter_default compileSdkVersion "$DEFAULT_COMPILE_SDK")"
    "build-tools;$ANDROID_BUILD_TOOLS"
    "ndk;$(flutter_default ndkVersion "$DEFAULT_NDK")"
)

# The headless emulator agents use (with /dev/kvm): the system image, device
# profile and AVD name tools/install-android-emulator.sh defaults to, which
# the help screenshots are taken on. Keep in step with container/smoke-test.sh.
CC_ANDROID_EMULATOR_API=36
CC_ANDROID_EMULATOR_DEVICE=pixel_6
CC_ANDROID_EMULATOR_AVD=metra-api36

metra_android_sdk_step() {
    cc_android_sdk_step || return 0
    if [[ -x "$(cc_android_sdkmanager)" ]] && cc_android_licences_accepted \
        && flutter config --android-sdk="$ANDROID_HOME" >/dev/null 2>&1; then
        cc_info "flutter config --android-sdk=$ANDROID_HOME"
    fi
}

# The checkout: dependencies, generated code, git hook, OAuth keys file.
metra_checkout_step() {
    local hook defines
    cc_step "Checkout set-up"
    if [[ -z "$CC_REPO_DIR" ]]; then
        cc_info "skipped (no checkout)"
        return 0
    fi
    if (cd "$CC_REPO_DIR" && flutter pub get --enforce-lockfile >/dev/null); then
        cc_info "flutter pub get: dependencies resolved from pubspec.lock"
        if (cd "$CC_REPO_DIR" && dart run build_runner build --delete-conflicting-outputs >/dev/null 2>&1); then
            cc_info "build_runner: generated code is up to date"
        else
            cc_error "build_runner failed: run 'dart run build_runner build --delete-conflicting-outputs' to see why"
        fi
    else
        cc_error "flutter pub get failed (network? a pubspec.lock out of date?)"
    fi
    hook="$(git -C "$CC_REPO_DIR" rev-parse --git-path hooks/pre-commit 2>/dev/null || true)"
    if [[ -z "$hook" ]]; then
        cc_info "lefthook: not a git checkout, skipped"
    else
        [[ "$hook" == /* ]] || hook="$CC_REPO_DIR/$hook"
        if [[ -f "$hook" ]] && grep -q lefthook "$hook"; then
            cc_info "lefthook pre-commit hook already installed"
        elif (cd "$CC_REPO_DIR" && lefthook install >/dev/null); then
            cc_info "lefthook pre-commit hook installed (formats staged .dart files)"
        else
            cc_error "lefthook install failed"
        fi
    fi
    defines="$CC_REPO_DIR/container/dart-defines.json"
    if [[ -f "$defines" ]]; then
        cc_info "container/dart-defines.json present (git-ignored, left untouched)"
    elif cp "$CC_REPO_DIR/container/dart-defines.example.json" "$defines"; then
        cc_info "created container/dart-defines.json: fill in the OAuth keys only to test cloud"
        cc_info "backup (docs/guides/cloud-provider-setup.md); empty values build fine"
    else
        cc_error "could not create container/dart-defines.json"
    fi
}

cc_project_steps() {
    cc_flutter_settings_step --no-enable-web --no-enable-linux-desktop \
        --no-enable-macos-desktop --no-enable-windows-desktop \
        --jdk-dir="${JAVA_HOME:-/usr/lib/jvm/java-17}"
    metra_android_sdk_step
    cc_android_emulator_step
    cc_pub_seed_step
    cc_gradle_seed_step
    metra_checkout_step
}

cc_bootstrap_main "$@"
