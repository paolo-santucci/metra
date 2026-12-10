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

# The *_works helpers below are called indirectly through check(); shellcheck
# cannot see that and reports them as unreachable (SC2317) or never invoked
# (SC2329, newer releases).
# shellcheck disable=SC2317,SC2329
#
# container/smoke-test.sh — health checks for the Métra development
# container. Installed in the image as `metra-smoke-test`.
#
# Levels, each one including the previous:
#
#   (default)   image: user, locale, required tools (exercised, not just found
#               on PATH), JDK 17, Flutter and Dart at the pinned version, the
#               native sqlite/SQLCipher libraries the Drift tests load, lcov,
#               lefthook, Pillow, the emulator's runtime, the seeds, the
#               Android SDK in the user's home if metra-bootstrap has
#               installed it (a warning if not), and what the host passed in
#               (/dev/kvm, GPU render node, Wayland display). No repository,
#               no network.
#   --project   also the Android SDK (required from this level on) and the
#               checkout in the current directory (or --repo DIR): git can read
#               it, its Flutter pin matches the image, dependencies resolve,
#               the container guard tests pass and a debug APK builds. Needs
#               network the first time.
#   --full      also what quality.yml runs: build_runner, dart format,
#               flutter analyze, the licence headers and the whole test suite.
#
#   --emulator  in addition to any level: boots the metra-api36 AVD headless,
#               installs the debug APK and starts the app. Needs /dev/kvm and
#               `metra-bootstrap --with-emulator`; takes a few minutes.
#
# Exit status: 0 when every check passed (warnings allowed), 1 otherwise.
# Every failing check prints what is wrong; the run does not stop at the first
# failure, so one invocation reports everything that needs fixing.

set -uo pipefail

LEVEL="image"
REPO_DIR=""
EMULATOR_RUN=0
APP_ID="com.paolosantucci.metraapp"
AVD_NAME="metra-api36"

usage() {
    cat <<'USAGE'
Usage: metra-smoke-test [--project | --full] [--emulator] [--repo DIR]

  (no flag)    check the image and what the host passed in (KVM, GPU, Wayland)
  --project    also check the repository and build it (guard tests + debug APK)
  --full       also run what quality.yml runs (format, analyze, all the tests)
  --emulator   also boot the emulator and start the app (needs /dev/kvm)
  --repo DIR   repository to check (default: the git top level of the current
               directory)
  -h, --help   show this help
USAGE
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --project)  LEVEL="project" ;;
        --full)     LEVEL="full" ;;
        --emulator) EMULATOR_RUN=1 ;;
        --repo)     [[ $# -ge 2 ]] || { echo "--repo needs a directory" >&2; exit 2; }
                    REPO_DIR="$2"; shift ;;
        --repo=*)   REPO_DIR="${1#*=}" ;;
        -h|--help)  usage; exit 0 ;;
        *)          echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
    shift
done

# ---------------------------------------------------------------------------
# Environment defaults. The image sets most of these with ENV, but `su -`, SSH
# and some terminal integrations can drop them. Record which ones the calling
# shell lacked (reported below), then load the image's defaults so the rest
# of the checks test the installation rather than the entry point.
# ---------------------------------------------------------------------------
MISSING_ENV=()
for v in JAVA_HOME FLUTTER_ROOT; do
    [[ -n "${!v:-}" ]] || MISSING_ENV+=("$v")
done
PROFILE=/etc/profile.d/10-metra.sh
[[ -r "$PROFILE" ]] || PROFILE="$(dirname "$(readlink -f "$0")")/profile.sh"
# shellcheck source-path=SCRIPTDIR source=profile.sh
[[ -r "$PROFILE" ]] && . "$PROFILE"

# ---------------------------------------------------------------------------
# Reporting
# ---------------------------------------------------------------------------
PASS=0
FAIL=0
WARN=0
FAILED_CHECKS=()

if [[ -t 1 ]]; then
    C_OK=$'\e[32m'; C_FAIL=$'\e[31m'; C_WARN=$'\e[33m'; C_HEAD=$'\e[1m'; C_OFF=$'\e[0m'
else
    C_OK=""; C_FAIL=""; C_WARN=""; C_HEAD=""; C_OFF=""
fi

section() { printf '\n%s== %s ==%s\n' "$C_HEAD" "$*" "$C_OFF"; }
ok()      { PASS=$((PASS + 1)); printf '  %sPASS%s  %s\n' "$C_OK" "$C_OFF" "$*"; }
warn()    { WARN=$((WARN + 1)); printf '  %sWARN%s  %s\n' "$C_WARN" "$C_OFF" "$*"; }
# bad <check name> [explanation]: the explanation, when given, is what is printed.
bad()     { FAIL=$((FAIL + 1)); FAILED_CHECKS+=("[$1]"); printf '  %sFAIL%s  %s\n' "$C_FAIL" "$C_OFF" "${2:-$1}"; }

# check <description> <command...>: PASS when the command exits 0. On failure
# the last lines of its output are shown so the cause is visible.
check() {
    local desc="$1"; shift
    local out
    if out=$("$@" 2>&1); then
        ok "$desc"
    else
        bad "$desc"
        printf '%s\n' "$out" | tail -n 15 | sed 's/^/        | /'
    fi
}

# tool_version <tool>: the first output line that carries a version number.
tool_version() {
    local flag="--version"
    case "$1" in zip|unzip) flag="-v" ;; lefthook) flag="version" ;; esac
    local out line
    out=$("$1" "$flag" 2>&1)
    # Capture first: grep -m 1 on a pipe could SIGPIPE the tool under pipefail.
    line=$(grep -m 1 -E '[0-9]+\.[0-9]+|[0-9a-f]{12}' <<<"$out")
    echo "${line:-(no version output)}"
}

# flutter_default <key> <fallback>: an Android default of the Flutter SDK (the
# same lookup metra-bootstrap uses to choose the SDK packages).
flutter_default() {
    local file value=""
    file="${FLUTTER_ROOT:-/opt/flutter}/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt"
    if [[ -f "$file" ]]; then
        value=$(sed -nE "s/^[[:space:]]*val $1: [A-Za-z]+ = \"?([0-9.]+)\"?.*/\1/p" "$file" | head -n 1)
    fi
    printf '%s' "${value:-$2}"
}

WORK=$(mktemp -d "${TMPDIR:-/tmp}/metra-smoke.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# ---------------------------------------------------------------------------
# 1. User and shell environment
# ---------------------------------------------------------------------------
section "User and environment"

if [[ "$(id -u)" -ne 0 ]]; then
    ok "running as non-root user '$(id -un)' (uid $(id -u))"
else
    bad "non-root user" "running as root: start the container as the development user (uid 1000)"
fi

if [[ -n "${HOME:-}" && -d "$HOME" && -w "$HOME" ]]; then
    ok "HOME ($HOME) exists and is writable"
else
    bad "writable HOME" "HOME '${HOME:-<unset>}' is missing or not writable"
fi

if [[ ${#MISSING_ENV[@]} -eq 0 ]]; then
    ok "image environment variables present in this shell"
elif [[ -r /etc/profile.d/10-metra.sh ]]; then
    warn "this shell lacked ${MISSING_ENV[*]} (entered without the image's ENV: su -, SSH, a terminal integration?). Defaults loaded for this run; open a login shell (bash -l) to get them in your shell"
else
    bad "image environment" "this shell lacks ${MISSING_ENV[*]} and the image has no /etc/profile.d/10-metra.sh: pull a newer image"
fi

charmap=$(locale charmap 2>/dev/null || true)
if [[ "$charmap" == "UTF-8" ]]; then
    ok "locale charmap is UTF-8 (LANG=${LANG:-unset})"
else
    bad "UTF-8 locale" "locale charmap is '$charmap', expected UTF-8"
fi

# ---------------------------------------------------------------------------
# 2. Command-line tools: each one is exercised, not only located.
# ---------------------------------------------------------------------------
section "Command-line tools"

for tool in git gh git-filter-repo vim rg curl unzip zip jq shellcheck python3 sqlite3 lcov lefthook bash; do
    if command -v "$tool" >/dev/null 2>&1; then
        ok "$tool on PATH: $(tool_version "$tool")"
    elif [[ "$tool" == git-filter-repo ]] && git filter-repo --version >/dev/null 2>&1; then
        # Fedora installs it in git's exec path, not on PATH.
        ok "git-filter-repo in git's exec path: $(git filter-repo --version 2>&1)"
    else
        bad "$tool installed" "$tool not found on PATH"
    fi
done

# git: create a repository and a commit.
git_works() {
    local r="$WORK/git-basic"
    git init -q -b main "$r" \
        && printf 'hello\n' > "$r/a.txt" \
        && git -C "$r" add a.txt \
        && git -C "$r" -c user.name=smoke -c user.email=smoke@example.invalid commit -q -m init \
        && [[ "$(git -C "$r" rev-list --count HEAD)" == 1 ]]
}
check "git can init, add and commit" git_works

# git-filter-repo: rewrite history to drop a path and confirm it is gone.
filter_repo_works() {
    local r="$WORK/git-filter"
    git init -q -b main "$r" || return 1
    printf 'keep\n' > "$r/keep.txt"
    printf 'secret\n' > "$r/secret.txt"
    git -C "$r" add . || return 1
    git -C "$r" -c user.name=smoke -c user.email=smoke@example.invalid commit -q -m init || return 1
    git -C "$r" filter-repo --force --quiet --invert-paths --path secret.txt || return 1
    [[ -z "$(git -C "$r" log --all --format= --name-only -- secret.txt)" ]] \
        && [[ -n "$(git -C "$r" ls-files keep.txt)" ]]
}
check "git filter-repo rewrites history (drops a path)" filter_repo_works

# ripgrep: find a known line, and only that line.
rg_works() {
    local d="$WORK/rg"
    mkdir -p "$d" \
        && printf 'alpha\nneedle 42\nomega\n' > "$d/f.txt" \
        && [[ "$(rg --no-filename --no-line-number 'needle \d+' "$d")" == "needle 42" ]]
}
check "ripgrep finds a pattern" rg_works

# vim: edit a file headlessly (Ex mode, no user vimrc) and check the result.
vim_works() {
    local f="$WORK/vim.txt"
    printf 'one\n' > "$f" \
        && vim -N -u NONE -i NONE -es -c 'normal! Gotwo' -c 'wq' "$f" </dev/null \
        && [[ "$(cat "$f")" == $'one\ntwo' ]]
}
check "vim edits a file in Ex mode" vim_works

# gh: the binary works offline; authentication is the bootstrap script's job.
check "gh runs (help, no network)" gh help
if gh auth status >/dev/null 2>&1 || [[ -n "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]]; then
    ok "gh is authenticated (or a GH_TOKEN/GITHUB_TOKEN is set)"
else
    warn "gh is not authenticated: run 'metra-bootstrap' (or 'gh auth login') when you need GitHub"
fi

shellcheck_works() {
    printf '#!/usr/bin/env bash\necho "ok"\n' > "$WORK/s.sh" && shellcheck "$WORK/s.sh"
}
check "shellcheck lints a script" shellcheck_works

# ---------------------------------------------------------------------------
# 3. Java
# ---------------------------------------------------------------------------
section "Java"

java_major() { "$1/bin/java" -XshowSettings:properties -version 2>&1 | awk -F' = ' '/java.specification.version/ {print $2; exit}'; }

jdk_compiles() {
    local d="$WORK/java"
    mkdir -p "$d" \
        && printf 'public class Hello { public static void main(String[] a) { System.out.println("hi " + Runtime.version().feature()); } }\n' > "$d/Hello.java" \
        && "$JAVA_HOME/bin/javac" -d "$d" "$d/Hello.java" \
        && [[ "$("$JAVA_HOME/bin/java" -cp "$d" Hello)" == "hi 17" ]]
}

if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/javac" && "$(java_major "$JAVA_HOME")" == "17" ]]; then
    ok "JAVA_HOME is a JDK 17 ($JAVA_HOME)"
    check "JDK 17 compiles and runs a class" jdk_compiles
else
    bad "JAVA_HOME" "JAVA_HOME '${JAVA_HOME:-<unset>}' is not a JDK 17"
fi

# ---------------------------------------------------------------------------
# 4. Flutter and Dart
# ---------------------------------------------------------------------------
section "Flutter and Dart"

if command -v flutter >/dev/null 2>&1; then
    fv=$(flutter --version --machine 2>/dev/null | jq -r '.frameworkVersion // empty' 2>/dev/null)
    if [[ -z "$fv" ]]; then
        bad "flutter" "flutter --version failed"
    elif [[ -z "${METRA_FLUTTER_VERSION:-}" ]]; then
        warn "Flutter $fv (METRA_FLUTTER_VERSION is not set, so the pin cannot be compared)"
    elif [[ "$fv" == "$METRA_FLUTTER_VERSION" ]]; then
        ok "Flutter $fv, the version the image was built for"
    else
        bad "flutter version" "Flutter is $fv but the image was built for $METRA_FLUTTER_VERSION (did someone run 'flutter upgrade'?)"
    fi
else
    bad "flutter" "flutter not on PATH (expected \$FLUTTER_ROOT/bin)"
fi

dart_works() {
    printf 'void main() { print([1, 2, 3].fold<int>(0, (a, b) => a + b)); }\n' > "$WORK/hello.dart" \
        && [[ "$(cd "$WORK" && dart run hello.dart)" == "6" ]]
}
check "dart runs a program" dart_works

if compgen -G "${FLUTTER_ROOT:-/opt/flutter}/bin/cache/artifacts/engine/android-arm64-release" >/dev/null; then
    ok "Flutter Android engine artifacts precached"
else
    bad "Android engine" "no Android engine artifacts in \$FLUTTER_ROOT/bin/cache: the first build would download them"
fi

if [[ "${FLUTTER_SUPPRESS_ANALYTICS:-}" == "true" && "${DART_SUPPRESS_ANALYTICS:-}" == "true" ]]; then
    ok "Flutter and Dart analytics suppressed (no telemetry)"
else
    bad "analytics" "FLUTTER_SUPPRESS_ANALYTICS / DART_SUPPRESS_ANALYTICS are not 'true'"
fi

if [[ -w "${FLUTTER_ROOT:-/opt/flutter}/bin/cache" ]]; then
    ok "the Flutter cache is writable by $(id -un) (the tool can refresh its snapshot)"
else
    warn "the Flutter cache is not writable by $(id -un) (uid $(id -u)): run the container as uid 1000"
fi

# ---------------------------------------------------------------------------
# 5. Native libraries and test tools
# ---------------------------------------------------------------------------
section "Native libraries and test tools"

# package:sqlite3 dlopen()s the unversioned name; ctypes does the same.
check "libsqlite3.so loads by its unversioned name (Drift tests)" \
    python3 -c 'import ctypes; ctypes.CDLL("libsqlite3.so")'
check "libsqlcipher.so loads" python3 -c 'import ctypes; ctypes.CDLL("libsqlcipher.so")'
sqlite_works() {
    [[ "$(sqlite3 :memory: 'CREATE TABLE t(x); INSERT INTO t VALUES (2), (3); SELECT sum(x) FROM t;')" == 5 ]]
}
check "sqlite3 runs a query" sqlite_works
check "Pillow imports (tools/compose-help-screenshot.py)" python3 -c 'import PIL.Image'
check "lcov runs (coverage gate)" lcov --version
check "lefthook runs (pre-commit formatter)" lefthook version

# ---------------------------------------------------------------------------
# 6. Android SDK (installed by metra-bootstrap into the user's home) and the
#    emulator runtime (in the image)
# ---------------------------------------------------------------------------
section "Android SDK and emulator"

COMPILE_SDK=$(flutter_default compileSdkVersion 36)
NDK=$(flutter_default ndkVersion 28.2.13676358)
BUILD_TOOLS="${ANDROID_BUILD_TOOLS:-35.0.0}"
SDK="${ANDROID_HOME:-/nonexistent}"
EMULATOR_BIN="$SDK/emulator/emulator"

# missing_sdk <name> <explanation>: a failure from --project on, a warning for
# the image alone (the SDK is per user and may simply not be installed yet).
missing_sdk() {
    if [[ "$LEVEL" == "image" && "$EMULATOR_RUN" == 0 ]]; then warn "$2"; else bad "$1" "$2"; fi
}

if [[ ! -x "$SDK/cmdline-tools/latest/bin/sdkmanager" ]]; then
    missing_sdk "Android SDK" "the Android SDK is not installed in $SDK yet: run 'metra-bootstrap'"
else
    ok "Android command-line tools installed in $SDK"
    if [[ -f "$SDK/licenses/android-sdk-license" ]]; then
        ok "Android SDK licence accepted"
    else
        bad "SDK licences" "no accepted Android SDK licence: run 'metra-bootstrap' in a terminal"
    fi
    installed=$("$SDK/cmdline-tools/latest/bin/sdkmanager" --list_installed 2>/dev/null \
        | awk -F'|' 'NF > 1 { gsub(/[[:space:]]/, "", $1); print $1 }')
    for pkg in "platform-tools" "platforms;android-$COMPILE_SDK" "build-tools;$BUILD_TOOLS" "ndk;$NDK"; do
        if grep -qxF -- "$pkg" <<<"$installed"; then
            ok "SDK package installed: $pkg"
        else
            bad "SDK $pkg" "SDK package missing: $pkg (run 'metra-bootstrap')"
        fi
    done
    check "adb runs" "$SDK/platform-tools/adb" version
    check "aapt2 runs (build-tools $BUILD_TOOLS)" "$SDK/build-tools/$BUILD_TOOLS/aapt2" version
    if [[ -x "$EMULATOR_BIN" ]]; then
        # -version loads the emulator and its shared libraries without a device.
        check "emulator runs (the image has its runtime libraries)" "$EMULATOR_BIN" -version
    elif [[ "$EMULATOR_RUN" == 1 ]]; then
        bad "emulator" "the emulator is not installed: run 'metra-bootstrap --with-emulator'"
    else
        warn "the emulator is not installed (optional): 'metra-bootstrap --with-emulator'"
    fi
fi

check "scrcpy runs" scrcpy --version
if command -v Xwayland >/dev/null 2>&1; then
    ok "Xwayland installed (for the emulator's own X11 window)"
else
    bad "Xwayland" "Xwayland not found"
fi

# ---------------------------------------------------------------------------
# 7. What the host passed in: KVM, GPU, Wayland. A missing device is a
#    warning (most work needs none of them); a present but broken one fails.
# ---------------------------------------------------------------------------
section "Host devices"

if [[ ! -e /dev/kvm ]]; then
    warn "/dev/kvm not passed in: the emulator cannot run (airtight-box --kvm, or podman --device /dev/kvm)"
elif [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
    bad "KVM access" "/dev/kvm is present but $(id -un) cannot open it ($(stat -c '%U:%G %a' /dev/kvm)); add --group-add keep-groups"
elif [[ -x "$EMULATOR_BIN" ]]; then
    check "KVM acceleration usable (emulator -accel-check)" "$EMULATOR_BIN" -accel-check
else
    ok "/dev/kvm is passed in and usable by $(id -un)"
fi

if compgen -G '/dev/dri/renderD*' >/dev/null; then
    ok "GPU render node present ($(compgen -G '/dev/dri/renderD*' | head -n 1)): the emulator can use -gpu host"
else
    warn "no GPU render node: the emulator falls back to software rendering"
fi

if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    check "Wayland display reachable (wayland-info)" wayland-info
else
    warn "no Wayland display: scrcpy cannot open a window (headless use only)"
fi

# ---------------------------------------------------------------------------
# 8. Caches seeded in the image and copied into the home by the bootstrap
# ---------------------------------------------------------------------------
section "Caches"

PUB_DIR="${PUB_CACHE:-$HOME/.pub-cache}"
if compgen -G "/opt/pub-cache-seed/hosted/*/*" >/dev/null; then
    ok "pub cache seeded in the image ($(compgen -G '/opt/pub-cache-seed/hosted/*/*' | wc -l) packages)"
    if compgen -G "$PUB_DIR/hosted/*/*" >/dev/null; then
        ok "pub cache present in $PUB_DIR"
    else
        warn "$PUB_DIR is empty: run 'metra-bootstrap' (copies the seed) or the first pub get downloads everything"
    fi
else
    bad "pub seed" "no pub cache under /opt/pub-cache-seed: rebuild or pull the image"
fi

GUH="${GRADLE_USER_HOME:-$HOME/.gradle}"
seed_dist=$(compgen -G "/opt/gradle-seed/wrapper/dists/gradle-*" | head -n 1)
if [[ -n "$seed_dist" ]]; then
    seed_dist=${seed_dist##*/}
    ok "Gradle distribution seeded in the image ($seed_dist)"
    if [[ -d "$GUH/wrapper/dists/$seed_dist" ]]; then
        ok "Gradle distribution available in $GUH (no download on the first build)"
    else
        warn "$seed_dist is not in $GUH yet: run 'metra-bootstrap' (copies it) or the first build downloads it"
    fi
else
    bad "Gradle seed" "no Gradle distribution under /opt/gradle-seed: rebuild or pull the image"
fi

# ---------------------------------------------------------------------------
# 9. Repository (--project / --full / --emulator)
# ---------------------------------------------------------------------------
if [[ "$LEVEL" != "image" || "$EMULATOR_RUN" == 1 ]]; then
    section "Repository"

    if [[ -z "$REPO_DIR" ]]; then
        REPO_DIR=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
    fi

    if [[ ! -f "$REPO_DIR/pubspec.yaml" ]] || ! grep -q '^name: metra$' "$REPO_DIR/pubspec.yaml"; then
        bad "repository" "'$REPO_DIR' is not a Métra checkout: run 'metra-bootstrap --clone' or pass --repo DIR"
        REPO_DIR=""
    fi
fi

APK="build/app/outputs/flutter-apk/app-debug.apk"
if [[ -n "$REPO_DIR" && ( "$LEVEL" != "image" || "$EMULATOR_RUN" == 1 ) ]]; then
    ok "Métra checkout found at $REPO_DIR"
    cd "$REPO_DIR" || exit 1

    if git status --porcelain >/dev/null 2>&1; then
        ok "git can read the checkout"
    else
        bad "git safe.directory" "git refuses the checkout: run 'metra-bootstrap' (adds it to safe.directory)"
    fi

    if [[ -w "$REPO_DIR" ]]; then
        ok "checkout is writable by $(id -un)"
    else
        bad "writable checkout" "$REPO_DIR is not writable by $(id -un): with rootless Podman use --userns=keep-id:uid=1000,gid=1000 (see CONTAINER.md)"
    fi

    ci_pin=$(sed -nE "s/^[[:space:]]*flutter-version: '([^']+)'.*/\1/p" .github/workflows/quality.yml 2>/dev/null | head -n 1)
    if [[ -z "$ci_pin" ]]; then
        warn "no flutter-version pin found in .github/workflows/quality.yml"
    elif [[ "$ci_pin" == "${METRA_FLUTTER_VERSION:-}" ]]; then
        ok "the checkout pins Flutter $ci_pin, as the image"
    else
        bad "Flutter pin" "the checkout pins Flutter $ci_pin but the image has ${METRA_FLUTTER_VERSION:-?}: pull a newer image (or build one from this checkout)"
    fi

    if git check-ignore -q container/dart-defines.json 2>/dev/null; then
        ok "container/dart-defines.json is git-ignored (OAuth keys stay local)"
    else
        bad "dart-defines ignored" "container/dart-defines.json is not git-ignored: the OAuth keys could be committed"
    fi

    hook=$(git rev-parse --git-path hooks/pre-commit 2>/dev/null || true)
    if [[ -n "$hook" && -f "$hook" ]] && grep -q lefthook "$hook"; then
        ok "lefthook pre-commit hook installed"
    else
        warn "lefthook pre-commit hook not installed: run 'metra-bootstrap' (or 'lefthook install')"
    fi

    if flutter pub get --offline --enforce-lockfile >/dev/null 2>&1; then
        ok "flutter pub get resolves pubspec.lock offline"
    else
        check "flutter pub get --enforce-lockfile (network)" flutter pub get --enforce-lockfile
    fi

    if [[ "$LEVEL" != "image" ]]; then
        section "Build (needs network on the first run)"
        check "flutter test test/ci (CI and container guards)" flutter test --no-pub test/ci
        rm -f "$APK"
        check "flutter build apk --debug" flutter build apk --debug --no-pub
        check "debug APK produced ($APK)" test -s "$APK"
    fi

    if [[ "$LEVEL" == "full" ]]; then
        section "Full verification (what quality.yml runs)"
        check "build_runner build" dart run build_runner build --delete-conflicting-outputs
        check "dart format (no changes needed)" dart format --output=none --set-exit-if-changed .
        check "flutter analyze" flutter analyze
        check "licence headers" bash tools/check_license_headers.sh
        check "flutter test (whole suite)" flutter test --no-pub
    fi

    if [[ "$EMULATOR_RUN" == 1 ]]; then
        section "Emulator (boot, install, launch)"
        # Runs inside check()'s command substitution, so it stops the
        # emulator itself whatever happens.
        boot_and_launch() {
            local adb="$SDK/platform-tools/adb" rc=0 pid
            [[ -s "$APK" ]] || flutter build apk --debug --no-pub || return 1
            "$EMULATOR_BIN" -avd "$AVD_NAME" -no-window -no-audio -no-snapshot-save \
                -gpu swiftshader_indirect >"$WORK/emulator.log" 2>&1 &
            pid=$!
            launch_app "$adb" || rc=1
            "$adb" emu kill >/dev/null 2>&1 || kill "$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            [[ "$rc" == 0 ]] || tail -n 20 "$WORK/emulator.log"
            return "$rc"
        }
        launch_app() {
            local adb="$1" booted=""
            timeout 300 "$adb" wait-for-device || return 1
            for _ in $(seq 1 120); do
                booted=$("$adb" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')
                [[ "$booted" == 1 ]] && break
                sleep 5
            done
            [[ "$booted" == 1 ]] || { echo "the emulator did not finish booting"; return 1; }
            "$adb" install -r "$APK" || return 1
            "$adb" shell monkey -p "$APP_ID" -c android.intent.category.LAUNCHER 1 >/dev/null || return 1
            for _ in $(seq 1 30); do
                "$adb" shell pidof "$APP_ID" >/dev/null 2>&1 && return 0
                sleep 2
            done
            echo "$APP_ID is not running after the launch"
            return 1
        }
        if [[ ! -r /dev/kvm || ! -w /dev/kvm ]]; then
            bad "emulator run" "--emulator needs a usable /dev/kvm in the container"
        elif [[ ! -x "$EMULATOR_BIN" ]]; then
            bad "emulator run" "the emulator is not installed: run 'metra-bootstrap --with-emulator'"
        else
            check "the $AVD_NAME emulator boots and starts $APP_ID" boot_and_launch
        fi
    fi
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
summary_level="$LEVEL"
[[ "$EMULATOR_RUN" == 1 ]] && summary_level="$LEVEL + emulator"
printf '\n%sSummary (%s level):%s %d passed, %d warnings, %d failed\n' \
    "$C_HEAD" "$summary_level" "$C_OFF" "$PASS" "$WARN" "$FAIL"
if [[ "$FAIL" -gt 0 ]]; then
    printf '%sFailed:%s %s\n' "$C_FAIL" "$C_OFF" "${FAILED_CHECKS[*]}"
    exit 1
fi
echo "The development environment is healthy."
exit 0
