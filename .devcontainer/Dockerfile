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

# Métra development container.
#
# Built by .github/workflows/devcontainer.yml and published to
# ghcr.io/paolo-santucci/metra-devcontainer. Build context: repository root
# (the pub cache is pre-warmed from pubspec.yaml + pubspec.lock).
#
# Contains everything that may be redistributed: Flutter SDK + Dart, JDK 17,
# native sqlite/SQLCipher libraries for Drift tests, lcov, lefthook, Python
# with Pillow for tools/compose-help-screenshot.py, and a warm pub cache.
#
# Every SDK lives under /home/vscode so that the Dev Containers
# "updateRemoteUserUID" step (which chowns the home folder when the host UID is
# not 1000) keeps them writable.
#
# NOT contained: the Android SDK. Its terms require each user to accept the
# Android SDK License Agreement, so it is installed into a persistent volume
# by .devcontainer/bootstrap.sh. See docs/guides/devcontainer.md (usage) and devcontainer-maintenance.md.

FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

# Keep in sync with flutter-version in .github/workflows/*.yml
# (test/ci/devcontainer_test.dart enforces it).
ARG FLUTTER_VERSION=3.41.9
ARG FLUTTER_SHA256=cf2631dde02570733921a530f47a96abe896b5e334682d2743c29530ea88bb2e
ARG LEFTHOOK_VERSION=2.3.2
ARG LEFTHOOK_SHA256=7ecd1a3aa4f4de21226e0d2ad3f17752872594ae96a48b2d3ada38b1428a0cfe
ARG USERNAME=vscode

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    FLUTTER_ROOT=/home/vscode/flutter \
    PUB_CACHE=/home/vscode/.pub-cache \
    ANDROID_HOME=/home/vscode/android-sdk \
    ANDROID_SDK_ROOT=/home/vscode/android-sdk \
    JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 \
    GRADLE_USER_HOME=/home/vscode/.gradle \
    # Telemetry off by default: Métra is a no-telemetry project.
    FLUTTER_SUPPRESS_ANALYTICS=true \
    DART_SUPPRESS_ANALYTICS=true \
    CHROME_EXECUTABLE=/bin/false

ENV PATH=/home/vscode/flutter/bin:/home/vscode/flutter/bin/cache/dart-sdk/bin:/home/vscode/.pub-cache/bin:/home/vscode/android-sdk/cmdline-tools/latest/bin:/home/vscode/android-sdk/platform-tools:/home/vscode/android-sdk/emulator:${PATH}

# System packages:
#   - Flutter tool: curl git unzip xz-utils zip file libglu1-mesa
#   - Android/Gradle: openjdk-17-jdk-headless
#   - Drift tests: libsqlite3-dev provides the unversioned libsqlite3.so that
#     package:sqlite3 dlopen()s on Linux (no LD_LIBRARY_PATH workaround here);
#     libsqlcipher-dev for parity with the host bootstrap.
#   - CI parity: lcov (coverage gate), shellcheck
#   - Screenshots: python3-pil (tools/compose-help-screenshot.py)
#   - Developer tools: vim, ripgrep (rg), git-filter-repo. git itself is the
#     up-to-date build from the base image (/usr/local/bin/git); the apt git
#     below is only a dependency and comes later on PATH.
#   - Emulator runtime libs (emulator itself comes with the Android SDK):
#     libpulse0 libnss3 libxcomposite1 libxcursor1 libxi6 libxtst6 libasound2t64
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates curl git unzip xz-utils zip file jq \
        libglu1-mesa \
        openjdk-17-jdk-headless \
        libsqlite3-dev sqlite3 libsqlcipher-dev \
        lcov shellcheck \
        python3 python3-pil \
        vim ripgrep git-filter-repo \
        libpulse0 libnss3 libxcomposite1 libxcursor1 libxi6 libxtst6 libasound2t64 \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

# GitHub CLI (gh) from GitHub's official apt repository — the Ubuntu archive
# package lags many releases behind.
# https://github.com/cli/cli/blob/trunk/docs/install_linux.md
RUN mkdir -p -m 755 /etc/apt/keyrings \
    && curl -fsSL -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
        https://cli.github.com/packages/githubcli-archive-keyring.gpg \
    && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends gh \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/* \
    && gh --version

# lefthook (pre-commit formatter, see lefthook.yml) — static binary from the
# npm registry package that upstream publishes for linux-x64.
RUN curl -fsSL -o /tmp/lefthook.tgz \
        "https://registry.npmjs.org/lefthook-linux-x64/-/lefthook-linux-x64-${LEFTHOOK_VERSION}.tgz" \
    && echo "${LEFTHOOK_SHA256}  /tmp/lefthook.tgz" | sha256sum -c - \
    && tar -xzf /tmp/lefthook.tgz -C /tmp \
    && install -m 0755 /tmp/package/bin/lefthook /usr/local/bin/lefthook \
    && rm -rf /tmp/lefthook.tgz /tmp/package \
    && lefthook version

# Flutter SDK, pinned and checksum-verified.
RUN curl -fsSL -o /tmp/flutter.tar.xz \
        "https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_${FLUTTER_VERSION}-stable.tar.xz" \
    && echo "${FLUTTER_SHA256}  /tmp/flutter.tar.xz" | sha256sum -c - \
    && tar -xJf /tmp/flutter.tar.xz -C /home/${USERNAME} \
    && rm /tmp/flutter.tar.xz \
    && mkdir -p "${PUB_CACHE}" "${ANDROID_HOME}" "${GRADLE_USER_HOME}" \
    && chown -R "${USERNAME}:${USERNAME}" "${FLUTTER_ROOT}" "${PUB_CACHE}" "${ANDROID_HOME}" "${GRADLE_USER_HOME}"

# Login shells (VS Code's environment probe, `bash -l`) re-read /etc/profile,
# which resets PATH on Ubuntu: restore the SDK entries there too.
RUN printf '%s\n' \
        'export PATH="/home/vscode/flutter/bin:/home/vscode/flutter/bin/cache/dart-sdk/bin:/home/vscode/.pub-cache/bin:/home/vscode/android-sdk/cmdline-tools/latest/bin:/home/vscode/android-sdk/platform-tools:/home/vscode/android-sdk/emulator:$PATH"' \
        > /etc/profile.d/10-metra-sdk.sh

USER ${USERNAME}

# Disable analytics, point Flutter at the in-image JDK and the (volume-mounted)
# Android SDK, and download the Android engine artifacts. Linux/web/desktop
# targets are disabled: Métra ships Android + iOS only.
RUN git config --global --add safe.directory "${FLUTTER_ROOT}" \
    && flutter config --no-analytics --no-cli-animations \
    && dart --disable-analytics \
    && flutter config --jdk-dir="${JAVA_HOME}" --android-sdk="${ANDROID_HOME}" \
    && flutter config --no-enable-web --no-enable-linux-desktop \
        --no-enable-macos-desktop --no-enable-windows-desktop \
    && flutter precache --android --no-ios --no-web --no-linux --no-macos --no-windows --no-fuchsia \
    && flutter --version

# Warm the pub cache from the committed lockfile, so `flutter pub get` in the
# workspace resolves offline. `generate: true` is dropped from the scratch copy
# only: there is no l10n.yaml/ARB here to generate from.
COPY --chown=${USERNAME}:${USERNAME} pubspec.yaml pubspec.lock /tmp/pubwarm/
RUN cd /tmp/pubwarm \
    && sed -i '/^  generate: true/d' pubspec.yaml \
    && flutter pub get --enforce-lockfile \
    && cd / && rm -rf /tmp/pubwarm

COPY --chown=${USERNAME}:${USERNAME} .devcontainer/motd.txt /usr/local/etc/metra-motd.txt
RUN echo 'cat /usr/local/etc/metra-motd.txt 2>/dev/null; [ -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ] || echo "  ⚠  Android SDK not installed yet: run  bash .devcontainer/bootstrap.sh"' >> /home/${USERNAME}/.bashrc

LABEL org.opencontainers.image.title="metra-devcontainer" \
      org.opencontainers.image.description="Development container for Métra (Flutter ${FLUTTER_VERSION}, JDK 17). Android SDK installed at first start by .devcontainer/bootstrap.sh." \
      org.opencontainers.image.licenses="GPL-3.0-or-later"
