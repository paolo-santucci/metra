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

# container/bootstrap.sh — per-user, per-checkout set-up for the Métra
# development container. Installed in the image as `metra-bootstrap`.
#
# The image carries every package that may be redistributed. This script
# covers what an image must not or cannot carry, because it is personal,
# needs your consent, or belongs to one checkout:
#
#   1. git identity (user.name / user.email)       personal data
#   2. GitHub CLI login                             a personal secret
#   3. the checkout: found, or cloned with --clone
#   4. git safe.directory, only when git refuses a checkout owned by another uid
#   5. Flutter settings, which Flutter keeps in the user's home: analytics
#      off, Android-only targets, the JDK
#   6. the Android SDK, installed into ~/Android/Sdk after you accept its
#      licences (they forbid shipping it in an image): platform-tools, the
#      platform and NDK the pinned Flutter asks for, build-tools; with
#      --with-emulator also the emulator, a system image and an AVD
#   7. caches: the pub cache and the Gradle distribution, copied from the
#      image's seeds into ~/.pub-cache and ~/.gradle
#   8. the checkout: flutter pub get, build_runner code generation, the
#      lefthook pre-commit hook, container/dart-defines.json for the OAuth keys
#   9. a report on what the host passed in: /dev/kvm, a GPU render node, a
#      Wayland display
#  10. a final smoke test (metra-smoke-test)
#
# Release signing material (keystore, Play service account) and the real
# OAuth keys are NEVER set up here or stored in the image.
#
# Idempotent: every step checks before it changes anything, so it is safe to
# run again at any time. It never needs root.

set -uo pipefail

INTERACTIVE="auto"
SKIP_SDK=0
WITH_EMULATOR=0
ACCEPT_LICENSES=0
SKIP_PROJECT=0
SKIP_SMOKE=0
SMOKE_LEVEL=""
REPO_DIR=""
CLONE_DIR=""
REPO_URL="${METRA_REPO_URL:-https://github.com/paolo-santucci/metra.git}"
PUB_SEED=/opt/pub-cache-seed
GRADLE_SEED=/opt/gradle-seed

# Android command-line tools build (sdkmanager) and the build-tools the
# Android Gradle Plugin pinned in android/settings.gradle.kts defaults to.
# The platform and the NDK are read from the Flutter SDK, so they follow the
# Flutter pin; the values below are fallbacks.
ANDROID_CMDLINE_TOOLS_VERSION="${ANDROID_CMDLINE_TOOLS_VERSION:-13114758}"
# Optional: the published SHA-256 of the command-line tools zip.
ANDROID_CMDLINE_TOOLS_SHA256="${ANDROID_CMDLINE_TOOLS_SHA256:-}"
ANDROID_BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-35.0.0}"
DEFAULT_COMPILE_SDK=36
DEFAULT_NDK=28.2.13676358

usage() {
    cat <<USAGE
Usage: metra-bootstrap [options]

  --non-interactive    never prompt; steps that need input are reported instead
  --interactive        prompt even when stdin does not look like a terminal
  --repo DIR           the checkout (default: git top level of the current
                       directory, then /workspace, then ~/metra)
  --clone[=DIR]        clone the repository into DIR (default ~/metra) when no
                       checkout is found
  --accept-android-licenses
                       accept the Android SDK licences without showing them.
                       Use it only if you have read and agree to them:
                       https://developer.android.com/studio/terms
  --with-emulator      also install the emulator, a system image and the
                       metra-api36 AVD (about 8 GB; the emulator needs /dev/kvm)
  --skip-android-sdk   do not install or update the Android SDK
  --skip-project-setup do not run pub get, code generation and lefthook install
  --skip-smoke-test    do not run metra-smoke-test at the end
  --smoke-level LEVEL  image | project | full  (default: image)
  -h, --help           show this help
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --non-interactive) INTERACTIVE=0 ;;
        --interactive)     INTERACTIVE=1 ;;
        --accept-android-licenses) ACCEPT_LICENSES=1 ;;
        --with-emulator)   WITH_EMULATOR=1 ;;
        --skip-android-sdk) SKIP_SDK=1 ;;
        --skip-project-setup) SKIP_PROJECT=1 ;;
        --skip-smoke-test) SKIP_SMOKE=1 ;;
        --smoke-level)     [[ $# -ge 2 ]] || { echo "--smoke-level needs a value" >&2; exit 2; }
                           SMOKE_LEVEL="$2"; shift ;;
        --smoke-level=*)   SMOKE_LEVEL="${1#*=}" ;;
        --repo)            [[ $# -ge 2 ]] || { echo "--repo needs a directory" >&2; exit 2; }
                           REPO_DIR="$2"; shift ;;
        --repo=*)          REPO_DIR="${1#*=}" ;;
        --clone)           CLONE_DIR="$HOME/metra" ;;
        --clone=*)         CLONE_DIR="${1#*=}" ;;
        -h|--help)         usage; exit 0 ;;
        *)                 echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

case "$SMOKE_LEVEL" in
    ""|image)  SMOKE_FLAG="" ;;
    project)   SMOKE_FLAG="--project" ;;
    full)      SMOKE_FLAG="--full" ;;
    *)         echo "--smoke-level must be image, project or full" >&2; exit 2 ;;
esac

if [[ "$INTERACTIVE" == "auto" ]]; then
    if [[ -t 0 && -t 1 ]]; then INTERACTIVE=1; else INTERACTIVE=0; fi
fi

# Same environment defaults as login shells get (see profile.sh): the
# container may have been entered without the image's ENV.
PROFILE=/etc/profile.d/10-metra.sh
[[ -r "$PROFILE" ]] || PROFILE="$(dirname "$(readlink -f "$0")")/profile.sh"
# shellcheck source-path=SCRIPTDIR source=profile.sh
[[ -r "$PROFILE" ]] && . "$PROFILE"

step()  { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info()  { printf '    %s\n' "$*"; }
todo()  { TODOS+=("$*"); printf '    \033[33mTODO\033[0m %s\n' "$*"; }
error() { ERRORS+=("$*"); printf '    \033[31mERROR\033[0m %s\n' "$*" >&2; }
TODOS=()
ERRORS=()

ask() { # ask <prompt> <var>: read a line from the terminal
    local _reply
    read -r -p "    $1" _reply </dev/tty || return 1
    printf -v "$2" '%s' "$_reply"
}

is_checkout() { [[ -n "$1" && -f "$1/pubspec.yaml" ]] && grep -q '^name: metra$' "$1/pubspec.yaml"; }

# flutter_default <key> <fallback>: an Android default of the Flutter SDK, so
# the SDK packages follow the Flutter pin instead of a hard-coded guess.
flutter_default() {
    local file value=""
    file="${FLUTTER_ROOT:-/opt/flutter}/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
    if [[ -f "$file" ]]; then
        value=$(sed -nE "s/^[[:space:]]*val $1: [A-Za-z]+ = \"?([0-9.]+)\"?.*/\1/p" "$file" | head -n 1)
    fi
    printf '%s' "${value:-$2}"
}

# seed_copy <seed dir> <target dir>: copy what the target lacks, never
# overwrite. Returns 0 when something was copied.
seed_copy() {
    local before after
    mkdir -p "$2" || return 2
    before=$(find "$2" -mindepth 1 -maxdepth 3 2>/dev/null | wc -l)
    cp -a --update=none "$1/." "$2/" || return 2
    after=$(find "$2" -mindepth 1 -maxdepth 3 2>/dev/null | wc -l)
    [[ "$after" -gt "$before" ]]
}

# ---------------------------------------------------------------------------
# 0. Where are we?
# ---------------------------------------------------------------------------
step "Environment"
if [[ -f /run/.containerenv || -f /.dockerenv ]]; then
    info "running inside a container ($(id -un), uid $(id -u), HOME=$HOME)"
else
    info "not inside a container: the script still works, but it is meant for the Métra image"
fi
if [[ "$(id -u)" -eq 0 ]]; then
    error "running as root: run the bootstrap as the development user"
fi
command -v flutter >/dev/null 2>&1 || error "flutter is not on PATH: this script expects the Métra image"

# ---------------------------------------------------------------------------
# 1. git identity
# ---------------------------------------------------------------------------
step "git: identity"
name=$(git config --global user.name 2>/dev/null || true)
email=$(git config --global user.email 2>/dev/null || true)
if [[ -n "$name" && -n "$email" ]]; then
    info "user.name / user.email already set ($name)"
elif [[ "$INTERACTIVE" == 1 ]]; then
    [[ -n "$name" ]]  || { ask "git user.name: " name  && [[ -n "$name" ]]  && git config --global user.name "$name"; }
    [[ -n "$email" ]] || { ask "git user.email: " email && [[ -n "$email" ]] && git config --global user.email "$email"; }
    if [[ -n "$(git config --global user.name)" && -n "$(git config --global user.email)" ]]; then
        info "git identity saved"
    else
        todo "git identity incomplete: git config --global user.name '...' ; git config --global user.email '...'"
    fi
else
    todo "set your git identity: git config --global user.name '...' ; git config --global user.email '...'"
fi

# Sensible defaults that do not override anything the user configured.
git config --global --get init.defaultBranch >/dev/null 2>&1 || git config --global init.defaultBranch main
git config --global --get core.editor       >/dev/null 2>&1 || git config --global core.editor vim

# ---------------------------------------------------------------------------
# 2. GitHub CLI
# ---------------------------------------------------------------------------
step "GitHub CLI"
gh_ready=0
if [[ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then
    info "using the token from GH_TOKEN/GITHUB_TOKEN"
    gh_ready=1
elif gh auth status >/dev/null 2>&1; then
    info "already authenticated: $(gh auth status 2>&1 | grep -m1 -oE 'account [^ ]+' || echo ok)"
    gh_ready=1
elif [[ "$INTERACTIVE" == 1 ]]; then
    info "starting 'gh auth login' (choose GitHub.com, HTTPS, login with a web browser)"
    if gh auth login --hostname github.com --git-protocol https </dev/tty; then
        gh auth setup-git && info "gh is now git's credential helper for github.com"
        gh_ready=1
    else
        todo "GitHub CLI not authenticated: run 'gh auth login && gh auth setup-git'"
    fi
else
    todo "authenticate the GitHub CLI: gh auth login && gh auth setup-git"
fi

# ---------------------------------------------------------------------------
# 3. Checkout
# ---------------------------------------------------------------------------
step "Checkout"
if [[ -z "$REPO_DIR" ]]; then
    for candidate in \
        "$(git rev-parse --show-toplevel 2>/dev/null || true)" \
        "$(pwd)" \
        /workspace \
        "$HOME/metra"; do
        if is_checkout "$candidate"; then REPO_DIR="$candidate"; break; fi
    done
fi
if [[ -z "$REPO_DIR" && -n "$CLONE_DIR" ]]; then
    if [[ -e "$CLONE_DIR" ]] && ! is_checkout "$CLONE_DIR"; then
        error "$CLONE_DIR exists and is not a Métra checkout: choose another directory with --clone=DIR"
    elif is_checkout "$CLONE_DIR"; then
        REPO_DIR="$CLONE_DIR"
    else
        info "cloning $REPO_URL into $CLONE_DIR"
        if ((gh_ready)) && gh repo clone "$REPO_URL" "$CLONE_DIR" >/dev/null 2>&1; then
            REPO_DIR="$CLONE_DIR"
        elif git clone --quiet "$REPO_URL" "$CLONE_DIR"; then
            REPO_DIR="$CLONE_DIR"
        else
            error "could not clone $REPO_URL (network? authentication?)"
        fi
    fi
fi
if is_checkout "$REPO_DIR"; then
    REPO_DIR=$(cd "$REPO_DIR" && pwd -P)
    info "checkout: $REPO_DIR"
else
    REPO_DIR=""
    todo "no Métra checkout found: run 'metra-bootstrap --clone' (clones into ~/metra) or pass --repo DIR"
fi

# ---------------------------------------------------------------------------
# 4. git safe.directory (only for a checkout owned by another uid)
# ---------------------------------------------------------------------------
step "git: safe.directory"
if [[ -n "$REPO_DIR" ]]; then
    if git -C "$REPO_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
        info "git can read the checkout"
    else
        git config --global --add safe.directory "$REPO_DIR"
        info "marked safe: $REPO_DIR (it belongs to $(stat -c '%U' "$REPO_DIR"))"
    fi
else
    info "skipped (no checkout)"
fi

# ---------------------------------------------------------------------------
# 5. Flutter settings (kept in the user's home, so they are set per user)
# ---------------------------------------------------------------------------
step "Flutter settings"
if flutter config --no-analytics --no-cli-animations >/dev/null 2>&1 \
    && dart --disable-analytics >/dev/null 2>&1 \
    && flutter config --no-enable-web --no-enable-linux-desktop \
        --no-enable-macos-desktop --no-enable-windows-desktop >/dev/null 2>&1 \
    && flutter config --jdk-dir="$JAVA_HOME" >/dev/null 2>&1; then
    info "analytics off, Android-only targets, JDK $JAVA_HOME"
else
    error "flutter config failed (is $HOME writable?)"
fi

# ---------------------------------------------------------------------------
# 6. Android SDK, in the user's home
# ---------------------------------------------------------------------------
step "Android SDK ($ANDROID_HOME)"
SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"
COMPILE_SDK=$(flutter_default compileSdkVersion "$DEFAULT_COMPILE_SDK")
NDK=$(flutter_default ndkVersion "$DEFAULT_NDK")
ANDROID_PACKAGES=("platform-tools" "platforms;android-$COMPILE_SDK" "build-tools;$ANDROID_BUILD_TOOLS" "ndk;$NDK")

install_cmdline_tools() {
    local tmp url
    url="https://dl.google.com/android/repository/commandlinetools-linux-${ANDROID_CMDLINE_TOOLS_VERSION}_latest.zip"
    tmp=$(mktemp -d) || return 1
    info "downloading the command-line tools (build $ANDROID_CMDLINE_TOOLS_VERSION)"
    if ! curl -fsSL --retry 3 -o "$tmp/tools.zip" "$url"; then
        rm -rf "$tmp"; return 1
    fi
    if [[ -n "$ANDROID_CMDLINE_TOOLS_SHA256" ]] \
        && ! sha256sum -c - <<<"$ANDROID_CMDLINE_TOOLS_SHA256  $tmp/tools.zip" >/dev/null; then
        error "checksum mismatch for $url"
        rm -rf "$tmp"; return 1
    fi
    unzip -q "$tmp/tools.zip" -d "$tmp" \
        && mkdir -p "$ANDROID_HOME/cmdline-tools" \
        && rm -rf "$ANDROID_HOME/cmdline-tools/latest" \
        && mv "$tmp/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
    local rc=$?
    rm -rf "$tmp"
    return "$rc"
}

licences_accepted() { [[ -f "$ANDROID_HOME/licenses/android-sdk-license" ]]; }

if [[ "$SKIP_SDK" == 1 ]]; then
    info "skipped (--skip-android-sdk)"
elif ! mkdir -p "$ANDROID_HOME" 2>/dev/null || [[ ! -w "$ANDROID_HOME" ]]; then
    error "$ANDROID_HOME is not writable by $(id -un)"
else
    if [[ -x "$SDKMANAGER" ]]; then
        info "command-line tools present"
    elif ! install_cmdline_tools; then
        error "could not install the Android command-line tools (network?)"
    fi
    if [[ -x "$SDKMANAGER" ]]; then
        if licences_accepted; then
            info "licences already accepted"
        elif [[ "$ACCEPT_LICENSES" == 1 ]]; then
            yes 2>/dev/null | "$SDKMANAGER" --licenses >/dev/null 2>&1 || true
            info "licences accepted (--accept-android-licenses)"
        elif [[ "$INTERACTIVE" == 1 ]]; then
            info "read each licence and answer y to accept it"
            "$SDKMANAGER" --licenses </dev/tty || true
        fi
        if ! licences_accepted; then
            todo "accept the Android SDK licences: run 'metra-bootstrap' in a terminal, or add --accept-android-licenses once you have read them"
        else
            installed=$("$SDKMANAGER" --list_installed 2>/dev/null \
                | awk -F'|' 'NF > 1 { gsub(/[[:space:]]/, "", $1); print $1 }')
            missing=()
            for pkg in "${ANDROID_PACKAGES[@]}"; do
                grep -qxF -- "$pkg" <<<"$installed" || missing+=("$pkg")
            done
            if [[ ${#missing[@]} -eq 0 ]]; then
                info "packages up to date: ${ANDROID_PACKAGES[*]}"
            else
                info "installing: ${missing[*]}"
                if "$SDKMANAGER" --install "${missing[@]}" </dev/null >/dev/null; then
                    info "installed"
                else
                    error "sdkmanager could not install ${missing[*]} (network? a licence not accepted yet?)"
                fi
            fi
            flutter config --android-sdk="$ANDROID_HOME" >/dev/null 2>&1 \
                && info "flutter config --android-sdk=$ANDROID_HOME"
            if [[ "$WITH_EMULATOR" == 1 ]]; then
                if [[ -z "$REPO_DIR" ]]; then
                    todo "--with-emulator needs a checkout (it runs tools/install-android-emulator.sh)"
                else
                    emu_args=(--sdk "$ANDROID_HOME")
                    [[ "$ACCEPT_LICENSES" == 1 ]] || emu_args+=(--no-accept-licenses)
                    info "emulator, system image and AVD (tools/install-android-emulator.sh)"
                    bash "$REPO_DIR/tools/install-android-emulator.sh" "${emu_args[@]}" \
                        || error "tools/install-android-emulator.sh failed (see above)"
                fi
            fi
        fi
    fi
fi

# ---------------------------------------------------------------------------
# 7. Caches from the image's seeds
# ---------------------------------------------------------------------------
step "Caches"
PUB_DIR="${PUB_CACHE:-$HOME/.pub-cache}"
if [[ -d "$PUB_SEED/hosted" ]]; then
    seed_copy "$PUB_SEED" "$PUB_DIR"
    case $? in
        0) info "pub cache copied from the image into $PUB_DIR" ;;
        1) info "pub cache already in $PUB_DIR" ;;
        *) error "could not copy the pub cache into $PUB_DIR" ;;
    esac
else
    info "no pub cache seed in this image: the first 'flutter pub get' downloads the packages"
fi
GUH="${GRADLE_USER_HOME:-$HOME/.gradle}"
if [[ -d "$GRADLE_SEED/wrapper/dists" ]]; then
    seed_copy "$GRADLE_SEED/wrapper/dists" "$GUH/wrapper/dists"
    case $? in
        0) info "Gradle distribution copied from the image into $GUH" ;;
        1) info "Gradle distribution already in $GUH" ;;
        *) error "could not copy the Gradle distribution into $GUH" ;;
    esac
else
    info "no Gradle seed in this image: the first Android build downloads the distribution"
fi

# ---------------------------------------------------------------------------
# 8. The checkout: dependencies, generated code, git hook, OAuth keys file
# ---------------------------------------------------------------------------
step "Project set-up"
if [[ -z "$REPO_DIR" ]]; then
    info "skipped (no checkout)"
elif [[ "$SKIP_PROJECT" == 1 ]]; then
    info "skipped (--skip-project-setup)"
else
    if (cd "$REPO_DIR" && flutter pub get --enforce-lockfile >/dev/null); then
        info "flutter pub get: dependencies resolved from pubspec.lock"
        if (cd "$REPO_DIR" && dart run build_runner build --delete-conflicting-outputs >/dev/null 2>&1); then
            info "build_runner: generated code is up to date"
        else
            error "build_runner failed: run 'dart run build_runner build --delete-conflicting-outputs' to see why"
        fi
    else
        error "flutter pub get failed (network? a pubspec.lock out of date?)"
    fi
    hook="$(git -C "$REPO_DIR" rev-parse --git-path hooks/pre-commit 2>/dev/null || true)"
    if [[ -z "$hook" ]]; then
        info "lefthook: not a git checkout, skipped"
    elif [[ "$hook" != /* ]]; then
        hook="$REPO_DIR/$hook"
    fi
    if [[ -n "$hook" ]]; then
        if [[ -f "$hook" ]] && grep -q lefthook "$hook"; then
            info "lefthook pre-commit hook already installed"
        elif (cd "$REPO_DIR" && lefthook install >/dev/null); then
            info "lefthook pre-commit hook installed (formats staged .dart files)"
        else
            error "lefthook install failed"
        fi
    fi
    defines="$REPO_DIR/container/dart-defines.json"
    if [[ -f "$defines" ]]; then
        info "container/dart-defines.json present (git-ignored, left untouched)"
    elif cp "$REPO_DIR/container/dart-defines.example.json" "$defines"; then
        info "created container/dart-defines.json: fill in the OAuth keys only to test cloud"
        info "backup (docs/guides/cloud-provider-setup.md); empty values build fine"
    else
        error "could not create container/dart-defines.json"
    fi
fi

# ---------------------------------------------------------------------------
# 9. What the host passed in
# ---------------------------------------------------------------------------
step "Host devices"
if [[ ! -e /dev/kvm ]]; then
    info "/dev/kvm not passed in: no emulator (airtight-box --kvm, podman --device /dev/kvm); a phone over wireless adb still works"
elif [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    todo "/dev/kvm is present but $(id -un) cannot open it ($(stat -c '%U:%G %a' /dev/kvm)). Rootless Podman: add --group-add keep-groups"
elif [[ -x "$ANDROID_HOME/emulator/emulator" ]]; then
    if accel=$("$ANDROID_HOME/emulator/emulator" -accel-check 2>&1); then
        info "KVM acceleration works: $(grep -m1 -i 'kvm' <<<"$accel" || echo ok)"
    else
        error "/dev/kvm is present but 'emulator -accel-check' failed:"
        printf '%s\n' "$accel" | tail -n 5 | sed 's/^/        | /'
    fi
else
    info "/dev/kvm usable; install the emulator with 'metra-bootstrap --with-emulator'"
fi
if compgen -G '/dev/dri/renderD*' >/dev/null; then
    info "GPU render node present: the emulator can use -gpu host"
else
    info "no GPU render node: the emulator uses software rendering (slower)"
fi
if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    info "Wayland display set: scrcpy can mirror the emulator or a phone in a window"
else
    info "no Wayland display: run the emulator headless (-no-window) and use adb"
fi

# ---------------------------------------------------------------------------
# 10. Smoke test
# ---------------------------------------------------------------------------
smoke_rc=0
if [[ "$SKIP_SMOKE" == 0 ]]; then
    step "Smoke test"
    smoke=$(command -v metra-smoke-test || echo "$(dirname "$(readlink -f "$0")")/smoke-test.sh")
    args=()
    [[ -n "$SMOKE_FLAG" ]] && args+=("$SMOKE_FLAG")
    [[ -n "$REPO_DIR" ]] && args+=(--repo "$REPO_DIR")
    bash "$smoke" "${args[@]}" || smoke_rc=$?
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
step "Bootstrap summary"
if [[ ${#TODOS[@]} -gt 0 ]]; then
    info "Still to do by hand:"
    for t in "${TODOS[@]}"; do info "  - $t"; done
fi
if [[ ${#ERRORS[@]} -gt 0 || "$smoke_rc" -ne 0 ]]; then
    for e in "${ERRORS[@]}"; do info "  ! $e"; done
    [[ "$smoke_rc" -ne 0 ]] && info "  ! the smoke test failed (see above)"
    exit 1
fi
info "Done. Run 'metra-bootstrap' again any time; it only changes what is missing."
exit 0
