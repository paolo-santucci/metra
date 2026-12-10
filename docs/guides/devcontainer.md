<!-- ======================================================================
     INTERNAL DEVELOPER GUIDE — NOT FOR PUBLICATION
     docs/guides/ is excluded from the GitHub Pages build.
     ====================================================================== -->

# Using the Métra Dev Container

**Audience:** anyone developing Métra on Linux (or on macOS/Windows for Android-only work).

**Purpose:** get a working Métra toolchain in minutes, identical to CI, without installing Flutter, a JDK or native libraries on the host — with **Docker** or **Podman**.

**Related:** how the image is built, published and upgraded → [devcontainer-maintenance.md](devcontainer-maintenance.md).

---

## Contents

1. [What you get](#1-what-you-get)
2. [Prerequisites](#2-prerequisites)
3. [Start with Docker](#3-start-with-docker)
4. [Start with Podman](#4-start-with-podman)
5. [Install the Android SDK (once per machine)](#5-install-the-android-sdk-once-per-machine)
6. [Daily work](#6-daily-work)
7. [Running on a physical Android device](#7-running-on-a-physical-android-device)
8. [Android emulator](#8-android-emulator)
9. [Updating the container](#9-updating-the-container)
10. [Troubleshooting](#10-troubleshooting)

---

## 1. What you get

The image `ghcr.io/paolo-santucci/metra-devcontainer` is built by GitHub Actions from `.devcontainer/Dockerfile` and published to the GitHub Container Registry (GHCR).

| Shipped in the image | Note |
| --- | --- |
| Ubuntu 24.04 (`mcr.microsoft.com/devcontainers/base`) | user `vscode` (UID 1000), `sudo`, zsh |
| Flutter SDK + Dart | **3.41.9**, same pin as every CI workflow |
| Flutter Android engine artifacts | precached |
| Warm pub cache | every package in `pubspec.lock`, so `flutter pub get` works offline |
| OpenJDK 17 | what `android/app/build.gradle.kts` targets |
| `libsqlite3-dev`, `libsqlcipher-dev`, `sqlite3` | Drift tests run with **no** `LD_LIBRARY_PATH` workaround |
| `lcov` | the CI coverage gate |
| `lefthook` | pre-commit `dart format` (`lefthook.yml`) |
| `python3` + Pillow | `tools/compose-help-screenshot.py` |
| `git`, `gh` (GitHub CLI), `git-filter-repo` | git from the base image (recent build); `gh` from GitHub's official apt repo |
| `vim`, `ripgrep` (`rg`), `shellcheck`, `jq` | editing, search, script hygiene |
| Emulator runtime libraries | so the emulator can start once installed |
| VS Code: Dart + Flutter extensions | configured on `/home/vscode/flutter` |

Flutter and Dart analytics are **off** (Métra is a no-telemetry project).

| **Not** in the image | Why | Who installs it |
| --- | --- | --- |
| Android SDK (cmdline-tools, platform-tools, platform, build-tools, NDK) | Its licence forbids redistribution; each user must accept it | `bash .devcontainer/bootstrap.sh` (§5) |
| Android emulator + system image | Same licence; needs KVM from the host | `bootstrap.sh --with-emulator` (§8) |
| OAuth keys (`DROPBOX_APP_KEY`, `GOOGLE_OAUTH_CLIENT_ID`) | Secrets | You, in `.devcontainer/dart-defines.json` (§6) |
| Xcode / iOS toolchain | Linux container | Not possible — iOS builds stay on the macOS runner (`ios.yml`) |
| Release keystore, Play service account | Secrets | CI only |

The Android SDK and the Gradle cache live in two **named volumes**, `metra-android-sdk` and `metra-gradle`: they survive container rebuilds and image updates, so you install the SDK once per machine, not once per container.

### The three configurations

| Config | Pick it when |
| --- | --- |
| `.devcontainer/devcontainer.json` — **Métra (prebuilt image)** | Docker (default) |
| `.devcontainer/podman/devcontainer.json` — **Métra (prebuilt image, Podman)** | Podman, rootless (Fedora, Silverblue, …) |
| `.devcontainer/local-build/devcontainer.json` — **Métra (local build)** | You are editing the `Dockerfile` or cannot reach GHCR (Docker; with Podman see §4.5) |

VS Code lists all three when you choose *Reopen in Container*.

---

## 2. Prerequisites

- A container engine: **Docker** (Engine or Desktop) **or Podman ≥ 4.3** (needed for `--userns=keep-id:uid=…`).
- One of:
  - **VS Code** with the *Dev Containers* extension (`ms-vscode-remote.remote-containers`);
  - the **Dev Container CLI**: `npm install -g @devcontainers/cli`;
  - nothing else — plain `docker run` / `podman run` works too (§3.3, §4.3);
  - **GitHub Codespaces**.
- ~15 GB free disk (image ~4 GB compressed, Android SDK ~5 GB, Gradle cache ~2 GB; emulator +8 GB).
- An **x86-64** host. The image is `linux/amd64` only (Flutter and the Android SDK have no official Linux arm64 builds). On Apple Silicon it runs under emulation: slow, Android builds only.

---

## 3. Start with Docker

### 3.1 VS Code

1. Clone the repo and open it in VS Code.
2. *Command Palette* → **Dev Containers: Reopen in Container** → **Métra (prebuilt image)**.
3. Wait for the post-create step. It runs `bash .devcontainer/bootstrap.sh --project-only`: `flutter pub get`, `build_runner` codegen, `lefthook install`, and creates `.devcontainer/dart-defines.json` from the example.
4. Continue with §5 (Android SDK).

### 3.2 Dev Container CLI

```bash
devcontainer up   --workspace-folder .
devcontainer exec --workspace-folder . bash
```

Local build: add `--config .devcontainer/local-build/devcontainer.json` to both commands.

### 3.3 Plain `docker run`

```bash
docker run -it --rm \
  -v "$PWD:/workspaces/metra" -w /workspaces/metra \
  -v metra-android-sdk:/home/vscode/android-sdk \
  -v metra-gradle:/home/vscode/.gradle \
  ghcr.io/paolo-santucci/metra-devcontainer:latest bash

# first time only, inside the container:
bash .devcontainer/bootstrap.sh
```

The container runs as `vscode` (UID 1000). If your host UID is not 1000, files it creates in the workspace are owned by UID 1000 on the host: prefer VS Code or the CLI (§3.1–3.2), which remap `vscode` to your UID automatically.

---

## 4. Start with Podman

Podman runs the same image. The difference is **user mapping**: rootless Podman runs the container in a user namespace, so the dedicated configuration `.devcontainer/podman/devcontainer.json` adds:

| Option | Why |
| --- | --- |
| `--userns=keep-id:uid=1000,gid=1000` | Maps **your** host user onto `vscode` (UID 1000) whatever your host UID is. Files you create in the workspace stay owned by you on the host, and the SDKs under `/home/vscode` stay writable. |
| `"updateRemoteUserUID": false` | The user namespace already does the mapping; remapping the UID on top would break it. |
| `--security-opt=label=disable` | On SELinux hosts (Fedora) the container can read the bind-mounted workspace without relabelling your home directory (`:Z` would relabel it). |

Verified with rootless Podman 4.9 and a host UID of 1500: inside, `id` is `vscode`; files written to the workspace are owned by the host user; the `metra-android-sdk` volume is writable and persistent.

### 4.1 Install Podman

```bash
sudo dnf install podman          # Fedora (already present on Silverblue/Kinoite)
sudo apt install podman uidmap   # Debian/Ubuntu
podman --version                 # needs ≥ 4.3
podman info --format '{{.Host.Security.Rootless}}'   # → true
```

Rootless Podman needs subordinate IDs for your user (Fedora creates them at user creation):

```bash
grep "^$USER:" /etc/subuid /etc/subgid
# if missing:
sudo usermod --add-subuids 100000-165535 --add-subgids 100000-165535 "$USER"
podman system migrate
```

### 4.2 VS Code with Podman

1. Use VS Code installed as an RPM/DEB, **not** the Flatpak (the Flatpak sandbox cannot start Podman directly).
2. *Settings* (user, JSON):

   ```jsonc
   "dev.containers.dockerPath": "podman"
   ```

   (Or install `podman-docker` so `docker` is an alias of `podman`; then this setting is not needed.)
3. Open the repo → **Dev Containers: Reopen in Container** → **Métra (prebuilt image, Podman)**.
4. Wait for the post-create step, then continue with §5.

### 4.3 Dev Container CLI with Podman

```bash
devcontainer up   --docker-path podman --workspace-folder . \
                  --config .devcontainer/podman/devcontainer.json
devcontainer exec --docker-path podman --workspace-folder . \
                  --config .devcontainer/podman/devcontainer.json bash
```

### 4.4 Plain `podman run` (no editor integration)

```bash
podman pull ghcr.io/paolo-santucci/metra-devcontainer:latest

podman run -it --rm \
  --userns=keep-id:uid=1000,gid=1000 \
  --security-opt label=disable \
  -v "$PWD:/workspaces/metra" -w /workspaces/metra \
  -v metra-android-sdk:/home/vscode/android-sdk \
  -v metra-gradle:/home/vscode/.gradle \
  ghcr.io/paolo-santucci/metra-devcontainer:latest bash

# first time only, inside the container:
bash .devcontainer/bootstrap.sh
```

A handy alias for `~/.bashrc`:

```bash
alias metra-shell='podman run -it --rm --userns=keep-id:uid=1000,gid=1000 --security-opt label=disable -v "$PWD:/workspaces/metra" -w /workspaces/metra -v metra-android-sdk:/home/vscode/android-sdk -v metra-gradle:/home/vscode/.gradle ghcr.io/paolo-santucci/metra-devcontainer:latest bash'
```

### 4.5 Building the image locally with Podman

```bash
podman build -f .devcontainer/Dockerfile -t ghcr.io/paolo-santucci/metra-devcontainer:latest .
```

The tag shadows the registry image, so the **Podman** configuration (§4.2–4.4) uses your local build. Run `podman pull …:latest` to go back to the published one.

### 4.6 From inside a distrobox

The dev container replaces the distrobox for Métra work; run Podman **on the host**, not inside the distrobox. If your VS Code lives inside the distrobox, point it at the host's Podman with a wrapper (distrobox shares `$HOME`, so paths match) — not verified on every setup:

```bash
mkdir -p ~/.local/bin
printf '#!/bin/sh\nexec distrobox-host-exec podman "$@"\n' > ~/.local/bin/podman-host
chmod +x ~/.local/bin/podman-host
# VS Code setting: "dev.containers.dockerPath": "/home/<you>/.local/bin/podman-host"
```

### 4.7 Podman-specific notes

- **Volumes**: `podman volume ls` shows `metra-android-sdk` and `metra-gradle`; `podman volume rm …` resets them.
- **Rootful Podman** (`sudo podman`) does not support `keep-id`: use the Docker configuration (`devcontainer.json`) with rootful Podman instead.
- **Networking**: rootless containers reach the internet through `pasta`/`slirp4netns`. If they fail with `/dev/net/tun: Permission denied` (some nested/locked-down hosts), add `"--network=host"` to `runArgs`.
- **Emulator (KVM)**: add `"--device=/dev/kvm"` to `runArgs`; if `/dev/kvm` on your host is restricted to the `kvm` group, also `"--group-add=keep-groups"`.
- **USB**: device permissions do not carry over well into a rootless user namespace. Use wireless debugging (§7 A).
- **Git hooks**: the lefthook hook calls `lefthook`, which is in the container. Committing from the host just prints `Can't find lefthook in PATH` and continues without formatting — commit from inside the container.

---

## 5. Install the Android SDK (once per machine)

In a terminal **inside the container**:

```bash
bash .devcontainer/bootstrap.sh --android-only
```

The script downloads the command-line tools from `dl.google.com`, shows the Android SDK licences (read each one and answer `y`), and installs:

- `platform-tools` (adb)
- `platforms;android-36` and `ndk;28.2.13676358` — read from the Flutter SDK, so they follow the Flutter pin
- `build-tools;35.0.0` — the default of AGP 8.11 (`android/settings.gradle.kts`)

Gradle downloads anything else it needs on the first build, since the licences are now accepted.

Non-interactive (scripts, Codespaces prebuilds) — only if you have read and accept the licences at <https://developer.android.com/studio/terms>:

```bash
bash .devcontainer/bootstrap.sh --android-only --accept-android-licenses
```

Check:

```bash
flutter doctor -v
```

Expected: Flutter ✓ and Android toolchain ✓. Chrome, Linux toolchain and Xcode are missing or disabled on purpose.

### `bootstrap.sh` reference

| Option | Effect |
| --- | --- |
| *(none)* | Android SDK + project setup |
| `--project-only` | pub get, codegen, git hook, `dart-defines.json` (what post-create runs) |
| `--android-only` | Android SDK only |
| `--accept-android-licenses` | accept licences without prompting |
| `--with-emulator` | also emulator + `metra-api36` AVD (via `tools/install-android-emulator.sh`) |
| `--dry-run` | print the commands, change nothing |

Environment overrides: `ANDROID_HOME`, `CMDLINE_TOOLS_BUILD` (default `13114758`), `CMDLINE_TOOLS_SHA256` (verify the zip), `BUILD_TOOLS`.

Every step is idempotent: re-run it any time, e.g. after a Flutter upgrade that raises `compileSdk` or the NDK.

---

## 6. Daily work

Everything in `AGENTS.md` → *Commands* works unchanged; the CI sequence can be reproduced exactly:

```bash
make test
dart run build_runner build --delete-conflicting-outputs
dart format .
flutter analyze
bash tools/check_license_headers.sh
flutter test --coverage --no-pub
```

The `libsqlite3.so` workaround from *Environment quirks* is **not** needed in the container.

### Builds that need the OAuth keys

Cloud backup needs the Dropbox / Google keys at build time. Put them in `.devcontainer/dart-defines.json` (git-ignored; template `dart-defines.example.json`; provisioning in `docs/guides/cloud-provider-setup.md`) and pass the file:

```bash
flutter build apk --debug --dart-define-from-file=.devcontainer/dart-defines.json
flutter run           --dart-define-from-file=.devcontainer/dart-defines.json
```

Leave the values empty if you do not work on backup: the app builds and runs, only connecting a provider fails.

---

## 7. Running on a physical Android device

The container does not see the host's USB bus by default.

**A. Wireless debugging — recommended, works with Docker and Podman.** On the phone: *Developer options → Wireless debugging → Pair device with pairing code*. Then inside the container:

```bash
adb pair <phone-ip>:<pairing-port>     # enter the 6-digit code
adb connect <phone-ip>:<debug-port>
flutter devices
flutter run --dart-define-from-file=.devcontainer/dart-defines.json
```

Phone and host must be on the same network.

**B. USB — Docker on Linux.** In `.devcontainer/devcontainer.json`:

```jsonc
"runArgs": ["--privileged", "-v", "/dev/bus/usb:/dev/bus/usb"],
```

then *Dev Containers: Rebuild Container*. Stop the host's `adb` first (`adb kill-server`), otherwise it holds the device. With rootless Podman use option A.

---

## 8. Android emulator

Linux hosts with KVM only.

1. Check KVM on the host: `ls -l /dev/kvm`.
2. Add `"--device=/dev/kvm"` to `runArgs` (Podman: see §4.7) and rebuild the container.
3. Install: `bash .devcontainer/bootstrap.sh --android-only --with-emulator`.
4. Start it headless:

   ```bash
   emulator -avd metra-api36 -no-window -no-audio -gpu swiftshader_indirect &
   adb wait-for-device
   flutter run --dart-define-from-file=.devcontainer/dart-defines.json
   ```

There is no display in the container: use the emulator for integration tests and `adb exec-out screencap` screenshots. For interactive UI work a physical device (§7) is faster.

---

## 9. Updating the container

When a new image is published (after Flutter or dependency changes on `main`):

```bash
docker pull ghcr.io/paolo-santucci/metra-devcontainer:latest   # or: podman pull …
```

then *Dev Containers: Rebuild Container*. The Android SDK and Gradle volumes are kept; re-run `bash .devcontainer/bootstrap.sh --android-only` if `flutter doctor` reports a missing platform or NDK.

To freeze a toolchain, replace `:latest` with `:flutter-3.41.9` (or `:sha-<commit>`) in the `devcontainer.json` you use.

---

## 10. Troubleshooting

| Symptom | Fix |
| --- | --- |
| `Android SDK not installed yet` banner in every terminal | `bash .devcontainer/bootstrap.sh --android-only` |
| `no terminal to show the Android SDK licences` | Run it in a terminal, or add `--accept-android-licenses` |
| `denied` / `unauthorized` pulling the image | The GHCR package is still private — see [devcontainer-maintenance.md](devcontainer-maintenance.md) §2, or `docker`/`podman login ghcr.io` |
| Gradle: licences not accepted for a new package | `sdkmanager --licenses`, then build again |
| Start over with a clean SDK | Close VS Code, `docker volume rm metra-android-sdk metra-gradle` (or `podman volume rm …`) |
| Podman: `Permission denied` in the workspace | Use the Podman configuration (§4); on SELinux hosts keep `--security-opt=label=disable` |
| Podman: workspace files owned by a high UID such as `100999` on the host | `keep-id` is missing — you opened the Docker configuration with Podman |
| Rootful Podman (`sudo podman`) rejects `--userns=keep-id` | `keep-id` is rootless-only: use the Docker configuration (§4.7) |
| Podman: `/dev/net/tun: Permission denied` | Add `"--network=host"` to `runArgs` (§4.7) |
| `flutter` not found in a login shell | `/etc/profile.d/10-metra-sdk.sh` restores `PATH`; open a new terminal |
