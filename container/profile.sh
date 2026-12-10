# shellcheck shell=sh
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

# container/profile.sh — installed as /etc/profile.d/10-metra.sh and sourced
# from /etc/bash.bashrc.
#
# The image sets most of these variables with ENV, but not every way of
# entering a container keeps that environment: `su -`, SSH, some terminal
# integrations and `exec` wrappers start from a clean or host environment.
# This file gives every shell the same defaults. A value that is already set
# is never overridden.
#
# POSIX sh: /etc/profile is read by sh and dash as well as bash.

export LANG="${LANG:-C.UTF-8}"

export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17}"
export FLUTTER_ROOT="${FLUTTER_ROOT:-/opt/flutter}"
# Métra is a no-telemetry project.
export FLUTTER_SUPPRESS_ANALYTICS="${FLUTTER_SUPPRESS_ANALYTICS:-true}"
export DART_SUPPRESS_ANALYTICS="${DART_SUPPRESS_ANALYTICS:-true}"

# The Android SDK is not in the image (its licence forbids redistribution):
# metra-bootstrap installs it here, in the user's home, which survives image
# updates. Android Studio uses the same default path.
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"

case ":${PATH}:" in
    *":${FLUTTER_ROOT}/bin:"*) ;;
    *) PATH="${FLUTTER_ROOT}/bin:${FLUTTER_ROOT}/bin/cache/dart-sdk/bin:${PATH}" ;;
esac
case ":${PATH}:" in
    *":${ANDROID_HOME}/platform-tools:"*) ;;
    *) PATH="${HOME}/.pub-cache/bin:${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:${ANDROID_HOME}/emulator:${PATH}" ;;
esac
export PATH

# Marker so the helper scripts can tell that these defaults are loaded.
export METRA_DEV_PROFILE=1
