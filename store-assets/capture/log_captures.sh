#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Prints every PNG under store-assets/raw to the job log as base64, in the
# Device preview format (AGENTS.md), for environments that can read job logs
# but cannot download run artifacts. Argument: ios or android.
set -euo pipefail
cd store-assets/raw
find . -type f -name '*.png' | sed 's|^\./||' | sort | while IFS= read -r f; do
    echo "-----BEGIN DEVICE PREVIEW PNG $1 $f-----"
    openssl base64 -in "$f"
    echo "-----END DEVICE PREVIEW PNG $1 $f-----"
done
